/* leak.h: the interface between one bug's trigger (leak.c) and the Demos
 * built on it: dump.c and kaslr_slide.c on the command line, or the app in
 * app/, which embeds kaslr_slide.c. Those are the same in every report;
 * leak.c is the only file that is about this bug.
 */
#ifndef LEAK_H
#define LEAK_H

#include <stddef.h>
#include <sys/types.h>

/* The trigger's own arguments, for the usage line, e.g. "<dir on an MS-DOS volume>". */
extern const char *leak_usage;

/* What one leak_once() is, in the report's words, e.g. "fork read". */
extern const char *leak_unit;

/* The report step that leak_once() is, so the dump's output lines carry it. */
extern int leak_step;

/* Size of the buffer handed to leak_once(). leak_setup() may change it. */
extern size_t leak_cap;

/* Offset of buf[0] within its 16 KiB kernel page: 0 when the leaked bytes
 * start on a page boundary, 4 when they start 4 bytes into one. A wrong value
 * does not fail loudly; the slide vote just never agrees. */
extern size_t leak_kpage_off;

/* Set up the trigger; argv holds only the trigger's arguments. Print the
 * report's setup steps here. 0 on success, otherwise the exit code. */
int leak_setup(int argc, char **argv);

/* Run the trigger once into buf (leak_cap bytes, zeroed by the caller).
 * Returns the number of bytes it put there, -1 if this attempt missed and
 * should be retried, -2 if retrying cannot help. */
ssize_t leak_once(unsigned char *buf);

/* 1 if buf[off] is a byte the target could legitimately hold (the fill
 * pattern, a zero), 0 if it can only have come from somewhere else. */
int leak_expected(const unsigned char *buf, size_t off);

/* Undo leak_setup(): stop background threads, remove what it created, and
 * reset any state leak_once() keeps, since the iOS app can run again in the
 * same process. */
void leak_teardown(void);

#endif

