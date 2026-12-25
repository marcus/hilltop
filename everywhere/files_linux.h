#include <gtk/gtk.h>

void files_take_and_give(GtkWidget* window);
void files_paste(guint id, gboolean pictures);
void files_copy(const char* path, const void* png, gsize length);
void files_drag(guint id, const char* picture, const char* name);
void files_dropped_here(gpointer task, char* path);
