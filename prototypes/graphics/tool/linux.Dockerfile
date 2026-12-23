# SPDX-License-Identifier: AGPL-3.0-or-later
# Flutter for Linux with a virtual X server and software OpenGL (Mesa llvmpipe).
# Debian trixie, pinned by digest through the BASE argument.
ARG BASE=debian:trixie-slim
FROM ${BASE}
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git unzip xz-utils file clang cmake ninja-build pkg-config \
    libgtk-3-dev xvfb x11-utils xauth imagemagick mesa-utils libgl1-mesa-dri libegl1 \
    fonts-dejavu-core && rm -rf /var/lib/apt/lists/*
RUN git clone --quiet --depth 1 --branch 3.50.2 https://github.com/flutter/flutter.git /opt/flutter
ENV PATH=/opt/flutter/bin:$PATH
RUN flutter config --no-analytics --enable-linux-desktop >/dev/null && flutter precache --linux && flutter --version
