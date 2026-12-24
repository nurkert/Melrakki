// SPDX-License-Identifier: AGPL-3.0-or-later
#pragma once

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS
__attribute__((visibility("default"))) void playback_plugin_register_with_registrar(
    FlPluginRegistrar* registrar);
G_END_DECLS
