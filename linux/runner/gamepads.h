#ifndef RUNNER_GAMEPADS_H_
#define RUNNER_GAMEPADS_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

typedef struct _VyseGamepads VyseGamepads;

VyseGamepads* vyse_gamepads_new(FlBinaryMessenger* messenger, GtkWindow* window);

void vyse_gamepads_free(VyseGamepads* gamepads);

#endif
