//go:build !server

// Files and pictures that come and go through the clipboard and by dragging.
// The page can't do this: it never learns where a file is, and it can't hand
// one over that has yet to arrive.
#include "files_linux.h"
#include "_cgo_export.h"

// MARK: What comes in

typedef struct { guint id; gboolean pictures; double x, y; GdkClipboard* board; GdkDrop* drop; } Coming;

// The files that are on this computer. Hilltop never fetches an address.
static void give_files(Coming* c, const GValue* value, char* picture) {
	GStrvBuilder* paths = g_strv_builder_new();
	if (value) for (GSList* f = gdk_file_list_get_files(g_value_get_boxed(value)); f; f = f->next) {
		char* path = g_file_get_path(f->data);
		if (path) g_strv_builder_take(paths, path);
	}
	if (picture) g_strv_builder_take(paths, picture);
	GStrv all = g_strv_builder_end(paths);
	filesCame(c->id, all, (int)g_strv_length(all), c->x, c->y);
	g_strfreev(all); g_strv_builder_unref(paths);
	if (c->drop) { gdk_drop_finish(c->drop, GDK_ACTION_COPY); g_object_unref(c->drop); }
	g_free(c);
}

static void got_picture(GObject* from, GAsyncResult* result, gpointer data) {
	Coming* c = data;
	const GValue* v = c->drop ? gdk_drop_read_value_finish(c->drop, result, NULL) : gdk_clipboard_read_value_finish(c->board, result, NULL);
	char* path = NULL;
	if (v && g_value_get_object(v)) {
		GBytes* png = gdk_texture_save_to_png_bytes(g_value_get_object(v));
		gsize n; gconstpointer b = g_bytes_get_data(png, &n);
		path = landed((void*)b, (int)n);
		g_bytes_unref(png);
	}
	give_files(c, NULL, path);
}
static void read_picture(Coming* c) {
	if (!c->pictures) { give_files(c, NULL, NULL); return; }
	GdkContentFormats* formats = c->drop ? gdk_drop_get_formats(c->drop) : gdk_clipboard_get_formats(c->board);
	GdkContentFormats* all = gdk_content_formats_union_deserialize_gtypes(gdk_content_formats_ref(formats));
	gboolean has = gdk_content_formats_contain_gtype(all, GDK_TYPE_TEXTURE);
	gdk_content_formats_unref(all);
	if (!has) give_files(c, NULL, NULL);
	else if (c->drop) gdk_drop_read_value_async(c->drop, GDK_TYPE_TEXTURE, G_PRIORITY_DEFAULT, NULL, got_picture, c);
	else gdk_clipboard_read_value_async(c->board, GDK_TYPE_TEXTURE, G_PRIORITY_DEFAULT, NULL, got_picture, c);
}
static void got_files(GObject* from, GAsyncResult* result, gpointer data) {
	Coming* c = data;
	const GValue* v = c->drop ? gdk_drop_read_value_finish(c->drop, result, NULL) : gdk_clipboard_read_value_finish(c->board, result, NULL);
	gboolean local = FALSE;
	if (v) for (GSList* f = gdk_file_list_get_files(g_value_get_boxed(v)); f && !local; f = f->next) local = g_file_peek_path(f->data) != NULL;
	if (local) give_files(c, v, NULL); else read_picture(c);
}
static void read_files(Coming* c) {
	GdkContentFormats* formats = c->drop ? gdk_drop_get_formats(c->drop) : gdk_clipboard_get_formats(c->board);
	GdkContentFormats* all = gdk_content_formats_union_deserialize_gtypes(gdk_content_formats_ref(formats));
	gboolean has = gdk_content_formats_contain_gtype(all, GDK_TYPE_FILE_LIST);
	gdk_content_formats_unref(all);
	if (!has) read_picture(c);
	else if (c->drop) gdk_drop_read_value_async(c->drop, GDK_TYPE_FILE_LIST, G_PRIORITY_DEFAULT, NULL, got_files, c);
	else gdk_clipboard_read_value_async(c->board, GDK_TYPE_FILE_LIST, G_PRIORITY_DEFAULT, NULL, got_files, c);
}

void files_paste(guint id, gboolean pictures) {
	Coming* c = g_new0(Coming, 1);
	c->id = id; c->pictures = pictures; c->board = gdk_display_get_clipboard(gdk_display_get_default());
	read_files(c);
}

// Words that are dragged stay the page's own. So does anything that began here.
static gboolean accepts(GtkDropTargetAsync* target, GdkDrop* drop, gpointer nothing) {
	if (gdk_drop_get_drag(drop)) return FALSE;
	GdkContentFormats* all = gdk_content_formats_union_deserialize_gtypes(gdk_content_formats_ref(gdk_drop_get_formats(drop)));
	gboolean takes = gdk_content_formats_contain_gtype(all, GDK_TYPE_FILE_LIST) || gdk_content_formats_contain_gtype(all, GDK_TYPE_TEXTURE);
	gdk_content_formats_unref(all);
	return takes;
}
static GdkDragAction over(GtkDropTargetAsync* target, GdkDrop* drop, double x, double y, gpointer nothing) { filesOver(1, x, y); return GDK_ACTION_COPY; }
static void left(GtkDropTargetAsync* target, GdkDrop* drop, gpointer nothing) { filesOver(0, 0, 0); }
static gboolean dropped(GtkDropTargetAsync* target, GdkDrop* drop, double x, double y, gpointer nothing) {
	Coming* c = g_new0(Coming, 1);
	c->drop = g_object_ref(drop); c->pictures = TRUE; c->x = x; c->y = y;
	read_files(c);
	return TRUE;
}

// MARK: What goes out

// A file that may still have to be fetched. Whoever it is dropped on waits.
typedef struct { GdkContentProvider parent; guint id; } Handed;
typedef struct { GdkContentProviderClass parent; } HandedClass;
G_DEFINE_TYPE(Handed, handed, GDK_TYPE_CONTENT_PROVIDER)

static GdkContentFormats* handed_formats(GdkContentProvider* p) {
	GdkContentFormats* all = gdk_content_formats_union_serialize_mime_types(gdk_content_formats_new_for_gtype(GDK_TYPE_FILE_LIST));
	gsize n; const char* const* types = gdk_content_formats_get_mime_types(all, &n);
	GdkContentFormats* out = gdk_content_formats_new((const char**)types, (guint)n);
	gdk_content_formats_unref(all);
	return out;
}
typedef struct { char* type; GOutputStream* to; } Wanted;
static void wanted_free(gpointer data) { Wanted* w = data; g_free(w->type); g_object_unref(w->to); g_free(w); }
static void handed_write(GdkContentProvider* p, const char* type, GOutputStream* to, int priority, GCancellable* cancel, GAsyncReadyCallback done, gpointer data) {
	GTask* task = g_task_new(p, cancel, done, data);
	Wanted* w = g_new0(Wanted, 1);
	w->type = g_strdup(type); w->to = g_object_ref(to);
	g_task_set_task_data(task, w, wanted_free);
	fileWanted(((Handed*)p)->id, task);
}
static gboolean handed_wrote(GdkContentProvider* p, GAsyncResult* result, GError** error) { return g_task_propagate_boolean(G_TASK(result), error); }
static void handed_class_init(HandedClass* c) {
	GdkContentProviderClass* p = GDK_CONTENT_PROVIDER_CLASS(c);
	p->ref_formats = handed_formats; p->write_mime_type_async = handed_write; p->write_mime_type_finish = handed_wrote;
}
static void handed_init(Handed* h) {}

static void put(GValue* value, const char* path) {
	GFile* file = g_file_new_for_path(path);
	GSList one = { file, NULL };
	g_value_init(value, GDK_TYPE_FILE_LIST);
	g_value_take_boxed(value, gdk_file_list_new_from_list(&one));
	g_object_unref(file);
}
static void written(GObject* from, GAsyncResult* result, gpointer task) {
	GError* error = NULL;
	if (gdk_content_serialize_finish(result, &error)) g_task_return_boolean(task, TRUE); else g_task_return_error(task, error);
	g_object_unref(task);
}
// It has arrived. Without a path it never will.
void files_dropped_here(gpointer task, char* path) {
	Wanted* w = g_task_get_task_data(task);
	if (!*path) { g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_NOT_FOUND, "no file"); g_object_unref(task); return; }
	GValue value = G_VALUE_INIT;
	put(&value, path);
	gdk_content_serialize_async(w->to, w->type, &value, G_PRIORITY_DEFAULT, NULL, written, task);
	g_value_unset(&value);
}

void files_copy(const char* path, const void* png, gsize length) {
	GValue value = G_VALUE_INIT;
	put(&value, path);
	GdkContentProvider* all[2] = { gdk_content_provider_new_for_value(&value), NULL };
	g_value_unset(&value);
	int n = 1;
	if (length) { GBytes* b = g_bytes_new(png, length); all[n++] = gdk_content_provider_new_for_bytes("image/png", b); g_bytes_unref(b); }
	GdkContentProvider* one = gdk_content_provider_new_union(all, n);
	gdk_clipboard_set_content(gdk_display_get_clipboard(gdk_display_get_default()), one);
	g_object_unref(one);
}

// The page says when a file is dragged away. WebKit takes the press for itself, so GTK's own way to notice never does.
static GtkWidget* web;
// WebKit never hears that the button came up, and would miss the next press.
static void drag_over(GdkDrag* drag, gboolean taken) {
	gdk_drag_drop_done(drag, taken); g_object_unref(drag);
	GListModel* all = gtk_widget_observe_controllers(web);
	for (guint i = 0; i < g_list_model_get_n_items(all); i++) {
		GtkEventController* c = g_list_model_get_item(all, i);
		if (GTK_IS_GESTURE(c)) gtk_event_controller_reset(c);
		g_object_unref(c);
	}
	g_object_unref(all);
}
static void drag_ended(GdkDrag* drag, gpointer nothing) { drag_over(drag, TRUE); }
static void drag_stopped(GdkDrag* drag, GdkDragCancelReason why, gpointer nothing) { drag_over(drag, FALSE); }
static GdkPaintable* drag_picture(const char* picture, const char* name) {
	GdkTexture* t = *picture ? gdk_texture_new_from_filename(picture, NULL) : NULL;
	if (!t) {
		char* type = g_content_type_guess(name, NULL, 0, NULL); GIcon* kind = g_content_type_get_icon(type);
		GdkPaintable* icon = GDK_PAINTABLE(gtk_icon_theme_lookup_by_gicon(gtk_icon_theme_get_for_display(gdk_display_get_default()), kind, 48, gtk_widget_get_scale_factor(web), GTK_TEXT_DIR_NONE, 0));
		g_object_unref(kind); g_free(type);
		return icon;
	}
	double w = gdk_texture_get_width(t), h = gdk_texture_get_height(t), s = MIN(1, 160 / MAX(w, h));
	GtkSnapshot* snap = gtk_snapshot_new();
	gtk_snapshot_append_texture(snap, t, &GRAPHENE_RECT_INIT(0, 0, w * s, h * s));
	g_object_unref(t);
	return gtk_snapshot_free_to_paintable(snap, NULL);
}
void files_drag(guint id, const char* picture, const char* name) {
	GdkSurface* surface = web && gtk_widget_get_mapped(web) ? gtk_native_get_surface(gtk_widget_get_native(web)) : NULL;
	GdkDevice* pointer = gdk_seat_get_pointer(gdk_display_get_default_seat(gdk_display_get_default()));
	// Someone may have let go already.
	GdkModifierType down = 0;
	if (surface && pointer) gdk_surface_get_device_position(surface, pointer, NULL, NULL, &down);
	if (!(down & GDK_BUTTON1_MASK)) return;
	Handed* h = g_object_new(handed_get_type(), NULL);
	h->id = id;
	GdkDrag* drag = gdk_drag_begin(surface, pointer, GDK_CONTENT_PROVIDER(h), GDK_ACTION_COPY, 0, 0);
	g_object_unref(h);
	if (!drag) return;
	g_signal_connect(drag, "dnd-finished", G_CALLBACK(drag_ended), NULL);
	g_signal_connect(drag, "cancel", G_CALLBACK(drag_stopped), NULL);
	GdkPaintable* icon = drag_picture(picture, name);
	gtk_drag_icon_set_from_paintable(drag, icon, 12, 12);
	g_object_unref(icon);
}

static GtkWidget* find_web(GtkWidget* from) {
	if (g_strcmp0(G_OBJECT_TYPE_NAME(from), "WebKitWebView") == 0) return from;
	for (GtkWidget* c = gtk_widget_get_first_child(from); c; c = gtk_widget_get_next_sibling(c)) { GtkWidget* found = find_web(c); if (found) return found; }
	return NULL;
}
void files_take_and_give(GtkWidget* window) {
	web = find_web(window);
	if (!web) return;
	GtkDropTargetAsync* target = gtk_drop_target_async_new(NULL, GDK_ACTION_COPY);
	gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(target), GTK_PHASE_CAPTURE);
	g_signal_connect(target, "accept", G_CALLBACK(accepts), NULL);
	g_signal_connect(target, "drag-enter", G_CALLBACK(over), NULL);
	g_signal_connect(target, "drag-motion", G_CALLBACK(over), NULL);
	g_signal_connect(target, "drag-leave", G_CALLBACK(left), NULL);
	g_signal_connect(target, "drop", G_CALLBACK(dropped), NULL);
	gtk_widget_add_controller(web, GTK_EVENT_CONTROLLER(target));
}
