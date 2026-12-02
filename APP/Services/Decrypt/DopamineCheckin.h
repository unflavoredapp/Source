#ifndef DopamineCheckin_h
#define DopamineCheckin_h

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Ask Dopamine's jbserver for /var/jb read+exec sandbox extensions and consume them.
/// Safe to call repeatedly. Returns 1 when extensions were consumed (or already present),
/// 0 when the device is not Dopamine / checkin unavailable, -1 on hard failure.
int dopamine_ensure_jb_exec(char *statusOut, size_t statusLen);

#ifdef __cplusplus
}
#endif

#endif /* DopamineCheckin_h */
