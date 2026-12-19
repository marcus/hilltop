// The hilltop command, linked into the app. Arguments, input and output are exactly the command's own.
#ifndef HILLTOP_COMMAND_H
#define HILLTOP_COMMAND_H
#include <stdint.h>

// One line of output, without its newline. A length of -1 says the command has ended and nothing more will come.
typedef void (*hilltop_line)(void *context, const void *bytes, long length);

#ifndef HILLTOP_COMMAND_EXPORTS
// Runs one command and returns what it printed. Free the result.
void *hilltop_run(char **argv, int argc, void *input, long input_length, long *length);
// Tells every hilltop_run in progress to stop waiting for the network. Each still returns, very soon.
void hilltop_give_up(void);
// Runs a command that keeps printing. Lines come one at a time, on any thread.
uintptr_t hilltop_listen(char **argv, int argc, hilltop_line line, void *context);
// Ends it, and returns once it has let go of the profile. Call once for each listener, never from `line`.
void hilltop_stop(uintptr_t listener);
#endif
#endif
