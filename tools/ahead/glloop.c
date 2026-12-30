// tools/ahead/glloop: gameloop.mm for OpenGL. One thread calculates for some ms, then draws a picture into a framebuffer of its own in one or more flushed parts, and never has more
// than three pictures under way (fences). Does the thread get stuck in glFlush while the chip could already work on the next picture?
// glloop [SECONDS]      Build: clang -O1 -arch arm64e -mmacosx-version-min=26.0 -framework OpenGL glloop.c -o glloop
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static GLuint shader(GLenum kind, const char *text) { GLuint s = glCreateShader(kind); glShaderSource(s, 1, &text, NULL); glCompileShader(s); GLint ok; glGetShaderiv(s, GL_COMPILE_STATUS, &ok); if (!ok) { char l[500]; glGetShaderInfoLog(s, 500, NULL, l); puts(l); exit(1); } return s; }
int main(int argc, char **argv) {
    const double seconds = argc > 1 ? atof(argv[1]) : 2;
    const CGLPixelFormatAttribute want[] = {kCGLPFAAccelerated, kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core, 0}; CGLPixelFormatObj f; GLint n; CGLContextObj c;
    if (CGLChoosePixelFormat(want, &f, &n) || !f || CGLCreateContext(f, NULL, &c)) { puts("no context"); return 1; } CGLSetCurrentContext(c); printf("%s\n", glGetString(GL_RENDERER));
    GLuint p = glCreateProgram(); glAttachShader(p, shader(GL_VERTEX_SHADER, "#version 410\nvoid main() { gl_Position = vec4(float(gl_VertexID == 1) * 4.0 - 1.0, float(gl_VertexID == 2) * 4.0 - 1.0, 0, 1); }"));
    glAttachShader(p, shader(GL_FRAGMENT_SHADER, "#version 410\nuniform int n; out vec4 o; void main() { float v = gl_FragCoord.x; for (int k = 0; k < n; ++k) v = v * 0.999 + 0.5; o = vec4(fract(v)); }")); glLinkProgram(p); glUseProgram(p);
    GLuint a, t, b, q; glGenVertexArrays(1, &a); glBindVertexArray(a); glGenTextures(1, &t); glBindTexture(GL_TEXTURE_2D, t); glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, 512, 512, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL); glGenFramebuffers(1, &b); glBindFramebuffer(GL_FRAMEBUFFER, b);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t, 0); glViewport(0, 0, 512, 512); const GLint loc = glGetUniformLocation(p, "n"); (void)q;
    double per = 0; for (int i = 0; i < 12; ++i) { const double from = now(); glUniform1i(loc, 4000); glDrawArrays(GL_TRIANGLES, 0, 3); glFinish(); per = (now() - from - 0.4) / 4000; } if (per <= 0) per = 1e-4;
    const struct { const char *name; double cpu; int parts; double gpu; } kinds[] = {{"8 ms processor, 1 x 8 ms graphics", 8, 1, 8}, {"8 ms processor, 5 x 1.6 ms graphics", 8, 5, 1.6}, {"12 ms processor, 3 x 1 ms graphics", 12, 3, 1}, {"4 ms processor, 10 x 1.2 ms graphics", 4, 10, 1.2}};
    for (int k = 0; k < 4; ++k) { GLsync under[3] = {0}; int pictures = 0; double stood = 0; const double from = now();
        while (now() - from < seconds * 1e3) { GLsync *s = &under[pictures % 3]; if (*s) { glClientWaitSync(*s, GL_SYNC_FLUSH_COMMANDS_BIT, 5000000000ull); glDeleteSync(*s); } const double until = now() + kinds[k].cpu; while (now() < until) {}
            const double in = now(); for (int i = 0; i < kinds[k].parts; ++i) { glUniform1i(loc, (int)(kinds[k].gpu / per)); glDrawArrays(GL_TRIANGLES, 0, 3); if (i + 1 == kinds[k].parts) *s = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0); glFlush(); } stood += now() - in; ++pictures; }
        const double took = now() - from; glFinish(); printf("OpenGL, %-38s %5.1f pictures a second, %5.2f ms a picture for drawing and glFlush\n", kinds[k].name, pictures * 1e3 / took, stood / pictures); }
    return 0;
}
