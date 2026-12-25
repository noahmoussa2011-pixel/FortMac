# FortMac (Milestone 1)

Native Apple Silicon (`arm64`) macOS Catalyst runtime/CLI patcher and launcher foundation for running a user-supplied, decrypted ARM64 iOS build of Fortnite locally—no cloud streaming, no Windows translation layers, no Epic assets redistributed.

> **Legal & Scope Notice**
> FortMac contains **zero** copyrighted game assets, binaries, encryption keys, or `.ipa` files. It includes **no** HWID spoofers, **no** App Attest / DeviceCheck bypasses, and **no** anti-cheat evasion. All processing happens strictly on a user-provided decrypted `.ipa` on local disk.

## Toolchain Requirements (Lightweight — No Xcode.app Needed)
- macOS Command Line Tools (`xcode-select --install`)
- Swift 5.9+ (tested on Swift 6.3.3)
- `clang` / `codesign` / `unzip` (built into macOS)

## Project Layout
```text
FortMac/
├── Package.swift                 # SwiftPM manifest (RuntimeCore + runtime-cli + tests)
├── Makefile                      # Builds Swift targets + cross-compiles arm64 BootShim.dylib
├── Sources/
│   ├── RuntimeCore/              # Mach-O parser/rewriter, plist & entitlement sanitizer, signer, recipe engine, SHA-256 manifest
│   └── runtime-cli/              # Milestone 1 CLI: inspect, repack, diag
├── Shims/
│   └── BootShim/                 # Objective-C/C dylib: telemetry, crash/exit trap, memory interpose, AudioSession guard, Keychain redirect
├── Recipes/
│   └── recipes.v1.json           # Declarative anchor-based fallback patch recipes
└── Tests/
    └── RuntimeCoreTests/         # Unit tests running locally on x86_64 or arm64
```

## Quick Start (Milestone 1 CLI)
```bash
# Build CLI + cross-compile arm64 BootShim.dylib
make all

# Run unit tests
make test

# Inspect a user-supplied decrypted .ipa
.build/debug/runtime-cli inspect /path/to/Fortnite.ipa

# Repack into a SIP-enabled ad-hoc signed Catalyst .app bundle
.build/debug/runtime-cli repack /path/to/Fortnite.ipa --out ./dist/Fortnite.app --shim ./build/BootShim.dylib

# Export environment/system diagnostics
.build/debug/runtime-cli diag
```

## Harness Verification (`DummyCatalystApp`)
A synthetic, dependency-free harness tests `LC_BUILD_VERSION` rewriting, `repack`, inside-out ad-hoc signing with SIP enabled, `@rpath/BootShim.dylib` loading, App Group container redirection, `os_proc_available_memory` interposition, and JSONL boot telemetry (`dyld_init`, `objc_ready`, `container_redirect`, `exit_trap`).

```bash
# Build arm64 BootShim.dylib (platform 6) + synthetic iOS DummyCatalystApp.ipa (platform 2)
make harness

# Run static + repack (and live arm64 telemetry on Apple Silicon) verification
make harness-verify

# Build, ad-hoc sign, and execute the host macOS smoke test live on this machine
make harness-host
```

## Milestone 2 (`InputBridge.dylib`)
Standalone desktop input, HUD suppression, and windowing shim (separate from `BootShim.dylib` and `RuntimeCore`):
- `Config/default-input-profile.json` — raw 1:1 mouse sensitivity, menu toggle keys (`Esc`/`Tab`/`M`/`I`), separate Build (`Q`/`X`/`V`/`F`/`T`), dedicated Edit (`G`, edit-on-release), weapon slots (`1`–`6`), notch mode (`edgeToEdge` / `belowNotch`), borderless fullscreen, and 120 Hz target.
- `Shims/InputBridge/` — JSON config loader, deterministic cursor-lock & raw-delta state machine, dynamic CoreGraphics/GameController/AppKit/UIKit bridge with opt-in touch-HUD suppression (`CAMetalLayer`-safe).

```bash
# Cross-compile arm64 Mac Catalyst InputBridge.dylib (platform 6)
make input-shim

# Build, ad-hoc sign, and run host unit + telemetry verification
make input-test
```

## Milestone 3 (`FortMac.app` & `FortMac.dmg`)
Native SwiftUI macOS launcher (`Sources/LauncherApp/`) wired directly to `RuntimeCore` and `Config/default-input-profile.json`:
- Drag-and-drop decrypted `.ipa` zone + 4-step pipeline (`Inspect` → `Repack` → `Inject Shims` → `Sign`) + `Launch Fortnite`.
- Compact **Settings** tab for sensitivity, raw 1:1 mouse, edit-on-release, touch HUD suppression, notch mode, 60/120 Hz, and click-to-rebind PC keys.
- `Scripts/package-dmg.sh` bundles `BootShim.dylib`, `InputBridge.dylib`, `recipes.v1.json`, and `default-input-profile.json` inside `FortMac.app`, ad-hoc signs it, and produces `build/FortMac.dmg` via `hdiutil create`.

```bash
# Build release FortMac.app and package build/FortMac.dmg
make dmg
```

Every push to `main` builds and uploads **`FortMac-dmg`** (`build/FortMac.dmg`) alongside **`fortmac-telemetry-logs`** on GitHub Actions (`macos-15` / `arm64`).

## Milestone 1 Status
- [x] SwiftPM + CLT-only build system
- [x] `RuntimeCore` Mach-O inspector & `LC_BUILD_VERSION` → `MACCATALYST` rewriter
- [x] `Info.plist` Catalyst adapter & restricted-entitlement sanitizer
- [x] Inside-out ad-hoc signing (`codesign --force --sign -`, SIP stays enabled)
- [x] `BootShim.dylib` (`arm64`): boot-stage telemetry, `exit`/`_exit`/`abort` backtrace trap, `os_proc_available_memory` interpose, `AVAudioSession` 48 kHz deadlock guard, Keychain/App Group container redirection
- [x] Milestone 2: `InputBridge.dylib` (raw 1:1 mouse lock, menu-aware cursor state machine, PC keybinds, edit-on-release, touch HUD suppression, borderless fullscreen/notch window config)
- [x] Milestone 3: Lightweight SwiftUI `FortMac.app` launcher + `FortMac.dmg` CI packaging
