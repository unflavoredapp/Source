#pragma once
#include <stddef.h>
#include <stdint.h>

/// Extract every safe entry under `dest_dir`.
/// Never follows or creates symlinks; stages into a temp dir and promotes only on success.
/// Enforces entry-count, per-file, total-expanded, and compression-ratio caps.
int zip_extract_all(const char *zip_path, const char *dest_dir, char *err, size_t errlen);

/// Pack `src_dir` into an IPA/zip at `zip_path`.
/// Writes a sibling temp file and renames into place only after a full successful write.
int zip_create_from_dir(const char *src_dir, const char *zip_path, char *err, size_t errlen);

/// Test/diagnostic knobs (0 = use built-in defaults). Not ABI-stable.
void zipio_set_limits(uint64_t max_entries,
                      uint64_t max_file_bytes,
                      uint64_t max_total_bytes,
                      uint64_t max_ratio);
