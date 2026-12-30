/* The part of libbsdhop-gpu.dylib that is made for bsdhop. It gives virglrenderer
 * the OpenGL of macOS. All functions have to be called from the same thread,
 * because OpenGL ties a context to a thread. */
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <stdio.h>
#include <virglrenderer.h>

#define EXPORT __attribute__((visibility("default")))

static CGLPixelFormatObj format;
/* Never destroyed. The other contexts share their objects with it. */
static CGLContextObj base;
static void (*report)(const char *);

static void fence_done(void *cookie, uint32_t fence) {}

static virgl_renderer_gl_context create_context(void *cookie, int index, struct virgl_renderer_gl_ctx_param *wanted) {
    CGLContextObj context = NULL;
    /* virglrenderer asks for lower versions until it gets one. */
    if (wanted->major_ver * 10 + wanted->minor_ver > 41) return NULL;
    CGLCreateContext(format, wanted->shared ? CGLGetCurrentContext() : base, &context);
    return context;
}

static void destroy_context(void *cookie, virgl_renderer_gl_context context) {
    if (CGLGetCurrentContext() == context) CGLSetCurrentContext(NULL);
    CGLDestroyContext(context);
}

static int use_context(void *cookie, int index, virgl_renderer_gl_context context) {
    return CGLSetCurrentContext(context) == kCGLNoError ? 0 : -1;
}

static struct virgl_renderer_callbacks callbacks = {
    .version = 1,
    .write_fence = fence_done,
    .create_gl_context = create_context,
    .destroy_gl_context = destroy_context,
    .make_current = use_context,
};

static void log_message(enum virgl_log_level_flags level, const char *message, void *data) {
    if (level >= VIRGL_LOG_LEVEL_WARNING) report(message);
}

/* Returns the name of the graphics processor, or NULL if it cannot be used. */
EXPORT const char *bsdhop_gpu_start(void (*log)(const char *)) {
    CGLPixelFormatAttribute wanted[] = {
        kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core, kCGLPFAAccelerated, 0};
    GLint count;
    report = log;
    if (CGLChoosePixelFormat(wanted, &format, &count) != kCGLNoError || !format) return NULL;
    if (CGLCreateContext(format, NULL, &base) != kCGLNoError) return NULL;
    virgl_set_log_callback(log_message, NULL, NULL);
    if (virgl_renderer_init(&callbacks, 0, &callbacks) != 0) return NULL;
    virgl_renderer_force_ctx_0();
    return (const char *)glGetString(GL_RENDERER);
}

/* Waits until the graphics processor has done everything. */
EXPORT void bsdhop_gpu_finish(void) { glFinish(); }
