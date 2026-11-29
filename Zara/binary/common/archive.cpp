/*
 * archive.cpp
 * msign.party | DELvEK.net
 *
 * High-performance archive implementation using libzip:
 *   - No subprocess spawning (no system(), no fork/exec overhead)
 *   - Direct in-process ZIP read/write via libzip
 *   - Hybrid parallel extraction strategy:
 *       > 2000 files → pre-buffer all data on main thread (single zip_open),
 *                       then write to disk in parallel. Eliminates per-file
 *                       zip_open/central-dir-parse overhead for asset-heavy IPAs.
 *      <= 2000 files → per-thread zip_open. Better for few large files where
 *                       malloc'ing the full uncompressed payload into RAM is
 *                       slower than parallel decompression.
 *   - STORE mode (level 0) for maximum archive speed
 *   - SmartArchive: copy original + freshen only modified entries
 */

#include "archive.h"
#include "fs.h"
#include "log.h"

#include <zip.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
#include <pthread.h>
#include <errno.h>
#include <string.h>

#include <string>
#include <vector>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>

using std::string;
using std::vector;

// Threshold: above this file count use pre-buffer strategy
static const size_t PREBUFFER_THRESHOLD = 2000;
static const size_t MAX_THREADS         = 32;

/* ── Internal helpers ─────────────────────────────────────────── */

static bool MakeDirs(const string &path) {
    string cur;
    for (size_t i = 0; i < path.size(); i++) {
        char c = path[i];
        cur.push_back(c);
        if (c == '/' && cur.size() > 1) {
            string dir = cur.substr(0, cur.size() - 1);
            mkdir(dir.c_str(), 0755);
        }
    }
    return true;
}

static bool EnsureParentDir(const string &filePath) {
    size_t pos = filePath.find_last_of('/');
    if (pos == string::npos) return true;
    string dir = filePath.substr(0, pos);
    string cur;
    for (size_t i = 0; i < dir.size(); i++) {
        cur.push_back(dir[i]);
        if (dir[i] == '/') {
            mkdir(cur.substr(0, cur.size()-1).c_str(), 0755);
        }
    }
    mkdir(dir.c_str(), 0755);
    return true;
}

/* ════════════════════════════════════════════════════════════════
   Strategy A: Pre-buffered
   Single zip_open on main thread, all data read into RAM,
   32 threads write to disk — zero zip_open in workers.
   Best for: many small files (>2000 entries).
   ════════════════════════════════════════════════════════════════ */

struct BufferedJob {
    string   destPath;
    mode_t   unixMode;
    bool     isSymlink;
    string   symlinkTarget;
    void    *data;
    size_t   dataLen;
    bool     ok;
};

static void *BufferedWriteWorker(void *arg) {
    BufferedJob *job = (BufferedJob *)arg;
    job->ok = true;

    if (job->isSymlink) {
        unlink(job->destPath.c_str());
        if (symlink(job->symlinkTarget.c_str(), job->destPath.c_str()) != 0) {
            job->ok = false;
        }
        return NULL;
    }

    int fd = open(job->destPath.c_str(), O_WRONLY | O_CREAT | O_TRUNC,
                  job->unixMode ? (job->unixMode & 0777) : 0644);
    if (fd < 0) {
        job->ok = false;
        return NULL;
    }

    if (job->data && job->dataLen > 0) {
        size_t written = 0;
        const char *buf = (const char *)job->data;
        while (written < job->dataLen) {
            ssize_t w = write(fd, buf + written, job->dataLen - written);
            if (w < 0) {
                close(fd);
                job->ok = false;
                return NULL;
            }
            written += w;
        }
    }

    close(fd);

    if (job->unixMode != 0) {
        chmod(job->destPath.c_str(), job->unixMode & 0777);
    }

    return NULL;
}

static bool ExtractBuffered(zip_t *za, const char *zipPath, const string &destBase) {
    zip_uint64_t count = (zip_uint64_t)zip_get_num_entries(za, 0);

    // Pass 1: create all directories
    for (zip_uint64_t i = 0; i < count; i++) {
        const char *name = zip_get_name(za, i, 0);
        if (!name) continue;
        string n(name);
        if (n.empty()) continue;
        if (n.back() == '/') {
            MakeDirs(destBase + "/" + n);
            continue;
        }
        EnsureParentDir(destBase + "/" + n);
    }

    // Pass 2: read all file data into RAM on main thread
    vector<BufferedJob> jobs;
    jobs.reserve(count);

    for (zip_uint64_t i = 0; i < count; i++) {
        const char *name = zip_get_name(za, i, 0);
        if (!name) continue;
        string n(name);
        if (n.empty() || n.back() == '/') continue;

        BufferedJob job;
        job.destPath  = destBase + "/" + n;
        job.isSymlink = false;
        job.unixMode  = 0;
        job.data      = NULL;
        job.dataLen   = 0;
        job.ok        = true;

        zip_uint8_t opsys;
        zip_uint32_t attr;
        zip_file_get_external_attributes(za, i, 0, &opsys, &attr);
        mode_t mode = (opsys == ZIP_OPSYS_UNIX) ? ((attr >> 16) & 0xFFFF) : 0;
        job.unixMode = mode;

        if (S_ISLNK(mode)) {
            job.isSymlink = true;
            zip_file_t *zf = zip_fopen_index(za, i, 0);
            if (zf) {
                char target[4096] = {0};
                zip_int64_t nr = zip_fread(zf, target, sizeof(target) - 1);
                if (nr > 0) job.symlinkTarget = string(target, nr);
                zip_fclose(zf);
            }
            jobs.push_back(job);
            continue;
        }

        zip_stat_t zst;
        zip_stat_index(za, i, 0, &zst);
        zip_uint64_t fileSize = (zst.valid & ZIP_STAT_SIZE) ? zst.size : 0;

        if (fileSize > 0) {
            void *buf = malloc(fileSize);
            if (!buf) {
                job.ok = false;
                jobs.push_back(job);
                continue;
            }

            zip_file_t *zf = zip_fopen_index(za, i, 0);
            if (!zf) {
                free(buf);
                job.ok = false;
                jobs.push_back(job);
                continue;
            }

            zip_uint64_t totalRead = 0;
            while (totalRead < fileSize) {
                zip_int64_t nr = zip_fread(zf, (char*)buf + totalRead,
                                           fileSize - totalRead);
                if (nr <= 0) break;
                totalRead += (zip_uint64_t)nr;
            }
            zip_fclose(zf);

            job.data    = buf;
            job.dataLen = (size_t)totalRead;
        }

        jobs.push_back(job);
    }

    // Close zip before spawning threads
    zip_close(za);

    // Pass 3: parallel disk write
    size_t total = jobs.size();
    size_t pos   = 0;
    vector<pthread_t> threads(MAX_THREADS);

    while (pos < total) {
        size_t batch = std::min(MAX_THREADS, total - pos);
        for (size_t t = 0; t < batch; t++) {
            pthread_create(&threads[t], NULL, BufferedWriteWorker, &jobs[pos + t]);
        }
        for (size_t t = 0; t < batch; t++) {
            pthread_join(threads[t], NULL);
        }
        pos += batch;
    }

    // Free buffers
    bool allOk = true;
    for (auto &j : jobs) {
        if (j.data) { free(j.data); j.data = NULL; }
        if (!j.ok) allOk = false;
    }

    return allOk;
}

/* ════════════════════════════════════════════════════════════════
   Strategy B: Per-thread zip_open
   Each worker opens its own zip handle — better for few large files
   where pre-buffering all data into RAM is slower than parallel
   decompression.
   Best for: few large files (<=2000 entries).
   ════════════════════════════════════════════════════════════════ */

struct PerThreadJob {
    const char  *zipPath;
    zip_uint64_t index;
    string       destPath;
    bool         isSymlink;
    string       symlinkTarget;
    mode_t       unixMode;
    bool         ok;
};

static void *PerThreadWorker(void *arg) {
    PerThreadJob *job = (PerThreadJob *)arg;
    job->ok = true;

    if (job->isSymlink) {
        unlink(job->destPath.c_str());
        if (symlink(job->symlinkTarget.c_str(), job->destPath.c_str()) != 0) {
            job->ok = false;
        }
        return NULL;
    }

    EnsureParentDir(job->destPath);

    int err = 0;
    zip_t *za = zip_open(job->zipPath, ZIP_RDONLY, &err);
    if (!za) { job->ok = false; return NULL; }

    zip_file_t *zf = zip_fopen_index(za, job->index, 0);
    if (!zf) { zip_close(za); job->ok = false; return NULL; }

    int fd = open(job->destPath.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        zip_fclose(zf);
        zip_close(za);
        job->ok = false;
        return NULL;
    }

    char buf[65536];
    zip_int64_t n;
    while ((n = zip_fread(zf, buf, sizeof(buf))) > 0) {
        ssize_t written = 0;
        while (written < (ssize_t)n) {
            ssize_t w = write(fd, buf + written, n - written);
            if (w < 0) {
                close(fd);
                zip_fclose(zf);
                zip_close(za);
                job->ok = false;
                return NULL;
            }
            written += w;
        }
    }

    close(fd);
    zip_fclose(zf);
    zip_close(za);

    if (job->unixMode != 0) {
        chmod(job->destPath.c_str(), job->unixMode & 0777);
    }

    return NULL;
}

static bool ExtractPerThread(zip_t *za, const char *zipPath, const string &destBase) {
    zip_uint64_t count = (zip_uint64_t)zip_get_num_entries(za, 0);

    // Pass 1: directories
    for (zip_uint64_t i = 0; i < count; i++) {
        const char *name = zip_get_name(za, i, 0);
        if (!name) continue;
        string n(name);
        if (n.empty()) continue;
        if (n.back() == '/') {
            MakeDirs(destBase + "/" + n);
            continue;
        }
        EnsureParentDir(destBase + "/" + n);
    }

    // Pass 2: build job list on main thread
    vector<PerThreadJob> jobs;
    jobs.reserve(count);

    for (zip_uint64_t i = 0; i < count; i++) {
        const char *name = zip_get_name(za, i, 0);
        if (!name) continue;
        string n(name);
        if (n.empty() || n.back() == '/') continue;

        PerThreadJob job;
        job.zipPath   = zipPath;
        job.index     = i;
        job.destPath  = destBase + "/" + n;
        job.isSymlink = false;
        job.unixMode  = 0;
        job.ok        = true;

        zip_uint8_t opsys;
        zip_uint32_t attr;
        zip_file_get_external_attributes(za, i, 0, &opsys, &attr);
        mode_t mode = (opsys == ZIP_OPSYS_UNIX) ? ((attr >> 16) & 0xFFFF) : 0;
        job.unixMode = mode;

        if (S_ISLNK(mode)) {
            job.isSymlink = true;
            zip_file_t *zf = zip_fopen_index(za, i, 0);
            if (zf) {
                char target[4096] = {0};
                zip_int64_t nr = zip_fread(zf, target, sizeof(target) - 1);
                if (nr > 0) job.symlinkTarget = string(target, nr);
                zip_fclose(zf);
            }
        }

        jobs.push_back(job);
    }

    // Close main handle before spawning threads
    zip_close(za);

    // Pass 3: parallel extract
    size_t total = jobs.size();
    size_t pos   = 0;
    vector<pthread_t> threads(MAX_THREADS);

    while (pos < total) {
        size_t batch = std::min(MAX_THREADS, total - pos);
        for (size_t t = 0; t < batch; t++) {
            pthread_create(&threads[t], NULL, PerThreadWorker, &jobs[pos + t]);
        }
        for (size_t t = 0; t < batch; t++) {
            pthread_join(threads[t], NULL);
        }
        pos += batch;
    }

    bool allOk = true;
    for (auto &j : jobs) {
        if (!j.ok) { allOk = false; break; }
    }

    return allOk;
}

/* ════════════════════════════════════════════════════════════════
   Zip::Extract — hybrid dispatcher
   ════════════════════════════════════════════════════════════════ */
namespace Zip {

bool Extract(const char* zipPath, const char* destDir) {
    if (!zipPath || !destDir) return false;

    mkdir(destDir, 0755);

    int err = 0;
    zip_t *za = zip_open(zipPath, ZIP_RDONLY, &err);
    if (!za) {
        ZLog::PrintV(">>> [Archive] libzip open failed: %d\n", err);
        return false;
    }

    zip_uint64_t fileCount = (zip_uint64_t)zip_get_num_entries(za, 0);
    string destBase(destDir);

    if (fileCount > PREBUFFER_THRESHOLD) {
        // Many small files — pre-buffer all into RAM, parallel write
        // za is closed inside ExtractBuffered before threads spawn
        ZLog::PrintV(">>> [Archive] Extract strategy: pre-buffer (%llu entries)\n",
                     (unsigned long long)fileCount);
        return ExtractBuffered(za, zipPath, destBase);
    } else {
        // Few large files — per-thread zip_open, parallel decompress+write
        // za is closed inside ExtractPerThread before threads spawn
        ZLog::PrintV(">>> [Archive] Extract strategy: per-thread (%llu entries)\n",
                     (unsigned long long)fileCount);
        return ExtractPerThread(za, zipPath, destBase);
    }
}

/* ════════════════════════════════════════════════════════════════
   Zip::Archive — libzip-based STORE/compress
   ════════════════════════════════════════════════════════════════ */
bool Archive(const char* sourceDir, const char* zipPath, int level) {
    if (!sourceDir || !zipPath) return false;

    unlink(zipPath);

    int err = 0;
    zip_t *za = zip_open(zipPath, ZIP_CREATE | ZIP_TRUNCATE, &err);
    if (!za) {
        ZLog::PrintV(">>> [Archive] libzip create failed: %d\n", err);
        return false;
    }

    // Collect all files
    struct FileEntry {
        string fullPath;
        string zipName;
        bool   isDir;
    };

    vector<FileEntry> files;
    // Inline collect
    std::function<void(const string&, const string&)> collect =
        [&](const string &baseDir, const string &relPath) {
        string scanDir = relPath.empty() ? baseDir : baseDir + "/" + relPath;
        DIR *dir = opendir(scanDir.c_str());
        if (!dir) return;
        struct dirent *ent;
        while ((ent = readdir(dir)) != NULL) {
            if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
            string name(ent->d_name);
            string rel  = relPath.empty() ? name : relPath + "/" + name;
            string full = baseDir + "/" + rel;
            struct stat st;
            if (lstat(full.c_str(), &st) != 0) continue;
            if (S_ISDIR(st.st_mode)) {
                FileEntry fe; fe.fullPath = full; fe.zipName = rel + "/"; fe.isDir = true;
                files.push_back(fe);
                collect(baseDir, rel);
            } else {
                FileEntry fe; fe.fullPath = full; fe.zipName = rel; fe.isDir = false;
                files.push_back(fe);
            }
        }
        closedir(dir);
    };
    collect(string(sourceDir), "");

    for (auto &fe : files) {
        if (fe.isDir) {
            zip_dir_add(za, fe.zipName.c_str(), ZIP_FL_ENC_UTF_8);
            continue;
        }

        struct stat lst;
        if (lstat(fe.fullPath.c_str(), &lst) != 0) continue;

        if (S_ISLNK(lst.st_mode)) {
            char target[4096] = {0};
            ssize_t len = readlink(fe.fullPath.c_str(), target, sizeof(target) - 1);
            if (len < 0) continue;
            string tgt(target, len);
            zip_source_t *src = zip_source_buffer(za, strdup(tgt.c_str()), tgt.size(), 1);
            if (!src) continue;
            zip_int64_t idx = zip_file_add(za, fe.zipName.c_str(), src,
                                           ZIP_FL_ENC_UTF_8 | ZIP_FL_OVERWRITE);
            if (idx >= 0) {
                zip_uint32_t attr = (zip_uint32_t)(S_IFLNK | 0755) << 16;
                zip_file_set_external_attributes(za, idx, 0, ZIP_OPSYS_UNIX, attr);
                zip_set_file_compression(za, idx, ZIP_CM_STORE, 0);
            }
            continue;
        }

        zip_source_t *src = zip_source_file(za, fe.fullPath.c_str(), 0, -1);
        if (!src) continue;

        zip_int64_t idx = zip_file_add(za, fe.zipName.c_str(), src,
                                       ZIP_FL_ENC_UTF_8 | ZIP_FL_OVERWRITE);
        if (idx < 0) { zip_source_free(src); continue; }

        if (level == 0) {
            zip_set_file_compression(za, idx, ZIP_CM_STORE, 0);
        } else {
            zip_set_file_compression(za, idx, ZIP_CM_DEFLATE, level);
        }

        mode_t mode = lst.st_mode & 0xFFFF;
        zip_file_set_external_attributes(za, idx, 0, ZIP_OPSYS_UNIX,
                                         (zip_uint32_t)mode << 16);
    }

    if (zip_close(za) < 0) {
        ZLog::Print(">>> [Archive] libzip close/write failed\n");
        return false;
    }

    return true;
}

/* ════════════════════════════════════════════════════════════════
   Zip::SmartArchive — copy original + freshen modified entries
   ════════════════════════════════════════════════════════════════ */
bool SmartArchive(const char* sourceDir, const char* zipPath,
                  const char* originalZip, int level) {
    if (!sourceDir || !zipPath) return false;

    if (!originalZip || !originalZip[0]) {
        return Archive(sourceDir, zipPath, level);
    }

    struct stat st;
    if (stat(originalZip, &st) != 0) {
        return Archive(sourceDir, zipPath, level);
    }

    // Step 1: Copy original IPA to output path (1MB chunks)
    {
        FILE *src = fopen(originalZip, "rb");
        if (!src) return Archive(sourceDir, zipPath, level);
        FILE *dst = fopen(zipPath, "wb");
        if (!dst) { fclose(src); return Archive(sourceDir, zipPath, level); }
        char buf[1 << 20];
        size_t n;
        while ((n = fread(buf, 1, sizeof(buf), src)) > 0) fwrite(buf, 1, n, dst);
        fclose(src);
        fclose(dst);
    }

    // Step 2: Open copy for modification
    int err = 0;
    zip_t *za = zip_open(zipPath, 0, &err);
    if (!za) {
        ZLog::PrintV(">>> [SmartArchive] libzip open failed: %d, falling back\n", err);
        return Archive(sourceDir, zipPath, level);
    }

    // Collect files
    struct FileEntry { string fullPath; string zipName; bool isDir; };
    vector<FileEntry> files;
    std::function<void(const string&, const string&)> collect =
        [&](const string &baseDir, const string &relPath) {
        string scanDir = relPath.empty() ? baseDir : baseDir + "/" + relPath;
        DIR *dir = opendir(scanDir.c_str());
        if (!dir) return;
        struct dirent *ent;
        while ((ent = readdir(dir)) != NULL) {
            if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
            string name(ent->d_name);
            string rel  = relPath.empty() ? name : relPath + "/" + name;
            string full = baseDir + "/" + rel;
            struct stat fst;
            if (lstat(full.c_str(), &fst) != 0) continue;
            if (S_ISDIR(fst.st_mode)) {
                FileEntry fe; fe.fullPath = full; fe.zipName = rel + "/"; fe.isDir = true;
                files.push_back(fe);
                collect(baseDir, rel);
            } else {
                FileEntry fe; fe.fullPath = full; fe.zipName = rel; fe.isDir = false;
                files.push_back(fe);
            }
        }
        closedir(dir);
    };
    collect(string(sourceDir), "");

    int updated = 0;

    for (auto &fe : files) {
        if (fe.isDir) continue;

        struct stat fst;
        if (lstat(fe.fullPath.c_str(), &fst) != 0) continue;

        zip_int64_t idx = zip_name_locate(za, fe.zipName.c_str(), ZIP_FL_ENC_UTF_8);

        bool needsUpdate = false;
        if (idx < 0) {
            needsUpdate = true;
        } else {
            zip_stat_t zst;
            zip_stat_index(za, idx, 0, &zst);
            if (fst.st_mtime > (time_t)zst.mtime) needsUpdate = true;
        }

        if (!needsUpdate) continue;

        if (S_ISLNK(fst.st_mode)) {
            char target[4096] = {0};
            ssize_t len = readlink(fe.fullPath.c_str(), target, sizeof(target) - 1);
            if (len < 0) continue;
            string tgt(target, len);
            zip_source_t *src = zip_source_buffer(za, strdup(tgt.c_str()), tgt.size(), 1);
            if (!src) continue;
            zip_int64_t newIdx;
            if (idx < 0) {
                newIdx = zip_file_add(za, fe.zipName.c_str(), src,
                                      ZIP_FL_ENC_UTF_8 | ZIP_FL_OVERWRITE);
            } else {
                zip_file_replace(za, idx, src, ZIP_FL_ENC_UTF_8);
                newIdx = idx;
            }
            if (newIdx >= 0) {
                zip_uint32_t attr = (zip_uint32_t)(S_IFLNK | 0755) << 16;
                zip_file_set_external_attributes(za, newIdx, 0, ZIP_OPSYS_UNIX, attr);
                zip_set_file_compression(za, newIdx, ZIP_CM_STORE, 0);
            }
            updated++;
            continue;
        }

        zip_source_t *src = zip_source_file(za, fe.fullPath.c_str(), 0, -1);
        if (!src) continue;

        if (idx < 0) {
            zip_int64_t newIdx = zip_file_add(za, fe.zipName.c_str(), src,
                                              ZIP_FL_ENC_UTF_8 | ZIP_FL_OVERWRITE);
            if (newIdx >= 0) {
                zip_set_file_compression(za, newIdx, ZIP_CM_STORE, 0);
                mode_t mode = fst.st_mode & 0xFFFF;
                zip_file_set_external_attributes(za, newIdx, 0, ZIP_OPSYS_UNIX,
                                                 (zip_uint32_t)mode << 16);
            }
        } else {
            zip_file_replace(za, idx, src, ZIP_FL_ENC_UTF_8);
            zip_set_file_compression(za, idx, ZIP_CM_STORE, 0);
            mode_t mode = fst.st_mode & 0xFFFF;
            zip_file_set_external_attributes(za, idx, 0, ZIP_OPSYS_UNIX,
                                             (zip_uint32_t)mode << 16);
        }
        updated++;
    }

    ZLog::PrintV(">>> [SmartArchive] Updated %d entries in archive\n", updated);

    if (zip_close(za) < 0) {
        ZLog::Print(">>> [SmartArchive] libzip close failed, falling back\n");
        return Archive(sourceDir, zipPath, level);
    }

    return true;
}

} // namespace Zip