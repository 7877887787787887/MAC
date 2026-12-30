#ifndef CODEX_OPENSSL_AES_COMPAT_H
#define CODEX_OPENSSL_AES_COMPAT_H
#include <stdint.h>
#include <string.h>
#include <CommonCrypto/CommonCryptor.h>
#define AES_ENCRYPT 1
#define AES_DECRYPT 0
typedef struct { unsigned char key[32]; int bits; } AES_KEY;
static inline int AES_set_encrypt_key(const unsigned char *userKey, const int bits, AES_KEY *key) {
    if (!userKey || !key || (bits != 128 && bits != 192 && bits != 256)) return -1;
    memset(key, 0, sizeof(*key)); memcpy(key->key, userKey, (size_t)bits / 8); key->bits = bits; return 0;
}
static inline int AES_set_decrypt_key(const unsigned char *userKey, const int bits, AES_KEY *key) {
    return AES_set_encrypt_key(userKey, bits, key);
}
static inline void AES_cbc_encrypt(const unsigned char *in, unsigned char *out, const size_t length,
                                   const AES_KEY *key, unsigned char *ivec, const int enc) {
    size_t moved = 0;
    CCCryptorStatus s = CCCrypt(enc == AES_ENCRYPT ? kCCEncrypt : kCCDecrypt, kCCAlgorithmAES128,
                                0, key->key, (size_t)key->bits / 8, ivec, in, length,
                                out, length, &moved);
    if (s != kCCSuccess || moved != length) memset(out, 0, length);
}
#endif
