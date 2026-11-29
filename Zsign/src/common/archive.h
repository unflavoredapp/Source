#pragma once
#ifndef ARCHIVE_H
#define ARCHIVE_H

#include <string>

namespace Zip {
    // Extract ZIP to directory using libzip (no subprocess)
    bool Extract(const char* zipPath, const char* destDir);

    // Archive directory to ZIP using libzip (no subprocess)
    bool Archive(const char* sourceDir, const char* zipPath, int level = 0);

    // SmartArchive: copy original ZIP, freshen only modified files
    // Falls back to Archive() if originalZip is NULL or missing
    bool SmartArchive(const char* sourceDir, const char* zipPath,
                      const char* originalZip, int level = 0);
}

#endif /* ARCHIVE_H */