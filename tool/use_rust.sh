#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# For CI: installs one fixed Rust version and lets "stable" be that version.
# The build tool of the Matrix encryption library always asks for "stable" and
# would otherwise take whatever that is on the day of the build. Replaces an
# installed "stable", so do not run it on your own computer.
set -eu
VERSION=1.99.0
rustup toolchain install "$VERSION" --profile minimal --no-self-update
fixed="$(rustup run "$VERSION" rustc --print sysroot)"
case "$(uname -s)" in MINGW* | MSYS*) fixed="$(cygpath -u "$fixed")" ;; esac
stable="$(dirname "$fixed")/stable-$(basename "$fixed" | sed "s/^$VERSION-//")"
rm -rf "$stable"
ln -s "$fixed" "$stable"
# Fails if anything above went another way than expected.
rustup run stable rustc --version | grep -F "rustc $VERSION "
