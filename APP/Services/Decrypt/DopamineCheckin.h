#ifndef DopamineCheckin_h
#define DopamineCheckin_h

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Ask Dopamine's jbserver for /var/jb read+exec sandbox extensions and consume them.
/// Safe to call repeatedly. Returns 1 when /var/jb is reachable for exec after checkin,
/// 0 when the device is not Dopamine / checkin unavailable, -1 on hard failure.
///
/// On Dopamine 3.x / iOS 26, sandboxed hosts need this before posix_spawn of /var/jb tools
/// (NewTerm already gets the same extensions via systemhook/dyldhook at launch).
int dopamine_ensure_jb_exec(char *statusOut, size_t statusLen);

/// Trust `path` into the jailbreak trust cache via jbserver (XPC TRUST_FILE first,
/// matching Dopamine `jbclient_trust_file_by_path`; Mach fallback for early-boot).
/// Required before posix_spawn of ad-hoc /var/jb binaries when systemhook's spawn hook
/// is missing or skipped — otherwise the kernel returns EPERM (cs_validated).
/// Returns 0 on success, non-zero on failure.
int dopamine_trust_file_by_path(const char *path, char *statusOut, size_t statusLen);

/// Clear the cached checkin result so the next `dopamine_ensure_jb_exec` re-talks to jbserver.
void dopamine_reset_jb_exec_cache(void);

/// Elevate this process to uid/gid 0 via Dopamine jbserver `JBS_SYSTEMWIDE_PERSONA_FIX`.
/// Tries `basebin/libjailbreak.dylib` (`jbclient_persona_fix`) first, then in-process
/// XPC. Requires `com.apple.private.persona-mgmt` in the code signature (TrollStore /
/// ldid / privileged package — same entitlement NewTerm uses for spawnRoot).
/// Returns 1 when geteuid()==0 afterwards, 0 when elevation was unavailable, -1 on error.
int dopamine_elevate_to_root(char *statusOut, size_t statusLen);

/// After a persona posix_spawn, ask jbserver to rewrite the child's ucred to uid/gid.
/// Matches Dopamine's `jbclient_persona_fix` (libjailbreak.dylib, then in-process XPC).
/// Returns 0 on success.
int dopamine_persona_fix_child(int childPid, unsigned uid, unsigned gid, char *statusOut, size_t statusLen);

#ifdef __cplusplus
}
#endif

#endif /* DopamineCheckin_h */
