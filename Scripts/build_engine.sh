#!/bin/bash
# Builds the engine as a static library for one or more architectures: .build/engine/libtinyasr.a
# usage: Scripts/build_engine.sh [arm64|x86_64 ...]     (default: this Mac's architecture)
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
[ $# -gt 0 ] || set -- "$(uname -m)"
# the engine needs Rust 1.87; KOTHABOL_CARGO can name another cargo, for example "cargo +1.101.0"
if [ -n "${KOTHABOL_CARGO:-}" ]; then read -r -a cargo <<<"$KOTHABOL_CARGO"; else
  cargo=(cargo)
  minor="$(cargo --version | sed -E 's/^cargo 1\.([0-9]+).*/\1/')"
  if [ "$minor" -lt 87 ]; then
    newer="$(rustup toolchain list | sed -nE 's/^(1\.[0-9]+\.[0-9]+)-.*/\1/p' | sort -t. -k2,2n | tail -1)"
    [ -n "$newer" ] && cargo=(cargo "+$newer")
  fi
fi
mkdir -p .build/engine
libraries=()
for arch in "$@"; do
  case "$arch" in arm64) target=aarch64-apple-darwin ;; x86_64) target=x86_64-apple-darwin ;; *) echo "unknown architecture $arch" >&2; exit 1 ;; esac
  (cd Engine/native && MACOSX_DEPLOYMENT_TARGET=14.0 CARGO_TARGET_DIR="$root/.build/cargo" \
    "${cargo[@]}" rustc --release --lib --features c-api --crate-type staticlib --target "$target" \
    --config profile.release.strip=\"debuginfo\")
  libraries+=(".build/cargo/$target/release/libtinyasr.a")
done
# only a changed library gets a new date, so an unchanged one causes no new linking
lipo -create "${libraries[@]}" -output .build/engine/new.a
if cmp -s .build/engine/new.a .build/engine/libtinyasr.a; then rm .build/engine/new.a; else mv .build/engine/new.a .build/engine/libtinyasr.a; fi
# cargo writes this next to the copied source; it is not part of the engine
rm -f Engine/native/Cargo.lock
