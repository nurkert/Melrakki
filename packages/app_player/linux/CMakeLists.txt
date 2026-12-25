# SPDX-License-Identifier: AGPL-3.0-or-later
cmake_minimum_required(VERSION 3.13)
project(app_player LANGUAGES CXX)
find_package(PkgConfig REQUIRED)
pkg_check_modules(GST REQUIRED IMPORTED_TARGET
  gstreamer-1.0>=1.24 gstreamer-app-1.0>=1.24 gstreamer-video-1.0>=1.24)
add_library(app_player_plugin SHARED player_plugin.cc)
apply_standard_settings(app_player_plugin)
target_compile_features(app_player_plugin PRIVATE cxx_std_17)
set_target_properties(app_player_plugin PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(app_player_plugin PRIVATE FLUTTER_PLUGIN_IMPL)
target_include_directories(app_player_plugin INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(app_player_plugin PRIVATE flutter PkgConfig::GTK PkgConfig::GST)
