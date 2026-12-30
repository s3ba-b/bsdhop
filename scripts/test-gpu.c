/* Runs in a FreeBSD system, for scripts/test-gpu.sh. Draws a red triangle in front of
 * a blue one through Mesa, without a window, and counts the pixels. Prints one line
 * about OpenGL and one for each way of drawing. With the argument "pci", it checks
 * /dev/pci instead. */
#define GL_GLEXT_PROTOTYPES
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GL/gl.h>
#include <GL/glext.h>
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/pciio.h>
#include <sys/sysctl.h>
#include <fcntl.h>
#include <gbm.h>
#include <stdio.h>
#include <string.h>

enum { SIZE = 256 };

static int check_pci(void) {
    struct pci_conf cards[1];
    struct pci_conf_io list = {.match_buf_len = sizeof cards, .matches = cards};
    int level = -1, lower = -1;
    int for_reading = open("/dev/pci", O_RDONLY);
    int for_writing = open("/dev/pci", O_RDWR);
    int listed = ioctl(for_reading, PCIOCGETCONF, &list);
    int lowered = sysctlbyname("kern.securelevel", NULL, NULL, &lower, sizeof lower);
    size_t size = sizeof level;
    sysctlbyname("kern.securelevel", &level, &size, NULL, 0);
    printf("read %s, write %s, level %d %s\n", listed ? "no" : "yes", for_writing < 0 ? "no" : "yes", level,
        lowered ? "stays" : "changed");
    return 0;
}

static GLuint shader(GLenum kind, const char *text) {
    GLuint shader = glCreateShader(kind);
    glShaderSource(shader, 1, &text, NULL);
    glCompileShader(shader);
    return shader;
}

/* The picture and its depth, in a new framebuffer. */
static GLuint framebuffer(int samples, int with_texture) {
    GLuint frame, picture, depth;
    glGenFramebuffers(1, &frame);
    glBindFramebuffer(GL_FRAMEBUFFER, frame);
    if (with_texture) {
        glGenTextures(1, &picture);
        glBindTexture(GL_TEXTURE_2D_MULTISAMPLE, picture);
        glTexImage2DMultisample(GL_TEXTURE_2D_MULTISAMPLE, samples, GL_RGBA8, SIZE, SIZE, GL_TRUE);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D_MULTISAMPLE, picture, 0);
    } else {
        glGenRenderbuffers(1, &picture);
        glBindRenderbuffer(GL_RENDERBUFFER, picture);
        glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, GL_RGBA8, SIZE, SIZE);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, picture);
    }
    glGenRenderbuffers(1, &depth);
    glBindRenderbuffer(GL_RENDERBUFFER, depth);
    glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, GL_DEPTH24_STENCIL8, SIZE, SIZE);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, depth);
    return frame;
}

static void draw(const char *name, GLuint source, GLuint target, GLint color) {
    static unsigned char pixels[SIZE * SIZE][4];
    int red = 0, blue = 0, mixed = 0, other = 0;
    glBindFramebuffer(GL_FRAMEBUFFER, source);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    glUniform4f(color, 1, 0, 0, 1);
    glDrawArrays(GL_TRIANGLES, 0, 3);
    glUniform4f(color, 0, 0, 1, 1);
    glDrawArrays(GL_TRIANGLES, 3, 3);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, target);
    glBlitFramebuffer(0, 0, SIZE, SIZE, 0, 0, SIZE, SIZE, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_FRAMEBUFFER, target);
    glReadPixels(0, 0, SIZE, SIZE, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
    for (int i = 0; i < SIZE * SIZE; i++) {
        int r = pixels[i][0], g = pixels[i][1], b = pixels[i][2];
        if (r == 255 && !g && !b) red++;
        else if (!r && !g && b == 255) blue++;
        else if (!g && r + b > 250 && r + b < 260) mixed++;
        else other++;
    }
    /* The red triangle covers 32 % of the picture. */
    printf("%s: error %x, red %s, mixed %s, other %d\n", name, glGetError(),
        red > SIZE * SIZE * .31 && red < SIZE * SIZE * .33 ? "right" : "wrong", mixed > 200 ? "yes" : mixed ? "few" : "no", other);
}

int main(int count, char **arguments) {
    if (count > 1 && !strcmp(arguments[1], "pci")) return check_pci();
    int card = open("/dev/dri/renderD128", O_RDWR);
    if (card < 0) { perror("/dev/dri/renderD128"); return 1; }
    EGLDisplay display = eglGetPlatformDisplay(EGL_PLATFORM_GBM_KHR, gbm_create_device(card), NULL);
    EGLint version[] = {EGL_CONTEXT_MAJOR_VERSION, 4, EGL_CONTEXT_MINOR_VERSION, 1, EGL_NONE};
    if (!eglInitialize(display, NULL, NULL) || !eglBindAPI(EGL_OPENGL_API)) { puts("no EGL"); return 1; }
    EGLContext context = eglCreateContext(display, EGL_NO_CONFIG_KHR, EGL_NO_CONTEXT, version);
    if (!context || !eglMakeCurrent(display, NULL, NULL, context)) { puts("no OpenGL 4.1"); return 1; }
    GLint samples;
    glGetIntegerv(GL_MAX_SAMPLES, &samples);
    printf("%s, OpenGL %.3s, %d samples\n", glGetString(GL_RENDERER), glGetString(GL_VERSION), samples);

    GLuint program = glCreateProgram(), array, buffer, target;
    glAttachShader(program, shader(GL_VERTEX_SHADER,
        "#version 410\nlayout(location = 0) in vec3 place; void main() { gl_Position = vec4(place, 1); }"));
    glAttachShader(program, shader(GL_FRAGMENT_SHADER,
        "#version 410\nout vec4 result; uniform vec4 color; void main() { result = color; }"));
    glLinkProgram(program);
    glUseProgram(program);
    float corners[] = {-.8f, -.8f, 0, .8f, -.8f, 0, 0, .8f, 0, -1, -1, .5f, 3, -1, .5f, -1, 3, .5f};
    glGenVertexArrays(1, &array);
    glBindVertexArray(array);
    glGenBuffers(1, &buffer);
    glBindBuffer(GL_ARRAY_BUFFER, buffer);
    glBufferData(GL_ARRAY_BUFFER, sizeof corners, corners, GL_STATIC_DRAW);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, NULL);
    glViewport(0, 0, SIZE, SIZE);
    glEnable(GL_DEPTH_TEST);

    GLint color = glGetUniformLocation(program, "color");
    target = framebuffer(0, 0);
    draw("no smoothing", framebuffer(0, 0), target, color);
    draw("4 samples", framebuffer(4, 0), target, color);
    draw("4 samples in a texture", framebuffer(4, 1), target, color);
    return 0;
}
