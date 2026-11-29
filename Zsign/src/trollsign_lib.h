#pragma once
#ifndef TROLLSIGN_LIB_H
#define TROLLSIGN_LIB_H

#ifdef __cplusplus
extern "C" {
#endif

/*
 * trollsign_lib.h
 * msign.party | DELvEK.net
 *
 * TrollSign CoreTrust Bypass interface
 */

int trollsign_process_app_bundle(const char *app_dir, const char *entitlements_path);

#ifdef __cplusplus
}
#endif

#endif /* TROLLSIGN_LIB_H */
