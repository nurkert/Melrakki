# The system's own media packages, as Debian ships them, and tools to watch.
ARG BASE
FROM ${BASE}
RUN apt-get update && apt-get install -y --no-install-recommends \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
  gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-libav \
  strace lsof procps python3 && rm -rf /var/lib/apt/lists/*
