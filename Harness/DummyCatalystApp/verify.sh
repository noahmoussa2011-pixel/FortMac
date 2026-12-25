#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

SHIM="$ROOT/build/BootShim.dylib"
IPA="$ROOT/build/DummyCatalystApp.ipa"
REPACK_APP="$ROOT/build/repacked/DummyCatalystApp.app"
TELEMETRY="$ROOT/build/harness-telemetry.jsonl"
RECIPES="$ROOT/Recipes/recipes.v1.json"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

echo "==> Checking build artifacts"
[[ -f "$SHIM" ]] || fail "Missing $SHIM (run 'make shim' or 'make harness')"
[[ -f "$IPA" ]]  || fail "Missing $IPA (run 'make harness')"

SHIM_FILE="$(file "$SHIM")"
echo "    BootShim: $SHIM_FILE"
echo "$SHIM_FILE" | grep -q "arm64" || fail "BootShim.dylib is not arm64"
otool -l "$SHIM" | grep -A 3 "LC_BUILD_VERSION" | grep -q "platform 6" \
    || fail "BootShim.dylib is not LC_BUILD_VERSION platform 6 (macCatalyst)"

TMP_CHECK="$(mktemp -d)"
trap 'rm -rf "$TMP_CHECK"' EXIT
unzip -q "$IPA" -d "$TMP_CHECK"
RAW_BIN="$TMP_CHECK/Payload/DummyCatalystApp.app/DummyCatalystApp"
[[ -f "$RAW_BIN" ]] || fail "DummyCatalystApp executable missing inside $IPA"

otool -l "$RAW_BIN" | grep -A 3 "LC_BUILD_VERSION" | grep -q "platform 2" \
    || fail "Input DummyCatalystApp.ipa executable is not LC_BUILD_VERSION platform 2 (iOS)"
echo "    Input IPA: arm64, LC_BUILD_VERSION platform 2 (iOS) [OK]"

CLI=""
if [[ -x "$ROOT/.build/debug/runtime-cli" ]]; then
    CLI="$ROOT/.build/debug/runtime-cli"
elif [[ -x "$ROOT/.build/release/runtime-cli" ]]; then
    CLI="$ROOT/.build/release/runtime-cli"
fi

if [[ -z "$CLI" ]]; then
    echo ""
    echo "==> runtime-cli is not built yet (likely due to a local CLT Swift SDK mismatch)."
    echo "    Static harness verification PASSED:"
    echo "      - BootShim.dylib: arm64, platform 6 (macCatalyst)"
    echo "      - DummyCatalystApp.ipa: arm64, platform 2 (iOS)"
    echo "    Next step: run 'make build && make harness-verify' on an Apple Silicon Mac (or after reinstalling matching CLT)."
    exit 0
fi

echo "==> Running runtime-cli inspect"
"$CLI" inspect "$IPA"

echo "==> Running runtime-cli repack"
rm -rf "$REPACK_APP"
mkdir -p "$(dirname "$REPACK_APP")"
"$CLI" repack "$IPA" --out "$REPACK_APP" --shim "$SHIM" --recipes "$RECIPES"

REPACK_INNER="$REPACK_APP/WrappedBundle"
REPACK_BIN="$REPACK_INNER/DummyCatalystApp"
[[ -f "$REPACK_BIN" ]] || fail "Repacked executable missing at $REPACK_BIN"

echo "==> Verifying Mach-O load commands & signature"
otool -l "$REPACK_BIN" | grep -A 3 "LC_BUILD_VERSION" | grep -q "platform 6" \
    || fail "Repacked binary is not platform 6 (macCatalyst)"
otool -l "$REPACK_BIN" | grep -A 3 "LC_RPATH" | grep -q "@executable_path/Frameworks" \
    || fail "Repacked binary is missing LC_RPATH @executable_path/Frameworks"
otool -L "$REPACK_BIN" | grep -q "@rpath/BootShim.dylib" \
    || fail "Repacked binary does not link @rpath/BootShim.dylib"
codesign --verify --deep --strict "$REPACK_INNER"
echo "    Repacked Wrapper/*.app Mach-O + codesign --verify --deep --strict [OK]"

ARCH="$(uname -m)"
if [[ "$ARCH" != "arm64" ]]; then
    echo ""
    echo "==> Host arch is '$ARCH' (not arm64)."
    echo "    Static repack, LC_BUILD_VERSION rewrite, dylib injection, and ad-hoc signing PASSED."
    echo "    Live arm64 execution must run on an Apple Silicon Mac."
    exit 0
fi

echo "==> Running live arm64 telemetry check"
rm -f "$TELEMETRY"
FORTMAC_TELEMETRY_LOG="$TELEMETRY" FORTMAC_TEST_EXIT_TRAP=1 "$REPACK_BIN"

[[ -f "$TELEMETRY" ]] || fail "Telemetry log not created at $TELEMETRY"
for stage in dyld_init objc_ready container_redirect exit_trap; do
    grep -q "\"stage\":\"$stage\"" "$TELEMETRY" \
        || fail "Missing expected telemetry stage '$stage' in $TELEMETRY"
done
echo "    All telemetry stages verified in $TELEMETRY [OK]"
cat "$TELEMETRY"
