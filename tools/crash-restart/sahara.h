/* Ends Qualcomm's crash-dump mode (USB 05c6:900E) by its own restart command. Nothing is read from the tablet's memory and nothing is written to its storage.
 * Sahara, version 2, all words little-endian: the tablet greets (HELLO), we answer in the same mode, it offers the table of its memory (which we do not
 * fetch), we send RESET. Commands as in bkerler/edl, edlclient/Library/sahara_defs.py. */
#ifndef CRASH_RESTART_SAHARA_H
#define CRASH_RESTART_SAHARA_H
#include <stdint.h>
#include <stdio.h>
#include <string.h>

enum {S_HELLO = 1, S_HELLO_ANSWER = 2, S_END = 4, S_RESET = 7, S_RESET_ANSWER = 8, S_MEMORY = 9, S_MEMORY_64 = 0x10};
enum {S_CRASH_DUMP = 2};                                        /* the mode in the greeting; 0 is the one that takes programs (EDL) */

/* How many bytes came or went, or less than 0. */
struct s_io { int (*read)(void *self, void *data, int most); int (*write)(void *self, const void *data, int bytes); void *self; };

/* 0: the restart was asked for and confirmed. 1: only looked, it is the crash-dump mode. Else what was not as expected; nothing is sent after that. */
static int s_restart(const struct s_io *io, int really, char *text, unsigned most)
{
    uint32_t in[64];
    int got = io->read(io->self, in, sizeof in);
    if (got < 24 || in[0] != S_HELLO || in[1] != (uint32_t)got) { snprintf(text, most, "no greeting (%d bytes, first word %x)", got, got >= 4 ? in[0] : 0); return -1; }
    const uint32_t version = in[2], mode = in[5];
    if (mode != S_CRASH_DUMP) { snprintf(text, most, "this is mode %u, not the crash-dump mode: left alone", mode); return -2; }
    if (!really) { snprintf(text, most, "the crash-dump mode, Sahara version %u", version); return 1; }
    const uint32_t answer[12] = {S_HELLO_ANSWER, sizeof answer, version, 1, 0, S_CRASH_DUMP};
    if (io->write(io->self, answer, sizeof answer) != (int)sizeof answer) { snprintf(text, most, "the answer to the greeting did not go out"); return -3; }
    got = io->read(io->self, in, sizeof in);
    if (got < 8 || (in[0] != S_MEMORY && in[0] != S_MEMORY_64)) { snprintf(text, most, "no offer of the memory (%d bytes, first word %x)", got, got >= 4 ? in[0] : 0); return -4; }
    const uint32_t reset[2] = {S_RESET, sizeof reset};
    if (io->write(io->self, reset, sizeof reset) != (int)sizeof reset) { snprintf(text, most, "the restart command did not go out"); return -5; }
    got = io->read(io->self, in, sizeof in);
    if (got < 8 || in[0] != S_RESET_ANSWER) { snprintf(text, most, "restart asked for, not confirmed (%d bytes)", got); return -6; }
    snprintf(text, most, "restart asked for and confirmed");
    return 0;
}
#endif
