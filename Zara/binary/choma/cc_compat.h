/* CommonCrypto → OpenSSL compatibility */
#ifndef CC_COMPAT_H
#define CC_COMPAT_H

#include <openssl/sha.h>
#include <stdint.h>

typedef unsigned int CC_LONG;

#define CC_SHA1_DIGEST_LENGTH   SHA_DIGEST_LENGTH
#define CC_SHA256_DIGEST_LENGTH SHA256_DIGEST_LENGTH
#define CC_SHA384_DIGEST_LENGTH SHA384_DIGEST_LENGTH
#define CC_SHA512_DIGEST_LENGTH SHA512_DIGEST_LENGTH

static inline unsigned char *CC_SHA1(const void *data, CC_LONG len, unsigned char *md) {
    return SHA1((const unsigned char *)data, len, md);
}

static inline unsigned char *CC_SHA256(const void *data, CC_LONG len, unsigned char *md) {
    return SHA256((const unsigned char *)data, len, md);
}

static inline unsigned char *CC_SHA384(const void *data, CC_LONG len, unsigned char *md) {
    return SHA384((const unsigned char *)data, len, md);
}

static inline unsigned char *CC_SHA512(const void *data, CC_LONG len, unsigned char *md) {
    return SHA512((const unsigned char *)data, len, md);
}

#endif /* CC_COMPAT_H */
