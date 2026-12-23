#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Installs, starts, updates and removes a .deb inside a clean container, as root.
# Usage: test_deb.sh <file.deb> <newer file.deb>
set -eu
export DEBIAN_FRONTEND=noninteractive
name=$(dpkg-deb -f "$1" Package)
apt-get update -qq
apt-get install -qq --no-install-recommends xvfb xauth xdotool desktop-file-utils procps dbus > /dev/null
find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var -o -path /run \) -prune -o -type f -print | sort > /tmp/before

echo "== install"
apt-get install -qq --no-install-recommends "$1" > /dev/null
desktop-file-validate /usr/share/applications/*.desktop
ldd "/usr/lib/$(basename "$(dirname "$(readlink -f "/usr/bin/$name")")")/app" | grep "not found" && exit 1

echo "== start as a normal user"
useradd -m tester
cat > /tmp/start.sh <<'S'
"$1" > /tmp/out.log 2>&1 &
pid=$!
for _ in $(seq 1 30); do
  window=$(xdotool search --onlyvisible --pid "$pid" 2>/dev/null | head -n 1) && [ -n "$window" ] && break
  sleep 1
done
[ -n "${window:-}" ] || { cat /tmp/out.log; echo "no window appeared"; exit 1; }
echo "window: $(xdotool getwindowname "$window")"
sleep 3
# A second start ends by itself and leaves one window, the first one.
timeout 20 "$1" > /tmp/second.log 2>&1 || { cat /tmp/second.log; echo "the second copy did not end"; exit 1; }
test "$(xdotool search --onlyvisible --name "$(xdotool getwindowname "$window")" | wc -l)" -eq 1
kill -0 "$pid" || { cat /tmp/out.log; echo "the app ended by itself"; exit 1; }
kill "$pid"
S
su tester -c "LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a dbus-run-session -- sh /tmp/start.sh $name"

echo "== update"
apt-get install -qq --no-install-recommends "$2" > /dev/null
test "$(dpkg-query -W -f '${Version}' "$name")" = "$(dpkg-deb -f "$2" Version)"
su tester -c "LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a dbus-run-session -- sh /tmp/start.sh $name"

echo "== remove"
apt-get purge -qq "$name" > /dev/null
if dpkg -L "$name" 2>/dev/null | grep .; then exit 1; fi
find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var -o -path /run \) -prune -o -type f -print | sort > /tmp/after
# A package never touches what a person has at home. All the app may have put
# there before the first set-up is the empty file that keeps two copies apart.
lock=$(find ~tester/.local/share -name vault.lock -size 0)
if comm -13 /tmp/before /tmp/after | grep -vxF "${lock:-/}" | grep -i "$name\|messenger"; then
  echo "files were left behind"
  exit 1
fi
echo "All steps passed on $(. /etc/os-release && echo "$PRETTY_NAME")."
