// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef FLUTTER_FILE_DROPS_H_
#define FLUTTER_FILE_DROPS_H_

#include <flutter_linux/flutter_linux.h>

/**
 * file_drops_connect:
 * @view: the view, realized and with an engine.
 *
 * Takes files that are let go over the view, while the app wants them. Spoken
 * to by FileDrops in the app. Lives as long as the view.
 */
void file_drops_connect(FlView* view);

#endif  // FLUTTER_FILE_DROPS_H_
