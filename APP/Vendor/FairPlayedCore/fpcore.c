#include "fpcore.h"
#include "fp_page.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <libkern/OSByteOrder.h>
#include <mach/mach.h>
#include <mach/machine.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <TargetConditionals.h>

#pragma mark - mremap_encrypted

typedef int (*mremap_encrypted_fn)(void *, size_t, uint32_t, uint32_t, uint32_t);

static int raw_mremap_encrypted(void *addr, size_t len, uint32_t cryptid, uint32_t cputype, uint32_t cpusubtype) {
#if defined(__arm64__) && TARGET_OS_IPHONE
    register uint64_t x0 __asm__("x0") = (uint64_t)addr;
    register uint64_t x1 __asm__("x1") = (uint64_t)len;
    register uint64_t x2 __asm__("x2") = cryptid;
    register uint64_t x3 __asm__("x3") = cputype;
    register uint64_t x4 __asm__("x4") = cpusubtype;
    register uint64_t x16 __asm__("x16") = 489;
    uint64_t failed;
    __asm__ volatile("svc #0x80\n\tcset %[f], cs\n"
                     : "+r"(x0), "+r"(x1), [f] "=r"(failed)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x16)
                     : "memory", "cc");
    if (failed) { errno = (int)x0; return -1; }
    return (int)x0;
#else
    errno = ENOTSUP;
    return -1;
#endif
}

static mremap_encrypted_fn g_mremap_encrypted;
static pthread_once_t g_mremap_once = PTHREAD_ONCE_INIT;
// fairplayd / XNU have been observed to hard-fault the device under concurrent
// mremap_encrypted; serialize every caller (tree workers, UI decrypt, remote worker).
static pthread_mutex_t g_mremap_lock = PTHREAD_MUTEX_INITIALIZER;

static void resolve_mremap_encrypted(void) {
    g_mremap_encrypted = (mremap_encrypted_fn)dlsym(RTLD_DEFAULT, "mremap_encrypted");
}

static int do_mremap_encrypted(void *addr, size_t len, uint32_t cryptid, uint32_t cputype, uint32_t cpusubtype) {
    pthread_once(&g_mremap_once, resolve_mremap_encrypted);
    pthread_mutex_lock(&g_mremap_lock);
    int rc;
    if (g_mremap_encrypted) rc = g_mremap_encrypted(addr, len, cryptid, cputype, cpusubtype);
    else rc = raw_mremap_encrypted(addr, len, cryptid, cputype, cpusubtype);
    pthread_mutex_unlock(&g_mremap_lock);
    return rc;
}

#pragma mark - helpers

static void logf_(fp_log_t log, void *ctx, const char *fmt, ...) __attribute__((format(printf, 3, 4)));
static void logf_(fp_log_t log, void *ctx, const char *fmt, ...) {
    char buf[2048];
    va_list ap; va_start(ap, fmt); vsnprintf(buf, sizeof buf, fmt, ap); va_end(ap);
    if (log) log(ctx, buf); else fprintf(stderr, "%s\n", buf);
}

static double now_ms(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1e6;
}

__attribute__((unused))
static double entropy(const uint8_t *p, size_t n) {
    if (!n) return 0;
    uint64_t h[256] = {0};
    for (size_t i = 0; i < n; i++) h[p[i]]++;
    double e = 0;
    for (int i = 0; i < 256; i++) if (h[i]) { double q = (double)h[i] / n; e -= q * log2(q); }
    return e;
}

static double entropy_from(const uint64_t *h, size_t n) {
    if (!n) return 0;
    double e = 0;
    for (int i = 0; i < 256; i++) if (h[i]) { double q = (double)h[i] / n; e -= q * log2(q); }
    return e;
}

static uint32_t code_words(const uint8_t *p, size_t n) {
    uint32_t c = 0;
    for (size_t i = 0; i + 4 <= n; i += 4) {
        uint32_t w; memcpy(&w, p + i, 4);
        if (w == 0xd65f03c0 || w == 0xd503237f || w == 0xd65f0fff) c++;
    }
    return c;
}

__attribute__((unused))
static void analyze_pair(const uint8_t *orig, const uint8_t *dec, size_t n,
                         uint32_t *ret_orig, uint32_t *ret_dec,
                         double *ent_orig, double *ent_dec, bool *changed) {
    uint64_t ha[256] = {0};
    uint64_t hb[256] = {0};
    uint32_t wa = 0, wb = 0;
    bool diff = false;
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        uint32_t x, y;
        memcpy(&x, orig + i, 4);
        memcpy(&y, dec + i, 4);
        if (x != y) diff = true;
        if (x == 0xd65f03c0 || x == 0xd503237f || x == 0xd65f0fff) wa++;
        if (y == 0xd65f03c0 || y == 0xd503237f || y == 0xd65f0fff) wb++;
        ha[orig[i]]++; ha[orig[i + 1]]++; ha[orig[i + 2]]++; ha[orig[i + 3]]++;
        hb[dec[i]]++; hb[dec[i + 1]]++; hb[dec[i + 2]]++; hb[dec[i + 3]]++;
    }
    for (; i < n; i++) {
        if (orig[i] != dec[i]) diff = true;
        ha[orig[i]]++;
        hb[dec[i]]++;
    }
    *ret_orig = wa; *ret_dec = wb;
    *ent_orig = entropy_from(ha, n); *ent_dec = entropy_from(hb, n);
    *changed = diff;
}

static bool pread_full(int fd, void *buf, size_t n, off_t off) {
    uint8_t *p = buf;
    while (n) {
        ssize_t r = pread(fd, p, n, off);
        if (r <= 0) { if (r < 0 && errno == EINTR) continue; return false; }
        p += r; n -= r; off += r;
    }
    return true;
}

static bool pwrite_full(int fd, const void *buf, size_t n, off_t off) {
    const uint8_t *p = buf;
    while (n) {
        ssize_t r = pwrite(fd, p, n, off);
        if (r <= 0) { if (r < 0 && errno == EINTR) continue; return false; }
        p += r; n -= r; off += r;
    }
    return true;
}

#ifndef CPU_ARCH_ABI64_32
#define CPU_ARCH_ABI64_32 0x02000000
#endif
#ifndef CPU_TYPE_ARM64_32
#define CPU_TYPE_ARM64_32 (CPU_TYPE_ARM | CPU_ARCH_ABI64_32)
#endif

static bool fp_is_arm64_family(uint32_t cputype) {
    return cputype == CPU_TYPE_ARM64 || cputype == CPU_TYPE_ARM64_32;
}

const char *fp_mode_name(int mode) {
    switch (mode) {
        case FP_MODE_R_CID2:  return "R/cryptid2";
        case FP_MODE_RX_CID1: return "RX/cryptid1";
        case FP_MODE_R_CID1:  return "R/cryptid1";
        case FP_MODE_NATIVE:  return "native/cryptid";
    }
    return "?";
}

bool fp_is_macho(const char *path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return false;
    uint32_t m = 0;
    bool ok = pread(fd, &m, 4, 0) == 4;
    close(fd);
    if (!ok) return false;
    return m == MH_MAGIC_64 || m == MH_MAGIC || m == FAT_CIGAM || m == FAT_CIGAM_64;
}

#pragma mark - parsing

/// Parse load commands after a Mach-O header of `hdr_size` bytes.
/// Bounds are relative to the individual slice — never the whole fat file.
static int parse_load_commands(
    int fd,
    uint64_t off,
    uint64_t size,
    uint64_t hdr_size,
    uint32_t ncmds,
    uint32_t sizeofcmds,
    uint32_t cputype,
    uint32_t cpusubtype,
    uint32_t filetype,
    fp_slice_t *s,
    char *err,
    size_t errlen
) {
    memset(s, 0, sizeof *s);
    s->slice_off = off; s->slice_size = size;
    s->cputype = cputype; s->cpusubtype = cpusubtype; s->filetype = filetype;
    if (sizeofcmds > 16 * 1024 * 1024) { snprintf(err, errlen, "sizeofcmds too large"); return -1; }
    // Header + command region must fit inside this slice (overflow-safe).
    if (hdr_size > size || sizeofcmds > size - hdr_size) {
        snprintf(err, errlen, "load commands exceed slice");
        return -1;
    }
    if (off > UINT64_MAX - hdr_size || off + hdr_size > UINT64_MAX - sizeofcmds) {
        snprintf(err, errlen, "load command offset overflow");
        return -1;
    }
    uint8_t *cmds = malloc(sizeofcmds);
    if (!cmds || !pread_full(fd, cmds, sizeofcmds, (off_t)(off + hdr_size))) {
        free(cmds);
        snprintf(err, errlen, "short read (cmds)");
        return -1;
    }
    uint32_t pos = 0;
    for (uint32_t i = 0; i < ncmds; i++) {
        if (sizeofcmds - pos < 8) {
            free(cmds);
            snprintf(err, errlen, "truncated load command header");
            return -1;
        }
        struct load_command *lc = (struct load_command *)(cmds + pos);
        // Subtraction form avoids pos + cmdsize overflow wrapping.
        if (lc->cmdsize < 8 || (lc->cmdsize & 3) != 0 || lc->cmdsize > sizeofcmds - pos) {
            free(cmds);
            snprintf(err, errlen, "invalid load command size");
            return -1;
        }
        if (lc->cmd == LC_ENCRYPTION_INFO_64 || lc->cmd == LC_ENCRYPTION_INFO) {
            uint32_t need = (lc->cmd == LC_ENCRYPTION_INFO_64) ? 24 : 20;
            if (lc->cmdsize < need) {
                free(cmds);
                snprintf(err, errlen, "short encryption_info command");
                return -1;
            }
            struct encryption_info_command *e = (void *)lc;
            s->has_enc = true;
            s->enc_lc_off = off + hdr_size + pos;
            s->cryptoff = e->cryptoff; s->cryptsize = e->cryptsize; s->cryptid = e->cryptid;
        } else if (lc->cmd == LC_CODE_SIGNATURE) {
            if (lc->cmdsize < sizeof(struct linkedit_data_command)) {
                free(cmds);
                snprintf(err, errlen, "short code_signature command");
                return -1;
            }
            struct linkedit_data_command *l = (void *)lc;
            s->cs_off = l->dataoff; s->cs_size = l->datasize;
        }
        pos += lc->cmdsize;
    }
    free(cmds);

    if (s->has_enc && s->cryptsize) {
        if ((uint64_t)s->cryptoff > s->slice_size ||
            (uint64_t)s->cryptsize > s->slice_size - (uint64_t)s->cryptoff) {
            snprintf(err, errlen, "crypt range 0x%x+0x%x exceeds slice 0x%llx",
                     s->cryptoff, s->cryptsize, (unsigned long long)s->slice_size);
            return -1;
        }
    }
    if (s->cs_size) {
        if ((uint64_t)s->cs_off > s->slice_size ||
            (uint64_t)s->cs_size > s->slice_size - (uint64_t)s->cs_off) {
            snprintf(err, errlen, "code signature 0x%x+0x%x exceeds slice",
                     s->cs_off, s->cs_size);
            return -1;
        }
    }
    return 0;
}

/// Thin ARM64 (MH_MAGIC_64) or Watch ARM64_32 (MH_MAGIC) — ipatool/FairPlay parity.
static int parse_thin(int fd, uint64_t off, uint64_t size, fp_slice_t *s, char *err, size_t errlen) {
    uint32_t magic = 0;
    if (!pread_full(fd, &magic, 4, (off_t)off)) { snprintf(err, errlen, "short read (magic)"); return -1; }

    if (magic == MH_MAGIC_64) {
        struct mach_header_64 mh;
        if (!pread_full(fd, &mh, sizeof mh, (off_t)off)) { snprintf(err, errlen, "short read (header)"); return -1; }
        return parse_load_commands(
            fd, off, size, sizeof mh, mh.ncmds, mh.sizeofcmds,
            mh.cputype, mh.cpusubtype, mh.filetype, s, err, errlen
        );
    }

    if (magic == MH_MAGIC) {
        // WatchOS ARM64_32 packages use a 32-bit mach_header + LC_ENCRYPTION_INFO.
        struct mach_header mh;
        if (!pread_full(fd, &mh, sizeof mh, (off_t)off)) { snprintf(err, errlen, "short read (header32)"); return -1; }
        if (!fp_is_arm64_family(mh.cputype)) {
            snprintf(err, errlen, "unsupported 32-bit cputype 0x%x", mh.cputype);
            return -1;
        }
        return parse_load_commands(
            fd, off, size, sizeof mh, mh.ncmds, mh.sizeofcmds,
            mh.cputype, mh.cpusubtype, mh.filetype, s, err, errlen
        );
    }

    snprintf(err, errlen, "unsupported magic 0x%x", magic);
    return -1;
}

int fp_parse(const char *path, fp_slice_t *slices, int max, int *count, char *err, size_t errlen) {
    *count = 0;
    if (max <= 0) { snprintf(err, errlen, "invalid slice capacity"); return -1; }
    int fd = open(path, O_RDONLY);
    if (fd < 0) { snprintf(err, errlen, "open: %s", strerror(errno)); return -1; }
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 0) {
        int e = errno ? errno : EINVAL;
        close(fd);
        snprintf(err, errlen, "fstat: %s", strerror(e));
        return -1;
    }
    uint64_t fsz = (uint64_t)st.st_size;
    uint32_t magic = 0;
    if (!pread_full(fd, &magic, 4, 0)) { close(fd); snprintf(err, errlen, "short read"); return -1; }
    int rc = 0;
    if (magic == FAT_CIGAM || magic == FAT_CIGAM_64) {
        bool is64 = magic == FAT_CIGAM_64;
        struct fat_header fh;
        if (!pread_full(fd, &fh, sizeof fh, 0)) { close(fd); snprintf(err, errlen, "short read"); return -1; }
        uint32_t n = OSSwapBigToHostInt32(fh.nfat_arch);
        if (n > 64) {
            close(fd);
            snprintf(err, errlen, "too many fat arches (%u)", n);
            return -1;
        }
        uint64_t p = sizeof fh;
        uint32_t arm64_seen = 0;
        for (uint32_t i = 0; i < n; i++) {
            uint64_t o, sz; uint32_t ct;
            if (is64) {
                struct fat_arch_64 fa;
                if (!pread_full(fd, &fa, sizeof fa, (off_t)p)) {
                    snprintf(err, errlen, "short read fat_arch_64[%u]", i);
                    rc = -1;
                    break;
                }
                p += sizeof fa;
                o = OSSwapBigToHostInt64(fa.offset);
                sz = OSSwapBigToHostInt64(fa.size);
                ct = OSSwapBigToHostInt32(fa.cputype);
            } else {
                struct fat_arch fa;
                if (!pread_full(fd, &fa, sizeof fa, (off_t)p)) {
                    snprintf(err, errlen, "short read fat_arch[%u]", i);
                    rc = -1;
                    break;
                }
                p += sizeof fa;
                o = OSSwapBigToHostInt32(fa.offset);
                sz = OSSwapBigToHostInt32(fa.size);
                ct = OSSwapBigToHostInt32(fa.cputype);
            }
            // ARM64 (iPhone/TV/Vision) + ARM64_32 (Watch) — hand-rolled for device packages.
            if (!fp_is_arm64_family(ct)) continue;
            arm64_seen++;
            if (*count >= max) {
                snprintf(err, errlen, "slice capacity exceeded (max %d, arm64 arches %u)", max, arm64_seen);
                rc = -1;
                break;
            }
            // Overflow-safe: o + sz > fsz ⇔ o > fsz || sz > fsz - o
            if (o > fsz || sz > fsz - o) {
                snprintf(err, errlen, "slice %u exceeds file", i);
                rc = -1;
                break;
            }
            char e2[128];
            if (parse_thin(fd, o, sz, &slices[*count], e2, sizeof e2) == 0) {
                (*count)++;
            } else {
                snprintf(err, errlen, "slice %u: %s", i, e2);
                rc = -1;
                break;
            }
        }
    } else if (magic == MH_MAGIC_64 || magic == MH_MAGIC) {
        fp_slice_t parsed;
        rc = parse_thin(fd, 0, fsz, &parsed, err, errlen);
        if (rc == 0) {
            if (fp_is_arm64_family(parsed.cputype)) {
                slices[0] = parsed;
                *count = 1;
            } else {
                // Non-arm64 thin binary — not a FairPlay target.
                rc = 0;
            }
        }
    } else {
        snprintf(err, errlen, "not a Mach-O (magic 0x%08x)", magic);
        rc = -1;
    }
    close(fd);
    return rc;
}

#pragma mark - attempt

bool fp_attempt_hard_ok(const fp_attempt_t *a) {
    return a && a->mremap_ret == 0 && a->pages_ok == a->pages_total && a->changed;
}

bool fp_attempt_looks_decrypted_legacy(const fp_attempt_t *a) {
    return fp_attempt_hard_ok(a) &&
           a->ent_before > 7.9 && a->ent_after < 7.5 && a->ret_after > a->ret_before;
}

bool fp_attempt_looks_decrypted(const fp_attempt_t *a) {
    // Real decryption collapses entropy (~8.0 ciphertext → ~6.0–7.1 code).
    // High-entropy constant tables (CJK codecs) may land 7.50–7.70 with a
    // strong ARM64 landmark surge — accept those via the code-word branch.
    if (!fp_attempt_hard_ok(a)) return false;
    if (!(a->ent_before > 7.9)) return false;
    double drop = a->ent_before - a->ent_after;
    if (a->ent_after < 7.5 && drop >= 0.5) return true;
    if (a->ent_after < 7.8 && drop >= 0.2 && a->ret_after >= a->ret_before + 8) return true;
    return false;
}

static const char *fp_attempt_reason(bool legacy, const fp_attempt_t *a) {
    if (a->mremap_ret != 0 || a->pages_ok != a->pages_total || !a->changed) return "hard";
    if (!(a->ent_before > 7.9)) return "src_plain";
    if (legacy) {
        if (a->ent_after >= 7.5) return "ent_high";
        if (a->ret_after <= a->ret_before) return "no_landmark";
        return "pass";
    }
    double drop = a->ent_before - a->ent_after;
    if (a->ent_after < 7.5 && drop >= 0.5) return "pass";
    if (a->ent_after < 7.8 && drop >= 0.2 && a->ret_after >= a->ret_before + 8) return "pass_code";
    if (a->ent_after >= 7.5) return "ent_high";
    if (drop < 0.5) return "drop_small";
    return "fail";
}

static void accumulate_histogram(uint64_t *h, const uint8_t *p, size_t n) {
    for (size_t i = 0; i < n; i++) h[p[i]]++;
}

/// Cached ciphertext landmarks for one slice — filled once, reused across the
/// mode×addsigs matrix so failed attempts don't re-read the full crypt range.
typedef struct {
    int      valid;
    uint32_t ret_before;
    double   ent_before;
} fp_cipher_cache_t;

static uint32_t attempt_cid(int mode, const fp_slice_t *s) {
    switch (mode) {
        case FP_MODE_R_CID2:  return 2;
        case FP_MODE_NATIVE:  return s->cryptid ? s->cryptid : 1;
        default:              return 1;
    }
}

/// Stream ciphertext compare + plaintext page-in in ~4 MiB windows so huge
/// game executables never hold 2×cryptsize in RSS. Still remaps the full
/// page-aligned FairPlay window once (fairplayd wants the whole LC range).
/// When out_fd >= 0 and out is NULL, plaintext is written straight to the fd.
static int fp_attempt_ex(const char *path, const fp_slice_t *s, int mode, bool addsigs,
                         uint8_t *out, int out_fd, fp_attempt_t *res, fp_cipher_cache_t *cipher) {
    memset(res, 0, sizeof *res);
    res->mode = mode; res->addsigs = addsigs; res->mremap_ret = -1;
    double t0 = now_ms();
    const uint64_t pg = (uint64_t)getpagesize();
    if (!s->has_enc || s->cryptsize == 0) return -1;
    if ((uint64_t)s->cryptoff + s->cryptsize > s->slice_size) { res->mmap_errno = EINVAL; return -1; }
    if (s->slice_off % pg) { res->mmap_errno = EINVAL; return -1; }

    uint64_t remap_off = 0, remap_len = 0;
    uint64_t map_file_off = 0, map_len = 0, read_bias = 0;
    if (!fp_map_window_for_crypt(
            s->slice_off, s->cryptoff, s->cryptsize, s->slice_size, pg,
            &map_file_off, &map_len, &read_bias, &remap_off, &remap_len
        )) {
        res->mremap_errno = EINVAL;
        return -1;
    }

    int fd = open(path, O_RDONLY);
    if (fd < 0) { res->mmap_errno = errno; return -1; }

    // Code-signature blob offsets are often not page-aligned — never mmap them.
    // Pass the slice-relative offset to F_ADDFILESIGS_RETURN the same way XNU expects.
    if (addsigs && s->cs_size &&
        (uint64_t)s->cs_off <= s->slice_size &&
        (uint64_t)s->cs_size <= s->slice_size - (uint64_t)s->cs_off) {
        fsignatures_t fs = {
            .fs_file_start = (off_t)s->slice_off,
            .fs_blob_start = (void *)(uintptr_t)s->cs_off,
            .fs_blob_size = s->cs_size,
        };
        if (fcntl(fd, F_ADDFILESIGS_RETURN, &fs) == -1) res->sig_errno = errno;
    } else if (addsigs && s->cs_size) {
        res->sig_errno = EINVAL;
    }

    int prot = PROT_READ | (mode == FP_MODE_RX_CID1 ? PROT_EXEC : 0);
    uint8_t *base = mmap(NULL, (size_t)map_len, prot, MAP_PRIVATE, fd, (off_t)map_file_off);
    if (base == MAP_FAILED) { res->mmap_errno = errno; close(fd); res->ms = now_ms() - t0; return -1; }

    uint64_t chunk_pages = fp_suggested_chunk_pages(s->cryptsize, pg);
    uint64_t window = chunk_pages ? (chunk_pages * pg) : (4ull << 20);
    if (window < pg) window = pg;
    window = (window / pg) * pg;
    size_t buf_cap = (size_t)((uint64_t)s->cryptsize < window ? (uint64_t)s->cryptsize : window);
    uint8_t *orig_chunk = malloc(buf_cap);
    uint8_t *plain_chunk = out ? NULL : malloc(buf_cap);
    if (!orig_chunk || (!out && !plain_chunk)) {
        free(orig_chunk);
        free(plain_chunk);
        munmap(base, (size_t)map_len);
        close(fd);
        res->mmap_errno = ENOMEM;
        res->ms = now_ms() - t0;
        return -1;
    }

    uint64_t hist_after[256] = {0};
    if (cipher && cipher->valid) {
        res->ret_before = cipher->ret_before;
        res->ent_before = cipher->ent_before;
    } else {
        uint64_t hist_before[256] = {0};
        bool io_ok = true;
        for (uint64_t off = 0; off < (uint64_t)s->cryptsize; off += window) {
            size_t chunk_len = (size_t)(((uint64_t)s->cryptsize - off < window)
                                        ? ((uint64_t)s->cryptsize - off) : window);
            if (!pread_full(fd, orig_chunk, chunk_len, (off_t)(s->slice_off + s->cryptoff + off))) {
                io_ok = false;
                break;
            }
            accumulate_histogram(hist_before, orig_chunk, chunk_len);
            res->ret_before += code_words(orig_chunk, chunk_len);
        }
        if (!io_ok) {
            free(orig_chunk);
            free(plain_chunk);
            munmap(base, (size_t)map_len);
            close(fd);
            res->mmap_errno = EIO;
            res->ms = now_ms() - t0;
            return -1;
        }
        res->ent_before = entropy_from(hist_before, s->cryptsize);
        if (cipher) {
            cipher->ret_before = res->ret_before;
            cipher->ent_before = res->ent_before;
            cipher->valid = 1;
        }
    }

    uint32_t cid = attempt_cid(mode, s);
    errno = 0;
    res->mremap_ret = do_mremap_encrypted(base, (size_t)remap_len, cid, s->cputype, s->cpusubtype);
    res->mremap_errno = res->mremap_ret == 0 ? 0 : errno;

    bool write_ok = true;
    if (res->mremap_ret == 0) {
        uint64_t total = ((uint64_t)s->cryptsize + pg - 1) / pg;
        res->pages_total = total;
        for (uint64_t off = 0; off < (uint64_t)s->cryptsize; off += window) {
            size_t chunk_len = (size_t)(((uint64_t)s->cryptsize - off < window)
                                        ? ((uint64_t)s->cryptsize - off) : window);
            if (!pread_full(fd, orig_chunk, chunk_len, (off_t)(s->slice_off + s->cryptoff + off))) {
                write_ok = false;
                break;
            }
            uint8_t *dst = out ? (out + off) : plain_chunk;
            for (size_t p_off = 0; p_off < chunk_len; p_off += (size_t)pg) {
                size_t n = (p_off + (size_t)pg <= chunk_len) ? (size_t)pg : (chunk_len - p_off);
                vm_size_t got = 0;
                kern_return_t kr = vm_read_overwrite(
                    mach_task_self(),
                    (vm_address_t)(base + read_bias + off + p_off),
                    (vm_size_t)n,
                    (vm_address_t)(dst + p_off),
                    &got
                );
                if (kr == KERN_SUCCESS && got == n) {
                    res->pages_ok++;
                } else {
                    if (!res->first_fail_kr) {
                        res->first_fail_kr = kr ? (int)kr : -1;
                        res->first_fail_off = s->cryptoff + off + p_off;
                    }
                    memset(dst + p_off, 0, n);
                }
            }
            if (!res->changed && memcmp(orig_chunk, dst, chunk_len) != 0) {
                res->changed = true;
            }
            res->ret_after += code_words(dst, chunk_len);
            accumulate_histogram(hist_after, dst, chunk_len);
            if (out_fd >= 0 &&
                !pwrite_full(out_fd, dst, chunk_len, (off_t)(s->slice_off + s->cryptoff + off))) {
                write_ok = false;
                break;
            }
        }
        res->ent_after = entropy_from(hist_after, s->cryptsize);
    }

    free(orig_chunk);
    free(plain_chunk);
    munmap(base, (size_t)map_len);
    close(fd);
    res->ms = now_ms() - t0;
    return (write_ok && res->mremap_ret == 0 && res->pages_ok == res->pages_total && res->changed) ? 0 : -1;
}

int fp_attempt(const char *path, const fp_slice_t *s, int mode, bool addsigs, uint8_t *out, fp_attempt_t *res) {
    return fp_attempt_ex(path, s, mode, addsigs, out, -1, res, NULL);
}

void fp_attempt_describe(const fp_attempt_t *a, char *buf, size_t len) {
    snprintf(buf, len,
             "%s%s: sig=%s mmap=%s mremap=%d(errno %d %s) pages=%llu/%llu firstfail=kr%d@0x%llx changed=%d "
             "code-words %u->%u entropy %.3f->%.3f (%.0f ms) verdict new=%s/legacy=%s",
             fp_mode_name(a->mode), a->addsigs ? "+sigs" : "",
             a->addsigs ? (a->sig_errno ? strerror(a->sig_errno) : "ok") : "-",
             a->mmap_errno ? strerror(a->mmap_errno) : "ok",
             a->mremap_ret, a->mremap_errno, a->mremap_errno ? strerror(a->mremap_errno) : "ok",
             (unsigned long long)a->pages_ok, (unsigned long long)a->pages_total,
             a->first_fail_kr, (unsigned long long)a->first_fail_off, a->changed,
             a->ret_before, a->ret_after, a->ent_before, a->ent_after, a->ms,
             fp_attempt_reason(false, a), fp_attempt_reason(true, a));
}

int fp_probe_file(const char *path, const int *modes, int nmodes, fp_log_t log, void *ctx) {
    fp_slice_t sl[FP_MAX_SLICES]; int n = 0; char err[256] = {0};
    if (fp_parse(path, sl, FP_MAX_SLICES, &n, err, sizeof err) != 0) { logf_(log, ctx, "  parse failed: %s", err); return -1; }
    int successes = 0;
    for (int i = 0; i < n; i++) {
        const fp_slice_t *s = &sl[i];
        logf_(log, ctx, "  slice[%d] cpu=0x%x/0x%x type=%u off=0x%llx enc=%d cryptoff=0x%x cryptsize=0x%x cryptid=%u cs=0x%x+0x%x",
              i, s->cputype, s->cpusubtype, s->filetype, (unsigned long long)s->slice_off, s->has_enc,
              s->cryptoff, s->cryptsize, s->cryptid, s->cs_off, s->cs_size);
        if (!s->has_enc || s->cryptid == 0) continue;
        for (int m = 0; m < nmodes; m++) {
            for (int sig = 0; sig < 2; sig++) {
                fp_attempt_t a; char d[512];
                fp_attempt(path, s, modes[m], sig, NULL, &a);
                fp_attempt_describe(&a, d, sizeof d);
                bool ok = fp_attempt_looks_decrypted(&a);
                if (ok) successes++;
                logf_(log, ctx, "    %s %s", ok ? "[DECRYPTED]" : "[--]", d);
            }
        }
    }
    return successes;
}

#pragma mark - decrypt to file

static bool write_full(int fd, const void *buf, size_t n) {
    const uint8_t *p = buf;
    while (n) {
        ssize_t w = write(fd, p, n);
        if (w < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (w == 0) return false;
        p += (size_t)w;
        n -= (size_t)w;
    }
    return true;
}

/// Returns 1 if clonefile succeeded, 0 if byte-copied, -1 on failure.
/// When skip_fsync is set, durability is deferred to the caller's final fsync.
static int copy_file(const char *src, const char *dst, int skip_fsync) {
    if (access(dst, F_OK) != 0 && clonefile(src, dst, 0) == 0) return 1;

    int in = open(src, O_RDONLY);
    if (in < 0) return -1;
    struct stat st;
    if (fstat(in, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(in);
        return -1;
    }
    int out = open(dst, O_WRONLY | O_CREAT | O_TRUNC, (st.st_mode & 0777) | 0600);
    if (out < 0) { close(in); return -1; }
    uint8_t *buf = malloc(1 << 20);
    if (!buf) { close(in); close(out); unlink(dst); return -1; }
    ssize_t r; int rc = 0;
    for (;;) {
        r = read(in, buf, 1 << 20);
        if (r == 0) break;
        if (r < 0) {
            if (errno == EINTR) continue;
            rc = -1;
            break;
        }
        if (!write_full(out, buf, (size_t)r)) { rc = -1; break; }
    }
    free(buf);
    close(in);
    if (rc == 0 && !skip_fsync && fsync(out) != 0) rc = -1;
    close(out);
    if (rc != 0) unlink(dst);
    return rc == 0 ? 0 : -1;
}

int fp_decrypt_file(const char *in_path, const char *out_path, fp_log_t log,
                    bool (*should_cancel)(void *), void *ctx) {
    return fp_decrypt_file_ex(in_path, out_path, log, should_cancel, ctx, NULL);
}

int fp_decrypt_file_ex(const char *in_path, const char *out_path, fp_log_t log,
                       bool (*should_cancel)(void *), void *ctx, fp_file_stats_t *stats) {
    if (!in_path || !out_path) return -1;
    if (stats) memset(stats, 0, sizeof *stats);
    fp_slice_t sl[FP_MAX_SLICES]; int n = 0; char err[256] = {0};
    if (fp_parse(in_path, sl, FP_MAX_SLICES, &n, err, sizeof err) != 0) {
        logf_(log, ctx, "  parse failed: %s", err);
        return -1;
    }
    bool any = false;
    for (int i = 0; i < n; i++) {
        if (sl[i].has_enc && sl[i].cryptid) any = true;
        if (stats && sl[i].has_enc && sl[i].cryptid && sl[i].cryptsize > 0) {
            stats->slices_total++;
        }
    }

    struct stat st_in, st_out;
    bool same_path = strcmp(in_path, out_path) == 0;
    if (!same_path && stat(in_path, &st_in) == 0 && stat(out_path, &st_out) == 0) {
        same_path = (st_in.st_dev == st_out.st_dev && st_in.st_ino == st_out.st_ino);
    }

    if (!any) {
        // Plain package: copy when the caller asked for a distinct destination.
        if (!same_path && copy_file(in_path, out_path, 0) < 0) return -1;
        return 1;
    }

    // Always decrypt into a private work file. Attempts read ciphertext from
    // in_path and write plaintext to the work fd — never mutate the source, and
    // never leave a half-written destination on failure/cancel.
    char *work_path = NULL;
    const char *target_path = out_path;
    if (same_path) {
        size_t len = strlen(out_path) + 16;
        work_path = malloc(len);
        if (!work_path) return -1;
        snprintf(work_path, len, "%s.fptmp", out_path);
        unlink(work_path);
        target_path = work_path;
    }

    // skip_fsync: durability is the final fsync below (batch per file).
    int copy_kind = copy_file(in_path, target_path, 1);
    if (copy_kind < 0) {
        logf_(log, ctx, "  copy failed: %s", strerror(errno));
        free(work_path);
        return -1;
    }
    if (copy_kind == 0) {
        logf_(log, ctx, "  copy: clonefile miss — byte-copied work file");
    }

    int out = open(target_path, O_RDWR);
    if (out < 0) {
        logf_(log, ctx, "  open out: %s", strerror(errno));
        unlink(target_path);
        free(work_path);
        return -1;
    }

    // Prefer last process-wide win, then native LC cryptid, then classic matrix.
    // addsigs=0 before addsigs=1; RX/EXEC last.
    static int g_last_mode = FP_MODE_R_CID2;
    static int g_last_addsigs = 0;
    const int base_order[][2] = {
        {FP_MODE_R_CID2, 0}, {FP_MODE_R_CID2, 1},
        {FP_MODE_NATIVE, 0}, {FP_MODE_NATIVE, 1},
        {FP_MODE_RX_CID1, 0}, {FP_MODE_RX_CID1, 1},
        {FP_MODE_R_CID1, 0}, {FP_MODE_R_CID1, 1},
    };
    enum { ORDER_CAP = 16 };
    int order[ORDER_CAP][2];
    int order_n = 0;
    order[order_n][0] = g_last_mode;
    order[order_n][1] = g_last_addsigs;
    order_n++;
    // Prefer native when the LC cryptid is not the classic "2".
    if (n > 0) {
        for (int si = 0; si < n; si++) {
            if (sl[si].has_enc && sl[si].cryptid && sl[si].cryptid != 2) {
                order[order_n][0] = FP_MODE_NATIVE;
                order[order_n][1] = 0;
                order_n++;
                break;
            }
        }
    }
    for (size_t k = 0; k < sizeof base_order / sizeof base_order[0] && order_n < ORDER_CAP; k++) {
        int dup = 0;
        for (int j = 0; j < order_n; j++) {
            if (order[j][0] == base_order[k][0] && order[j][1] == base_order[k][1]) {
                dup = 1;
                break;
            }
        }
        if (!dup) {
            order[order_n][0] = base_order[k][0];
            order[order_n][1] = base_order[k][1];
            order_n++;
        }
    }

    int rc = 0;
    int file_fallbacks = 0;
    int file_slices_ok = 0;
    int win_mode = g_last_mode;
    int win_addsigs = g_last_addsigs;
    for (int i = 0; i < n && rc == 0; i++) {
        const fp_slice_t *s = &sl[i];
        if (!s->has_enc || s->cryptid == 0) continue;

        logf_(log, ctx, "  slice[%d] cpu=0x%x/0x%x cryptoff=0x%x cryptsize=0x%x cryptid=%u cs=0x%x+0x%x",
              i, s->cputype, s->cpusubtype, s->cryptoff, s->cryptsize, s->cryptid, s->cs_off, s->cs_size);

        // cryptid ≠ 0 but nothing declared encrypted: only clear the flag.
        if (s->cryptsize == 0) {
            uint32_t zero = 0;
            if (!pwrite_full(out, &zero, 4,
                             (off_t)(s->enc_lc_off + offsetof(struct encryption_info_command, cryptid)))) {
                logf_(log, ctx, "  slice[%d] flag clear failed: %s", i, strerror(errno));
                rc = -1;
                break;
            }
            if (stats) stats->slices_plain++;
            logf_(log, ctx, "  slice[%d] cryptid=%u cryptsize=0: flag cleared, no plaintext",
                  i, s->cryptid);
            continue;
        }

        fp_cipher_cache_t cipher = {0};
        // Bit0 = cid1 doomed, bit1 = cid2 doomed for this slice.
        unsigned doomed_cid = 0;
        bool done = false;
        bool cancelled = false;
        // Keep these distinct — skipped (never run) must not look like failed attempts.
        int attempted = 0;
        int failed = 0;
        int skipped = 0;
        fp_attempt_t last = {0};
        for (int k = 0; k < order_n && !done; k++) {
            if (should_cancel && should_cancel(ctx)) { cancelled = true; break; }
            uint32_t cid = attempt_cid(order[k][0], s);
            unsigned cid_bit = (cid == 2) ? 2u : 1u;
            if (doomed_cid & cid_bit) {
                skipped++;
                logf_(log, ctx, "  slice[%d] skipped %s%s (cid=%u doomed)",
                      i, fp_mode_name(order[k][0]), order[k][1] ? "+sigs" : "", cid);
                continue;
            }

            fp_attempt_t a; char d[512];
            // Ciphertext always from in_path; plaintext streams into the work fd.
            int attempt_rc = fp_attempt_ex(in_path, s, order[k][0], order[k][1], NULL, out, &a, &cipher);
            attempted++;
            last = a;
            bool verdict = (attempt_rc == 0) && fp_attempt_looks_decrypted(&a);
            bool hard_ok = fp_attempt_hard_ok(&a);
            fp_attempt_describe(&a, d, sizeof d);
            done = verdict;
            logf_(log, ctx, "  slice[%d] %s %s", i, done ? "[DECRYPTED]" : "[--]", d);
            if (done) {
                g_last_mode = order[k][0];
                g_last_addsigs = order[k][1];
                win_mode = order[k][0];
                win_addsigs = order[k][1];
                // `fallbacks` = prior attempts on THIS slice only (not failed slices).
                logf_(log, ctx,
                      "  slice[%d] ledger: won %s%s · pages %llu/%llu · %.0fms · "
                      "entropy %.2f->%.2f · this-slice attempted %d · fallbacks %d · skipped %d",
                      i, fp_mode_name(a.mode), a.addsigs ? "+sigs" : "",
                      (unsigned long long)a.pages_ok, (unsigned long long)a.pages_total,
                      a.ms, a.ent_before, a.ent_after, attempted, failed, skipped);
                file_fallbacks += failed;
                break;
            }
            // This attempt did not win — counts toward this-slice fallbacks if a later mode wins.
            failed++;
            if (hard_ok && !verdict) {
                if (stats) stats->heuristic_rejected++;
                logf_(log, ctx,
                      "  slice[%d] heuristic rejected: kernel ok, pages %llu/%llu, "
                      "entropy %.2f->%.2f, code %u->%u",
                      i, (unsigned long long)a.pages_ok, (unsigned long long)a.pages_total,
                      a.ent_before, a.ent_after, a.ret_before, a.ret_after);
                logf_(log, ctx,
                      "  slice[%d] ledger: rejected %s%s · pages %llu/%llu · %.0fms · "
                      "entropy %.2f->%.2f · this-slice attempted %d · skipped %d · no-win",
                      i, fp_mode_name(a.mode), a.addsigs ? "+sigs" : "",
                      (unsigned long long)a.pages_ok, (unsigned long long)a.pages_total,
                      a.ms, a.ent_before, a.ent_after, attempted, skipped);
                break;
            }
            // Same cid already refused by the kernel — skip remaining modes for it
            // (including RX/EXEC variants that historically never recover).
            if (a.mremap_ret != 0 && (a.mremap_errno == EPERM || a.mremap_errno == EACCES
                                      || a.mremap_errno == ENOMEM)) {
                doomed_cid |= cid_bit;
                logf_(log, ctx, "  slice[%d] skip remaining cid=%u modes (errno %d)",
                      i, cid, a.mremap_errno);
            }
        }
        if (cancelled) {
            rc = -2;
            break;
        }
        if (!done) {
            if (attempted > 0) {
                logf_(log, ctx,
                      "  slice[%d] ledger: no-win %s%s · pages %llu/%llu · %.0fms · "
                      "entropy %.2f->%.2f · this-slice attempted %d · skipped %d",
                      i, fp_mode_name(last.mode), last.addsigs ? "+sigs" : "",
                      (unsigned long long)last.pages_ok, (unsigned long long)last.pages_total,
                      last.ms, last.ent_before, last.ent_after, attempted, skipped);
            }
            rc = -1;
            break;
        }
        uint32_t zero = 0;
        if (!pwrite_full(out, &zero, 4,
                         (off_t)(s->enc_lc_off + offsetof(struct encryption_info_command, cryptid)))) {
            logf_(log, ctx, "  write failed: %s", strerror(errno));
            rc = -1;
        } else {
            file_slices_ok++;
            if (stats) stats->slices_ok++;
        }
    }
    if (rc == 0 && fsync(out) != 0) { logf_(log, ctx, "  sync failed: %s", strerror(errno)); rc = -1; }
    close(out);

    if (rc == 0) {
        // `mode-fallbacks` = sum of this-slice fallback attempts (not failed slices).
        logf_(log, ctx,
              "  path: won %s%s · slices %d · mode-fallbacks %d",
              fp_mode_name(win_mode), win_addsigs ? "+sigs" : "",
              file_slices_ok, file_fallbacks);
        if (same_path) {
            if (rename(target_path, out_path) != 0) {
                logf_(log, ctx, "  rename failed: %s", strerror(errno));
                unlink(target_path);
                rc = -1;
            }
        }
        // !same_path: target_path == out_path and is already the final artifact.
    } else {
        // Drop partial artifacts — caller must not see a half-decrypted IPA.
        unlink(target_path);
    }
    free(work_path);
    return rc;
}
