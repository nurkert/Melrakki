#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Makes a throw-away app around the prototype, with masked test media inside.
# make_host.sh FOLDER MEDIA PLATFORMS, such as: make_host.sh /tmp/host /tmp/media macos,linux
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
host=${1:?folder} media=${2:?media} platforms=${3:-macos}
flutter create --empty --no-pub --platforms "$platforms" --org org.example --project-name playback_host "$host" > /dev/null
mkdir -p "$host/media"
for file in "$media"/*; do
  python3 -c 'import sys; m = bytes(b ^ 0x5a for b in range(256)); open(sys.argv[2], "wb").write(open(sys.argv[1], "rb").read().translate(m))' "$file" "$host/media/$(basename "$file")"
done
cp "$here/tool/host/main.dart" "$host/lib/main.dart"
cat > "$host/pubspec.yaml" <<END
name: playback_host
publish_to: none
environment:
  sdk: ^3.14.2
dependencies:
  flutter:
    sdk: flutter
  playback_prototype:
    path: ${PROTOTYPE:-$here}
flutter:
  assets:
    - media/
END
