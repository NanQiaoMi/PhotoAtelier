#!/usr/bin/env bash
#
# P4-5: build the app in the requested configuration, compile the headless
# benchmark against those objects, and run it once.
#
# Usage:
#   Scripts/run_benchmark.sh [release|debug] [OUTPUT_JSON] [WORK_DIR]
#
# Defaults match the benchmark's own defaults so a bare `make bench` produces
# an artifact under artifacts/ (gitignored). The benchmark is record-only: it
# prints PASS/FAIL for its own internal consistency checks, and it never fails
# on a timing threshold.
set -euo pipefail

CONFIG="${1:-release}"
OUTPUT="${2:-artifacts/benchmark/benchmark.json}"
WORK="${3:-artifacts/benchmark/work}"

cd "$(dirname "$0")/.."

case "$CONFIG" in
    release|debug) ;;
    *)
        echo "run_benchmark: unknown configuration '$CONFIG' (expected release or debug)" >&2
        exit 2
        ;;
esac

if [[ ! -d .dependencies/lensfun ]]; then
    echo "run_benchmark: .dependencies/lensfun is missing; run Scripts/prepare_lensfun.py first" >&2
    exit 2
fi

LENSFUN_LIB=".dependencies/lensfun/lib/liblensfun.0.3.4.dylib"
if [[ ! -f "$LENSFUN_LIB" ]]; then
    echo "run_benchmark: $LENSFUN_LIB is missing; run Scripts/prepare_lensfun.py first" >&2
    exit 2
fi

swift build -c "$CONFIG" -j 2
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

# SwiftPM moved Swift module files into a `Modules/` directory (Swift 5.9+,
# still true for the Swift 6.1 toolchain used by CI). Older toolchains wrote
# `PhotoCore.swiftmodule` directly into the bin path, so keep that as a
# fallback instead of hard-coding one layout.
MODULE_DIR="$BIN/Modules"
if [[ ! -e "$MODULE_DIR/PhotoCore.swiftmodule" ]]; then
    MODULE_DIR="$BIN"
fi

if ! compgen -G "$BIN/PhotoCore.build/*.o" > /dev/null; then
    echo "run_benchmark: no PhotoCore object files in $BIN/PhotoCore.build" >&2
    exit 2
fi
if [[ ! -f "$BIN/CLensfunBridge.build/CLensfunBridge.c.o" ]]; then
    echo "run_benchmark: missing $BIN/CLensfunBridge.build/CLensfunBridge.c.o" >&2
    exit 2
fi
if [[ ! -e "$MODULE_DIR/PhotoCore.swiftmodule" ]]; then
    echo "run_benchmark: PhotoCore.swiftmodule not found (looked in $BIN/Modules and $BIN)" >&2
    find "$BIN" -maxdepth 3 -name 'PhotoCore.swiftmodule*' -print >&2 || true
    exit 2
fi

mkdir -p "$(dirname "$OUTPUT")" "$WORK"
BENCH_BIN="$(dirname "$OUTPUT")/benchmark"

# Prove the module search path actually resolves PhotoCore's public API before
# compiling the 1.5k-line benchmark. A stale or empty module on the search path
# otherwise shows up as dozens of misleading "cannot find type" errors.
cat > "$WORK/photo_core_probe.swift" <<'EOF'
import PhotoCore
let probe: AdjustmentSettings.Type = AdjustmentSettings.self
_ = probe
EOF
if ! swiftc -typecheck -Rmodule-loading \
        -I "$MODULE_DIR" -I "$BIN/CLensfunBridge.build" \
        "$WORK/photo_core_probe.swift"; then
    echo "run_benchmark: PhotoCore module at $MODULE_DIR does not expose its public API" >&2
    ls -la "$BIN" >&2 || true
    ls -la "$BIN/Modules" >&2 || true
    find "$BIN" -maxdepth 3 -name 'PhotoCore.swiftmodule*' -print >&2 || true
    exit 2
fi

swiftc -O \
    -I "$MODULE_DIR" -I "$BIN/CLensfunBridge.build" \
    Scripts/benchmark.swift \
    "$BIN"/PhotoCore.build/*.o \
    "$BIN"/CLensfunBridge.build/CLensfunBridge.c.o \
    "$LENSFUN_LIB" \
    -o "$BENCH_BIN" \
    -Xlinker -rpath -Xlinker "$PWD/.dependencies/lensfun/lib"

# The wheel ships a dylib whose install name is an absolute build-path
# (/DLC/lensfunpy/.dylibs/...). Rewrite it to @rpath so the binary runs on any
# machine that has the prepared dependency, including CI.
LENSFUN_INSTALL_NAME="$(otool -D "$LENSFUN_LIB" | tail -n 1)"
if [[ "$LENSFUN_INSTALL_NAME" != "@rpath/liblensfun.0.3.4.dylib" ]]; then
    install_name_tool -change "$LENSFUN_INSTALL_NAME" "@rpath/liblensfun.0.3.4.dylib" "$BENCH_BIN"
fi

"$BENCH_BIN" "$OUTPUT" "$WORK"
