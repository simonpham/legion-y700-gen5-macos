// gl-cost [KIND...]: what a draw costs the processor. Twelve frames of 500 draws for each kind, 1200 corners each; the best frame counts.
// Kinds: triangles, flat, index, strip, lines, points, quads (OpenGL 2.1, Metal has none). In the rig nothing is drawn, so this is the renderer's and our driver's part alone.
#define GL_SILENCE_DEPRECATION 1
#define GL_DO_NOT_WARN_IF_MULTI_GL_VERSION_HEADERS_INCLUDED 1
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl.h>
#include <OpenGL/gl3.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

enum { kDraws = 500, kFrames = 12, kCorners = 1200 };

static GLuint program(const char *vertex, const char *fragment) {
    const GLuint p = glCreateProgram();
    const char *text[2] = {vertex, fragment};
    for (int i = 0; i < 2; ++i) {
        const GLuint s = glCreateShader(i ? GL_FRAGMENT_SHADER : GL_VERTEX_SHADER);
        glShaderSource(s, 1, &text[i], NULL);
        glCompileShader(s);
        glAttachShader(p, s);
    }
    glBindAttribLocation(p, 0, "at");
    glLinkProgram(p);
    glUseProgram(p);
    return p;
}

static void cost(const char *kind) {
    const bool old = !strcmp(kind, "quads"), index = !strcmp(kind, "index");
    const GLenum shape = !strcmp(kind, "strip") ? GL_TRIANGLE_STRIP : !strcmp(kind, "lines") ? GL_LINES : !strcmp(kind, "points") ? GL_POINTS : old ? GL_QUADS : GL_TRIANGLES;
    const CGLPixelFormatAttribute want[] = {kCGLPFAAccelerated, kCGLPFAOpenGLProfile, old ? kCGLOGLPVersion_Legacy : kCGLOGLPVersion_GL4_Core, 0};
    CGLPixelFormatObj format = NULL;
    CGLContextObj gl = NULL;
    GLint n = 0;
    CGLChoosePixelFormat(want, &format, &n);
    if (!format || CGLCreateContext(format, NULL, &gl) != kCGLNoError) { printf("%-10s no context\n", kind); return; }
    CGLSetCurrentContext(gl);
    GLuint texture, target, arrays, corners, order;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, 256, 256, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glGenFramebuffers(1, &target);
    glBindFramebuffer(GL_FRAMEBUFFER, target);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
    glViewport(0, 0, 256, 256);
    if (!old) { glGenVertexArrays(1, &arrays); glBindVertexArray(arrays); }
    const GLuint p = old ? program("#version 120\nattribute vec3 at; uniform vec4 by; varying vec4 c; void main() { c = vec4(at, 1); gl_Position = vec4(at + by.xyz, 1); }",
                                   "#version 120\nvarying vec4 c; void main() { gl_FragColor = c; }")
        : !strcmp(kind, "flat") ? program("#version 410 core\nin vec3 at; uniform vec4 by; flat out vec4 c; void main() { c = vec4(at, 1); gl_Position = vec4(at + by.xyz, 1); }",
                                          "#version 410 core\nflat in vec4 c; layout(location = 0) out vec4 o; void main() { o = c; }")
                                : program("#version 410 core\nin vec3 at; uniform vec4 by; out vec4 c; void main() { c = vec4(at, 1); gl_Position = vec4(at + by.xyz, 1); }",
                                          "#version 410 core\nin vec4 c; layout(location = 0) out vec4 o; void main() { o = c; }");
    static float at[3 * kCorners];
    static unsigned short number[kCorners];
    for (int i = 0; i < 3 * kCorners; ++i) at[i] = (float)(i * 37 % 100) / 50 - 1;
    for (int i = 0; i < kCorners; ++i) number[i] = (unsigned short)(i * 7 % kCorners);
    glGenBuffers(1, &corners);
    glBindBuffer(GL_ARRAY_BUFFER, corners);
    glBufferData(GL_ARRAY_BUFFER, sizeof at, at, GL_STATIC_DRAW);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, NULL);
    glGenBuffers(1, &order);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, order);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, sizeof number, number, GL_STATIC_DRAW);
    const GLint by = glGetUniformLocation(p, "by");
    double best = 1;
    for (int frame = 0; frame < kFrames; ++frame) {
        const unsigned long long start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
        glClear(GL_COLOR_BUFFER_BIT);
        for (int i = 0; i < kDraws; ++i) {
            glUniform4f(by, (float)i * 0.001f, 0, 0, 0);
            if (index) glDrawElements(shape, kCorners, GL_UNSIGNED_SHORT, NULL);
            else glDrawArrays(shape, 0, kCorners);
        }
        glFlush();
        const double took = (double)(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9;
        if (took < best) best = took;
        glFinish();
    }
    printf("%-10s %6.2f us of processor per draw%s\n", kind, best / kDraws * 1e6, glGetError() ? ", AN OPENGL ERROR" : "");
    CGLSetCurrentContext(NULL);
    CGLDestroyContext(gl);
    CGLDestroyPixelFormat(format);
}

int main(int argc, char **argv) {
    static const char *const all[] = {"triangles", "flat", "index", "strip", "lines", "points", "quads"};
    if (argc > 1) for (int i = 1; i < argc; ++i) cost(argv[i]);
    else for (size_t i = 0; i < sizeof all / sizeof *all; ++i) cost(all[i]);
}
