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

/// Trust `path` into the jailbreak trust cache via jbserver Mach TRUST_FILE.
/// Required before posix_spawn of ad-hoc /var/jb binaries when systemhook's spawn hook
/// is missing or skipped — otherwise the kernel returns EPERM (cs_validated).
/// Returns 0 on success, non-zero on failure.
int dopamine_trust_file_by_path(const char *path, char *statusOut, size_t statusLen);

/// Clear the cached checkin result so the next `dopamine_ensure_jb_exec` re-talks to jbserver.
void dopamine_reset_jb_exec_cache(void);

#ifdef __cplusplus
}
#endif

#endif /* DopamineCheckin_h */
