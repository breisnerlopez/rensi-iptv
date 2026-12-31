// Puente mínimo entre Kotlin y la libmpv que empaqueta media_kit.
//
// Por qué existe: cuando Android destruye la Surface del vídeo (INICIO, reposo),
// mpv tiene que haberla soltado ANTES de que `surfaceDestroyed` vuelva. Dart no
// puede hacerlo a tiempo, porque su hilo de interfaz es el mismo hilo principal
// que está atendiendo `surfaceDestroyed`. Desde aquí se habla con mpv sin Dart
// (la API de cliente de mpv es segura entre hilos).
//
// libmpv se resuelve con dlopen/dlsym: el proyecto no trae sus cabeceras, así
// que las pocas estructuras que hacen falta se declaran abajo (client.h de mpv,
// API 2.x, estable).
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct { int event_id; int error; uint64_t reply_userdata; void *data; } mpv_event;
typedef struct { const char *name; int format; void *data; } mpv_event_property;
typedef struct { const char *prefix; const char *level; const char *text; int log_level; } mpv_event_log_message;
typedef struct { int reason; int error; } mpv_event_end_file;
enum { EV_LOG = 2, EV_END_FILE = 7, EV_PROPERTY = 22, FORMAT_STRING = 1 };

static struct {
    void *(*create)(void);
    int (*initialize)(void *);
    void (*terminate_destroy)(void *);
    int (*set_option_string)(void *, const char *, const char *);
    int (*set_property_string)(void *, const char *, const char *);
    char *(*get_property_string)(void *, const char *);
    int (*command)(void *, const char **);
    int (*observe_property)(void *, uint64_t, const char *, int);
    int (*request_log_messages)(void *, const char *);
    mpv_event *(*wait_event)(void *, double);
    void (*free_)(void *);
    int (*set_java_vm)(void *);
    int ok;
} mpv;

static pthread_once_t once = PTHREAD_ONCE_INIT;
static JavaVM *vm;

static void load_mpv(void) {
    void *lib = dlopen("libmpv.so", RTLD_NOW);
    if (!lib) return;
#define SYM(field, name) *(void **)(&mpv.field) = dlsym(lib, name)
    SYM(create, "mpv_create");
    SYM(initialize, "mpv_initialize");
    SYM(terminate_destroy, "mpv_terminate_destroy");
    SYM(set_option_string, "mpv_set_option_string");
    SYM(set_property_string, "mpv_set_property_string");
    SYM(get_property_string, "mpv_get_property_string");
    SYM(command, "mpv_command");
    SYM(observe_property, "mpv_observe_property");
    SYM(request_log_messages, "mpv_request_log_messages");
    SYM(wait_event, "mpv_wait_event");
    SYM(free_, "mpv_free");
    SYM(set_java_vm, "mpv_lavc_set_java_vm");
#undef SYM
    mpv.ok = mpv.create && mpv.initialize && mpv.terminate_destroy && mpv.set_option_string &&
             mpv.set_property_string && mpv.get_property_string && mpv.command &&
             mpv.observe_property && mpv.request_log_messages && mpv.wait_event && mpv.free_;
}

static int ready(void) {
    pthread_once(&once, load_mpv);
    return mpv.ok;
}

JNIEXPORT jint JNI_OnLoad(JavaVM *jvm, void *reserved) {
    (void)reserved;
    vm = jvm;
    return JNI_VERSION_1_6;
}

#define FN(ret, name) JNIEXPORT ret JNICALL Java_info_breisner_rensi_iptv_videoplane_MpvNativo_##name
#define H(x) ((void *)(intptr_t)(x))

// Bytes y no String: los textos de mpv pueden no ser UTF-8 válido y
// NewStringUTF abortaría el proceso.
static jbyteArray to_bytes(JNIEnv *env, const char *s) {
    if (!s) return NULL;
    jsize n = (jsize)strlen(s);
    jbyteArray a = (*env)->NewByteArray(env, n);
    if (a) (*env)->SetByteArrayRegion(env, a, 0, n, (const jbyte *)s);
    return a;
}

FN(jboolean, disponible)(JNIEnv *env, jobject self) {
    (void)env; (void)self;
    return ready() ? JNI_TRUE : JNI_FALSE;
}

FN(jlong, nuevaReferencia)(JNIEnv *env, jobject self, jobject surface) {
    (void)self;
    return (jlong)(intptr_t)(*env)->NewGlobalRef(env, surface);
}

FN(void, borrarReferencia)(JNIEnv *env, jobject self, jlong ref) {
    (void)self;
    if (ref) (*env)->DeleteGlobalRef(env, (jobject)(intptr_t)ref);
}

static jint set_string(JNIEnv *env, jlong handle, jstring name, jstring value,
                       int (*fn)(void *, const char *, const char *)) {
    const char *n = (*env)->GetStringUTFChars(env, name, NULL);
    const char *v = (*env)->GetStringUTFChars(env, value, NULL);
    jint r = (n && v) ? fn(H(handle), n, v) : -1;
    if (v) (*env)->ReleaseStringUTFChars(env, value, v);
    if (n) (*env)->ReleaseStringUTFChars(env, name, n);
    return r;
}

FN(jint, propiedad)(JNIEnv *env, jobject self, jlong handle, jstring name, jstring value) {
    (void)self;
    if (!handle || !ready()) return -1;
    return set_string(env, handle, name, value, mpv.set_property_string);
}

FN(jbyteArray, leer)(JNIEnv *env, jobject self, jlong handle, jstring name) {
    (void)self;
    if (!handle || !ready()) return NULL;
    const char *n = (*env)->GetStringUTFChars(env, name, NULL);
    if (!n) return NULL;
    char *v = mpv.get_property_string(H(handle), n);
    (*env)->ReleaseStringUTFChars(env, name, n);
    jbyteArray a = to_bytes(env, v);
    if (v) mpv.free_(v);
    return a;
}

// Nivel del registro que mpv manda a este cliente ("v", "error", "no"…).
FN(jint, registro)(JNIEnv *env, jobject self, jlong handle, jstring level) {
    (void)self;
    if (!handle || !ready()) return -1;
    const char *l = (*env)->GetStringUTFChars(env, level, NULL);
    if (!l) return -1;
    jint r = mpv.request_log_messages(H(handle), l);
    (*env)->ReleaseStringUTFChars(env, level, l);
    return r;
}

// ── Reproductor completo sin Dart (sonda S4a) ────────────────────────────────

FN(jlong, crear)(JNIEnv *env, jobject self) {
    (void)env; (void)self;
    if (!ready() || !mpv.set_java_vm) return 0;
    mpv.set_java_vm(vm);
    return (jlong)(intptr_t)mpv.create();
}

FN(jint, opcion)(JNIEnv *env, jobject self, jlong handle, jstring name, jstring value) {
    (void)self;
    if (!handle || !ready()) return -1;
    return set_string(env, handle, name, value, mpv.set_option_string);
}

FN(jint, inicializar)(JNIEnv *env, jobject self, jlong handle) {
    (void)env; (void)self;
    if (!handle || !ready()) return -1;
    mpv.request_log_messages(H(handle), "warn");
    return mpv.initialize(H(handle));
}

FN(jint, observar)(JNIEnv *env, jobject self, jlong handle, jstring name) {
    (void)self;
    if (!handle || !ready()) return -1;
    const char *n = (*env)->GetStringUTFChars(env, name, NULL);
    if (!n) return -1;
    jint r = mpv.observe_property(H(handle), 0, n, FORMAT_STRING);
    (*env)->ReleaseStringUTFChars(env, name, n);
    return r;
}

FN(jint, orden)(JNIEnv *env, jobject self, jlong handle, jobjectArray args) {
    (void)self;
    if (!handle || !ready()) return -1;
    const char *argv[17] = {0};
    jstring held[16] = {0};
    jsize n = (*env)->GetArrayLength(env, args);
    if (n > 16) return -1;
    for (jsize i = 0; i < n; i++) {
        held[i] = (jstring)(*env)->GetObjectArrayElement(env, args, i);
        argv[i] = (*env)->GetStringUTFChars(env, held[i], NULL);
    }
    jint r = mpv.command(H(handle), argv);
    for (jsize i = 0; i < n; i++) (*env)->ReleaseStringUTFChars(env, held[i], argv[i]);
    return r;
}

// Devuelve "id\x1fcampo1\x1fcampo2": LOG → prefijo, texto; PROPERTY → nombre,
// valor; END_FILE → motivo, error. Vacío (NULL) si no hubo evento.
FN(jbyteArray, esperar)(JNIEnv *env, jobject self, jlong handle, jdouble timeout) {
    (void)self;
    if (!handle || !ready()) return NULL;
    mpv_event *ev = mpv.wait_event(H(handle), timeout);
    if (!ev || ev->event_id == 0) return NULL;
    char buf[1024];
    if (ev->event_id == EV_LOG && ev->data) {
        mpv_event_log_message *m = ev->data;
        snprintf(buf, sizeof buf, "%d\x1f%s\x1f%s", ev->event_id, m->prefix, m->text);
    } else if (ev->event_id == EV_PROPERTY && ev->data) {
        mpv_event_property *p = ev->data;
        const char *v = p->format == FORMAT_STRING && p->data ? *(char **)p->data : "";
        snprintf(buf, sizeof buf, "%d\x1f%s\x1f%s", ev->event_id, p->name, v ? v : "");
    } else if (ev->event_id == EV_END_FILE && ev->data) {
        mpv_event_end_file *e = ev->data;
        snprintf(buf, sizeof buf, "%d\x1f%d\x1f%d", ev->event_id, e->reason, e->error);
    } else {
        snprintf(buf, sizeof buf, "%d\x1f\x1f", ev->event_id);
    }
    return to_bytes(env, buf);
}

FN(void, destruir)(JNIEnv *env, jobject self, jlong handle) {
    (void)env; (void)self;
    if (handle && ready()) mpv.terminate_destroy(H(handle));
}
