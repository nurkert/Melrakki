#ifndef FLUTTER_WINDOW_FRAME_H_
#define FLUTTER_WINDOW_FRAME_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(WindowFrame, window_frame, WINDOW, FRAME, GObject)

/**
 * window_frame_new:
 * @window: the window, not yet realized.
 * @view: the view that fills it.
 *
 * Removes the title bar. GTK keeps drawing the shadow and handling the edges;
 * the app draws the controls. Spoken to by WindowChannel in the app. Lives as
 * long as the window.
 */
WindowFrame* window_frame_new(GtkWindow* window, FlView* view);

/**
 * window_frame_connect:
 *
 * Starts to talk to the app. Call this once the view has an engine.
 */
void window_frame_connect(WindowFrame* self);

#endif  // FLUTTER_WINDOW_FRAME_H_
