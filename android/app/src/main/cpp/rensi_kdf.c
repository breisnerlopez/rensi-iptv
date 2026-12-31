// PBKDF2-HMAC-SHA256 de un bloque (32 bytes), para la contraseña de las copias.
//
// Por qué en C y no con `javax.crypto`: «PBKDF2WithHmacSHA256» no existe en
// Android 7 (minSdk 24) y recibe caracteres, no los bytes UTF-8 con los que ya
// están cifradas las copias. Con `Mac`, cada vuelta cruzaría dos veces a nativo.
// En Dart, una TV de 32 bits tarda unos 10 s en las 200.000 vueltas de siempre.
//
// Los dos estados de la clave se calculan una vez: cada vuelta son dos
// compresiones. Se contrasta con vectores publicados y con las otras dos
// implementaciones en `test/services/backup/backup_kdf_test.dart`.
#include <stdint.h>
#include <string.h>

static const uint32_t K[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};

static const uint32_t START[8] = {
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
};

#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))

// Las variables no se mueven: rotan sus nombres.
#define ROUND(a, b, c, d, e, f, g, h, i)                                        \
    do {                                                                        \
        uint32_t t = h + (ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25)) +                \
                     (g ^ (e & (f ^ g))) + K[i] + w[(i) & 15];                  \
        d += t;                                                                 \
        h = t + (ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22)) + ((a & b) | (c & (a | b))); \
    } while (0)

#define NEXT(i)                                                                 \
    w[(i) & 15] += (ROR(w[((i) + 1) & 15], 7) ^ ROR(w[((i) + 1) & 15], 18) ^    \
                    (w[((i) + 1) & 15] >> 3)) +                                 \
                   w[((i) + 9) & 15] +                                          \
                   (ROR(w[((i) + 14) & 15], 17) ^ ROR(w[((i) + 14) & 15], 19) ^ \
                    (w[((i) + 14) & 15] >> 10))

#define EIGHT(i)                        \
    ROUND(a, b, c, d, e, f, g, h, i);   \
    ROUND(h, a, b, c, d, e, f, g, i + 1); \
    ROUND(g, h, a, b, c, d, e, f, i + 2); \
    ROUND(f, g, h, a, b, c, d, e, i + 3); \
    ROUND(e, f, g, h, a, b, c, d, i + 4); \
    ROUND(d, e, f, g, h, a, b, c, i + 5); \
    ROUND(c, d, e, f, g, h, a, b, i + 6); \
    ROUND(b, c, d, e, f, g, h, a, i + 7)

static void compress(uint32_t state[8], const uint32_t block[16]) {
    uint32_t w[16];
    memcpy(w, block, sizeof w);
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
    EIGHT(0);
    EIGHT(8);
    for (int i = 16; i < 64; i += 8) {
        NEXT(i); NEXT(i + 1); NEXT(i + 2); NEXT(i + 3);
        NEXT(i + 4); NEXT(i + 5); NEXT(i + 6); NEXT(i + 7);
        EIGHT(i);
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d;
    state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

typedef struct {
    uint32_t state[8];
    uint8_t buf[64];
    uint64_t total;
} sha256;

static void flush_block(sha256 *s) {
    uint32_t words[16];
    for (int i = 0; i < 16; i++) {
        const uint8_t *p = s->buf + i * 4;
        words[i] = (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
    }
    compress(s->state, words);
}

static void update(sha256 *s, const uint8_t *data, uint32_t len) {
    for (uint32_t i = 0; i < len; i++) {
        s->buf[s->total++ & 63] = data[i];
        if ((s->total & 63) == 0) flush_block(s);
    }
}

static void finish(sha256 *s) {
    static const uint8_t zero = 0, mark = 0x80;
    const uint64_t bits = s->total * 8;
    update(s, &mark, 1);
    while ((s->total & 63) != 56) update(s, &zero, 1);
    uint8_t length[8];
    for (int i = 0; i < 8; i++) length[i] = (uint8_t)(bits >> (56 - 8 * i));
    update(s, length, 8);
}

// Estado tras el bloque de la clave con el relleno de HMAC.
static void keyed(uint32_t state[8], const uint8_t key[64], uint8_t pad) {
    sha256 s = {.total = 0};
    memcpy(s.state, START, sizeof START);
    uint8_t block[64];
    for (int i = 0; i < 64; i++) block[i] = key[i] ^ pad;
    update(&s, block, 64);
    memcpy(state, s.state, sizeof s.state);
}

static void put_words(uint8_t *out, const uint32_t state[8]) {
    for (int i = 0; i < 32; i++) out[i] = (uint8_t)(state[i / 4] >> (24 - 8 * (i % 4)));
}

__attribute__((visibility("default")))
void rensi_pbkdf2_sha256(const uint8_t *password, uint32_t password_len,
                         const uint8_t *salt, uint32_t salt_len,
                         uint32_t iterations, uint8_t *out32) {
    uint8_t key[64] = {0};
    if (password_len > 64) {
        sha256 s = {.total = 0};
        memcpy(s.state, START, sizeof START);
        update(&s, password, password_len);
        finish(&s);
        put_words(key, s.state);
    } else if (password_len > 0) {
        memcpy(key, password, password_len);
    }
    uint32_t inner[8], outer[8];
    keyed(inner, key, 0x36);
    keyed(outer, key, 0x5c);

    static const uint8_t first[4] = {0, 0, 0, 1};
    sha256 s = {.total = 64};
    memcpy(s.state, inner, sizeof inner);
    update(&s, salt, salt_len);
    update(&s, first, 4);
    finish(&s);

    // Un resumen es siempre el segundo bloque de su mensaje: 64 + 32 bytes.
    uint32_t block[16] = {[8] = 0x80000000u, [15] = 96 * 8};
    uint32_t state[8], result[8];
    memcpy(block, s.state, sizeof state);
    memcpy(state, outer, sizeof state);
    compress(state, block);
    memcpy(result, state, sizeof state);
    for (uint32_t i = 1; i < iterations; i++) {
        memcpy(block, state, sizeof state);
        memcpy(state, inner, sizeof state);
        compress(state, block);
        memcpy(block, state, sizeof state);
        memcpy(state, outer, sizeof state);
        compress(state, block);
        for (int j = 0; j < 8; j++) result[j] ^= state[j];
    }
    put_words(out32, result);
}
