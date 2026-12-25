//
//  NativeHostBridge.h
//  FortMac — Milestone 2 Dynamic CoreGraphics / GameController / Window Bridge
//

#ifndef FORTMAC_NATIVE_HOST_BRIDGE_H
#define FORTMAC_NATIVE_HOST_BRIDGE_H

#include "InputBridgeConfig.h"
#include "InputStateMachine.h"
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// Implemented in InputBridge.m (JSONL telemetry output).
void FortMacInputLogEvent(const char *stage, const char *detail);

// Probes GameController (GCMouse / GCKeyboard) and installs opt-in touch HUD suppression
// if running under UIKitForMac / Mac Catalyst.
void FortMacNativeBridgeProbeKBMAndHUD(const FortMacInputConfig *cfg);

// Configures Catalyst backing NSWindow (borderless/fullscreen/notch/Dock auto-hide)
// and registers focus/blur observers wired to the state machine.
void FortMacNativeBridgeConfigureWindow(FortMacInputStateMachine *sm, const FortMacInputConfig *cfg);

// Updates hardware cursor lock (CGAssociateMouseAndMouseCursorPosition + hide/show).
void FortMacNativeBridgeApplyCursorLock(bool locked);

// Installs raw CGEventTap for unaccelerated mouse deltas and desktop keybinds.
// Returns true if active, false if skipped or permission missing.
bool FortMacNativeBridgeStartEventTap(FortMacInputStateMachine *sm);

#ifdef __cplusplus
}
#endif

#endif // FORTMAC_NATIVE_HOST_BRIDGE_H
