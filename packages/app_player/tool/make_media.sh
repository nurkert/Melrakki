#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Makes the small files that app/integration_test/player_test.dart plays: a
# generated tone and a picture that is red on the left and blue on the right.
# Needs ffmpeg with libx264, libvpx and libmp3lame.
#   sh packages/app_player/tool/make_media.sh
set -eu
cd "$(dirname "$0")/../../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
make() { ffmpeg -nostdin -hide_banner -loglevel error -y -fflags +bitexact "$@"; }
tone='sine=frequency=440:sample_rate=48000:duration=3'
picture='color=red:size=80x120:rate=10:duration=3[l];color=blue:size=80x120:rate=10:duration=3[r];[l][r]hstack'
# Every file carries a word to search for on the disk.
title='title=MARKER-7f3a91c2'
make -f lavfi -i "$tone" -ac 1 -c:a libmp3lame -b:a 32k -metadata "$title" -f mp3 "$work/mp3"
make -f lavfi -i "$tone" -ac 1 -c:a aac -b:a 32k -metadata "$title" -f ipod "$work/m4a"
make -f lavfi -i "$picture" -f lavfi -i "$tone" -ac 1 -pix_fmt yuv420p -c:v libx264 -g 10 \
  -c:a aac -b:a 32k -metadata "$title" -f mp4 "$work/mp4"
# The index at the start, and turned by a quarter as phones do.
make -display_rotation 90 -i "$work/mp4" -c copy -movflags +faststart -f mp4 "$work/turned"
make -f lavfi -i "$picture" -f lavfi -i "$tone" -ac 1 -pix_fmt yuv420p -c:v libvpx-vp9 -g 10 \
  -c:a libopus -b:a 24k -metadata "$title" -f webm "$work/webm"
# Three black pictures that take 368 MB each once they are unpacked.
black='color=black:size=9600x9600:rate=10:duration=0.3'
make -f lavfi -i "$black" -pix_fmt yuv420p -c:v libx264 -preset ultrafast -f mp4 "$work/largeMp4"
make -f lavfi -i "$black" -pix_fmt yuv420p -c:v libvpx-vp9 -deadline realtime -cpu-used 8 \
  -f webm "$work/largeWebm"
# Twenty of them, so that a decoder with many threads has something for each;
# the same after ten small ones; and pictures of an allowed size, of which the
# decoder has to keep sixteen.
make -f lavfi -i 'color=black:size=9600x9600:rate=10:duration=2' -pix_fmt yuv420p -c:v libx264 \
  -preset ultrafast -f mp4 "$work/manyMp4"
make -f lavfi -i 'color=black:size=160x120:rate=10:duration=1' -pix_fmt yuv420p -c:v libx264 \
  -preset ultrafast -bsf:v h264_mp4toannexb -f h264 "$work/small.h264"
make -i "$work/manyMp4" -c copy -bsf:v h264_mp4toannexb -f h264 "$work/large.h264"
cat "$work/small.h264" "$work/large.h264" > "$work/both.h264"
make -r 10 -i "$work/both.h264" -c copy -f mp4 "$work/laterMp4"
make -f lavfi -i 'color=black:size=6320x6320:rate=10:duration=4' -pix_fmt yuv420p -c:v libx264 \
  -preset ultrafast -refs 16 -x264-params ref=16:scenecut=0 -f mp4 "$work/keepingMp4"
{
  echo '// SPDX-License-Identifier: AGPL-3.0-or-later'
  echo '// Written by packages/app_player/tool/make_media.sh. All of it is generated.'
  echo "import 'dart:convert';"
  echo "import 'dart:io';"
  echo "import 'dart:typed_data';"
  for name in mp3 m4a mp4 turned webm; do
    printf "\nfinal Uint8List %sFile = base64.decode(\n" "$name"
    base64 < "$work/$name" | tr -d '\n' | fold -w 74 | sed "s/.*/  '&'/"
    printf '\n);\n'
  done
  for name in largeMp4 largeWebm manyMp4 laterMp4 keepingMp4; do
    printf "\nfinal Uint8List %sFile = Uint8List.fromList(gzip.decode(base64.decode(\n" "$name"
    gzip -9nc "$work/$name" | base64 | tr -d '\n' | fold -w 74 | sed "s/.*/  '&'/"
    printf '\n)));\n'
  done
} > app/integration_test/support/media.g.dart
dart format app/integration_test/support/media.g.dart > /dev/null
