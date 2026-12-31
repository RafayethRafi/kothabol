#!/bin/bash
# Builds and runs the tests. Arguments go to `swift test`, for example --filter Joiner
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
Scripts/build_engine.sh >/dev/null 2>.build/engine.log || { cat .build/engine.log >&2; exit 1; }
source Scripts/toolchain.sh
exec swift test ${swift_flags[@]+"${swift_flags[@]}"} "$@"
