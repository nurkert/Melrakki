# Prototypes 4 and 5, check A

Start the reference server first, see [`server/`](../../server/README.md). Everything generated lands in the ignored `build/`.

**Prototype 5, OpenID tokens:** `python3 -W ignore test_openid.py`. `python3 test_openid_reporting.py` needs no server and checks that a failure at one bridge does not hide the others.

**Prototype 4, sync speed** (macOS):

```sh
# The prebuilt library of vodozemac 0.10.0, checked against its published sums.
mkdir -p build/vod && cd build/vod
base=https://github.com/famedly/dart-vodozemac/releases/download/v0.10.0
curl -fsSLO "$base/SHA256SUMS" && curl -fsSLO "$base/libvodozemac_bindings_dart-macos.dylib"
shasum -a 256 -c SHA256SUMS --ignore-missing
mv libvodozemac_bindings_dart-macos.dylib libvodozemac_bindings_dart.dylib
cd ../../sync_speed && dart pub get && dart test && dart build cli -o ../build/sync_speed && cd ..

python3 seed.py 150       # invented rooms, about 2 minutes
python3 seed.py 1000      # about 15 minutes
python3 measure.py 1000 --runs 5 --cold
```

**Check A, Synapse without Docker** (macOS, Python 3.12, Rust):

```sh
sh native/install.sh      # about 2 minutes, compiles Synapse's Rust part
build/native/bin/python native/check.py
```
