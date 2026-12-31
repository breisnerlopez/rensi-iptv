// libmpv de mentira: guarda propiedades y sirve una cola de eventos preparada.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct { int id, error; uint64_t u; void *data; } ev;
typedef struct { const char *name; int format; void *data; } prop;
typedef struct { const char *prefix, *level, *text; int l; } logm;
typedef struct { int reason, error; } endf;
static char last_name[256], last_value[4096];
static int step, destroyed;
int mpv_lavc_set_java_vm(void *vm) { return vm ? 0 : -1; }
void *mpv_create(void) { step = 0; return (void *)0x1234567890; }
int mpv_initialize(void *h) { return h == (void *)0x1234567890 ? 0 : -9; }
void mpv_terminate_destroy(void *h) { (void)h; destroyed++; }
static int set(const char *n, const char *v) {
    if (!strcmp(n, "mala")) return -8;
    snprintf(last_name, sizeof last_name, "%s", n);
    snprintf(last_value, sizeof last_value, "%s", v);
    return 0;
}
int mpv_set_option_string(void *h, const char *n, const char *v) { (void)h; return set(n, v); }
int mpv_set_property_string(void *h, const char *n, const char *v) { (void)h; return set(n, v); }
char *mpv_get_property_string(void *h, const char *n) {
    (void)h;
    if (!strcmp(n, "roto")) return strdup("\xff\xfe\x80z");  // no es UTF-8
    if (!strcmp(n, "destruidos")) { char b[8]; sprintf(b, "%d", destroyed); return strdup(b); }
    return strcmp(n, last_name) ? NULL : strdup(last_value);
}
int mpv_command(void *h, const char **a) {
    (void)h; int n = 0; while (a[n]) n++;
    set("orden", a[n - 1]); return n;
}
int mpv_observe_property(void *h, uint64_t u, const char *n, int f) { (void)h; (void)u; (void)n; return f == 1 ? 0 : -1; }
int mpv_request_log_messages(void *h, const char *l) { (void)h; return strcmp(l, "v") && strcmp(l, "warn") ? -4 : 0; }
void mpv_free(void *p) { free(p); }
ev *mpv_wait_event(void *h, double t) {
    static ev e; static logm l; static prop p; static endf f; static char *s; static char big[5000];
    (void)h; (void)t; memset(&e, 0, sizeof e);
    switch (step++) {
        case 0: memset(big, 'x', sizeof big - 1); l = (logm){"vd", "warn", big, 30}; e.id = 2; e.data = &l; break;
        case 1: s = "mediacodec"; p = (prop){"hwdec-current", 1, &s}; e.id = 22; e.data = &p; break;
        case 2: p = (prop){"hwdec-current", 0, NULL}; e.id = 22; e.data = &p; break;
        case 3: f = (endf){4, -13}; e.id = 7; e.data = &f; break;
        case 4: e.id = 8; break;
        default: break;
    }
    return &e;
}
