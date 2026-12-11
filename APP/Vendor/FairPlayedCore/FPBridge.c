#include "FPBridge.h"

#include <sys/mman.h>
#include <errno.h>
#include "fpcore.h"
#include "zipio.h"

#include <errno.h>
#include <fts.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void fp_quiet_log(void *ctx, const char *msg) {
    (void)ctx;
    (void)msg;
}

int fp_zip_unpack(const char *ipaPath, const char *destDir, char *err, int errlen) {
    if (!ipaPath || !destDir) {
        if (err && errlen > 0) snprintf(err, (size_t)errlen, "missing argument");
        return -1;
    }
    return zip_extract_all(ipaPath, destDir, err, errlen);
}

int fp_zip_pack(const char *srcDir, const char *outPath, char *err, int errlen) {
    if (!srcDir || !outPath) {
        if (err && errlen > 0) snprintf(err, (size_t)errlen, "missing argument");
        return -1;
    }
    return zip_create_from_dir(srcDir, outPath, err, errlen);
}

int fp_probe_one(const char *path) {
    if (!path) return -1;
    int modes[] = { FP_MODE_R_CID2 };
    return fp_probe_file(path, modes, 1, fp_quiet_log, NULL);
}

typedef struct {
    fp_progress_cb entry_cb;
    fp_line_cb line_cb;
    fp_cancel_cb cancel_cb;
    void *user;
} fp_tree_ctx_t;

static void tree_log(void *ctx, const char *msg) {
    fp_tree_ctx_t *c = (fp_tree_ctx_t *)ctx;
    if (c && c->line_cb && msg) c->line_cb(c->user, msg);
}

static bool tree_cancel(void *ctx) {
    fp_tree_ctx_t *c = (fp_tree_ctx_t *)ctx;
    if (c && c->cancel_cb) return c->cancel_cb(c->user);
    return false;
}

static bool skip_subtree(FTS *fts, FTSENT *entry, int flags) {
    if (entry->fts_info != FTS_D) return false;
    if ((flags & FP_TREE_SKIP_WATCH) &&
        entry->fts_level == 1 &&
        strcmp(entry->fts_name, "Watch") == 0) {
        fts_set(fts, entry, FTS_SKIP);
    }
    return true;
}

int fp_count_targets_ex(const char *appDir, int64_t *bytes, int flags) {
    if (bytes) *bytes = 0;
    if (!appDir) return 0;

    char *paths[2] = { (char *)appDir, NULL };
    FTS *fts = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    if (!fts) return 0;

    int count = 0;
    int64_t total = 0;
    FTSENT *entry;
    while ((entry = fts_read(fts)) != NULL) {
        if (skip_subtree(fts, entry, flags)) continue;
        if (entry->fts_info != FTS_F) continue;
        if (!fp_is_macho(entry->fts_path)) continue;
        count++;
        if (entry->fts_statp) total += (int64_t)entry->fts_statp->st_size;
    }
    fts_close(fts);
    if (bytes) *bytes = total;
    return count;
}

int fp_count_targets(const char *appDir, int64_t *bytes) {
    return fp_count_targets_ex(appDir, bytes, FP_TREE_SKIP_WATCH);
}

typedef struct {
    char *path;
    char *rel;
    int64_t size;
} fp_tree_job_t;

typedef struct {
    fp_tree_job_t *jobs;
    size_t count;
    size_t next;
    pthread_mutex_t lock;
    fp_tree_ctx_t *tree;
    int done;
    int fail;
    int skip;
    int cancelled;
} fp_tree_pool_t;

// Serialize mremap_encrypted across Mach-Os. Concurrent remaps (workers=2)
// have been implicated in device freezes / kernel panics under fairplayd stress.
#define FP_TREE_WORKERS 1

static void *fp_tree_worker(void *arg) {
    fp_tree_pool_t *pool = (fp_tree_pool_t *)arg;
    for (;;) {
        size_t idx;
        pthread_mutex_lock(&pool->lock);
        if (pool->cancelled || pool->next >= pool->count) {
            pthread_mutex_unlock(&pool->lock);
            break;
        }
        idx = pool->next++;
        pthread_mutex_unlock(&pool->lock);

        fp_tree_job_t *job = &pool->jobs[idx];
        if (pool->tree->line_cb) pool->tree->line_cb(pool->tree->user, job->rel);

        char tmp[PATH_MAX];
        int n = snprintf(tmp, sizeof tmp, "%s.fpdec", job->path);
        if (n <= 0 || (size_t)n >= sizeof tmp) {
            pthread_mutex_lock(&pool->lock);
            pool->fail++;
            pthread_mutex_unlock(&pool->lock);
            if (pool->tree->entry_cb) pool->tree->entry_cb(pool->tree->user, job->rel, -1, job->size);
            continue;
        }

        int r = fp_decrypt_file(job->path, tmp, tree_log, tree_cancel, pool->tree);
        pthread_mutex_lock(&pool->lock);
        if (r == 0) {
            if (rename(tmp, job->path) == 0) {
                pool->done++;
                pthread_mutex_unlock(&pool->lock);
                if (pool->tree->entry_cb) pool->tree->entry_cb(pool->tree->user, job->rel, 0, job->size);
            } else {
                unlink(tmp);
                pool->fail++;
                pthread_mutex_unlock(&pool->lock);
                if (pool->tree->entry_cb) pool->tree->entry_cb(pool->tree->user, job->rel, -1, job->size);
            }
        } else if (r == -2) {
            unlink(tmp);
            pool->cancelled = 1;
            pthread_mutex_unlock(&pool->lock);
            break;
        } else {
            unlink(tmp);
            if (r == 1) {
                pool->skip++;
                pthread_mutex_unlock(&pool->lock);
                if (pool->tree->entry_cb) pool->tree->entry_cb(pool->tree->user, job->rel, 1, job->size);
            } else {
                pool->fail++;
                pthread_mutex_unlock(&pool->lock);
                if (pool->tree->entry_cb) pool->tree->entry_cb(pool->tree->user, job->rel, -1, job->size);
            }
        }
    }
    return NULL;
}

int fp_decrypt_tree_ex(const char *appDir,
                       fp_progress_cb cb,
                       fp_line_cb line,
                       fp_cancel_cb shouldCancel,
                       void *ctx,
                       int *failed,
                       int *skipped,
                       char *err,
                       int errlen,
                       int flags) {
    if (failed) *failed = 0;
    if (skipped) *skipped = 0;
    if (!appDir) {
        if (err && errlen > 0) snprintf(err, (size_t)errlen, "missing app dir");
        return -1;
    }

    fp_tree_ctx_t tree = { cb, line, shouldCancel, ctx };

    char *paths[2] = { (char *)appDir, NULL };
    FTS *fts = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    if (!fts) {
        if (err && errlen > 0) snprintf(err, (size_t)errlen, "fts_open: %s", strerror(errno));
        return -1;
    }

    size_t baseLen = strlen(appDir);
    size_t cap = 64, count = 0;
    fp_tree_job_t *jobs = calloc(cap, sizeof *jobs);
    if (!jobs) {
        fts_close(fts);
        if (err && errlen > 0) snprintf(err, (size_t)errlen, "oom");
        return -1;
    }

    FTSENT *entry;
    int collect_rc = 0;
    while ((entry = fts_read(fts)) != NULL) {
        if (shouldCancel && shouldCancel(ctx)) { collect_rc = -2; break; }
        if (skip_subtree(fts, entry, flags)) continue;
        if (entry->fts_info != FTS_F) continue;
        if (!fp_is_macho(entry->fts_path)) continue;

        const char *rel = entry->fts_path + baseLen;
        while (*rel == '/') rel++;

        if (count >= cap) {
            size_t ncap = cap * 2;
            fp_tree_job_t *nj = realloc(jobs, ncap * sizeof *jobs);
            if (!nj) { collect_rc = -1; break; }
            memset(nj + cap, 0, (ncap - cap) * sizeof *jobs);
            jobs = nj;
            cap = ncap;
        }
        jobs[count].path = strdup(entry->fts_path);
        jobs[count].rel = strdup(rel);
        jobs[count].size = entry->fts_statp ? (int64_t)entry->fts_statp->st_size : 0;
        if (!jobs[count].path || !jobs[count].rel) { collect_rc = -1; break; }
        count++;
    }
    fts_close(fts);

    if (collect_rc == -2) {
        for (size_t i = 0; i < count; i++) { free(jobs[i].path); free(jobs[i].rel); }
        free(jobs);
        return -2;
    }
    if (collect_rc != 0) {
        for (size_t i = 0; i < count; i++) { free(jobs[i].path); free(jobs[i].rel); }
        free(jobs);
        if (err && errlen > 0) snprintf(err, (size_t)errlen, "collect failed");
        return -1;
    }
    if (count == 0) {
        free(jobs);
        return 0;
    }

    // Sort largest first so the main binary starts early on a worker while
    // smaller frameworks fill the other slot.
    for (size_t i = 0; i + 1 < count; i++) {
        for (size_t j = i + 1; j < count; j++) {
            if (jobs[j].size > jobs[i].size) {
                fp_tree_job_t tmp = jobs[i];
                jobs[i] = jobs[j];
                jobs[j] = tmp;
            }
        }
    }

    fp_tree_pool_t pool = {
        .jobs = jobs,
        .count = count,
        .next = 0,
        .tree = &tree,
        .done = 0,
        .fail = 0,
        .skip = 0,
        .cancelled = 0,
    };
    pthread_mutex_init(&pool.lock, NULL);

    int workers = (count < FP_TREE_WORKERS) ? (int)count : FP_TREE_WORKERS;
    pthread_t threads[FP_TREE_WORKERS];
    for (int w = 0; w < workers; w++) {
        if (pthread_create(&threads[w], NULL, fp_tree_worker, &pool) != 0) {
            pool.cancelled = 1;
            workers = w;
            break;
        }
    }
    for (int w = 0; w < workers; w++) pthread_join(threads[w], NULL);
    pthread_mutex_destroy(&pool.lock);

    for (size_t i = 0; i < count; i++) { free(jobs[i].path); free(jobs[i].rel); }
    free(jobs);

    if (failed) *failed = pool.fail;
    if (skipped) *skipped = pool.skip;
    if (pool.cancelled) return -2;
    return pool.done;
}

int fp_decrypt_tree(const char *appDir,
                    fp_progress_cb cb,
                    fp_line_cb line,
                    fp_cancel_cb shouldCancel,
                    void *ctx,
                    int *failed,
                    int *skipped,
                    char *err,
                    int errlen) {
    return fp_decrypt_tree_ex(
        appDir, cb, line, shouldCancel, ctx, failed, skipped, err, errlen, FP_TREE_SKIP_WATCH
    );
}

// Probe: if we can allocate executable anonymous memory, the signature has
// dynamic-codesigning / JIT entitlement. mremap_encrypted needs that same
// entitlement; without it it only returns ENOMEM.
int fp_exec_memory_available(void) {
    void *p = mmap(NULL, 0x4000, PROT_READ | PROT_WRITE | PROT_EXEC,
                   MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p != MAP_FAILED) { munmap(p, 0x4000); return 1; }
    p = mmap(NULL, 0x4000, PROT_READ | PROT_WRITE | PROT_EXEC,
             MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
    if (p != MAP_FAILED) { munmap(p, 0x4000); return 1; }
    return 0;
}
