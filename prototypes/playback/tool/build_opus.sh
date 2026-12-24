#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds libogg, libopus, opusfile and libopusenc from pinned commits into one
# library. build_opus.sh WORK_FOLDER; needs git, cmake and a C compiler.
set -euo pipefail
work=${1:?folder}; mkdir -p "$work"; cd "$work"; work=$PWD
fetch() { # name commit
  [ -d "$1" ] && return
  git init -q "$1" && git -C "$1" fetch -q --depth 1 "https://github.com/xiph/$1" "$2" && git -C "$1" checkout -q FETCH_HEAD
}
fetch ogg be05b13e98b048f0b5a0f5fa8ce514d56db5f822        # 1.3.6
fetch opus 22244de5a79bd1d6d623c32e72bf1954b56235be       # 1.6.1
fetch libopusenc 0dba1bea736ab8bb811409dce80c994a00a2ced9 # 0.3
fetch opusfile "${OPUSFILE:?commit}"                      # after 0.12, which has CVE-2022-47021
flags=(-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_POSITION_INDEPENDENT_CODE=ON
  -DCMAKE_C_VISIBILITY_PRESET=default -DBUILD_TESTING=OFF -DCMAKE_INSTALL_PREFIX="$work/out" -DCMAKE_INSTALL_LIBDIR=lib)
for name in ogg opus; do
  cmake -S $name -B build-$name "${flags[@]}" > /dev/null
  cmake --build build-$name -j 2 --target install > /dev/null
done
case $(uname) in Darwin) out=libvoice.dylib; all=(-Wl,-force_load,out/lib/libogg.a) ;; *) out=libvoice.so; all=() ;; esac
sources=(libopusenc/src/{ogg_packer,opus_header,opusenc,picture,resample,unicode_support}.c
  opusfile/src/{info,internal,opusfile,stream}.c)
cc -O2 -fPIC -shared -fstack-protector-strong -D_FORTIFY_SOURCE=2 -DOUTSIDE_SPEEX -DRANDOM_PREFIX=voice -DFLOATING_POINT \
  -DPACKAGE_NAME='"libopusenc"' -DPACKAGE_VERSION='"0.3"' -Iout/include -Iout/include/opus -Ilibopusenc/include -Iopusfile/include \
  "${sources[@]}" ${all[@]+"${all[@]}"} out/lib/libopus.a out/lib/libogg.a -lm -o "$out"
ls -l "$out"
