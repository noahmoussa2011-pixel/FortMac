//
//  InputBridgeConfig.h
//  FortMac — Milestone 2 Desktop Input & Window Configuration
//

#ifndef FORTMAC_INPUT_BRIDGE_CONFIG_H
#define FORTMAC_INPUT_BRIDGE_CONFIG_H

#include <stdbool.h>
#include <stdint.h>

#define FORTMAC_MAX_MENU_TOGGLE_KEYS 16
#define FORTMAC_MAX_KEY_BINDINGS     32

typedef enum FortMacAction {
    FortMacActionNone = 0,
    FortMacActionMenuToggle,
    FortMacActionMoveForward,
    FortMacActionMoveLeft,
    FortMacActionMoveBackward,
    FortMacActionMoveRight,
    FortMacActionJump,
    FortMacActionCrouch,
    FortMacActionSprint,
    FortMacActionReload,
    FortMacActionUse,
    FortMacActionBuildWall,
    FortMacActionBuildFloor,
    FortMacActionBuildStair,
    FortMacActionBuildRoof,
    FortMacActionBuildTrap,
    FortMacActionEdit,
    FortMacActionEditConfirm,
    FortMacActionSlotPickaxe,
    FortMacActionSlot1,
    FortMacActionSlot2,
    FortMacActionSlot3,
    FortMacActionSlot4,
    FortMacActionSlot5
} FortMacAction;

typedef enum FortMacNotchMode {
    FortMacNotchModeEdgeToEdge = 0,
    FortMacNotchModeBelowNotch = 1
} FortMacNotchMode;

typedef struct FortMacKeyBinding {
    uint16_t keyCode;
    FortMacAction action;
} FortMacKeyBinding;

typedef struct FortMacInputConfig {
    double mouseSensitivityX;
    double mouseSensitivityY;
    bool rawMouse1to1;
    bool editOnRelease;
    bool hideTouchHUD;
    bool preferNativeKBM;
    FortMacNotchMode notchMode;
    bool borderlessFullscreen;
    int targetRefreshHz;

    uint16_t menuToggleKeyCodes[FORTMAC_MAX_MENU_TOGGLE_KEYS];
    int menuToggleCount;

    FortMacKeyBinding bindings[FORTMAC_MAX_KEY_BINDINGS];
    int bindingCount;
} FortMacInputConfig;

#ifdef __cplusplus
extern "C" {
#endif

void FortMacInputConfigSetBuiltInDefaults(FortMacInputConfig *cfg);
bool FortMacInputConfigLoadFromPath(FortMacInputConfig *cfg, const char *path);
bool FortMacInputConfigLoadDefault(FortMacInputConfig *cfg, char *resolvedPathOut, int resolvedPathSize);

bool FortMacInputConfigIsMenuToggleKey(const FortMacInputConfig *cfg, uint16_t keyCode);
FortMacAction FortMacInputConfigActionForKeyCode(const FortMacInputConfig *cfg, uint16_t keyCode);
const char *FortMacActionName(FortMacAction action);
const char *FortMacNotchModeName(FortMacNotchMode mode);

#ifdef __cplusplus
}
#endif

#endif // FORTMAC_INPUT_BRIDGE_CONFIG_H
