#include "zipio.h"

#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>

#define CHUNK (256 * 1024)

/* Release defaults sized for App Store IPAs on phone workers. */
#define ZIP_DEFAULT_MAX_ENTRIES     (262144ull)
#define ZIP_DEFAULT_MAX_FILE        (4ull << 30)   /* 4 GiB */
#define ZIP_DEFAULT_MAX_TOTAL       (8ull << 30)   /* 8 GiB */
#define ZIP_DEFAULT_MAX_RATIO       (200ull)
#define ZIP_DEFAULT_MAX_CD          (512ull << 20) /* 512 MiB */
#define ZIP_PATH_MAX                4096

static uint64_t g_max_entries = ZIP_DEFAULT_MAX_ENTRIES;
static uint64_t g_max_file    = ZIP_DEFAULT_MAX_FILE;
static uint64_t g_max_total   = ZIP_DEFAULT_MAX_TOTAL;
static uint64_t g_max_ratio   = ZIP_DEFAULT_MAX_RATIO;

void zipio_set_limits(uint64_t max_entries,
                      uint64_t max_file_bytes,
                      uint64_t max_total_bytes,
                      uint64_t max_ratio) {
    g_max_entries = max_entries ? max_entries : ZIP_DEFAULT_MAX_ENTRIES;
    g_max_file    = max_file_bytes ? max_file_bytes : ZIP_DEFAULT_MAX_FILE;
    g_max_total   = max_total_bytes ? max_total_bytes : ZIP_DEFAULT_MAX_TOTAL;
    g_max_ratio   = max_ratio ? max_ratio : ZIP_DEFAULT_MAX_RATIO;
}

static uint16_t rd16(const uint8_t *p) {
    return (uint16_t)(p[0] | (p[1] << 8));
}
static uint32_t rd32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint64_t rd64(const uint8_t *p) {
    return (uint64_t)rd32(p) | ((uint64_t)rd32(p + 4) << 32);
}

static bool add_u64(uint64_t a, uint64_t b, uint64_t *out) {
    if (a > UINT64_MAX - b) return false;
    *out = a + b;
    return true;
}

static bool pread_full(int fd, void *buf, size_t n, off_t off) {
    uint8_t *p = buf;
    while (n) {
        ssize_t r = pread(fd, p, n, off);
        if (r < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (r == 0) return false;
        p += r;
        n -= (size_t)r;
        off += r;
    }
    return true;
}

static bool write_full(int fd, const void *buf, size_t n) {
    const uint8_t *p = buf;
    while (n) {
        ssize_t w = write(fd, p, n);
        if (w < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (w == 0) { errno = EIO; return false; }
        p += (size_t)w;
        n -= (size_t)w;
    }
    return true;
}

static bool fwrite_full(FILE *f, const void *buf, size_t n) {
    const uint8_t *p = buf;
    while (n) {
        size_t w = fwrite(p, 1, n, f);
        if (w == 0) return false;
        p += w;
        n -= w;
    }
    return true;
}

static bool read_full_retry(int fd, void *buf, size_t n, ssize_t *out_n) {
    uint8_t *p = buf;
    size_t got = 0;
    while (got < n) {
        ssize_t r = read(fd, p + got, n - got);
        if (r < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (r == 0) break;
        got += (size_t)r;
    }
    *out_n = (ssize_t)got;
    return true;
}

static int rm_tree(const char *path) {
    char *const roots[] = { (char *)path, NULL };
    FTS *fts = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    if (!fts) return -1;
    FTSENT *e;
    int rc = 0;
    while ((e = fts_read(fts)) != NULL) {
        if (e->fts_info == FTS_ERR || e->fts_info == FTS_NS) { rc = -1; continue; }
        if (e->fts_info == FTS_D) continue;
        if (e->fts_info == FTS_DP) {
            if (rmdir(e->fts_path) != 0 && errno != ENOENT) rc = -1;
            continue;
        }
        if (unlink(e->fts_path) != 0 && errno != ENOENT) rc = -1;
    }
    fts_close(fts);
    return rc;
}

/// Reject absolute paths, `..`, backslashes, embedded NULs, empty components.
static bool name_is_safe(const char *n, size_t nlen) {
    if (!n || nlen == 0) return false;
    if (n[0] == '/' || n[0] == '\\') return false;
    if (memchr(n, '\0', nlen) != NULL) return false;
    if (memchr(n, '\\', nlen) != NULL) return false;
    const char *p = n;
    const char *end = n + nlen;
    while (p < end) {
        const char *s = memchr(p, '/', (size_t)(end - p));
        size_t len = s ? (size_t)(s - p) : (size_t)(end - p);
        if (len == 0) return false; /* empty component "//" or trailing handled by caller */
        if (len == 1 && p[0] == '.') { /* allow "."? No — ambiguous */
            return false;
        }
        if (len == 2 && p[0] == '.' && p[1] == '.') return false;
        if (!s) break;
        p = s + 1;
        if (p == end) break; /* trailing slash OK for directories */
    }
    return true;
}

/// Create intermediate directories under `rootfd` with O_NOFOLLOW on every hop.
/// Returns a directory fd for the parent of the final component, or -1.
/// `*leaf` is set to the final component pointer within `rel`.
static int open_parent_nofollow(int rootfd, char *rel, char **leaf, char *err, size_t errlen) {
    char *p = rel;
    while (*p == '/') p++;
    if (!*p) {
        snprintf(err, errlen, "empty relative path");
        return -1;
    }
    int cur = dup(rootfd);
    if (cur < 0) {
        snprintf(err, errlen, "dup root: %s", strerror(errno));
        return -1;
    }
    for (;;) {
        char *slash = strchr(p, '/');
        if (!slash) {
            *leaf = p;
            return cur;
        }
        *slash = 0;
        if (!*p || strcmp(p, ".") == 0 || strcmp(p, "..") == 0) {
            *slash = '/';
            close(cur);
            snprintf(err, errlen, "unsafe path component");
            return -1;
        }
        int next = openat(cur, p, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (next < 0 && errno == ENOENT) {
            if (mkdirat(cur, p, 0755) != 0 && errno != EEXIST) {
                int saved = errno;
                *slash = '/';
                close(cur);
                snprintf(err, errlen, "mkdirat: %s", strerror(saved));
                return -1;
            }
            next = openat(cur, p, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        }
        *slash = '/';
        if (next < 0) {
            int saved = errno;
            close(cur);
            snprintf(err, errlen, "openat dir (%s): %s",
                     saved == ELOOP ? "symlink refused" : strerror(saved),
                     p);
            return -1;
        }
        close(cur);
        cur = next;
        p = slash + 1;
        while (*p == '/') p++;
        if (!*p) {
            /* Path ended with slash — parent is the directory itself; leaf empty. */
            *leaf = p;
            return cur;
        }
    }
}

static int create_file_nofollow(int rootfd, const char *relpath, mode_t mode, char *err, size_t errlen) {
    char tmp[ZIP_PATH_MAX];
    if (snprintf(tmp, sizeof tmp, "%s", relpath) >= (int)sizeof tmp) {
        snprintf(err, errlen, "path too long");
        return -1;
    }
    char *leaf = NULL;
    int parent = open_parent_nofollow(rootfd, tmp, &leaf, err, errlen);
    if (parent < 0) return -1;
    if (!leaf || !*leaf) {
        close(parent);
        snprintf(err, errlen, "directory entry used as file");
        return -1;
    }
    unlinkat(parent, leaf, 0); /* ignore errors — O_CREAT|O_EXCL alternative after */
    int fd = openat(parent, leaf, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC,
                    (mode & 0777) | 0600);
    int saved = errno;
    close(parent);
    if (fd < 0) {
        snprintf(err, errlen, "create %s: %s", relpath,
                 saved == ELOOP ? "symlink refused" : strerror(saved));
        return -1;
    }
    return fd;
}

static int ensure_dir_nofollow(int rootfd, const char *relpath, char *err, size_t errlen) {
    char tmp[ZIP_PATH_MAX];
    if (snprintf(tmp, sizeof tmp, "%s", relpath) >= (int)sizeof tmp) {
        snprintf(err, errlen, "path too long");
        return -1;
    }
    size_t n = strlen(tmp);
    while (n > 0 && tmp[n - 1] == '/') tmp[--n] = 0;
    if (n == 0) return 0;
    char *leaf = NULL;
    int parent = open_parent_nofollow(rootfd, tmp, &leaf, err, errlen);
    if (parent < 0) return -1;
    if (!leaf || !*leaf) {
        close(parent);
        return 0;
    }
    if (mkdirat(parent, leaf, 0755) != 0 && errno != EEXIST) {
        int saved = errno;
        close(parent);
        snprintf(err, errlen, "mkdirat %s: %s", relpath, strerror(saved));
        return -1;
    }
    /* Confirm the leaf is a real directory, not a symlink. */
    int dfd = openat(parent, leaf, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    int saved = errno;
    close(parent);
    if (dfd < 0) {
        snprintf(err, errlen, "open dir %s: %s",
                 saved == ELOOP ? "symlink refused" : strerror(saved), relpath);
        return -1;
    }
    close(dfd);
    return 0;
}

static bool promote_tree(const char *from_dir, const char *to_dir, char *err, size_t errlen) {
    char *const roots[] = { (char *)from_dir, NULL };
    FTS *fts = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    if (!fts) {
        snprintf(err, errlen, "promote fts_open: %s", strerror(errno));
        return false;
    }
    size_t from_len = strlen(from_dir);
    FTSENT *e;
    bool ok = true;
    while ((e = fts_read(fts)) != NULL && ok) {
        if (e->fts_level == 0) continue;
        if (e->fts_info == FTS_ERR || e->fts_info == FTS_NS) { ok = false; break; }
        const char *rel = e->fts_path + from_len;
        while (*rel == '/') rel++;
        char dest[ZIP_PATH_MAX];
        if (snprintf(dest, sizeof dest, "%s/%s", to_dir, rel) >= (int)sizeof dest) {
            ok = false;
            snprintf(err, errlen, "promote path too long");
            break;
        }
        if (e->fts_info == FTS_D) {
            if (mkdir(dest, 0755) != 0 && errno != EEXIST) {
                ok = false;
                snprintf(err, errlen, "promote mkdir: %s", strerror(errno));
            }
            continue;
        }
        if (e->fts_info == FTS_DP) continue;
        if (e->fts_info != FTS_F && e->fts_info != FTS_DEFAULT) continue;
        /* Move file into place (same filesystem — staging is under dest). */
        unlink(dest);
        if (rename(e->fts_path, dest) != 0) {
            ok = false;
            snprintf(err, errlen, "promote rename: %s", strerror(errno));
        }
    }
    fts_close(fts);
    return ok;
}

int zip_extract_all(const char *zip_path, const char *dest_dir, char *err, size_t errlen) {
    if (err && errlen) err[0] = 0;
    if (!zip_path || !dest_dir) {
        snprintf(err, errlen, "missing argument");
        return -1;
    }
    if (mkdir(dest_dir, 0755) != 0 && errno != EEXIST) {
        snprintf(err, errlen, "mkdir dest: %s", strerror(errno));
        return -1;
    }

    char stage[ZIP_PATH_MAX];
    if (snprintf(stage, sizeof stage, "%s/.zipio-stage-%d", dest_dir, (int)getpid()) >= (int)sizeof stage) {
        snprintf(err, errlen, "stage path too long");
        return -1;
    }
    rm_tree(stage);
    if (mkdir(stage, 0700) != 0) {
        snprintf(err, errlen, "mkdir stage: %s", strerror(errno));
        return -1;
    }
    int rootfd = open(stage, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (rootfd < 0) {
        snprintf(err, errlen, "open stage: %s", strerror(errno));
        rm_tree(stage);
        return -1;
    }

    int fd = open(zip_path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        snprintf(err, errlen, "open zip: %s", strerror(errno));
        close(rootfd);
        rm_tree(stage);
        return -1;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 22) {
        snprintf(err, errlen, "bad zip file");
        close(fd); close(rootfd); rm_tree(stage);
        return -1;
    }
    uint64_t fsize = (uint64_t)st.st_size;
    size_t tail = fsize < 65557 + 22 ? (size_t)fsize : 65557 + 22;
    uint8_t *tb = malloc(tail);
    if (!tb) {
        snprintf(err, errlen, "oom");
        close(fd); close(rootfd); rm_tree(stage);
        return -1;
    }
    if (!pread_full(fd, tb, tail, (off_t)(fsize - tail))) {
        free(tb); close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "read tail");
        return -1;
    }
    long eo = -1;
    for (long i = (long)tail - 22; i >= 0; i--) {
        if (rd32(tb + i) == 0x06054b50) { eo = i; break; }
    }
    if (eo < 0) {
        free(tb); close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "no EOCD (not a zip?)");
        return -1;
    }
    /* Validate EOCD comment length fits the file. */
    uint16_t comment_len = rd16(tb + eo + 20);
    uint64_t eocd_abs = fsize - tail + (uint64_t)eo;
    if (eocd_abs + 22 + comment_len > fsize) {
        free(tb); close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "EOCD comment overruns file");
        return -1;
    }

    uint64_t entries = rd16(tb + eo + 10);
    uint64_t cd_size = rd32(tb + eo + 12);
    uint64_t cd_off = rd32(tb + eo + 16);
    bool zip64 = false;
    if (eocd_abs >= 20) {
        uint8_t loc[20];
        if (pread_full(fd, loc, 20, (off_t)(eocd_abs - 20)) && rd32(loc) == 0x07064b50) {
            uint64_t z64_off = rd64(loc + 8);
            uint8_t z[56];
            if (z64_off > fsize || z64_off + 56 > fsize
                || !pread_full(fd, z, 56, (off_t)z64_off) || rd32(z) != 0x06064b50) {
                free(tb); close(fd); close(rootfd); rm_tree(stage);
                snprintf(err, errlen, "malformed ZIP64 EOCD");
                return -1;
            }
            uint64_t size_of_z64 = rd64(z + 4);
            if (size_of_z64 < 44) {
                free(tb); close(fd); close(rootfd); rm_tree(stage);
                snprintf(err, errlen, "ZIP64 EOCD too small");
                return -1;
            }
            entries = rd64(z + 32);
            cd_size = rd64(z + 40);
            cd_off = rd64(z + 48);
            zip64 = true;
            (void)zip64;
        }
    }
    free(tb);

    if (entries > g_max_entries) {
        close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "too many entries (%llu)", (unsigned long long)entries);
        return -1;
    }
    if (cd_size > ZIP_DEFAULT_MAX_CD || cd_off > fsize || cd_size > fsize - cd_off) {
        close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "bad central directory");
        return -1;
    }
    /* Bound entry count against directory size (min 46 bytes/entry). */
    if (entries > 0 && cd_size / 46 < entries) {
        close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "CD too small for entry count");
        return -1;
    }

    uint8_t *cd = malloc((size_t)cd_size);
    if (!cd) {
        close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "oom");
        return -1;
    }
    if (!pread_full(fd, cd, (size_t)cd_size, (off_t)cd_off)) {
        free(cd); close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "read CD");
        return -1;
    }

    uint8_t *in = malloc(CHUNK);
    uint8_t *outb = malloc(CHUNK);
    if (!in || !outb) {
        free(in); free(outb); free(cd);
        close(fd); close(rootfd); rm_tree(stage);
        snprintf(err, errlen, "oom");
        return -1;
    }

    int rc = 0;
    uint64_t p = 0;
    uint64_t total_written = 0;
    for (uint64_t i = 0; i < entries && rc == 0; i++) {
        if (p + 46 > cd_size || rd32(cd + p) != 0x02014b50) {
            snprintf(err, errlen, "bad CD entry %llu", (unsigned long long)i);
            rc = -1;
            break;
        }
        const uint8_t *e = cd + p;
        uint16_t made_by = rd16(e + 4);
        uint16_t flags = rd16(e + 8);
        uint16_t method = rd16(e + 10);
        uint32_t crc = rd32(e + 16);
        uint64_t csize = rd32(e + 20), usize = rd32(e + 24);
        uint16_t nlen = rd16(e + 28), xlen = rd16(e + 30), clen = rd16(e + 32);
        uint32_t ext = rd32(e + 38);
        uint64_t loff = rd32(e + 42);
        uint64_t need;
        if (!add_u64(46, nlen, &need) || !add_u64(need, xlen, &need) || !add_u64(need, clen, &need)
            || p + need > cd_size) {
            snprintf(err, errlen, "truncated CD");
            rc = -1;
            break;
        }
        const uint8_t *name_bytes = e + 46;
        if (!name_is_safe((const char *)name_bytes, nlen)) {
            snprintf(err, errlen, "unsafe entry name");
            rc = -1;
            break;
        }
        char name[ZIP_PATH_MAX];
        if (nlen >= sizeof name) {
            snprintf(err, errlen, "name too long");
            rc = -1;
            break;
        }
        memcpy(name, name_bytes, nlen);
        name[nlen] = 0;

        const uint8_t *x = e + 46 + nlen, *xe = x + xlen;
        while (x + 4 <= xe) {
            uint16_t id = rd16(x), sz = rd16(x + 2);
            if (x + 4 + sz > xe) break;
            if (id == 0x0001) {
                const uint8_t *q = x + 4, *qe = q + sz;
                if (usize == 0xFFFFFFFFu && q + 8 <= qe) { usize = rd64(q); q += 8; }
                if (csize == 0xFFFFFFFFu && q + 8 <= qe) { csize = rd64(q); q += 8; }
                if (loff == 0xFFFFFFFFu && q + 8 <= qe) { loff = rd64(q); q += 8; }
            }
            x += 4 + sz;
        }
        p += need;

        if (strncmp(name, "__MACOSX/", 9) == 0) continue;
        if (flags & 1) {
            snprintf(err, errlen, "encrypted entry refused: %s", name);
            rc = -1;
            break;
        }

        bool is_dir = nlen > 0 && name[nlen - 1] == '/';
        bool is_unix = (made_by >> 8) == 3;
        mode_t mode = is_unix ? (mode_t)((ext >> 16) & 07777) : 0644;
        bool is_link = is_unix && (((ext >> 16) & S_IFMT) == S_IFLNK);

        /* Symlinks are a containment hazard — refuse them for IPA unpack. */
        if (is_link) {
            snprintf(err, errlen, "symlink entry refused: %s", name);
            rc = -1;
            break;
        }

        if (is_dir) {
            if (ensure_dir_nofollow(rootfd, name, err, errlen) != 0) {
                rc = -1;
                break;
            }
            continue;
        }

        if (usize > g_max_file) {
            snprintf(err, errlen, "entry too large: %s", name);
            rc = -1;
            break;
        }
        uint64_t next_total;
        if (!add_u64(total_written, usize, &next_total) || next_total > g_max_total) {
            snprintf(err, errlen, "expanded size limit exceeded");
            rc = -1;
            break;
        }
        if (method == 8 && csize > 0 && usize / csize > g_max_ratio) {
            snprintf(err, errlen, "compression ratio limit: %s", name);
            rc = -1;
            break;
        }
        if (method != 0 && method != 8) {
            snprintf(err, errlen, "unsupported method %u: %s", method, name);
            rc = -1;
            break;
        }

        /* Local header must agree with the central directory. */
        uint8_t lh[30];
        if (loff > fsize || loff + 30 > fsize
            || !pread_full(fd, lh, 30, (off_t)loff) || rd32(lh) != 0x04034b50) {
            snprintf(err, errlen, "bad local header: %s", name);
            rc = -1;
            break;
        }
        uint16_t lh_flags = rd16(lh + 6);
        uint16_t lh_method = rd16(lh + 8);
        uint16_t lh_nlen = rd16(lh + 26);
        uint16_t lh_xlen = rd16(lh + 28);
        if (lh_method != method) {
            snprintf(err, errlen, "local/central method mismatch: %s", name);
            rc = -1;
            break;
        }
        if (lh_flags & 1) {
            snprintf(err, errlen, "encrypted local header: %s", name);
            rc = -1;
            break;
        }
        if (lh_nlen != nlen) {
            snprintf(err, errlen, "local/central name length mismatch: %s", name);
            rc = -1;
            break;
        }
        uint64_t name_off, data_off, data_end;
        if (!add_u64(loff, 30, &name_off)
            || !add_u64(name_off, lh_nlen, &data_off)
            || !add_u64(data_off, lh_xlen, &data_off)
            || !add_u64(data_off, csize, &data_end)
            || data_end > fsize) {
            snprintf(err, errlen, "local data overruns archive: %s", name);
            rc = -1;
            break;
        }
        {
            uint8_t lname[ZIP_PATH_MAX];
            if (lh_nlen >= sizeof lname
                || !pread_full(fd, lname, lh_nlen, (off_t)name_off)
                || memcmp(lname, name_bytes, nlen) != 0) {
                snprintf(err, errlen, "local/central filename mismatch: %s", name);
                rc = -1;
                break;
            }
        }

        int ofd = create_file_nofollow(rootfd, name, mode, err, errlen);
        if (ofd < 0) { rc = -1; break; }

        uLong c = crc32(0L, Z_NULL, 0);
        uint64_t remaining = csize, pos = data_off, written = 0;
        if (method == 0) {
            while (remaining && rc == 0) {
                size_t n = remaining > CHUNK ? CHUNK : (size_t)remaining;
                if (!pread_full(fd, in, n, (off_t)pos)) { rc = -1; break; }
                c = crc32(c, in, (uInt)n);
                if (!write_full(ofd, in, n)) { rc = -1; break; }
                remaining -= n;
                pos += n;
                written += n;
                if (written > usize || written > g_max_file) { rc = -1; break; }
            }
        } else if (csize == 0) {
            /* Empty deflated payload is only valid for an empty file. */
            if (usize != 0) rc = -1;
        } else {
            z_stream zs;
            memset(&zs, 0, sizeof zs);
            if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) {
                snprintf(err, errlen, "inflateInit2 failed: %s", name);
                rc = -1;
            } else {
                int zr = Z_OK;
                while (zr != Z_STREAM_END && rc == 0) {
                    if (zs.avail_in == 0) {
                        if (!remaining) { rc = -1; break; }
                        size_t n = remaining > CHUNK ? CHUNK : (size_t)remaining;
                        if (!pread_full(fd, in, n, (off_t)pos)) { rc = -1; break; }
                        zs.next_in = in;
                        zs.avail_in = (uInt)n;
                        remaining -= n;
                        pos += n;
                    }
                    zs.next_out = outb;
                    zs.avail_out = CHUNK;
                    zr = inflate(&zs, Z_NO_FLUSH);
                    if (zr != Z_OK && zr != Z_STREAM_END) { rc = -1; break; }
                    size_t have = CHUNK - zs.avail_out;
                    if (have) {
                        c = crc32(c, outb, (uInt)have);
                        if (!write_full(ofd, outb, have)) { rc = -1; break; }
                        written += have;
                        if (written > usize || written > g_max_file
                            || total_written + written > g_max_total) {
                            rc = -1;
                            break;
                        }
                    }
                }
                /* Declared compressed bytes must be fully consumed. */
                if (rc == 0 && (remaining != 0 || zs.avail_in != 0)) rc = -1;
                inflateEnd(&zs);
            }
        }
        close(ofd);
        {
            char path[ZIP_PATH_MAX];
            if (snprintf(path, sizeof path, "%s/%s", stage, name) < (int)sizeof path) {
                if (rc == 0) chmod(path, (mode & 0777) | 0600);
                else unlink(path);
            }
        }
        if (rc == 0 && (written != usize || (uint32_t)c != crc)) {
            snprintf(err, errlen, "crc/size mismatch: %s", name);
            rc = -1;
            char doomed[ZIP_PATH_MAX];
            if (snprintf(doomed, sizeof doomed, "%s/%s", stage, name) < (int)sizeof doomed) {
                unlink(doomed);
            }
        } else if (rc != 0 && err && err[0] == 0) {
            snprintf(err, errlen, "extract failed: %s", name);
        }
        if (rc != 0) break;
        total_written += written;
    }

    free(in); free(outb); free(cd); close(fd); close(rootfd);

    if (rc != 0) {
        rm_tree(stage);
        return -1;
    }
    if (!promote_tree(stage, dest_dir, err, errlen)) {
        rm_tree(stage);
        return -1;
    }
    rm_tree(stage);
    return 0;
}

#pragma mark - writer

typedef struct {
    char *name;
    uint32_t crc, ext;
    uint64_t csize, usize, off;
    uint16_t method, dtime, ddate;
} went_t;

static bool wr16(FILE *f, uint16_t v) {
    uint8_t b[2] = { (uint8_t)(v & 0xff), (uint8_t)(v >> 8) };
    return fwrite_full(f, b, 2);
}
static bool wr32(FILE *f, uint32_t v) {
    uint8_t b[4] = {
        (uint8_t)(v & 0xff), (uint8_t)((v >> 8) & 0xff),
        (uint8_t)((v >> 16) & 0xff), (uint8_t)(v >> 24)
    };
    return fwrite_full(f, b, 4);
}
static bool wr64(FILE *f, uint64_t v) {
    return wr32(f, (uint32_t)v) && wr32(f, (uint32_t)(v >> 32));
}

static void dos_time(time_t t, uint16_t *dt, uint16_t *dd) {
    struct tm tm;
    localtime_r(&t, &tm);
    if (tm.tm_year < 80) { *dt = 0; *dd = (1 << 5) | 1; return; }
    *dt = (uint16_t)((tm.tm_hour << 11) | (tm.tm_min << 5) | (tm.tm_sec / 2));
    *dd = (uint16_t)(((tm.tm_year - 80) << 9) | ((tm.tm_mon + 1) << 5) | tm.tm_mday);
}

static int fts_cmp(const FTSENT **a, const FTSENT **b) {
    return strcmp((*a)->fts_name, (*b)->fts_name);
}

static bool write_local(FILE *f, went_t *w) {
    off_t pos = ftello(f);
    if (pos < 0) return false;
    w->off = (uint64_t)pos;
    size_t nlen = strlen(w->name);
    if (nlen > 65535) return false;
    return wr32(f, 0x04034b50) && wr16(f, 20) && wr16(f, 0x0800) && wr16(f, w->method)
        && wr16(f, w->dtime) && wr16(f, w->ddate)
        && wr32(f, w->crc) && wr32(f, (uint32_t)w->csize) && wr32(f, (uint32_t)w->usize)
        && wr16(f, (uint16_t)nlen) && wr16(f, 0)
        && fwrite_full(f, w->name, nlen);
}

static size_t strip_trailing_slashes(char *s) {
    size_t n = strlen(s);
    while (n > 1 && (s[n - 1] == '/' || s[n - 1] == '\\')) s[--n] = 0;
    return n;
}

int zip_create_from_dir(const char *src_dir, const char *zip_path, char *err, size_t errlen) {
    if (err && errlen) err[0] = 0;
    if (!src_dir || !zip_path) {
        snprintf(err, errlen, "missing argument");
        return -1;
    }

    char rootbuf[ZIP_PATH_MAX];
    if (snprintf(rootbuf, sizeof rootbuf, "%s", src_dir) >= (int)sizeof rootbuf) {
        snprintf(err, errlen, "src path too long");
        return -1;
    }
    size_t rootlen = strip_trailing_slashes(rootbuf);

    char tmp_path[ZIP_PATH_MAX];
    if (snprintf(tmp_path, sizeof tmp_path, "%s.zipio-%d.tmp", zip_path, (int)getpid())
        >= (int)sizeof tmp_path) {
        snprintf(err, errlen, "temp zip path too long");
        return -1;
    }
    unlink(tmp_path);

    FILE *f = fopen(tmp_path, "wb");
    if (!f) {
        snprintf(err, errlen, "create zip: %s", strerror(errno));
        return -1;
    }
    setvbuf(f, NULL, _IOFBF, 1 << 20);

    size_t cap = 1024, cnt = 0;
    went_t *ents = calloc(cap, sizeof *ents);
    uint8_t *in = malloc(CHUNK);
    uint8_t *outb = malloc(CHUNK);
    if (!ents || !in || !outb) {
        free(ents); free(in); free(outb); fclose(f); unlink(tmp_path);
        snprintf(err, errlen, "oom");
        return -1;
    }

    char *const roots[] = { rootbuf, NULL };
    FTS *fts = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR, fts_cmp);
    if (!fts) {
        free(ents); free(in); free(outb); fclose(f); unlink(tmp_path);
        snprintf(err, errlen, "fts_open: %s", strerror(errno));
        return -1;
    }

    int rc = 0;
    FTSENT *e;
    while ((e = fts_read(fts)) && rc == 0) {
        if (e->fts_info == FTS_DP || e->fts_level == 0) continue;
        if (e->fts_info != FTS_D && e->fts_info != FTS_F && e->fts_info != FTS_SL
            && e->fts_info != FTS_SLNONE) continue;
        if ((size_t)e->fts_pathlen <= rootlen) continue;
        const char *rel = e->fts_path + rootlen;
        while (*rel == '/') rel++;
        if (!*rel) continue;

        if (cnt == cap) {
            size_t ncap = cap * 2;
            went_t *grown = realloc(ents, ncap * sizeof *ents);
            if (!grown) { rc = -1; snprintf(err, errlen, "out of memory"); break; }
            ents = grown;
            cap = ncap;
        }
        went_t *w = &ents[cnt];
        memset(w, 0, sizeof *w);
        struct stat *st = e->fts_statp;
        dos_time(st->st_mtime, &w->dtime, &w->ddate);
        w->ext = (uint32_t)st->st_mode << 16;

        if (e->fts_info == FTS_D) {
            size_t l = strlen(rel);
            if (l + 2 > 65535) { rc = -1; snprintf(err, errlen, "name too long: %s", rel); break; }
            w->name = malloc(l + 2);
            if (!w->name) { rc = -1; snprintf(err, errlen, "oom"); break; }
            memcpy(w->name, rel, l);
            w->name[l] = '/';
            w->name[l + 1] = 0;
            w->ext |= 0x10;
            w->crc = 0;
            w->method = 0;
            if (!write_local(f, w)) { rc = -1; snprintf(err, errlen, "write local header"); break; }
            cnt++;
            continue;
        }

        if (strlen(rel) > 65535) { rc = -1; snprintf(err, errlen, "name too long: %s", rel); break; }
        w->name = strdup(rel);
        if (!w->name) { rc = -1; snprintf(err, errlen, "oom"); break; }

        if (e->fts_info == FTS_SL || e->fts_info == FTS_SLNONE) {
            char tgt[PATH_MAX];
            ssize_t n = readlink(e->fts_path, tgt, sizeof tgt);
            if (n < 0) { rc = -1; snprintf(err, errlen, "readlink %s", rel); break; }
            if ((size_t)n >= sizeof tgt) {
                rc = -1;
                snprintf(err, errlen, "symlink target too long: %s", rel);
                break;
            }
            w->method = 0;
            w->usize = w->csize = (uint64_t)n;
            w->crc = (uint32_t)crc32(0L, (const Bytef *)tgt, (uInt)n);
            if (!write_local(f, w) || !fwrite_full(f, tgt, (size_t)n)) {
                rc = -1;
                snprintf(err, errlen, "write symlink %s", rel);
                break;
            }
            cnt++;
            continue;
        }

        if ((uint64_t)st->st_size >= 0xFFF00000ull) {
            rc = -1;
            snprintf(err, errlen, "file too large for non-zip64 entry: %s", rel);
            break;
        }
        int ifd = open(e->fts_path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
        if (ifd < 0) {
            rc = -1;
            snprintf(err, errlen, "open %s: %s", rel, strerror(errno));
            break;
        }

        bool store = false;
        {
            const char *dot = strrchr(rel, '.');
            if (dot) {
                const char *extn = dot + 1;
                if (!strcasecmp(extn, "png") || !strcasecmp(extn, "jpg") || !strcasecmp(extn, "jpeg")
                    || !strcasecmp(extn, "gif") || !strcasecmp(extn, "webp") || !strcasecmp(extn, "heic")
                    || !strcasecmp(extn, "mp3") || !strcasecmp(extn, "mp4") || !strcasecmp(extn, "m4a")
                    || !strcasecmp(extn, "aac") || !strcasecmp(extn, "mov") || !strcasecmp(extn, "zip")
                    || !strcasecmp(extn, "gz") || !strcasecmp(extn, "xz") || !strcasecmp(extn, "br")
                    || !strcasecmp(extn, "car") || !strcasecmp(extn, "ttf") || !strcasecmp(extn, "otf")) {
                    store = true;
                }
            }
            if (!store) {
                uint32_t magic = 0;
                if (pread(ifd, &magic, 4, 0) == 4) {
                    if (magic == 0xFEEDFACFu || magic == 0xFEEDFACEu
                        || magic == 0xBEBAFECAu || magic == 0xBFBAFECAu
                        || magic == 0xCAFEBABEu || magic == 0xCAFEBABFu) {
                        store = true;
                    }
                }
                if (lseek(ifd, 0, SEEK_SET) < 0) {
                    close(ifd);
                    rc = -1;
                    snprintf(err, errlen, "lseek %s", rel);
                    break;
                }
            }
        }

        w->method = store ? 0 : 8;
        if (!write_local(f, w)) {
            close(ifd);
            rc = -1;
            snprintf(err, errlen, "write local header");
            break;
        }
        off_t data_start_off = ftello(f);
        if (data_start_off < 0) {
            close(ifd);
            rc = -1;
            snprintf(err, errlen, "ftello failed");
            break;
        }
        uint64_t data_start = (uint64_t)data_start_off;
        uLong c = crc32(0L, Z_NULL, 0);

        if (store) {
            for (;;) {
                ssize_t r = 0;
                if (!read_full_retry(ifd, in, CHUNK, &r)) { rc = -1; break; }
                if (r == 0) break;
                c = crc32(c, in, (uInt)r);
                w->usize += (uint64_t)r;
                if (!fwrite_full(f, in, (size_t)r)) { rc = -1; break; }
            }
        } else {
            z_stream zs;
            memset(&zs, 0, sizeof zs);
            if (deflateInit2(&zs, 1, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
                close(ifd);
                rc = -1;
                snprintf(err, errlen, "deflateInit2 failed: %s", rel);
                break;
            }
            int flush = Z_NO_FLUSH;
            for (;;) {
                ssize_t r = 0;
                if (!read_full_retry(ifd, in, CHUNK, &r)) { rc = -1; break; }
                c = crc32(c, in, (uInt)r);
                w->usize += (uint64_t)r;
                zs.next_in = in;
                zs.avail_in = (uInt)r;
                flush = (r == 0) ? Z_FINISH : Z_NO_FLUSH;
                do {
                    zs.next_out = outb;
                    zs.avail_out = CHUNK;
                    int zr = deflate(&zs, flush);
                    if (zr != Z_OK && zr != Z_STREAM_END && zr != Z_BUF_ERROR) {
                        rc = -1;
                        break;
                    }
                    size_t have = CHUNK - zs.avail_out;
                    if (have && !fwrite_full(f, outb, have)) { rc = -1; break; }
                    if (zr == Z_STREAM_END) break;
                } while (zs.avail_out == 0 && rc == 0);
                if (rc != 0 || flush == Z_FINISH) break;
            }
            deflateEnd(&zs);
        }
        close(ifd);
        if (rc != 0) {
            if (err[0] == 0) snprintf(err, errlen, "pack failed: %s", rel);
            break;
        }
        w->crc = (uint32_t)c;
        off_t endpos = ftello(f);
        if (endpos < 0) { rc = -1; snprintf(err, errlen, "ftello end"); break; }
        w->csize = (uint64_t)endpos - data_start;
        if (fseeko(f, (off_t)w->off + 14, SEEK_SET) != 0
            || !wr32(f, w->crc) || !wr32(f, (uint32_t)w->csize) || !wr32(f, (uint32_t)w->usize)
            || fseeko(f, endpos, SEEK_SET) != 0) {
            rc = -1;
            snprintf(err, errlen, "patch local header failed");
            break;
        }
        cnt++;
    }
    fts_close(fts);
    free(in); free(outb);

    if (rc == 0 && ferror(f)) {
        rc = -1;
        snprintf(err, errlen, "write error while packing");
    }

    if (rc == 0) {
        off_t cd_off_o = ftello(f);
        if (cd_off_o < 0) {
            rc = -1;
            snprintf(err, errlen, "ftello CD");
        } else {
            uint64_t cd_off = (uint64_t)cd_off_o;
            for (size_t i = 0; i < cnt && rc == 0; i++) {
                went_t *w = &ents[i];
                bool z64 = w->off >= 0xFFFFFFFFull;
                size_t nlen = strlen(w->name);
                if (nlen > 65535) { rc = -1; break; }
                if (!(wr32(f, 0x02014b50) && wr16(f, (uint16_t)((3 << 8) | 45))
                      && wr16(f, z64 ? 45 : 20) && wr16(f, 0x0800) && wr16(f, w->method)
                      && wr16(f, w->dtime) && wr16(f, w->ddate)
                      && wr32(f, w->crc) && wr32(f, (uint32_t)w->csize) && wr32(f, (uint32_t)w->usize)
                      && wr16(f, (uint16_t)nlen) && wr16(f, z64 ? 12 : 0) && wr16(f, 0)
                      && wr16(f, 0) && wr16(f, 0) && wr32(f, w->ext)
                      && wr32(f, z64 ? 0xFFFFFFFFu : (uint32_t)w->off)
                      && fwrite_full(f, w->name, nlen))) {
                    rc = -1;
                    break;
                }
                if (z64 && !(wr16(f, 0x0001) && wr16(f, 8) && wr64(f, w->off))) {
                    rc = -1;
                    break;
                }
            }
            off_t cd_end_o = ftello(f);
            if (rc == 0 && cd_end_o < 0) {
                rc = -1;
                snprintf(err, errlen, "ftello CD end");
            } else if (rc == 0) {
                uint64_t cd_end = (uint64_t)cd_end_o;
                uint64_t cd_size = cd_end - cd_off;
                bool z64 = cnt >= 0xFFFF || cd_off >= 0xFFFFFFFFull || cd_size >= 0xFFFFFFFFull;
                if (z64) {
                    if (!(wr32(f, 0x06064b50) && wr64(f, 44)
                          && wr16(f, (uint16_t)((3 << 8) | 45)) && wr16(f, 45)
                          && wr32(f, 0) && wr32(f, 0)
                          && wr64(f, cnt) && wr64(f, cnt) && wr64(f, cd_size) && wr64(f, cd_off)
                          && wr32(f, 0x07064b50) && wr32(f, 0) && wr64(f, cd_end) && wr32(f, 1))) {
                        rc = -1;
                    }
                }
                if (rc == 0) {
                    if (!(wr32(f, 0x06054b50) && wr16(f, 0) && wr16(f, 0)
                          && wr16(f, z64 ? 0xFFFF : (uint16_t)cnt)
                          && wr16(f, z64 ? 0xFFFF : (uint16_t)cnt)
                          && wr32(f, z64 ? 0xFFFFFFFFu : (uint32_t)cd_size)
                          && wr32(f, z64 ? 0xFFFFFFFFu : (uint32_t)cd_off)
                          && wr16(f, 0))) {
                        rc = -1;
                    }
                }
                if (rc != 0 && err[0] == 0) snprintf(err, errlen, "write central directory failed");
            }
        }
    }

    if (rc == 0 && ferror(f)) {
        rc = -1;
        snprintf(err, errlen, "write error while writing central directory");
    }
    if (fflush(f) != 0 && rc == 0) {
        rc = -1;
        snprintf(err, errlen, "fflush: %s", strerror(errno));
    }
    if (fclose(f) != 0 && rc == 0) {
        rc = -1;
        snprintf(err, errlen, "close: %s", strerror(errno));
    }
    for (size_t i = 0; i < cnt; i++) free(ents[i].name);
    free(ents);

    if (rc != 0) {
        unlink(tmp_path);
        return -1;
    }
    unlink(zip_path);
    if (rename(tmp_path, zip_path) != 0) {
        snprintf(err, errlen, "publish zip: %s", strerror(errno));
        unlink(tmp_path);
        return -1;
    }
    return 0;
}
