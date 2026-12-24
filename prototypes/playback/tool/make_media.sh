#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Makes the test media: generated tones and pictures, with a marker as title.
set -euo pipefail
mkdir -p "${1:?target folder}"; cd "$1"
M=MARKER-7f3a91c2-PLAYBACK
ff(){ ffmpeg -nostdin -hide_banner -loglevel error -y "$@"; }
tone(){ echo "sine=frequency=440:sample_rate=${2:-48000}:duration=$1"; }
ff -f lavfi -i "$(tone 60)" -ac 1 -c:a libopus -b:a 24k -metadata title=$M voice.ogg
ff -f lavfi -i "$(tone 20 16000)" -ac 1 -c:a libopus -b:a 16k -application voip -frame_duration 60 -metadata title=$M voice16k.ogg
ff -f lavfi -i "$(tone 60)" -ac 1 -c:a aac -b:a 64k -metadata title=$M voice.m4a
ff -f lavfi -i "$(tone 60)" -ac 1 -c:a aac -b:a 64k voice.aac
ff -f lavfi -i "$(tone 60)" -ac 1 -c:a libmp3lame -b:a 64k -metadata title=$M voice.mp3
video(){ s=$1; shift; ff -f lavfi -i "testsrc2=size=1920x1080:rate=30:duration=$s" -f lavfi -i "$(tone "$s")" -map 0:v -map 1:a -metadata title=$M -pix_fmt yuv420p "$@"; }
video 30 -c:v libx264 -preset fast -b:v 6M -c:a aac h264_end.mp4
ff -i h264_end.mp4 -c copy -movflags +faststart h264_front.mp4
video 30 -c:v libx265 -tag:v hvc1 -preset fast -b:v 4M -x265-params log-level=error -c:a aac hevc.mp4
video 30 -c:v libvpx-vp9 -b:v 3M -cpu-used 8 -row-mt 1 -deadline realtime -c:a libopus vp9.webm
[ "${2:-}" = long ] && video 600 -c:v libx264 -preset ultrafast -b:v 6M -c:a aac long.mp4 || true
