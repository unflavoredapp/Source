/* Minimal CLI for zipio regression: extract | create */
#include "zipio.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage:\n"
                        "  %s extract <zip> <dir> [max_entries max_file max_total max_ratio]\n"
                        "  %s create  <dir> <zip>\n",
                argv[0], argv[0]);
        return 2;
    }
    char err[1024];
    if (strcmp(argv[1], "extract") == 0) {
        if (argc < 4) return 2;
        if (argc >= 8) {
            zipio_set_limits(strtoull(argv[4], NULL, 10),
                             strtoull(argv[5], NULL, 10),
                             strtoull(argv[6], NULL, 10),
                             strtoull(argv[7], NULL, 10));
        }
        int rc = zip_extract_all(argv[2], argv[3], err, sizeof err);
        if (rc != 0) {
            fprintf(stderr, "extract failed: %s\n", err);
            return 1;
        }
        return 0;
    }
    if (strcmp(argv[1], "create") == 0) {
        if (argc < 4) return 2;
        int rc = zip_create_from_dir(argv[2], argv[3], err, sizeof err);
        if (rc != 0) {
            fprintf(stderr, "create failed: %s\n", err);
            return 1;
        }
        return 0;
    }
    fprintf(stderr, "unknown command %s\n", argv[1]);
    return 2;
}
