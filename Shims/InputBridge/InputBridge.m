//
//  InputBridge.m
//  FortMac — Milestone 2 Desktop Input, HUD Suppression & Window Bridge Dylib
//
//  Completely independent from BootShim.dylib and RuntimeCore.
//  Environment variables:
//    FORTMAC_INPUT_CONFIG         Path to JSON input profile override.
//    FORTMAC_INPUT_TELEMETRY_LOG  Optional JSONL output file path.
//    FORTMAC_INPUT_HEADLESS=1     Skip CGEventTap / hardware cursor grab (for CI/tests).
//

#import "InputBridgeConfig.h"
#import "InputStateMachine.h"
#import "NativeHostBridge.h"

#import <Foundation/NSAutoreleasePool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

static FortMacInputConfig gConfig;
static FortMacInputStateMachine gStateMachine;
static bool gHeadless = false;

void FortMacInputLogEvent(const char *stage, const char *detail) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    long long ms = (long long)tv.tv_sec * 1000LL + (tv.tv_usec / 1000);

    char line[1024];
    int len = snprintf(
        line, sizeof(line),
        "{\"ts_ms\":%lld,\"pid\":%d,\"stage\":\"%s\",\"detail\":\"%s\"}\n",
        ms, getpid(), stage ? stage : "unknown", detail ? detail : ""
    );
    if (len > 0) {
        fwrite(line, 1, (size_t)len, stderr);
        fflush(stderr);

        const char *logPath = getenv("FORTMAC_INPUT_TELEMETRY_LOG");
        if (logPath && logPath[0] != '\0') {
            FILE *fp = fopen(logPath, "a");
            if (fp) {
                fwrite(line, 1, (size_t)len, fp);
                fclose(fp);
            }
        }
    }
}

static void OnCursorLockChanged(bool locked, void *ctx) {
    (void)ctx;
    FortMacInputLogEvent("cursor_lock", locked ? "locked_gameplay" : "unlocked_menu");
    if (!gHeadless) {
        FortMacNativeBridgeApplyCursorLock(locked);
    }
}

static void OnRawMouseDelta(double dx, double dy, void *ctx) {
    (void)ctx;
    // Future GameController / UITouch synthesis consumer hooks here.
    // Raw 1:1 delta preserved without deadzone, clamping, or smoothing.
    (void)dx;
    (void)dy;
}

static void OnActionEvent(FortMacAction action, bool pressed, void *ctx) {
    (void)ctx;
    (void)action;
    (void)pressed;
    // Future native GCMouse/GCKeyboard & hybrid UITouch dispatcher hooks here.
}

__attribute__((constructor))
static void FortMacInputBridgeInit(void) {
    @autoreleasepool {
        const char *headlessEnv = getenv("FORTMAC_INPUT_HEADLESS");
        gHeadless = (headlessEnv && strcmp(headlessEnv, "1") == 0);

        FortMacInputLogEvent("input_bridge_init", gHeadless ? "FortMac InputBridge v1 (headless)" : "FortMac InputBridge v1");

        char resolvedPath[512];
        resolvedPath[0] = '\0';
        FortMacInputConfigLoadDefault(&gConfig, resolvedPath, (int)sizeof(resolvedPath));

        char cfgDetail[768];
        snprintf(cfgDetail, sizeof(cfgDetail),
                 "source=%s sens=%.2fx%.2f raw1to1=%d editOnRelease=%d hideTouchHUD=%d bindings=%d",
                 resolvedPath,
                 gConfig.mouseSensitivityX,
                 gConfig.mouseSensitivityY,
                 gConfig.rawMouse1to1 ? 1 : 0,
                 gConfig.editOnRelease ? 1 : 0,
                 gConfig.hideTouchHUD ? 1 : 0,
                 gConfig.bindingCount);
        FortMacInputLogEvent("input_profile_loaded", cfgDetail);

        FortMacInputCallbacks cbs = {
            .onCursorLockChanged = &OnCursorLockChanged,
            .onRawMouseDelta = &OnRawMouseDelta,
            .onActionEvent = &OnActionEvent,
            .ctx = NULL
        };
        FortMacInputStateMachineInit(&gStateMachine, &gConfig, &cbs);

        FortMacNativeBridgeProbeKBMAndHUD(&gConfig);
        FortMacNativeBridgeConfigureWindow(&gStateMachine, &gConfig);

        if (!gHeadless) {
            FortMacNativeBridgeStartEventTap(&gStateMachine);
        }
    }
}
