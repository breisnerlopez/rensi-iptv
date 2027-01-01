// Solo en la app QA (`RENSI_QA` en CMake): hace que Flutter pierda DE VERDAD letras de
// su atlas, para ver si el remedio lo detecta y lo cura (docs/QA.md, `glyphs-lose`).
//
// Se pone entre libflutter y el controlador gráfico cambiando dos entradas de su tabla
// de enlaces (`dlsym` y `eglGetProcAddress`). Mientras dura la ventana, las copias hacia
// imágenes de un solo canal de 8 bits, que son los atlas de letras, no se ejecutan. El
// motor cree que se hicieron: es lo mismo que una copia perdida por falta de espera.
#include <android/log.h>
#include <dlfcn.h>
#include <elf.h>
#include <jni.h>
#include <link.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <vulkan/vulkan.h>

#define LOG(...) __android_log_print(ANDROID_LOG_INFO, "RENSI_QA_LETRAS", __VA_ARGS__)

static atomic_llong until_ms;  // 0: no se pierde nada
static atomic_int boot_ms;     // ventana que empieza con la primera copia
static atomic_int seen, lost;
static atomic_int vulkan;

static long long now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

/** Cuenta una copia hacia un atlas; cierto si toca perderla. */
static int lose(void) {
    atomic_fetch_add(&seen, 1);
    int boot = atomic_exchange(&boot_ms, 0);
    if (boot > 0) atomic_store(&until_ms, now_ms() + boot);
    if (now_ms() >= atomic_load(&until_ms)) return 0;
    atomic_fetch_add(&lost, 1);
    return 1;
}

// ── Vulkan ──────────────────────────────────────────────────────────────────

static PFN_vkGetInstanceProcAddr real_gipa;
static PFN_vkGetDeviceProcAddr real_gdpa;
static PFN_vkCreateImage real_create_image;
static PFN_vkCmdCopyBufferToImage real_copy_buffer;
static PFN_vkCmdCopyImage real_copy_image;

#define ATLASES 64
static _Atomic uint64_t atlases[ATLASES];
static atomic_uint next_atlas;

static int is_atlas(VkImage image) {
    for (int i = 0; i < ATLASES; i++) {
        if (atomic_load(&atlases[i]) == (uint64_t)image) return 1;
    }
    return 0;
}

static VKAPI_ATTR VkResult VKAPI_CALL my_create_image(
        VkDevice device, const VkImageCreateInfo *info, const VkAllocationCallbacks *alloc,
        VkImage *image) {
    VkResult result = real_create_image(device, info, alloc, image);
    if (result != VK_SUCCESS) return result;
    // Un identificador reciclado puede ser ahora otra cosa.
    for (int i = 0; i < ATLASES; i++) {
        uint64_t same = (uint64_t)*image;
        atomic_compare_exchange_strong(&atlases[i], &same, 0);
    }
    if (info->format == VK_FORMAT_R8_UNORM) {
        atomic_store(&atlases[atomic_fetch_add(&next_atlas, 1) % ATLASES], (uint64_t)*image);
    }
    return result;
}

static VKAPI_ATTR void VKAPI_CALL my_copy_buffer(
        VkCommandBuffer cmd, VkBuffer from, VkImage to, VkImageLayout layout, uint32_t n,
        const VkBufferImageCopy *regions) {
    if (is_atlas(to) && lose()) return;
    real_copy_buffer(cmd, from, to, layout, n, regions);
}

static VKAPI_ATTR void VKAPI_CALL my_copy_image(
        VkCommandBuffer cmd, VkImage from, VkImageLayout from_layout, VkImage to,
        VkImageLayout to_layout, uint32_t n, const VkImageCopy *regions) {
    if (is_atlas(to) && lose()) return;
    real_copy_image(cmd, from, from_layout, to, to_layout, n, regions);
}

static PFN_vkVoidFunction swap(const char *name, PFN_vkVoidFunction real);

static VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL my_gdpa(VkDevice device, const char *name) {
    return swap(name, real_gdpa(device, name));
}

static VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL my_gipa(VkInstance instance, const char *name) {
    return swap(name, real_gipa(instance, name));
}

static PFN_vkVoidFunction swap(const char *name, PFN_vkVoidFunction real) {
    if (!real) return real;
#define SWAP(symbol, slot, mine) \
    if (!strcmp(name, symbol)) { slot = (void *)real; return (PFN_vkVoidFunction)mine; }
    SWAP("vkGetDeviceProcAddr", real_gdpa, my_gdpa)
    SWAP("vkGetInstanceProcAddr", real_gipa, my_gipa)
    SWAP("vkCreateImage", real_create_image, my_create_image)
    SWAP("vkCmdCopyBufferToImage", real_copy_buffer, my_copy_buffer)
    SWAP("vkCmdCopyImage", real_copy_image, my_copy_image)
#undef SWAP
    return real;
}

// ── OpenGL ES (emuladores y aparatos sin Vulkan) ────────────────────────────

typedef void (*sub_image)(unsigned, int, int, int, int, int, unsigned, unsigned, const void *);
static sub_image real_sub_image;

static void my_sub_image(unsigned target, int level, int x, int y, int w, int h,
                         unsigned format, unsigned type, const void *data) {
    // GL_RED o GL_ALPHA
    if ((format == 0x1903 || format == 0x1906) && lose()) return;
    real_sub_image(target, level, x, y, w, h, format, type, data);
}

// ── Enganche ────────────────────────────────────────────────────────────────

static void *my_dlsym(void *handle, const char *name) {
    void *real = dlsym(handle, name);
    if (!real || strcmp(name, "vkGetInstanceProcAddr")) return real;
    atomic_store(&vulkan, 1);
    real_gipa = (PFN_vkGetInstanceProcAddr)real;
    return (void *)my_gipa;
}

static void *(*real_egl_proc)(const char *);
static void *my_egl_proc(const char *name) {
    void *real = real_egl_proc(name);
    if (!real || strcmp(name, "glTexSubImage2D")) return real;
    atomic_store(&vulkan, 0);
    real_sub_image = (sub_image)real;
    return (void *)my_sub_image;
}

#if defined(__LP64__)
typedef ElfW(Rela) Reloc;
#define SYMBOL(info) ELF64_R_SYM(info)
#else
typedef ElfW(Rel) Reloc;
#define SYMBOL(info) ELF32_R_SYM(info)
#endif

static int patch(void **slot, void *value) {
    uintptr_t page = (uintptr_t)sysconf(_SC_PAGESIZE);
    void *start = (void *)((uintptr_t)slot & ~(page - 1));
    if (mprotect(start, page, PROT_READ | PROT_WRITE)) return 0;
    *slot = value;
    mprotect(start, page, PROT_READ);
    return 1;
}

static int visit(struct dl_phdr_info *lib, size_t size, void *done) {
    (void)size;
    if (!lib->dlpi_name || !strstr(lib->dlpi_name, "libflutter.so")) return 0;
    const ElfW(Dyn) *dyn = NULL;
    for (int i = 0; i < lib->dlpi_phnum; i++) {
        if (lib->dlpi_phdr[i].p_type == PT_DYNAMIC) {
            dyn = (const void *)(lib->dlpi_addr + lib->dlpi_phdr[i].p_vaddr);
        }
    }
    const Reloc *jumps = NULL;
    const ElfW(Sym) *symbols = NULL;
    const char *names = NULL;
    size_t bytes = 0;
    for (; dyn && dyn->d_tag != DT_NULL; dyn++) {
        const void *at = (const void *)(lib->dlpi_addr + dyn->d_un.d_ptr);
        if (dyn->d_tag == DT_JMPREL) jumps = at;
        if (dyn->d_tag == DT_SYMTAB) symbols = at;
        if (dyn->d_tag == DT_STRTAB) names = at;
        if (dyn->d_tag == DT_PLTRELSZ) bytes = dyn->d_un.d_val;
    }
    if (!jumps || !symbols || !names) return 1;
    for (size_t i = 0; i < bytes / sizeof(Reloc); i++) {
        const char *name = names + symbols[SYMBOL(jumps[i].r_info)].st_name;
        void **slot = (void **)(lib->dlpi_addr + jumps[i].r_offset);
        if (!strcmp(name, "dlsym")) {
            *(int *)done += patch(slot, (void *)my_dlsym);
        } else if (!strcmp(name, "eglGetProcAddress")) {
            real_egl_proc = (void *(*)(const char *))*slot;
            *(int *)done += patch(slot, (void *)my_egl_proc);
        }
    }
    return 1;
}

/** Con libflutter ya cargada y antes de que arranque el motor. */
JNIEXPORT jboolean JNICALL
Java_info_breisner_rensi_iptv_QaGlyphLoss_hook(JNIEnv *env, jobject self, jint boot) {
    (void)env; (void)self;
    int done = 0;
    atomic_store(&boot_ms, boot);
    dl_iterate_phdr(visit, &done);
    LOG("enganche=%d al_arrancar=%d", done, boot);
    return done == 2;
}

JNIEXPORT void JNICALL
Java_info_breisner_rensi_iptv_QaGlyphLoss_arm(JNIEnv *env, jobject self, jint ms) {
    (void)env; (void)self;
    atomic_store(&seen, 0);
    atomic_store(&lost, 0);
    atomic_store(&until_ms, now_ms() + ms);
}

/** Copias vistas, perdidas y si van por Vulkan. */
JNIEXPORT jintArray JNICALL
Java_info_breisner_rensi_iptv_QaGlyphLoss_counts(JNIEnv *env, jobject self) {
    (void)self;
    jint values[3] = {atomic_load(&seen), atomic_load(&lost), atomic_load(&vulkan)};
    jintArray out = (*env)->NewIntArray(env, 3);
    if (out) (*env)->SetIntArrayRegion(env, out, 0, 3, values);
    return out;
}
