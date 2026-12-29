/* cc -Wall -Wextra -fsanitize=address,undefined -o t test.c && ./t      a tablet that answers as the protocol says, and others that do not */
#include <stdlib.h>
#include "sahara.h"
#define CHECK(x) do { if (!(x)) { printf("line %d: %s\n", __LINE__, #x); exit(1); } } while (0)
struct tablet { uint32_t mode, offer; int state, writes, silent, restarts; };      /* silent: answers no more from this state on */
static int put(void *data, const uint32_t *words, int bytes, int most) { CHECK(bytes <= most); memcpy(data, words, (size_t)bytes); return bytes; }
static int t_read(void *self, void *data, int most)
{
    struct tablet *t = self;
    if (t->silent == t->state + 1) return -107;
    if (t->state == 0) { const uint32_t w[12] = {1, 48, 2, 1, 1024, t->mode}; t->state = 1; return put(data, w, 48, most); }
    if (t->state == 2) { const uint32_t w[6] = {t->offer, t->offer == 0x10 ? 24 : 16, 0x81c0000, 0, 640, 0}; t->state = 3; return put(data, w, (int)w[1], most); }
    if (t->state == 4) { const uint32_t w[2] = {8, 8}; t->state = 5; ++t->restarts; return put(data, w, 8, most); }
    return -107;
}
static int t_write(void *self, const void *data, int bytes)
{
    struct tablet *t = self;
    const uint32_t *w = data;
    ++t->writes;
    if (t->state == 1) { CHECK(bytes == 48 && w[0] == 2 && w[1] == 48 && w[2] == 2 && w[3] == 1 && !w[4] && w[5] == 2 && !w[6] && !w[11]); t->state = 2; }
    else if (t->state == 3) { CHECK(bytes == 8 && w[0] == 7 && w[1] == 8); t->state = 4; }
    else CHECK(!"written out of turn");
    return bytes;
}
static int run(struct tablet *t, int really) { char text[160]; const struct s_io io = {t_read, t_write, t}; const int r = s_restart(&io, really, text, sizeof text); CHECK(text[0]); return r; }
int main(void)
{
    { struct tablet t = {.mode = 2, .offer = 0x10}; CHECK(run(&t, 1) == 0 && t.restarts == 1 && t.writes == 2); }
    { struct tablet t = {.mode = 2, .offer = 9}; CHECK(run(&t, 1) == 0 && t.restarts == 1); }
    { struct tablet t = {.mode = 2, .offer = 0x10}; CHECK(run(&t, 0) == 1 && !t.writes); }
    for (uint32_t mode = 0; mode < 5; ++mode) if (mode != 2) { struct tablet t = {.mode = mode, .offer = 0x10}; CHECK(run(&t, 1) == -2 && !t.writes); }   /* EDL and the others: not a word */
    { struct tablet t = {.mode = 2, .offer = 3}; CHECK(run(&t, 1) == -4 && t.writes == 1 && !t.restarts); }                       /* it asks for a program: nothing more */
    { struct tablet t = {.mode = 2, .offer = 0x10, .silent = 1}; CHECK(run(&t, 1) == -1 && !t.writes); }
    { struct tablet t = {.mode = 2, .offer = 0x10, .silent = 3}; CHECK(run(&t, 1) == -4 && t.writes == 1); }
    { struct tablet t = {.mode = 2, .offer = 0x10, .silent = 5}; CHECK(run(&t, 1) == -6 && t.writes == 2); }
    puts("ok");
    return 0;
}
