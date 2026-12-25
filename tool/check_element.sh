#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs our client against a pinned Element Web:
#   sh tool/with_homeserver.sh sh tool/with_element.sh sh tool/check_element.sh
set -eu
: "${ELEMENT:?run it through tool/with_element.sh}"
cd "$(dirname "$0")/.."
sh tool/fetch_vodozemac.sh
cd packages/app_matrix
exec flutter test --no-pub --concurrency 1 --reporter expanded test/element
