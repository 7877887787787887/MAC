#ifndef CODEX_OPENSSL_SHA_COMPAT_H
#define CODEX_OPENSSL_SHA_COMPAT_H
#include <CommonCrypto/CommonDigest.h>
typedef CC_SHA1_CTX SHA_CTX;
#define SHA1_Init CC_SHA1_Init
#define SHA1_Update CC_SHA1_Update
#define SHA1_Final CC_SHA1_Final
#endif
