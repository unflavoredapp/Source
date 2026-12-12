/*
 * fp-run — FairPlayedWork folder CLI (a-Shell / Documents/FairPlayedWork/deps).
 *
 * Commands:
 *   fp-run unpack <ipa> <destDir>
 *   fp-run decrypt <appDir>
 *   fp-run pack <srcDir> <outIpa>
 *   fp-run run <ipa> <workDir> <outIpa>   # unpack → decrypt Payload/*.app → pack
 *
 * Built on-device from bundled FairPlayedCore sources (not the DELvEK app).
 */

#include "FPBridge.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <dirent.h>
#include <limits.h>
#include <errno.h>

static void line_cb(void *ctx, const char *line) {
    (void)ctx;
    if (line && *line) fprintf(stderr, "%s\n", line);
}

static void progress_cb(void *ctx, const char *rel, int status, int64_t size) {
    (void)ctx;
    (void)size;
    const char *tag = status == 0 ? "ok" : (status == 1 ? "skip" : "fail");
    fprintf(stderr, "[%s] %s\n", tag, rel ? rel : "?");
}

static int ensure_dir(const char *path) {
    struct stat st;
    if (stat(path, &st) == 0) {
        if (S_ISDIR(st.st_mode)) return 0;
        fprintf(stderr, "not a directory: %s\n", path);
        return -1;
    }
    if (mkdir(path, 0755) != 0 && errno != EEXIST) {
        fprintf(stderr, "mkdir %s: %s\n", path, strerror(errno));
        return -1;
    }
    return 0;
}

static int find_app_bundle(const char *payload, char *out, size_t outlen) {
    DIR *d = opendir(payload);
    if (!d) return -1;
    struct dirent *ent;
    int found = -1;
    while ((ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.') continue;
        size_t n = strlen(ent->d_name);
        if (n < 5 || strcmp(ent->d_name + n - 4, ".app") != 0) continue;
        int w = snprintf(out, outlen, "%s/%s", payload, ent->d_name);
        if (w > 0 && (size_t)w < outlen) {
            found = 0;
            break;
        }
    }
    closedir(d);
    return found;
}

static int cmd_unpack(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: fp-run unpack <ipa> <destDir>\n");
        return 2;
    }
    char err[512];
    err[0] = 0;
    if (ensure_dir(argv[1]) != 0) return 1;
    int r = fp_zip_unpack(argv[0], argv[1], err, (int)sizeof err);
    if (r != 0) {
        fprintf(stderr, "unpack failed: %s\n", err[0] ? err : "unknown");
        return 1;
    }
    return 0;
}

static int cmd_decrypt(int argc, char **argv) {
    if (argc < 1) {
        fprintf(stderr, "usage: fp-run decrypt <appDir>\n");
        return 2;
    }
    char err[512];
    err[0] = 0;
    int failed = 0, skipped = 0;
    int r = fp_decrypt_tree(argv[0], progress_cb, line_cb, NULL, NULL,
                            &failed, &skipped, err, (int)sizeof err);
    if (r < 0) {
        fprintf(stderr, "decrypt failed: %s\n", err[0] ? err : "unknown");
        return 1;
    }
    fprintf(stderr, "decrypt done=%d failed=%d skipped=%d\n", r, failed, skipped);
    if (failed > 0) return 1;
    return 0;
}

static int cmd_pack(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: fp-run pack <srcDir> <outIpa>\n");
        return 2;
    }
    char err[512];
    err[0] = 0;
    int r = fp_zip_pack(argv[0], argv[1], err, (int)sizeof err);
    if (r != 0) {
        fprintf(stderr, "pack failed: %s\n", err[0] ? err : "unknown");
        return 1;
    }
    return 0;
}

static int cmd_run(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "usage: fp-run run <ipa> <workDir> <outIpa>\n");
        return 2;
    }
    const char *ipa = argv[0];
    const char *work = argv[1];
    const char *out = argv[2];

    if (ensure_dir(work) != 0) return 1;

    char stage[PATH_MAX];
    snprintf(stage, sizeof stage, "%s/stage", work);
    if (ensure_dir(stage) != 0) return 1;

    char *unpack_argv[] = {(char *)ipa, stage};
    if (cmd_unpack(2, unpack_argv) != 0) return 1;

    char payload[PATH_MAX];
    snprintf(payload, sizeof payload, "%s/Payload", stage);
    char app[PATH_MAX];
    if (find_app_bundle(payload, app, sizeof app) != 0) {
        fprintf(stderr, "no Payload/*.app in unpacked IPA\n");
        return 1;
    }

    char *decrypt_argv[] = {app};
    if (cmd_decrypt(1, decrypt_argv) != 0) return 1;

    char *pack_argv[] = {stage, (char *)out};
    if (cmd_pack(2, pack_argv) != 0) return 1;

    fprintf(stderr, "wrote %s\n", out);
    return 0;
}

static void usage(void) {
    fprintf(stderr,
            "fp-run — FairPlayedCore folder runner\n"
            "  unpack  <ipa> <destDir>\n"
            "  decrypt <appDir>\n"
            "  pack    <srcDir> <outIpa>\n"
            "  run     <ipa> <workDir> <outIpa>\n");
}

int main(int argc, char **argv) {
    if (argc < 2) {
        usage();
        return 2;
    }
    const char *cmd = argv[1];
    if (strcmp(cmd, "unpack") == 0) return cmd_unpack(argc - 2, argv + 2);
    if (strcmp(cmd, "decrypt") == 0) return cmd_decrypt(argc - 2, argv + 2);
    if (strcmp(cmd, "pack") == 0) return cmd_pack(argc - 2, argv + 2);
    if (strcmp(cmd, "run") == 0) return cmd_run(argc - 2, argv + 2);
    if (strcmp(cmd, "-h") == 0 || strcmp(cmd, "--help") == 0 || strcmp(cmd, "help") == 0) {
        usage();
        return 0;
    }
    fprintf(stderr, "unknown command: %s\n", cmd);
    usage();
    return 2;
}
