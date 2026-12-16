#!/bin/bash
# 构建并运行 WiFiSwitchCore 的离线自测（不调用 networksetup、不改动系统网络）。
# 用法：./scripts/run-tests.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

mkdir -p .build/tmp .build/cache/clang .build/cache/swift .build/swiftpm-cache .build/config .build/security
export TMPDIR="$ROOT/.build/tmp"
export CLANG_MODULE_CACHE_PATH="$ROOT/.build/cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.build/cache/swift"

swift build --disable-sandbox --scratch-path "$ROOT/.build" \
    --cache-path "$ROOT/.build/swiftpm-cache" --config-path "$ROOT/.build/config" \
    --security-path "$ROOT/.build/security" --product WiFiSwitchSelfTest

exec "$ROOT/.build/debug/WiFiSwitchSelfTest" "$@"
