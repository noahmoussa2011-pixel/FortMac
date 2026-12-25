//
//  InputBridgeConfig.m
//  FortMac — Milestone 2 Desktop Input & Window Configuration
//

#import "InputBridgeConfig.h"

#import <Foundation/NSArray.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSJSONSerialization.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSString.h>
#import <Foundation/NSValue.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void AddBinding(FortMacInputConfig *cfg, uint16_t keyCode, FortMacAction action) {
    if (cfg->bindingCount >= FORTMAC_MAX_KEY_BINDINGS) return;
    cfg->bindings[cfg->bindingCount].keyCode = keyCode;
    cfg->bindings[cfg->bindingCount].action = action;
    cfg->bindingCount++;
}

static FortMacAction ActionFromString(NSString *name) {
    if ([name isEqualToString:@"move_forward"])  return FortMacActionMoveForward;
    if ([name isEqualToString:@"move_left"])     return FortMacActionMoveLeft;
    if ([name isEqualToString:@"move_backward"]) return FortMacActionMoveBackward;
    if ([name isEqualToString:@"move_right"])    return FortMacActionMoveRight;
    if ([name isEqualToString:@"jump"])          return FortMacActionJump;
    if ([name isEqualToString:@"crouch"])        return FortMacActionCrouch;
    if ([name isEqualToString:@"sprint"])        return FortMacActionSprint;
    if ([name isEqualToString:@"reload"])        return FortMacActionReload;
    if ([name isEqualToString:@"use"])           return FortMacActionUse;
    if ([name isEqualToString:@"build_wall"])    return FortMacActionBuildWall;
    if ([name isEqualToString:@"build_floor"])   return FortMacActionBuildFloor;
    if ([name isEqualToString:@"build_stair"])   return FortMacActionBuildStair;
    if ([name isEqualToString:@"build_roof"])    return FortMacActionBuildRoof;
    if ([name isEqualToString:@"build_trap"])    return FortMacActionBuildTrap;
    if ([name isEqualToString:@"edit"])          return FortMacActionEdit;
    if ([name isEqualToString:@"edit_confirm"])  return FortMacActionEditConfirm;
    if ([name isEqualToString:@"slot_pickaxe"])  return FortMacActionSlotPickaxe;
    if ([name isEqualToString:@"slot_1"])        return FortMacActionSlot1;
    if ([name isEqualToString:@"slot_2"])        return FortMacActionSlot2;
    if ([name isEqualToString:@"slot_3"])        return FortMacActionSlot3;
    if ([name isEqualToString:@"slot_4"])        return FortMacActionSlot4;
    if ([name isEqualToString:@"slot_5"])        return FortMacActionSlot5;
    return FortMacActionNone;
}

const char *FortMacActionName(FortMacAction action) {
    switch (action) {
        case FortMacActionNone:         return "none";
        case FortMacActionMenuToggle:   return "menu_toggle";
        case FortMacActionMoveForward:  return "move_forward";
        case FortMacActionMoveLeft:     return "move_left";
        case FortMacActionMoveBackward: return "move_backward";
        case FortMacActionMoveRight:    return "move_right";
        case FortMacActionJump:         return "jump";
        case FortMacActionCrouch:       return "crouch";
        case FortMacActionSprint:       return "sprint";
        case FortMacActionReload:       return "reload";
        case FortMacActionUse:          return "use";
        case FortMacActionBuildWall:    return "build_wall";
        case FortMacActionBuildFloor:   return "build_floor";
        case FortMacActionBuildStair:   return "build_stair";
        case FortMacActionBuildRoof:    return "build_roof";
        case FortMacActionBuildTrap:    return "build_trap";
        case FortMacActionEdit:         return "edit";
        case FortMacActionEditConfirm:  return "edit_confirm";
        case FortMacActionSlotPickaxe:  return "slot_pickaxe";
        case FortMacActionSlot1:        return "slot_1";
        case FortMacActionSlot2:        return "slot_2";
        case FortMacActionSlot3:        return "slot_3";
        case FortMacActionSlot4:        return "slot_4";
        case FortMacActionSlot5:        return "slot_5";
    }
    return "unknown";
}

const char *FortMacNotchModeName(FortMacNotchMode mode) {
    return (mode == FortMacNotchModeBelowNotch) ? "belowNotch" : "edgeToEdge";
}

void FortMacInputConfigSetBuiltInDefaults(FortMacInputConfig *cfg) {
    if (!cfg) return;
    memset(cfg, 0, sizeof(*cfg));

    cfg->mouseSensitivityX = 1.0;
    cfg->mouseSensitivityY = 1.0;
    cfg->rawMouse1to1 = true;
    cfg->editOnRelease = true;
    cfg->hideTouchHUD = true;
    cfg->preferNativeKBM = true;
    cfg->notchMode = FortMacNotchModeEdgeToEdge;
    cfg->borderlessFullscreen = true;
    cfg->targetRefreshHz = 120;

    // Esc (53), Tab (48), M (46), I (34)
    cfg->menuToggleKeyCodes[0] = 53;
    cfg->menuToggleKeyCodes[1] = 48;
    cfg->menuToggleKeyCodes[2] = 46;
    cfg->menuToggleKeyCodes[3] = 34;
    cfg->menuToggleCount = 4;

    // Movement / combat
    AddBinding(cfg, 13, FortMacActionMoveForward);  // W
    AddBinding(cfg, 0,  FortMacActionMoveLeft);     // A
    AddBinding(cfg, 1,  FortMacActionMoveBackward); // S
    AddBinding(cfg, 2,  FortMacActionMoveRight);    // D
    AddBinding(cfg, 49, FortMacActionJump);         // Space
    AddBinding(cfg, 8,  FortMacActionCrouch);       // C
    AddBinding(cfg, 56, FortMacActionSprint);       // LShift
    AddBinding(cfg, 15, FortMacActionReload);       // R
    AddBinding(cfg, 14, FortMacActionUse);          // E

    // Separate Build binds
    AddBinding(cfg, 12, FortMacActionBuildWall);    // Q
    AddBinding(cfg, 7,  FortMacActionBuildFloor);   // X
    AddBinding(cfg, 9,  FortMacActionBuildStair);   // V
    AddBinding(cfg, 3,  FortMacActionBuildRoof);    // F
    AddBinding(cfg, 17, FortMacActionBuildTrap);    // T

    // Dedicated Edit
    AddBinding(cfg, 5,  FortMacActionEdit);         // G

    // Weapon slots (1-6)
    AddBinding(cfg, 18, FortMacActionSlotPickaxe);  // 1
    AddBinding(cfg, 19, FortMacActionSlot1);        // 2
    AddBinding(cfg, 20, FortMacActionSlot2);        // 3
    AddBinding(cfg, 21, FortMacActionSlot3);        // 4
    AddBinding(cfg, 23, FortMacActionSlot4);        // 5
    AddBinding(cfg, 22, FortMacActionSlot5);        // 6
}

bool FortMacInputConfigLoadFromPath(FortMacInputConfig *cfg, const char *path) {
    if (!cfg || !path || path[0] == '\0') return false;

    @autoreleasepool {
        NSString *nsPath = [NSString stringWithUTF8String:path];
        if (![[NSFileManager defaultManager] fileExistsAtPath:nsPath]) {
            return false;
        }
        NSData *data = [NSData dataWithContentsOfFile:nsPath];
        if (!data) return false;

        NSError *err = nil;
        id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
        if (err || ![root isKindOfClass:[NSDictionary class]]) {
            return false;
        }

        FortMacInputConfigSetBuiltInDefaults(cfg);
        NSDictionary *dict = (NSDictionary *)root;

        if ([dict[@"mouseSensitivityX"] isKindOfClass:[NSNumber class]]) {
            cfg->mouseSensitivityX = [dict[@"mouseSensitivityX"] doubleValue];
        }
        if ([dict[@"mouseSensitivityY"] isKindOfClass:[NSNumber class]]) {
            cfg->mouseSensitivityY = [dict[@"mouseSensitivityY"] doubleValue];
        }
        if ([dict[@"rawMouse1to1"] isKindOfClass:[NSNumber class]]) {
            cfg->rawMouse1to1 = [dict[@"rawMouse1to1"] boolValue];
        }
        if ([dict[@"editOnRelease"] isKindOfClass:[NSNumber class]]) {
            cfg->editOnRelease = [dict[@"editOnRelease"] boolValue];
        }
        if ([dict[@"hideTouchHUD"] isKindOfClass:[NSNumber class]]) {
            cfg->hideTouchHUD = [dict[@"hideTouchHUD"] boolValue];
        }
        if ([dict[@"preferNativeKBM"] isKindOfClass:[NSNumber class]]) {
            cfg->preferNativeKBM = [dict[@"preferNativeKBM"] boolValue];
        }
        if ([dict[@"borderlessFullscreen"] isKindOfClass:[NSNumber class]]) {
            cfg->borderlessFullscreen = [dict[@"borderlessFullscreen"] boolValue];
        }
        if ([dict[@"targetRefreshHz"] isKindOfClass:[NSNumber class]]) {
            cfg->targetRefreshHz = [dict[@"targetRefreshHz"] intValue];
        }
        if ([dict[@"notchMode"] isKindOfClass:[NSString class]]) {
            NSString *mode = dict[@"notchMode"];
            cfg->notchMode = [mode isEqualToString:@"belowNotch"]
                ? FortMacNotchModeBelowNotch
                : FortMacNotchModeEdgeToEdge;
        }

        if ([dict[@"menuToggleKeyCodes"] isKindOfClass:[NSArray class]]) {
            NSArray *arr = dict[@"menuToggleKeyCodes"];
            cfg->menuToggleCount = 0;
            for (id item in arr) {
                if ([item isKindOfClass:[NSNumber class]] &&
                    cfg->menuToggleCount < FORTMAC_MAX_MENU_TOGGLE_KEYS) {
                    cfg->menuToggleKeyCodes[cfg->menuToggleCount++] =
                        (uint16_t)[item unsignedIntValue];
                }
            }
        }

        if ([dict[@"bindings"] isKindOfClass:[NSDictionary class]]) {
            NSDictionary *bindings = dict[@"bindings"];
            cfg->bindingCount = 0;
            for (id key in bindings) {
                if (![key isKindOfClass:[NSString class]]) continue;
                id val = bindings[key];
                if (![val isKindOfClass:[NSNumber class]]) continue;
                FortMacAction action = ActionFromString((NSString *)key);
                if (action != FortMacActionNone) {
                    AddBinding(cfg, (uint16_t)[val unsignedIntValue], action);
                }
            }
        }

        return true;
    }
}

bool FortMacInputConfigLoadDefault(FortMacInputConfig *cfg, char *resolvedPathOut, int resolvedPathSize) {
    if (!cfg) return false;
    FortMacInputConfigSetBuiltInDefaults(cfg);

    const char *envPath = getenv("FORTMAC_INPUT_CONFIG");
    if (envPath && envPath[0] != '\0') {
        if (FortMacInputConfigLoadFromPath(cfg, envPath)) {
            if (resolvedPathOut && resolvedPathSize > 0) {
                snprintf(resolvedPathOut, (size_t)resolvedPathSize, "%s", envPath);
            }
            return true;
        }
    }

    @autoreleasepool {
        NSString *appSupport = NSSearchPathForDirectoriesInDomains(
            NSApplicationSupportDirectory, NSUserDomainMask, YES
        ).firstObject;
        if (appSupport) {
            NSString *userProfile = [appSupport stringByAppendingPathComponent:@"FortMac/input-profile.json"];
            if (FortMacInputConfigLoadFromPath(cfg, userProfile.UTF8String)) {
                if (resolvedPathOut && resolvedPathSize > 0) {
                    snprintf(resolvedPathOut, (size_t)resolvedPathSize, "%s", userProfile.UTF8String);
                }
                return true;
            }
        }
    }

    if (resolvedPathOut && resolvedPathSize > 0) {
        snprintf(resolvedPathOut, (size_t)resolvedPathSize, "built-in-defaults");
    }
    return false;
}

bool FortMacInputConfigIsMenuToggleKey(const FortMacInputConfig *cfg, uint16_t keyCode) {
    if (!cfg) return false;
    for (int i = 0; i < cfg->menuToggleCount; i++) {
        if (cfg->menuToggleKeyCodes[i] == keyCode) return true;
    }
    return false;
}

FortMacAction FortMacInputConfigActionForKeyCode(const FortMacInputConfig *cfg, uint16_t keyCode) {
    if (!cfg) return FortMacActionNone;
    if (FortMacInputConfigIsMenuToggleKey(cfg, keyCode)) {
        return FortMacActionMenuToggle;
    }
    for (int i = 0; i < cfg->bindingCount; i++) {
        if (cfg->bindings[i].keyCode == keyCode) {
            return cfg->bindings[i].action;
        }
    }
    return FortMacActionNone;
}
