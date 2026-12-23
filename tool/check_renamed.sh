#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Usage: check_renamed.sh <build folder> <invented name>
# The build must show the invented name and must not contain the real one.
# Only the website and repository addresses may still carry it.
set -eu
real=$(git show HEAD:brand.yaml | sed -n 's/^short_name: //p')
if find "$1" -iname "*$real*" | grep .; then
  echo "the real name is in a file name" >&2
  exit 1
fi
if grep -raoiE "[[:print:]]{0,40}$real" "$1" | grep -viE "(github\.com|github\.io)/([a-z]+/)?$real(-messenger)?"; then
  echo "the real name is in the build" >&2
  exit 1
fi
grep -raqF "$2" "$1" || { echo "the invented name is missing, so this check proves nothing" >&2; exit 1; }
echo "Only $2 is visible."
