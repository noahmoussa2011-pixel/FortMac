//
//  InputStateMachine.m
//  FortMac — Milestone 2 Cursor Lock, Raw 1:1 Mouse & Action State Machine
//

#import "InputStateMachine.h"
#include <string.h>

static void SetCursorState(FortMacInputStateMachine *sm, FortMacCursorState next) {
    if (sm->cursorState == next) return;
    sm->cursorState = next;
    if (next == FortMacCursorStateUnlockedMenu) {
        sm->editActive = false;
    }
    if (sm->callbacks.onCursorLockChanged) {
        sm->callbacks.onCursorLockChanged(
            next == FortMacCursorStateLockedGameplay,
            sm->callbacks.ctx
        );
    }
}

void FortMacInputStateMachineInit(
    FortMacInputStateMachine *sm,
    const FortMacInputConfig *cfg,
    const FortMacInputCallbacks *callbacks
) {
    if (!sm) return;
    memset(sm, 0, sizeof(*sm));
    if (cfg) {
        sm->config = *cfg;
    } else {
        FortMacInputConfigSetBuiltInDefaults(&sm->config);
    }
    if (callbacks) {
        sm->callbacks = *callbacks;
    }
    sm->cursorState = FortMacCursorStateUnlockedMenu;
    sm->appFocused = true;
    sm->editActive = false;
}

void FortMacInputStateMachineRequestLock(FortMacInputStateMachine *sm, bool locked) {
    if (!sm) return;
    if (locked && !sm->appFocused) {
        SetCursorState(sm, FortMacCursorStateUnlockedMenu);
        return;
    }
    SetCursorState(sm, locked ? FortMacCursorStateLockedGameplay : FortMacCursorStateUnlockedMenu);
}

void FortMacInputStateMachineHandleKey(FortMacInputStateMachine *sm, uint16_t keyCode, bool pressed) {
    if (!sm) return;

    if (FortMacInputConfigIsMenuToggleKey(&sm->config, keyCode)) {
        if (pressed) {
            bool willLock = (sm->cursorState == FortMacCursorStateUnlockedMenu);
            FortMacInputStateMachineRequestLock(sm, willLock);
            if (sm->callbacks.onActionEvent) {
                sm->callbacks.onActionEvent(FortMacActionMenuToggle, true, sm->callbacks.ctx);
            }
        }
        return;
    }

    FortMacAction action = FortMacInputConfigActionForKeyCode(&sm->config, keyCode);
    if (action == FortMacActionNone) return;

    if (action == FortMacActionEdit) {
        if (pressed) {
            sm->editActive = true;
        }
    }

    if (sm->callbacks.onActionEvent) {
        sm->callbacks.onActionEvent(action, pressed, sm->callbacks.ctx);
    }
}

void FortMacInputStateMachineHandleMouseDelta(FortMacInputStateMachine *sm, double rawDx, double rawDy) {
    if (!sm) return;
    if (sm->cursorState != FortMacCursorStateLockedGameplay) return;
    if (!sm->callbacks.onRawMouseDelta) return;

    // Strict 1:1 linear pass-through: zero deadzone, zero clamping, zero smoothing.
    double dx = rawDx * sm->config.mouseSensitivityX;
    double dy = rawDy * sm->config.mouseSensitivityY;
    sm->callbacks.onRawMouseDelta(dx, dy, sm->callbacks.ctx);
}

void FortMacInputStateMachineHandleMouseButton(FortMacInputStateMachine *sm, int button, bool pressed) {
    if (!sm) return;
    if (button == 0 && !pressed && sm->editActive && sm->config.editOnRelease) {
        sm->editActive = false;
        if (sm->callbacks.onActionEvent) {
            sm->callbacks.onActionEvent(FortMacActionEditConfirm, true, sm->callbacks.ctx);
        }
    }
}

void FortMacInputStateMachineHandleFocusChanged(FortMacInputStateMachine *sm, bool focused) {
    if (!sm) return;
    sm->appFocused = focused;
    if (!focused) {
        // Cmd+Tab / app blur always releases cursor lock immediately.
        SetCursorState(sm, FortMacCursorStateUnlockedMenu);
    }
}
