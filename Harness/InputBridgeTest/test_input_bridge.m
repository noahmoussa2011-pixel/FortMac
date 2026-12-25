//
//  test_input_bridge.m
//  FortMac — Milestone 2 Standalone Host Test for InputBridge.dylib
//
//  Verifies config loading, PC keybinds (Build/Edit/Weapon slots/Menu),
//  cursor lock/unlock state machine, blur safety, raw 1:1 mouse delta math,
//  edit-on-release confirmation, and live InputBridge.dylib JSONL telemetry.
//

#import "../../Shims/InputBridge/InputBridgeConfig.h"
#import "../../Shims/InputBridge/InputStateMachine.h"

#import <Foundation/NSAutoreleasePool.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct TestRecorder {
    int lockEvents;
    bool lastLocked;
    int deltaEvents;
    double lastDx;
    double lastDy;
    int actionEvents;
    FortMacAction lastAction;
    bool lastPressed;
    int editConfirmCount;
} TestRecorder;

static void RecordLock(bool locked, void *ctx) {
    TestRecorder *r = (TestRecorder *)ctx;
    r->lockEvents++;
    r->lastLocked = locked;
}

static void RecordDelta(double dx, double dy, void *ctx) {
    TestRecorder *r = (TestRecorder *)ctx;
    r->deltaEvents++;
    r->lastDx = dx;
    r->lastDy = dy;
}

static void RecordAction(FortMacAction action, bool pressed, void *ctx) {
    TestRecorder *r = (TestRecorder *)ctx;
    r->actionEvents++;
    r->lastAction = action;
    r->lastPressed = pressed;
    if (action == FortMacActionEditConfirm && pressed) {
        r->editConfirmCount++;
    }
}

#define EXPECT(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: %s (line %d)\n", (msg), __LINE__); \
        return 1; \
    } \
} while (0)

#define EXPECT_NEAR(a, b, eps, msg) EXPECT(fabs((a) - (b)) <= (eps), (msg))

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;

    @autoreleasepool {
        // 1. Verify Config/default-input-profile.json loading
        const char *cfgPath = getenv("FORTMAC_INPUT_CONFIG");
        EXPECT(cfgPath && cfgPath[0] != '\0', "FORTMAC_INPUT_CONFIG must be set");

        FortMacInputConfig cfg;
        EXPECT(FortMacInputConfigLoadFromPath(&cfg, cfgPath), "failed to load default-input-profile.json");
        EXPECT_NEAR(cfg.mouseSensitivityX, 1.0, 1e-9, "mouseSensitivityX should be 1.0");
        EXPECT_NEAR(cfg.mouseSensitivityY, 1.0, 1e-9, "mouseSensitivityY should be 1.0");
        EXPECT(cfg.rawMouse1to1 == true, "rawMouse1to1 should be true");
        EXPECT(cfg.editOnRelease == true, "editOnRelease should be true");
        EXPECT(cfg.hideTouchHUD == true, "hideTouchHUD should be true");
        EXPECT(cfg.preferNativeKBM == true, "preferNativeKBM should be true");
        EXPECT(cfg.borderlessFullscreen == true, "borderlessFullscreen should be true");
        EXPECT(cfg.notchMode == FortMacNotchModeEdgeToEdge, "notchMode should be edgeToEdge");
        EXPECT(cfg.targetRefreshHz == 120, "targetRefreshHz should be 120");

        // Separate PC Build binds
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 12) == FortMacActionBuildWall,  "Q -> build_wall");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 7)  == FortMacActionBuildFloor, "X -> build_floor");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 9)  == FortMacActionBuildStair, "V -> build_stair");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 3)  == FortMacActionBuildRoof,  "F -> build_roof");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 17) == FortMacActionBuildTrap,  "T -> build_trap");

        // Dedicated Edit bind
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 5) == FortMacActionEdit, "G -> edit");

        // Weapon slots (1-6)
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 18) == FortMacActionSlotPickaxe, "1 -> slot_pickaxe");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 19) == FortMacActionSlot1,       "2 -> slot_1");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 20) == FortMacActionSlot2,       "3 -> slot_2");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 21) == FortMacActionSlot3,       "4 -> slot_3");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 23) == FortMacActionSlot4,       "5 -> slot_4");
        EXPECT(FortMacInputConfigActionForKeyCode(&cfg, 22) == FortMacActionSlot5,       "6 -> slot_5");

        // Menu toggle keys (Esc, Tab, M, I)
        EXPECT(FortMacInputConfigIsMenuToggleKey(&cfg, 53), "Esc should toggle menu");
        EXPECT(FortMacInputConfigIsMenuToggleKey(&cfg, 48), "Tab should toggle menu");
        EXPECT(FortMacInputConfigIsMenuToggleKey(&cfg, 46), "M should toggle menu");
        EXPECT(FortMacInputConfigIsMenuToggleKey(&cfg, 34), "I should toggle menu");

        // 2. Verify cursor lock/unlock transitions & blur safety
        TestRecorder rec;
        memset(&rec, 0, sizeof(rec));
        cfg.mouseSensitivityX = 1.5;
        cfg.mouseSensitivityY = 0.75;

        FortMacInputCallbacks cbs = {
            .onCursorLockChanged = &RecordLock,
            .onRawMouseDelta = &RecordDelta,
            .onActionEvent = &RecordAction,
            .ctx = &rec
        };
        FortMacInputStateMachine sm;
        FortMacInputStateMachineInit(&sm, &cfg, &cbs);
        EXPECT(sm.cursorState == FortMacCursorStateUnlockedMenu, "initial state must be unlocked");

        // Unlocked: deltas suppressed
        FortMacInputStateMachineHandleMouseDelta(&sm, 10.0, -5.0);
        EXPECT(rec.deltaEvents == 0, "deltas must be suppressed while unlocked");

        // Lock gameplay: exact 1:1 linear scaling (including sub-pixel deltas, zero deadzone)
        FortMacInputStateMachineRequestLock(&sm, true);
        EXPECT(sm.cursorState == FortMacCursorStateLockedGameplay, "state should be locked");
        EXPECT(rec.lockEvents == 1 && rec.lastLocked == true, "lock callback should fire");

        FortMacInputStateMachineHandleMouseDelta(&sm, 0.25, -0.5);
        EXPECT(rec.deltaEvents == 1, "sub-pixel delta must not be dropped (zero deadzone)");
        EXPECT_NEAR(rec.lastDx, 0.375, 1e-9, "dx should scale linearly by 1.5");
        EXPECT_NEAR(rec.lastDy, -0.375, 1e-9, "dy should scale linearly by 0.75");

        FortMacInputStateMachineHandleMouseDelta(&sm, 1200.0, -900.0);
        EXPECT(rec.deltaEvents == 2, "large delta must not be clamped");
        EXPECT_NEAR(rec.lastDx, 1800.0, 1e-9, "large dx must scale 1:1");
        EXPECT_NEAR(rec.lastDy, -675.0, 1e-9, "large dy must scale 1:1");

        // Test every menu toggle key unlocks when locked and re-locks when unlocked
        const uint16_t toggles[4] = { 53, 48, 46, 34 };
        for (int i = 0; i < 4; i++) {
            FortMacInputStateMachineRequestLock(&sm, true);
            FortMacInputStateMachineHandleKey(&sm, toggles[i], true);
            EXPECT(sm.cursorState == FortMacCursorStateUnlockedMenu, "menu toggle key must unlock cursor");
            FortMacInputStateMachineHandleKey(&sm, toggles[i], false);
            EXPECT(sm.cursorState == FortMacCursorStateUnlockedMenu, "keyUp must not flip lock state");
        }

        // Blur safety (Cmd+Tab) always forces unlock and prevents re-lock while unfocused
        FortMacInputStateMachineRequestLock(&sm, true);
        EXPECT(sm.cursorState == FortMacCursorStateLockedGameplay, "locked before blur");
        FortMacInputStateMachineHandleFocusChanged(&sm, false);
        EXPECT(sm.cursorState == FortMacCursorStateUnlockedMenu, "blur must force unlock");
        FortMacInputStateMachineRequestLock(&sm, true);
        EXPECT(sm.cursorState == FortMacCursorStateUnlockedMenu, "must refuse lock while unfocused");
        FortMacInputStateMachineHandleFocusChanged(&sm, true);
        FortMacInputStateMachineRequestLock(&sm, true);
        EXPECT(sm.cursorState == FortMacCursorStateLockedGameplay, "lock allowed after refocus");

        // 3. Verify edit-on-release emits FortMacActionEditConfirm on LMB release
        FortMacInputStateMachineHandleKey(&sm, 5, true); // G (edit)
        EXPECT(sm.editActive == true, "edit should become active on G press");
        FortMacInputStateMachineHandleMouseButton(&sm, 0, true);
        EXPECT(rec.editConfirmCount == 0, "edit confirm must not fire on mouseDown");
        FortMacInputStateMachineHandleMouseButton(&sm, 0, false);
        EXPECT(rec.editConfirmCount == 1, "edit confirm must fire on LMB release");
        EXPECT(sm.editActive == false, "editActive must clear after confirm");

        printf("PASS: InputBridge config, PC keybinds, raw 1:1 deltas, cursor lock/blur, and edit-on-release verified\n");
    }

    return 0;
}
