#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Installs Synapse from pinned, hash-checked packages into build/native.
# PyPI has no macOS wheel for Synapse, so its Rust part is compiled here:
# needs Python 3.12 and Rust 1.85 or later.
set -eu
cd "$(dirname "$0")"
mkdir -p ../build
env=$(cd ../build && pwd)/native
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-3}"
export MATURIN_PEP517_ARGS="--locked"
export PIP_DISABLE_PIP_VERSION_CHECK=1

"${PYTHON:-python3.12}" -m venv --clear "$env"
"$env/bin/pip" install -q --require-hashes --only-binary :all: -r build-requirements.txt
# Without build isolation maturin is found through PATH.
PATH="$env/bin:$PATH" "$env/bin/pip" install -q --require-hashes --no-build-isolation \
  --only-binary :all: --no-binary matrix-synapse -r requirements.txt
