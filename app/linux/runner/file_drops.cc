// SPDX-License-Identifier: AGPL-3.0-or-later
#include "file_drops.h"

#include <cstring>

#include <gtk/gtk.h>

static void tell(gpointer channel, const gchar* method, FlValue* value) {
  fl_method_channel_invoke_method(FL_METHOD_CHANNEL(channel), method, value,
                                  nullptr, nullptr, nullptr);
}

// GTK calls this for every step of the pointer.
static gboolean motion_cb(GtkWidget* view, GdkDragContext* context, gint x,
                          gint y, guint time, gpointer channel) {
  if (gtk_drag_dest_find_target(view, context, nullptr) == GDK_NONE) {
    return FALSE;
  }
  if (g_object_get_data(G_OBJECT(channel), "over") == nullptr) {
    g_object_set_data(G_OBJECT(channel), "over", channel);
    tell(channel, "over", nullptr);
  }
  return FALSE;
}

// Also comes before a drop.
static void leave_cb(GtkWidget* view, GdkDragContext* context, guint time,
                     gpointer channel) {
  if (g_object_get_data(G_OBJECT(channel), "over") == nullptr) return;
  g_object_set_data(G_OBJECT(channel), "over", nullptr);
  tell(channel, "leave", nullptr);
}

static void received_cb(GtkWidget* view, GdkDragContext* context, gint x,
                        gint y, GtkSelectionData* data, guint info, guint time,
                        gpointer channel) {
  // Inside of a sandbox GTK has asked the portal for paths that can be read.
  g_auto(GStrv) uris = gtk_selection_data_get_uris(data);
  if (uris == nullptr) return;
  g_autoptr(FlValue) paths = fl_value_new_list();
  for (gchar** uri = uris; *uri != nullptr; uri++) {
    // Null for what is not on this computer.
    g_autofree gchar* path = g_filename_from_uri(*uri, nullptr, nullptr);
    if (path != nullptr && g_utf8_validate(path, -1, nullptr)) {
      fl_value_append_take(paths, fl_value_new_string(path));
    }
  }
  tell(channel, "drop", paths);
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* call,
                           gpointer view) {
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(fl_method_call_get_name(call), "accept") == 0) {
    FlValue* accepts = fl_method_call_get_args(call);
    if (fl_value_get_type(accepts) == FL_VALUE_TYPE_BOOL &&
        fl_value_get_bool(accepts)) {
      gtk_drag_dest_set(GTK_WIDGET(view), GTK_DEST_DEFAULT_ALL, nullptr, 0,
                        GDK_ACTION_COPY);
      gtk_drag_dest_add_uri_targets(GTK_WIDGET(view));
    } else {
      gtk_drag_dest_unset(GTK_WIDGET(view));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

void file_drops_connect(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "app/files",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, view,
                                            nullptr);
  g_signal_connect(view, "drag-motion", G_CALLBACK(motion_cb), channel);
  g_signal_connect(view, "drag-leave", G_CALLBACK(leave_cb), channel);
  g_signal_connect(view, "drag-data-received", G_CALLBACK(received_cb),
                   channel);
  g_object_set_data_full(G_OBJECT(view), "file-drops", channel,
                         g_object_unref);
}
