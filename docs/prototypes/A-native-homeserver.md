# A Homeserver as a normal process

**Question:** Does Synapse start on macOS without Docker from pinned packages, answer within 60 s, and let a client sign in?

**Verdict: go** on the development Mac. A hosted Apple runner has not been tried.

## Setup

- MacBook with M1 Max, macOS (Darwin 27.0), Python 3.12.16, Rust 1.100.1 from Homebrew.
- Synapse 1.167.1 (security release, six days old, see [prototype 5](05-openid-bridges.md)), all other packages from before 2026-12-09. `native/requirements.txt` lists 59 packages with checksums, installed with `--require-hashes`.
- SQLite, one listener on loopback, no federation. Configuration and secrets are created in a temporary folder and removed afterwards.

## Measurements

| Step | Result |
|---|---|
| Install from nothing, `native/install.sh` (one run) | 123 s, with 3 build jobs on a busy machine |
| Start until the first answer (limit 60 s), 6 runs | 0.82 to 1.13 s |
| Sign-in, create a room, send and sync a message, counted from the start | 1.65 to 2.43 s |

The client in this check is a small script using the client API (`native/check.py`), not the Matrix SDK.

## Not tested

- A GitHub-hosted macOS runner: needs a pushed workflow. Its Python and Rust versions, the cold build time there and the iOS simulator's way to the host's loopback are open.
- Encryption, the SDK and the bridges against this server. Bridges stay in Docker on Linux.
- Intel Macs: the package list was resolved for Apple silicon.

## For the next stage

- PyPI has no macOS wheel for Synapse, only Linux ones. It is compiled from source and needs Rust 1.85 or later. In CI, cache the finished environment or a wheel, keyed by `requirements.txt` and the Python version.
- The build tool (maturin) is pinned too: it is installed first, and Synapse is built with `--no-build-isolation`; otherwise pip would fetch an unpinned one. It has to be on `PATH`. `MATURIN_PEP517_ARGS=--locked` keeps the Rust packages at Synapse's own lock file.
- Users are created with `register_new_matrix_user`, which is part of the package. For many sign-ins raise `rc_login`, as in `server/config/homeserver.yaml.in`.
