#include "window_frame.h"

#include <cstring>

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

struct _WindowFrame {
  GObject parent_instance;
  GtkWindow* window;  // Owns this object.
  FlView* view;
  FlMethodChannel* channel;
  GtkCssProvider* css;
  // The press that a drag or the window menu begins with.
  GtkGesture* presses;
  GdkEvent* press;
  // Whether the desktop arranges the windows and they need no controls.
  gboolean is_tiling;
  // Whether the desktop has drawn a title bar although nobody asked for one.
  gboolean has_foreign_frame;
};

G_DEFINE_TYPE(WindowFrame, window_frame, G_TYPE_OBJECT)

static constexpr int kMinimumWidth = 420;
static constexpr int kMinimumHeight = 520;
// A border drawn by the desktop is thinner than this, a title bar is not.
static constexpr gulong kTitleBarHeight = 12;

static gboolean is_x11(WindowFrame* self) {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_SCREEN(gtk_window_get_screen(self->window));
#else
  return FALSE;
#endif
}

// Desktops that arrange windows themselves. There is no setting to ask for it:
// GTK reports its default buttons there.
static gboolean is_tiling_desktop(WindowFrame* self) {
  static const gchar* const kNames[] = {
      "sway",     "i3",    "hyprland", "niri",      "river",         "bspwm",
      "dwm",      "dwl",   "awesome",  "qtile",     "xmonad",        "spectrwm",
      "leftwm",   "wmii",  "ratpoison", "stumpwm",  "herbstluftwm",  "miracle-wm"};
  g_autoptr(GPtrArray) found = g_ptr_array_new_with_free_func(g_free);
  const gchar* desktops = g_getenv("XDG_CURRENT_DESKTOP");
  if (desktops != nullptr) {
    g_auto(GStrv) parts = g_strsplit(desktops, ":", -1);
    for (gchar** part = parts; *part != nullptr; part++) {
      g_ptr_array_add(found, g_ascii_strdown(*part, -1));
    }
  }
#ifdef GDK_WINDOWING_X11
  if (is_x11(self)) {
    const gchar* name = gdk_x11_screen_get_window_manager_name(
        gtk_window_get_screen(self->window));
    if (name != nullptr) g_ptr_array_add(found, g_ascii_strdown(name, -1));
  }
#endif
  for (guint i = 0; i < found->len; i++) {
    for (const gchar* name : kNames) {
      if (g_str_equal(g_ptr_array_index(found, i), name)) return TRUE;
    }
  }
  return FALSE;
}

static GdkWindowState window_state(WindowFrame* self) {
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(self->window));
  return window != nullptr ? gdk_window_get_state(window)
                           : static_cast<GdkWindowState>(0);
}

// The buttons of one side of a layout such as "menu:minimize,close".
static FlValue* controls_of(const gchar* side) {
  FlValue* controls = fl_value_new_list();
  if (side == nullptr) return controls;
  g_auto(GStrv) names = g_strsplit(side, ",", -1);
  for (gchar** name = names; *name != nullptr; name++) {
    g_strstrip(*name);
    if (g_str_equal(*name, "minimize") || g_str_equal(*name, "maximize") ||
        g_str_equal(*name, "close")) {
      fl_value_append_take(controls, fl_value_new_string(*name));
    }
  }
  return controls;
}

static FlValue* get_state(WindowFrame* self) {
  GtkSettings* settings =
      gtk_widget_get_settings(GTK_WIDGET(self->window));
  g_autofree gchar* layout = nullptr;
  gint double_click = 0;
  g_object_get(settings, "gtk-decoration-layout", &layout,
               "gtk-double-click-time", &double_click, nullptr);
  const gboolean has_controls = !self->is_tiling && !self->has_foreign_frame;
  g_auto(GStrv) sides =
      g_strsplit(has_controls && layout != nullptr ? layout : "", ":", 2);
  const guint count = g_strv_length(sides);

  const GdkWindowState state = window_state(self);
  const int kTiled = GDK_WINDOW_STATE_TILED | GDK_WINDOW_STATE_LEFT_TILED |
                     GDK_WINDOW_STATE_RIGHT_TILED | GDK_WINDOW_STATE_TOP_TILED |
                     GDK_WINDOW_STATE_BOTTOM_TILED;
  const gboolean is_full_screen = state & GDK_WINDOW_STATE_FULLSCREEN;
  const gboolean is_maximized = state & GDK_WINDOW_STATE_MAXIMIZED;
  // GTK decides whether this screen can show a shadow and round corners.
  const gboolean is_floating =
      gtk_style_context_has_class(
          gtk_widget_get_style_context(GTK_WIDGET(self->window)), "csd") &&
      !self->has_foreign_frame && !is_full_screen && !is_maximized &&
      !(state & kTiled);

  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "left",
                           controls_of(count > 0 ? sides[0] : nullptr));
  fl_value_set_string_take(map, "right",
                           controls_of(count > 1 ? sides[1] : nullptr));
  fl_value_set_string_take(
      map, "active", fl_value_new_bool(gtk_window_is_active(self->window)));
  fl_value_set_string_take(map, "maximized", fl_value_new_bool(is_maximized));
  fl_value_set_string_take(map, "fullScreen",
                           fl_value_new_bool(is_full_screen));
  fl_value_set_string_take(map, "rounded", fl_value_new_bool(is_floating));
  fl_value_set_string_take(map, "drag", fl_value_new_bool(TRUE));
  fl_value_set_string_take(map, "doubleClick",
                           fl_value_new_int(double_click));
  return map;
}

static void report(WindowFrame* self) {
  if (self->channel == nullptr) return;
  g_autoptr(FlValue) state = get_state(self);
  fl_method_channel_invoke_method(self->channel, "state", state, nullptr,
                                  nullptr, nullptr);
}

static gboolean window_state_cb(WindowFrame* self) {
  report(self);
  return FALSE;
}

#ifdef GDK_WINDOWING_X11
static gboolean property_notify_cb(WindowFrame* self,
                                   GdkEventProperty* event) {
  GdkAtom extents = gdk_atom_intern_static_string("_NET_FRAME_EXTENTS");
  if (event->atom != extents) return FALSE;
  guchar* data = nullptr;
  gint length = 0;
  // Left, right, top, bottom. GDK gives every value the size of a long.
  if (gdk_property_get(event->window, extents, GDK_NONE, 0, 4 * 4, FALSE,
                       nullptr, nullptr, &length, &data)) {
    const gboolean has_frame =
        length >= static_cast<gint>(4 * sizeof(gulong)) &&
        reinterpret_cast<gulong*>(data)[2] >= kTitleBarHeight;
    g_free(data);
    if (has_frame != self->has_foreign_frame) {
      self->has_foreign_frame = has_frame;
      report(self);
    }
  }
  return FALSE;
}
#endif

static void pressed_cb(WindowFrame* self) {
  const GdkEvent* event =
      gtk_gesture_get_last_event(self->presses, nullptr);
  if (event == nullptr) return;
  g_clear_pointer(&self->press, gdk_event_free);
  self->press = gdk_event_copy(event);
}

static void drag(WindowFrame* self) {
  gdouble x, y;
  guint button = GDK_BUTTON_PRIMARY;
  if (self->press == nullptr ||
      !gdk_event_get_root_coords(self->press, &x, &y)) {
    return;
  }
  // Released before the app could answer: the window would stick to the
  // pointer until the next click.
  GdkDevice* device = gdk_event_get_device(self->press);
  if (gdk_device_get_source(device) != GDK_SOURCE_TOUCHSCREEN) {
    GdkModifierType pressed = static_cast<GdkModifierType>(0);
    gdk_device_get_state(device, gdk_event_get_window(self->press), nullptr,
                         &pressed);
    if (!(pressed & GDK_BUTTON1_MASK)) return;
  }
  gdk_event_get_button(self->press, &button);
  gtk_window_begin_move_drag(self->window, button, x, y,
                             gdk_event_get_time(self->press));
}

static void toggle_maximized(WindowFrame* self) {
  if (gtk_window_is_maximized(self->window)) {
    gtk_window_unmaximize(self->window);
  } else {
    gtk_window_maximize(self->window);
  }
}

// Does what the desktop is set to for a click on a title bar.
static void click(WindowFrame* self, const gchar* kind) {
  const gchar* setting = g_str_equal(kind, "twice")
                             ? "gtk-titlebar-double-click"
                         : g_str_equal(kind, "middle")
                             ? "gtk-titlebar-middle-click"
                             : "gtk-titlebar-right-click";
  g_autofree gchar* action = nullptr;
  g_object_get(gtk_widget_get_settings(GTK_WIDGET(self->window)), setting,
               &action, nullptr);
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(self->window));
  if (action == nullptr || window == nullptr) return;
  // Maximizing in one direction only is not something GTK can ask for.
  if (g_str_has_prefix(action, "toggle-maximize")) {
    toggle_maximized(self);
  } else if (g_str_equal(action, "minimize")) {
    gtk_window_iconify(self->window);
  } else if (g_str_equal(action, "lower")) {
    gdk_window_lower(window);
  } else if (g_str_equal(action, "menu") && self->press != nullptr) {
    gdk_window_show_window_menu(window, self->press);
  }
}

// The color behind the content, and the corners that the app draws.
static void paint(WindowFrame* self, FlValue* values) {
  FlValue* background = fl_value_lookup_string(values, "background");
  FlValue* radius = fl_value_lookup_string(values, "radius");
  if (background == nullptr || radius == nullptr) return;
  const int64_t argb = fl_value_get_int(background);
  g_autofree gchar* css = g_strdup_printf(
      "@define-color ground rgb(%d,%d,%d);"
      "window.background { background: @ground; }"
      "window.csd, window.csd decoration { border-radius: %dpx; }"
      "window.csd.maximized, window.csd.fullscreen, window.csd.tiled,"
      "window.csd.maximized decoration, window.csd.fullscreen decoration,"
      "window.csd.tiled decoration { border-radius: 0; }"
      // Without shadows the edges for resizing are visible: one quiet line.
      "window.solid-csd decoration { background: @ground; border: none;"
      "  box-shadow: inset 0 0 0 1px mix(@ground, gray, 0.4); }",
      static_cast<int>(argb >> 16 & 0xff), static_cast<int>(argb >> 8 & 0xff),
      static_cast<int>(argb & 0xff),
      static_cast<int>(fl_value_get_float(radius)));
  gtk_css_provider_load_from_data(self->css, css, -1, nullptr);
}

// Brings the window to the front after a click on a notice. The desktop allows
// it only with the token that came with the click.
static void present(WindowFrame* self, FlValue* token) {
  if (token != nullptr && fl_value_get_type(token) == FL_VALUE_TYPE_STRING) {
    gtk_window_set_startup_id(self->window, fl_value_get_string(token));
  }
  gtk_window_present(self->window);
}

static void method_call_cb(FlMethodChannel* channel,
                           FlMethodCall* call,
                           gpointer user_data) {
  WindowFrame* self = WINDOW_FRAME(user_data);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);
  if (g_str_equal(method, "state")) {
    g_autoptr(FlValue) state = get_state(self);
    fl_method_call_respond_success(call, state, nullptr);
    return;
  }
  if (g_str_equal(method, "paint")) {
    paint(self, arguments);
  } else if (g_str_equal(method, "drag")) {
    drag(self);
  } else if (g_str_equal(method, "click")) {
    click(self, fl_value_get_string(arguments));
  } else if (g_str_equal(method, "minimize")) {
    gtk_window_iconify(self->window);
  } else if (g_str_equal(method, "maximize")) {
    toggle_maximized(self);
  } else if (g_str_equal(method, "fullScreen")) {
    if (window_state(self) & GDK_WINDOW_STATE_FULLSCREEN) {
      gtk_window_unfullscreen(self->window);
    } else {
      gtk_window_fullscreen(self->window);
    }
  } else if (g_str_equal(method, "present")) {
    present(self, arguments);
  } else if (g_str_equal(method, "close")) {
    gtk_window_close(self->window);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

static void window_frame_dispose(GObject* object) {
  WindowFrame* self = WINDOW_FRAME(object);
  g_clear_object(&self->channel);
  g_clear_object(&self->css);
  g_clear_object(&self->presses);
  g_clear_pointer(&self->press, gdk_event_free);
  G_OBJECT_CLASS(window_frame_parent_class)->dispose(object);
}

static void window_frame_class_init(WindowFrameClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = window_frame_dispose;
}

static void window_frame_init(WindowFrame* self) {}

WindowFrame* window_frame_new(GtkWindow* window, FlView* view) {
  WindowFrame* self =
      WINDOW_FRAME(g_object_new(window_frame_get_type(), nullptr));
  self->window = window;
  self->view = view;
  g_object_set_data_full(G_OBJECT(window), "window-frame", self,
                         g_object_unref);

  self->is_tiling = is_tiling_desktop(self);
  // On X11 a tiling window manager draws what it wants around a plain window.
  // Everywhere else an empty title bar tells GTK and the desktop that this
  // window brings its own, and GTK adds the shadow and the edges for resizing.
  if (!self->is_tiling || !is_x11(self)) {
    gtk_window_set_titlebar(window, gtk_fixed_new());
  }

  self->css = gtk_css_provider_new();
  gtk_style_context_add_provider_for_screen(
      gtk_window_get_screen(window), GTK_STYLE_PROVIDER(self->css),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  gtk_widget_set_size_request(GTK_WIDGET(view), kMinimumWidth, kMinimumHeight);
  // The window behind it has the color, with round corners.
  const GdkRGBA kTransparent = {0, 0, 0, 0};
  fl_view_set_background_color(view, &kTransparent);
  return self;
}

void window_frame_connect(WindowFrame* self) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(self->view)),
      "app/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);

  // Before the view, and without taking anything from it.
  self->presses = gtk_gesture_multi_press_new(GTK_WIDGET(self->window));
  gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(self->presses), 0);
  gtk_event_controller_set_propagation_phase(
      GTK_EVENT_CONTROLLER(self->presses), GTK_PHASE_CAPTURE);
  g_signal_connect_swapped(self->presses, "pressed", G_CALLBACK(pressed_cb),
                           self);

  g_signal_connect_object(self->window, "window-state-event",
                          G_CALLBACK(window_state_cb), self,
                          static_cast<GConnectFlags>(G_CONNECT_SWAPPED |
                                                     G_CONNECT_AFTER));
  g_signal_connect_object(self->window, "notify::is-active",
                          G_CALLBACK(report), self, G_CONNECT_SWAPPED);
  g_signal_connect_object(
      gtk_widget_get_style_context(GTK_WIDGET(self->window)), "changed",
      G_CALLBACK(report), self, G_CONNECT_SWAPPED);
  GtkSettings* settings = gtk_widget_get_settings(GTK_WIDGET(self->window));
  g_signal_connect_object(settings, "notify::gtk-decoration-layout",
                          G_CALLBACK(report), self, G_CONNECT_SWAPPED);
  g_signal_connect_object(settings, "notify::gtk-double-click-time",
                          G_CALLBACK(report), self, G_CONNECT_SWAPPED);
#ifdef GDK_WINDOWING_X11
  if (is_x11(self)) {
    gtk_widget_add_events(GTK_WIDGET(self->window), GDK_PROPERTY_CHANGE_MASK);
    g_signal_connect_object(self->window, "property-notify-event",
                            G_CALLBACK(property_notify_cb), self,
                            G_CONNECT_SWAPPED);
  }
#endif
}
