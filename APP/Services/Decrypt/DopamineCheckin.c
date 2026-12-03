#include "DopamineCheckin.h"

#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syslimits.h>
#include <unistd.h>
#include <xpc/xpc.h>

// Dopamine 3.x jbserver Mach protocol (BaseBin/libjailbreak) — iOS 26 / Dopamine 26.0.1.
#define JBSERVER_MACH_MAGIC      0x444F50414D494E45ULL
#define JBSERVER_MACH_CHECKIN    0
#define JBSERVER_MACH_TRUST_FILE 2

// XPC action ids match Dopamine jbserver_domains.h (1-based enum from GET_JBROOT).
#define JBS_DOMAIN_SYSTEMWIDE 1
#define JBS_SYSTEMWIDE_TRUST_FILE_XPC 3
#define JBS_SYSTEMWIDE_PROCESS_CHECKIN_XPC 4
#define JBS_SYSTEMWIDE_PERSONA_FIX 8

#ifndef MAX_TRAILER_SIZE
#define MAX_TRAILER_SIZE 0x44
#endif

struct jbserver_mach_msg {
    mach_msg_header_t hdr;
    uint64_t magic;
    uint64_t action;
};

struct jbserver_mach_msg_reply {
    struct jbserver_mach_msg msg;
    uint64_t status;
};

struct jbserver_mach_msg_checkin {
    struct jbserver_mach_msg base;
};

// Layout must match Dopamine 3.x jbserver.h (forceCSAdhoc added for SPTM / iOS 26).
struct jbserver_mach_msg_checkin_reply {
    struct jbserver_mach_msg_reply base;
    bool fullyDebugged;
    bool forceCSAdhoc;
    char jbRootPath[PATH_MAX];
    char bootUUID[37];
    char sandboxExtensions[2000];
};

// Layout must match Dopamine 3.x signatures.h + jbserver.h (siginfo + attach).
typedef struct {
    int source; // signature_source_t
    int _pad;
    off_t fs_file_start;
    void *fs_blob_start;
    size_t fs_blob_size;
} dopamine_siginfo_t;

struct jbserver_mach_msg_trust_fd {
    struct jbserver_mach_msg base;
    int64_t fd;
    bool siginfoPopulated;
    dopamine_siginfo_t siginfo;
    bool attach;
};

struct jbserver_mach_msg_trust_fd_reply {
    struct jbserver_mach_msg_reply base;
};

extern mach_port_t mig_get_reply_port(void);
extern int64_t sandbox_extension_consume(const char *extension_token);

static void set_status(char *statusOut, size_t statusLen, const char *msg) {
    if (!statusOut || statusLen == 0) return;
    snprintf(statusOut, statusLen, "%s", msg ? msg : "");
}

static int consume_extensions(char *tokenized) {
    if (!tokenized || tokenized[0] == '\0') return 0;
    int consumed = 0;
    char *cursor = tokenized;
    while (cursor && *cursor) {
        char *sep = strchr(cursor, '|');
        if (sep) *sep = '\0';
        if (cursor[0] != '\0') {
            int64_t handle = sandbox_extension_consume(cursor);
            if (handle >= 0) consumed++;
        }
        if (!sep) break;
        cursor = sep + 1;
    }
    return consumed;
}

/// True when /var/jb (or the checkin root) is reachable for exec after extensions.
static bool jb_exec_reachable(const char *root) {
    const char *candidates[] = {
        NULL, // filled with root/usr/bin/bash below
        "/var/jb/usr/bin/bash",
        "/var/jb/bin/bash",
        "/var/jb/usr/bin/sh",
        "/var/jb/bin/sh",
        "/var/jb/usr/bin/appstorectl",
        NULL
    };
    char rooted[PATH_MAX];
    if (root && root[0]) {
        snprintf(rooted, sizeof(rooted), "%s/usr/bin/bash", root);
        candidates[0] = rooted;
    }
    for (int i = 0; candidates[i]; i++) {
        if (access(candidates[i], X_OK) == 0 || access(candidates[i], F_OK) == 0) {
            return true;
        }
    }
    // Directory listing of /var/jb is enough to prove the read extension stuck.
    if (access("/var/jb", R_OK) == 0 || access("/var/jb", F_OK) == 0) {
        return true;
    }
    return false;
}

static mach_port_t launchd_port(void) {
    mach_port_t port = MACH_PORT_NULL;
    if (task_get_bootstrap_port(mach_task_self(), &port) != KERN_SUCCESS || !MACH_PORT_VALID(port)) {
        mach_port_t *registered = NULL;
        mach_msg_type_number_t count = 0;
        if (mach_ports_lookup(mach_task_self(), &registered, &count) == KERN_SUCCESS && count > 0) {
            port = registered[0];
            for (mach_msg_type_number_t i = 1; i < count; i++) {
                mach_port_deallocate(mach_task_self(), registered[i]);
            }
            vm_deallocate(mach_task_self(), (vm_address_t)registered, count * sizeof(mach_port_t));
        }
    }
    return port;
}

static kern_return_t mach_send_recv(
    struct jbserver_mach_msg *msg,
    struct jbserver_mach_msg_reply *reply,
    mach_msg_size_t replySize
) {
    mach_port_t replyPort = mig_get_reply_port();
    if (!MACH_PORT_VALID(replyPort)) return KERN_FAILURE;

    mach_port_t remote = launchd_port();
    if (!MACH_PORT_VALID(remote)) return KERN_FAILURE;

    msg->hdr.msgh_bits |= MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE);
    msg->hdr.msgh_remote_port = remote;
    msg->hdr.msgh_local_port = replyPort;
    msg->hdr.msgh_voucher_port = MACH_PORT_NULL;
    // 206: WebContent / sandboxed-client allowlist id used by Dopamine.
    msg->hdr.msgh_id = 0x40000000 | 206;

    kern_return_t kr = mach_msg(
        &msg->hdr, MACH_SEND_MSG, msg->hdr.msgh_size, 0, MACH_PORT_NULL, 0, MACH_PORT_NULL
    );
    if (kr != KERN_SUCCESS) {
        mach_port_deallocate(mach_task_self(), remote);
        return kr;
    }

    reply->msg.hdr.msgh_size = replySize;
    kr = mach_msg(
        &reply->msg.hdr, MACH_RCV_MSG, 0, replySize, replyPort, 0, MACH_PORT_NULL
    );
    mach_msg_destroy(&reply->msg.hdr);
    mach_port_deallocate(mach_task_self(), remote);
    return kr;
}

// MARK: - XPC jbserver (matches Dopamine jbclient_xpc.c)

#ifndef OS_ALLOC_ONCE_KEY_LIBXPC
#define OS_ALLOC_ONCE_KEY_LIBXPC 1
#endif

// Layout matches Dopamine jbclient_xpc.c / xpc_private (arm64 compiler pads
// mach_port_t → pointer so xpc_bootstrap_pipe sits at 0x18).
struct xpc_global_data {
    uint64_t a;
    uint64_t xpc_flags;
    mach_port_t task_bootstrap_port; /* 0x10 */
    xpc_object_t xpc_bootstrap_pipe; /* 0x18 */
};

typedef void *(*os_alloc_once_fn)(uint32_t key, size_t size, void (*init)(void *));
typedef xpc_object_t (*xpc_pipe_create_from_port_fn)(mach_port_t port, uint32_t flags);
typedef int (*xpc_pipe_routine_with_flags_fn)(xpc_object_t pipe, xpc_object_t request, xpc_object_t *reply, uint32_t flags);
typedef int (*xpc_pipe_routine_fn)(xpc_object_t pipe, xpc_object_t request, xpc_object_t *reply);

static os_alloc_once_fn g_allocOnce = NULL;
static xpc_pipe_create_from_port_fn g_pipeFromPort = NULL;
static xpc_pipe_routine_with_flags_fn g_pipeRoutineFlags = NULL;
static xpc_pipe_routine_fn g_pipeRoutine = NULL;
static char g_xpcFailReason[96] = {0};

static void *dlsym_first(const char *name) {
    void *sym = dlsym(RTLD_DEFAULT, name);
    if (sym) return sym;
    // Private libxpc exports are often invisible via RTLD_DEFAULT in app binaries.
    static void *xpcHandle = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        xpcHandle = dlopen("/usr/lib/system/libxpc.dylib", RTLD_LAZY);
        if (!xpcHandle) xpcHandle = dlopen("libxpc.dylib", RTLD_LAZY);
    });
    if (xpcHandle) {
        sym = dlsym(xpcHandle, name);
        if (sym) return sym;
    }
    return NULL;
}

static void resolve_xpc_syms(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_allocOnce = (os_alloc_once_fn)dlsym_first("os_alloc_once");
        g_pipeFromPort = (xpc_pipe_create_from_port_fn)dlsym_first("xpc_pipe_create_from_port");
        g_pipeRoutineFlags = (xpc_pipe_routine_with_flags_fn)dlsym_first("xpc_pipe_routine_with_flags");
        g_pipeRoutine = (xpc_pipe_routine_fn)dlsym_first("xpc_pipe_routine");
    });
}

/// Send a jbserver XPC dictionary. Prefer a fresh pipe from the launchd port (Dopamine
/// custom-port path) so we never depend on a stale/corrupt process-wide bootstrap pipe.
static xpc_object_t jbserver_xpc_send_dict(xpc_object_t xdict) {
    resolve_xpc_syms();
    g_xpcFailReason[0] = '\0';

    if (!g_pipeFromPort && !g_allocOnce) {
        snprintf(g_xpcFailReason, sizeof(g_xpcFailReason), "dlsym miss (pipe/alloc)");
        return NULL;
    }
    if (!g_pipeRoutineFlags && !g_pipeRoutine) {
        snprintf(g_xpcFailReason, sizeof(g_xpcFailReason), "dlsym miss (pipe_routine)");
        return NULL;
    }

    mach_port_t launchdPort = launchd_port();
    xpc_object_t xpipe = NULL;
    bool releasePipe = false;

    // 1) Fresh pipe from launchd — same as jbclient_xpc custom-port path.
    if (g_pipeFromPort && MACH_PORT_VALID(launchdPort)) {
        xpipe = g_pipeFromPort(launchdPort, 0);
        releasePipe = true;
    }

    // 2) Fall back to process bootstrap pipe via os_alloc_once.
    if (!xpipe && g_allocOnce && g_pipeFromPort) {
        struct xpc_global_data *globalData = g_allocOnce(OS_ALLOC_ONCE_KEY_LIBXPC, 472, NULL);
        if (globalData) {
            if (!globalData->xpc_bootstrap_pipe && MACH_PORT_VALID(launchdPort)) {
                globalData->task_bootstrap_port = launchdPort;
                globalData->xpc_bootstrap_pipe = g_pipeFromPort(launchdPort, 0);
            }
            if (globalData->xpc_bootstrap_pipe) {
                xpipe = xpc_retain(globalData->xpc_bootstrap_pipe);
                releasePipe = true;
            }
        }
    }

    if (MACH_PORT_VALID(launchdPort)) {
        mach_port_deallocate(mach_task_self(), launchdPort);
    }

    if (!xpipe) {
        snprintf(g_xpcFailReason, sizeof(g_xpcFailReason), "no bootstrap pipe");
        return NULL;
    }

    xpc_object_t xreply = NULL;
    int err = -1;
    if (g_pipeRoutineFlags) {
        err = g_pipeRoutineFlags(xpipe, xdict, &xreply, 0);
    } else if (g_pipeRoutine) {
        err = g_pipeRoutine(xpipe, xdict, &xreply);
    }
    if (releasePipe) xpc_release(xpipe);

    if (err != 0) {
        if (xreply) {
            xpc_release(xreply);
            xreply = NULL;
        }
        snprintf(g_xpcFailReason, sizeof(g_xpcFailReason), "pipe_routine err=%d", err);
        return NULL;
    }
    if (!xreply) {
        snprintf(g_xpcFailReason, sizeof(g_xpcFailReason), "pipe_routine nil reply");
        return NULL;
    }
    return xreply;
}

static xpc_object_t jbserver_xpc_send(uint64_t domain, uint64_t action, xpc_object_t xargs) {
    bool owns = false;
    if (!xargs) {
        xargs = xpc_dictionary_create(NULL, NULL, 0);
        owns = true;
    }
    xpc_dictionary_set_uint64(xargs, "jb-domain", domain);
    xpc_dictionary_set_uint64(xargs, "action", action);
    xpc_object_t xreply = jbserver_xpc_send_dict(xargs);
    if (owns) xpc_release(xargs);
    return xreply;
}

// MARK: - libjailbreak.dylib fallback (Dopamine's own linked XPC client)

typedef int (*jbclient_persona_fix_fn)(int childPid, uid_t uid, gid_t gid);
typedef int (*jbclient_trust_file_by_path_fn)(const char *path);

static void *g_libjb = NULL;
static jbclient_persona_fix_fn g_jbPersonaFix = NULL;
static jbclient_trust_file_by_path_fn g_jbTrustPath = NULL;
static char g_libjbNote[80] = {0};
static int g_libjbTried = 0;

/// Load Dopamine basebin libjailbreak when /var/jb is reachable. Retries after a
/// failed probe so checkin→extensions can unlock the path on a later call.
static void try_load_libjailbreak(void) {
    if (g_libjb) return;
    // Avoid hammering dlopen every spawn attempt once we've bound symbols (or
    // confirmed the dylib is missing after /var/jb became visible).
    if (g_libjbTried && access("/var/jb/basebin/libjailbreak.dylib", F_OK) != 0
        && access("/var/jb/usr/lib/libjailbreak.dylib", F_OK) != 0) {
        return;
    }
    g_libjbTried = 1;

    const char *candidates[] = {
        "/var/jb/basebin/libjailbreak.dylib",
        "/var/jb/usr/lib/libjailbreak.dylib",
        NULL
    };
    for (int i = 0; candidates[i]; i++) {
        if (access(candidates[i], F_OK) != 0) continue;
        void *h = dlopen(candidates[i], RTLD_NOW);
        if (!h) h = dlopen(candidates[i], RTLD_LAZY);
        if (!h) {
            const char *err = dlerror();
            snprintf(g_libjbNote, sizeof(g_libjbNote), "libjb dlopen fail%s%s",
                     err && err[0] ? ": " : "", err && err[0] ? err : "");
            continue;
        }
        g_libjb = h;
        g_jbPersonaFix = (jbclient_persona_fix_fn)dlsym(h, "jbclient_persona_fix");
        g_jbTrustPath = (jbclient_trust_file_by_path_fn)dlsym(h, "jbclient_trust_file_by_path");
        snprintf(g_libjbNote, sizeof(g_libjbNote), "libjb %s", candidates[i]);
        return;
    }
    if (g_libjbNote[0] == '\0') {
        snprintf(g_libjbNote, sizeof(g_libjbNote), "libjb unavailable");
    }
}

static int mach_checkin(char *extensionsOut, size_t extensionsLen, char *rootOut, size_t rootLen) {
    struct jbserver_mach_msg_checkin msg;
    memset(&msg, 0, sizeof(msg));
    msg.base.hdr.msgh_size = (mach_msg_size_t)sizeof(msg);
    msg.base.hdr.msgh_bits = 0;
    msg.base.magic = JBSERVER_MACH_MAGIC;
    msg.base.action = JBSERVER_MACH_CHECKIN;

    size_t replySize = sizeof(struct jbserver_mach_msg_checkin_reply) + MAX_TRAILER_SIZE;
    uint8_t replyBuf[sizeof(struct jbserver_mach_msg_checkin_reply) + MAX_TRAILER_SIZE];
    memset(replyBuf, 0, replySize);
    struct jbserver_mach_msg_checkin_reply *reply =
        (struct jbserver_mach_msg_checkin_reply *)replyBuf;

    kern_return_t kr = mach_send_recv(
        &msg.base, (struct jbserver_mach_msg_reply *)reply, (mach_msg_size_t)replySize
    );
    if (kr != KERN_SUCCESS) return (int)kr;

    // Reject garbage replies (wrong magic = not jbserver).
    if (reply->base.msg.magic != JBSERVER_MACH_MAGIC) return -2;

    reply->sandboxExtensions[sizeof(reply->sandboxExtensions) - 1] = '\0';
    reply->jbRootPath[sizeof(reply->jbRootPath) - 1] = '\0';
    reply->bootUUID[sizeof(reply->bootUUID) - 1] = '\0';

    if (extensionsOut && extensionsLen > 0) {
        snprintf(extensionsOut, extensionsLen, "%s", reply->sandboxExtensions);
    }
    if (rootOut && rootLen > 0) {
        snprintf(rootOut, rootLen, "%s", reply->jbRootPath);
    }
    return (int)reply->base.status;
}

/// XPC PROCESS_CHECKIN — same as Dopamine `jbclient_process_checkin`.
static int xpc_checkin(char *extensionsOut, size_t extensionsLen, char *rootOut, size_t rootLen) {
    xpc_object_t xreply = jbserver_xpc_send(JBS_DOMAIN_SYSTEMWIDE, JBS_SYSTEMWIDE_PROCESS_CHECKIN_XPC, NULL);
    if (!xreply) return -1;
    int64_t result = xpc_dictionary_get_int64(xreply, "result");
    const char *rootPath = xpc_dictionary_get_string(xreply, "root-path");
    const char *sandboxExtensions = xpc_dictionary_get_string(xreply, "sandbox-extensions");
    if (extensionsOut && extensionsLen > 0) {
        snprintf(extensionsOut, extensionsLen, "%s", sandboxExtensions ? sandboxExtensions : "");
    }
    if (rootOut && rootLen > 0) {
        snprintf(rootOut, rootLen, "%s", rootPath ? rootPath : "");
    }
    xpc_release(xreply);
    return (int)result;
}

static int g_didRun = 0;
static int g_result = 0;
static char g_cachedStatus[192] = {0};

void dopamine_reset_jb_exec_cache(void) {
    g_didRun = 0;
    g_result = 0;
    g_cachedStatus[0] = '\0';
}

int dopamine_ensure_jb_exec(char *statusOut, size_t statusLen) {
    if (g_didRun) {
        // Re-probe: cached "ok" is worthless if /var/jb is no longer reachable.
        if (g_result > 0 && jb_exec_reachable(NULL)) {
            set_status(statusOut, statusLen, g_cachedStatus);
            return g_result;
        }
        g_didRun = 0;
    }
    g_didRun = 1;

    char extensions[2000];
    char root[PATH_MAX];
    memset(extensions, 0, sizeof(extensions));
    memset(root, 0, sizeof(root));

    int st = mach_checkin(extensions, sizeof(extensions), root, sizeof(root));
    if (st != 0) {
        // Fallback: XPC PROCESS_CHECKIN (same as jbclient_process_checkin).
        st = xpc_checkin(extensions, sizeof(extensions), root, sizeof(root));
    }
    if (st != 0) {
        snprintf(g_cachedStatus, sizeof(g_cachedStatus), "jbserver checkin unavailable (%d)", st);
        set_status(statusOut, statusLen, g_cachedStatus);
        g_result = 0;
        return g_result;
    }

    int n = consume_extensions(extensions);
    bool reachable = jb_exec_reachable(root);

    if (n <= 0 && !reachable) {
        // Empty tokens AND no /var/jb access — checkin did not grant exec. Do not lie.
        snprintf(g_cachedStatus, sizeof(g_cachedStatus),
                 "jbserver checkin returned no usable /var/jb extensions (root=%s)",
                 root[0] ? root : "?");
        set_status(statusOut, statusLen, g_cachedStatus);
        g_result = 0;
        return g_result;
    }

    if (n <= 0 && reachable) {
        // systemhook/dyldhook already consumed tokens at launch; /var/jb is open.
        snprintf(g_cachedStatus, sizeof(g_cachedStatus),
                 "dopamine checkin ok root=%s (extensions already held)",
                 root[0] ? root : "?");
        set_status(statusOut, statusLen, g_cachedStatus);
        g_result = 1;
        return g_result;
    }

    if (!reachable) {
        snprintf(g_cachedStatus, sizeof(g_cachedStatus),
                 "dopamine extensions consumed=%d but /var/jb still unreachable", n);
        set_status(statusOut, statusLen, g_cachedStatus);
        g_result = 0;
        return g_result;
    }

    snprintf(g_cachedStatus, sizeof(g_cachedStatus),
             "dopamine checkin ok root=%s extensions=%d",
             root[0] ? root : "?", n);
    set_status(statusOut, statusLen, g_cachedStatus);
    g_result = 1;
    return g_result;
}

static int trust_file_xpc(int fd) {
    xpc_object_t xargs = xpc_dictionary_create(NULL, NULL, 0);
    if (!xargs) return -1;
    // Matches Dopamine jbclient_trust_file(fd, NULL, false).
    xpc_dictionary_set_uint64(xargs, "fd", (uint64_t)fd);
    xpc_object_t xreply = jbserver_xpc_send(JBS_DOMAIN_SYSTEMWIDE, JBS_SYSTEMWIDE_TRUST_FILE_XPC, xargs);
    xpc_release(xargs);
    if (!xreply) return -1;
    int64_t result = xpc_dictionary_get_int64(xreply, "result");
    xpc_release(xreply);
    return (int)result;
}

static int trust_file_mach(int fd) {
    struct jbserver_mach_msg_trust_fd msg;
    memset(&msg, 0, sizeof(msg));
    msg.base.hdr.msgh_size = (mach_msg_size_t)sizeof(msg);
    msg.base.hdr.msgh_bits = 0;
    msg.base.magic = JBSERVER_MACH_MAGIC;
    msg.base.action = JBSERVER_MACH_TRUST_FILE;
    msg.fd = fd;
    msg.siginfoPopulated = false;
    msg.attach = false;

    size_t replySize = sizeof(struct jbserver_mach_msg_trust_fd_reply) + MAX_TRAILER_SIZE;
    uint8_t replyBuf[sizeof(struct jbserver_mach_msg_trust_fd_reply) + MAX_TRAILER_SIZE];
    memset(replyBuf, 0, replySize);
    struct jbserver_mach_msg_trust_fd_reply *reply =
        (struct jbserver_mach_msg_trust_fd_reply *)replyBuf;

    kern_return_t kr = mach_send_recv(
        &msg.base, (struct jbserver_mach_msg_reply *)reply, (mach_msg_size_t)replySize
    );
    if (kr != KERN_SUCCESS) return (int)kr;
    if (reply->base.msg.magic != JBSERVER_MACH_MAGIC) return -2;
    return (int)reply->base.status;
}

int dopamine_trust_file_by_path(const char *path, char *statusOut, size_t statusLen) {
    if (!path || path[0] == '\0') {
        set_status(statusOut, statusLen, "trust: empty path");
        return -1;
    }

    // Ensure we have /var/jb access first so open() can see the binary.
    (void)dopamine_ensure_jb_exec(NULL, 0);

    // Prefer Dopamine's own client when loadable — linked against private xpc symbols.
    try_load_libjailbreak();
    if (g_jbTrustPath) {
        int st = g_jbTrustPath(path);
        if (statusOut && statusLen) {
            if (st == 0) {
                snprintf(statusOut, statusLen, "trust ok (libjb) %s", path);
            } else {
                snprintf(statusOut, statusLen, "trust status=%d (libjb) %s", st, path);
            }
        }
        if (st == 0) return 0;
        // Fall through to in-process XPC/Mach if libjb trust failed.
    }

    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        if (statusOut && statusLen) {
            snprintf(statusOut, statusLen, "trust: open(%s) failed errno=%d", path, errno);
        }
        return -1;
    }

    // Prefer XPC trust — same path systemhook / jbclient_trust_file_by_path uses.
    // Mach TRUST_FILE is the dyldhook early-boot path; keep as fallback.
    int st = trust_file_xpc(fd);
    const char *via = "xpc";
    if (st != 0) {
        int machSt = trust_file_mach(fd);
        if (machSt == 0) {
            st = 0;
            via = "mach";
        } else if (st < 0) {
            st = machSt;
            via = "mach";
        }
    }
    close(fd);

    if (statusOut && statusLen) {
        if (st == 0) {
            snprintf(statusOut, statusLen, "trust ok (%s) %s", via, path);
        } else {
            snprintf(statusOut, statusLen, "trust status=%d (%s) %s", st, via, path);
        }
    }
    return st;
}

int dopamine_persona_fix_child(int childPid, unsigned uid, unsigned gid, char *statusOut, size_t statusLen) {
    if (childPid <= 0) {
        set_status(statusOut, statusLen, "persona_fix: bad pid");
        return -1;
    }

    // 1) Dopamine libjailbreak.dylib — strongest path when basebin is reachable.
    try_load_libjailbreak();
    if (g_jbPersonaFix) {
        int rc = g_jbPersonaFix(childPid, (uid_t)uid, (gid_t)gid);
        if (statusOut && statusLen) {
            if (rc == 0) {
                snprintf(statusOut, statusLen, "persona_fix pid=%d uid=%u gid=%u ok (libjb)",
                         childPid, uid, gid);
            } else {
                snprintf(statusOut, statusLen,
                         "persona_fix pid=%d failed (%d via libjb) — need persona-mgmt",
                         childPid, rc);
            }
        }
        if (rc == 0) return 0;
        // Fall through to in-process XPC when libjb returned a soft failure.
    }

    // 2) In-process XPC (hardened pipe / symbol resolve).
    xpc_object_t xargs = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_uint64(xargs, "child-pid", (uint64_t)childPid);
    xpc_dictionary_set_uint64(xargs, "overwrite-uid", (uint64_t)uid);
    xpc_dictionary_set_uint64(xargs, "overwrite-gid", (uint64_t)gid);
    xpc_object_t xreply = jbserver_xpc_send(JBS_DOMAIN_SYSTEMWIDE, JBS_SYSTEMWIDE_PERSONA_FIX, xargs);
    xpc_release(xargs);
    if (!xreply) {
        if (statusOut && statusLen) {
            snprintf(statusOut, statusLen, "persona_fix: jbserver xpc unavailable%s%s",
                     g_xpcFailReason[0] ? " — " : "",
                     g_xpcFailReason[0] ? g_xpcFailReason : "");
        }
        return -1;
    }
    int64_t result = xpc_dictionary_get_int64(xreply, "result");
    xpc_release(xreply);
    if (statusOut && statusLen) {
        if (result == 0) {
            snprintf(statusOut, statusLen, "persona_fix pid=%d uid=%u gid=%u ok", childPid, uid, gid);
        } else {
            snprintf(statusOut, statusLen,
                     "persona_fix pid=%d failed (%lld) — need persona-mgmt entitlement",
                     childPid, (long long)result);
        }
    }
    return (int)result;
}

int dopamine_elevate_to_root(char *statusOut, size_t statusLen) {
    if (geteuid() == 0) {
        set_status(statusOut, statusLen, "already root (uid=0)");
        return 1;
    }

    // Checkin first so jbserver knows us / /var/jb extensions are held (needed
    // before dlopen of basebin/libjailbreak.dylib).
    (void)dopamine_ensure_jb_exec(NULL, 0);
    try_load_libjailbreak();

    char fixNote[192];
    int rc = dopamine_persona_fix_child((int)getpid(), 0, 0, fixNote, sizeof(fixNote));
    if (rc != 0) {
        if (statusOut && statusLen) {
            if (g_libjbNote[0] && !g_jbPersonaFix) {
                snprintf(statusOut, statusLen, "elevate failed: %s (%s)", fixNote, g_libjbNote);
            } else {
                snprintf(statusOut, statusLen, "elevate failed: %s", fixNote);
            }
        }
        return 0;
    }

    // PERSONA_FIX rewrites kernel ucred; userspace geteuid should reflect it.
    uid_t euid = geteuid();
    uid_t egid = getegid();
    if (statusOut && statusLen) {
        snprintf(statusOut, statusLen, "elevated via persona_fix euid=%u egid=%u", euid, egid);
    }
    return (euid == 0) ? 1 : 0;
}
