//
//  InputStateMachine.h
//  FortMac — Milestone 2 Cursor Lock, Raw 1:1 Mouse & Action State Machine
//

#ifndef FORTMAC_INPUT_STATE_MACHINE_H
#define FORTMAC_INPUT_STATE_MACHINE_H

#include "InputBridgeConfig.h"
#include <stdbool.h>
#include <stdint.h>

typedef enum FortMacCursorState {
    FortMacCursorStateUnlockedMenu   = 0,
    FortMacCursorStateLockedGameplay = 1
} FortMacCursorState;

typedef struct FortMacInputCallbacks {
    void (*onCursorLockChanged)(bool locked, void *ctx);
    void (*onRawMouseDelta)(double dx, double dy, void *ctx);
    void (*onActionEvent)(FortMacAction action, bool pressed, void *ctx);
    void *ctx;
} FortMacInputCallbacks;

typedef struct FortMacInputStateMachine {
    FortMacInputConfig config;
    FortMacInputCallbacks callbacks;
    FortMacCursorState cursorState;
    bool appFocused;
    bool editActive;
} FortMacInputStateMachine;

#ifdef __cplusplus
extern "C" {
#endif

void FortMacInputStateMachineInit(
    FortMacInputStateMachine *sm,
    const FortMacInputConfig *cfg,
    const FortMacInputCallbacks *callbacks
);

void FortMacInputStateMachineRequestLock(FortMacInputStateMachine *sm, bool locked);
void FortMacInputStateMachineHandleKey(FortMacInputStateMachine *sm, uint16_t keyCode, bool pressed);
void FortMacInputStateMachineHandleMouseDelta(FortMacInputStateMachine *sm, double rawDx, double rawDy);
void FortMacInputStateMachineHandleMouseButton(FortMacInputStateMachine *sm, int button, bool pressed);
void FortMacInputStateMachineHandleFocusChanged(FortMacInputStateMachine *sm, bool focused);

#ifdef __cplusplus
}
#endif

#endif // FORTMAC_INPUT_STATE_MACHINE_H
