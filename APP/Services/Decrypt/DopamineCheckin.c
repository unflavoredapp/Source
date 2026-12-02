#include "DopamineCheckin.h"

#include <mach/mach.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/syslimits.h>

// Dopamine jbserver Mach protocol (BaseBin/libjailbreak).
#define JBSERVER_MACH_MAGIC   0x444F50414D494E45ULL
#define JBSERVER_MACH_CHECKIN 0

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

struct jbserver_mach_msg_checkin_reply {
    struct jbserver_mach_msg_reply base;
    bool fullyDebugged;
    bool forceCSAdhoc;
    char jbRootPath[PATH_MAX];
    char bootUUID[37];
    char sandboxExtensions[2000];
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
    reply->base.msg.hdr.msgh_size = (mach_msg_size_t)replySize;

    mach_port_t replyPort = mig_get_reply_port();
    if (!MACH_PORT_VALID(replyPort)) return -1;

    mach_port_t remote = launchd_port();
    if (!MACH_PORT_VALID(remote)) return -1;

    msg.base.hdr.msgh_bits |= MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE);
    msg.base.hdr.msgh_remote_port = remote;
    msg.base.hdr.msgh_local_port = replyPort;
    msg.base.hdr.msgh_voucher_port = MACH_PORT_NULL;
    // 206: same id Dopamine uses so sandboxed clients can talk to jbserver.
    msg.base.hdr.msgh_id = 0x40000000 | 206;

    kern_return_t kr = mach_msg(&msg.base.hdr, MACH_SEND_MSG, msg.base.hdr.msgh_size, 0, 0, 0, 0);
    if (kr != KERN_SUCCESS) {
        mach_port_deallocate(mach_task_self(), remote);
        return (int)kr;
    }

    kr = mach_msg(&reply->base.msg.hdr, MACH_RCV_MSG, 0, reply->base.msg.hdr.msgh_size, replyPort, 0, 0);
    mach_msg_destroy(&reply->base.msg.hdr);
    mach_port_deallocate(mach_task_self(), remote);
    if (kr != KERN_SUCCESS) return (int)kr;

    if (extensionsOut && extensionsLen > 0) {
        reply->sandboxExtensions[sizeof(reply->sandboxExtensions) - 1] = '\0';
        snprintf(extensionsOut, extensionsLen, "%s", reply->sandboxExtensions);
    }
    if (rootOut && rootLen > 0) {
        reply->jbRootPath[sizeof(reply->jbRootPath) - 1] = '\0';
        snprintf(rootOut, rootLen, "%s", reply->jbRootPath);
    }
    return (int)reply->base.status;
}

int dopamine_ensure_jb_exec(char *statusOut, size_t statusLen) {
    static int didRun = 0;
    static int result = 0;
    static char cachedStatus[192] = {0};

    if (didRun) {
        set_status(statusOut, statusLen, cachedStatus);
        return result;
    }
    didRun = 1;

    char extensions[2000];
    char root[PATH_MAX];
    memset(extensions, 0, sizeof(extensions));
    memset(root, 0, sizeof(root));

    int st = mach_checkin(extensions, sizeof(extensions), root, sizeof(root));
    if (st != 0) {
        snprintf(cachedStatus, sizeof(cachedStatus), "jbserver checkin unavailable (%d)", st);
        set_status(statusOut, statusLen, cachedStatus);
        result = 0;
        return result;
    }

    int n = consume_extensions(extensions);
    if (n <= 0) {
        // Tokens may already have been consumed by systemhook at launch.
        snprintf(cachedStatus, sizeof(cachedStatus),
                 "jbserver checkin ok root=%s (extensions already held or empty)",
                 root[0] ? root : "?");
        set_status(statusOut, statusLen, cachedStatus);
        result = 1;
        return result;
    }

    snprintf(cachedStatus, sizeof(cachedStatus),
             "dopamine checkin ok root=%s extensions=%d",
             root[0] ? root : "?", n);
    set_status(statusOut, statusLen, cachedStatus);
    result = 1;
    return result;
}
