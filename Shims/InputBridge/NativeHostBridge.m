//
//  NativeHostBridge.m
//  FortMac — Milestone 2 Dynamic CoreGraphics / GameController / Window Bridge
//
//  Uses dlopen/dlsym + NSClassFromString + typed objc_msgSend so this shim
//  compiles cleanly on both arm64-apple-ios14.0-macabi and host x86_64 macOS
//  without importing umbrella AppKit/UIKit/CoreGraphics/Foundation headers.
//

#import "NativeHostBridge.h"

#import <CoreFoundation/CFMachPort.h>
#import <CoreFoundation/CFRunLoop.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSNotification.h>
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

// CoreGraphics constants (values are ABI-stable across macOS releases).
enum {
    kFM_CGHIDEventTap = 0,
    kFM_CGHeadInsertEventTap = 0,
    kFM_CGEventTapOptionListenOnly = 1,

    kFM_CGEventLeftMouseDown = 1,
    kFM_CGEventLeftMouseUp = 2,
    kFM_CGEventRightMouseDown = 3,
    kFM_CGEventRightMouseUp = 4,
    kFM_CGEventMouseMoved = 5,
    kFM_CGEventLeftMouseDragged = 6,
    kFM_CGEventRightMouseDragged = 7,
    kFM_CGEventKeyDown = 10,
    kFM_CGEventKeyUp = 11,

    kFM_CGMouseEventDeltaX = 4,
    kFM_CGMouseEventDeltaY = 5,
    kFM_CGKeyboardEventKeycode = 9
};

typedef uint32_t FM_CGDirectDisplayID;
typedef uint32_t FM_CGEventType;
typedef uint64_t FM_CGEventMask;
typedef void *FM_CGEventRef;
typedef void *FM_CGEventTapProxy;
typedef FM_CGEventRef (*FM_CGEventTapCallBack)(
    FM_CGEventTapProxy proxy,
    FM_CGEventType type,
    FM_CGEventRef event,
    void *userInfo
);

typedef int32_t (*FM_CGAssociateMouseFn)(int connected);
typedef int32_t (*FM_CGDisplayCursorFn)(FM_CGDirectDisplayID display);
typedef FM_CGDirectDisplayID (*FM_CGMainDisplayIDFn)(void);
typedef CFMachPortRef (*FM_CGEventTapCreateFn)(
    uint32_t tap,
    uint32_t place,
    uint32_t options,
    FM_CGEventMask eventsOfInterest,
    FM_CGEventTapCallBack callback,
    void *userInfo
);
typedef void (*FM_CGEventTapEnableFn)(CFMachPortRef tap, bool enable);
typedef double (*FM_CGEventGetDoubleFn)(FM_CGEventRef event, uint32_t field);
typedef int64_t (*FM_CGEventGetIntFn)(FM_CGEventRef event, uint32_t field);

typedef struct FM_CGAPI {
    bool loaded;
    FM_CGAssociateMouseFn associateMouse;
    FM_CGDisplayCursorFn hideCursor;
    FM_CGDisplayCursorFn showCursor;
    FM_CGMainDisplayIDFn mainDisplayID;
    FM_CGEventTapCreateFn eventTapCreate;
    FM_CGEventTapEnableFn eventTapEnable;
    FM_CGEventGetDoubleFn getDouble;
    FM_CGEventGetIntFn getInt;
} FM_CGAPI;

static FM_CGAPI gCG;
static CFMachPortRef gEventTap = NULL;
static FortMacInputStateMachine *gActiveSM = NULL;
static FortMacInputConfig gWindowConfig;
static bool gHasWindowConfig = false;
static bool gCursorHidden = false;

static void LoadCoreGraphicsAPI(void) {
    if (gCG.loaded) return;
    gCG.loaded = true;

    void *handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY);
    if (!handle) {
        FortMacInputLogEvent("input_cg_load", "failed to dlopen CoreGraphics");
        return;
    }

    gCG.associateMouse = (FM_CGAssociateMouseFn)dlsym(handle, "CGAssociateMouseAndMouseCursorPosition");
    gCG.hideCursor     = (FM_CGDisplayCursorFn)dlsym(handle, "CGDisplayHideCursor");
    gCG.showCursor     = (FM_CGDisplayCursorFn)dlsym(handle, "CGDisplayShowCursor");
    gCG.mainDisplayID  = (FM_CGMainDisplayIDFn)dlsym(handle, "CGMainDisplayID");
    gCG.eventTapCreate = (FM_CGEventTapCreateFn)dlsym(handle, "CGEventTapCreate");
    gCG.eventTapEnable = (FM_CGEventTapEnableFn)dlsym(handle, "CGEventTapEnable");
    gCG.getDouble      = (FM_CGEventGetDoubleFn)dlsym(handle, "CGEventGetDoubleValueField");
    gCG.getInt         = (FM_CGEventGetIntFn)dlsym(handle, "CGEventGetIntegerValueField");
}

static FM_CGEventRef FortMacEventTapCallback(
    FM_CGEventTapProxy proxy,
    FM_CGEventType type,
    FM_CGEventRef event,
    void *userInfo
) {
    (void)proxy;
    FortMacInputStateMachine *sm = (FortMacInputStateMachine *)userInfo;
    if (!sm || !event) return event;

    switch (type) {
        case kFM_CGEventMouseMoved:
        case kFM_CGEventLeftMouseDragged:
        case kFM_CGEventRightMouseDragged:
            if (gCG.getDouble) {
                double dx = gCG.getDouble(event, kFM_CGMouseEventDeltaX);
                double dy = gCG.getDouble(event, kFM_CGMouseEventDeltaY);
                if (dx != 0.0 || dy != 0.0) {
                    FortMacInputStateMachineHandleMouseDelta(sm, dx, dy);
                }
            }
            break;

        case kFM_CGEventLeftMouseDown:
            FortMacInputStateMachineHandleMouseButton(sm, 0, true);
            break;
        case kFM_CGEventLeftMouseUp:
            FortMacInputStateMachineHandleMouseButton(sm, 0, false);
            break;
        case kFM_CGEventRightMouseDown:
            FortMacInputStateMachineHandleMouseButton(sm, 1, true);
            break;
        case kFM_CGEventRightMouseUp:
            FortMacInputStateMachineHandleMouseButton(sm, 1, false);
            break;

        case kFM_CGEventKeyDown:
            if (gCG.getInt) {
                uint16_t kc = (uint16_t)gCG.getInt(event, kFM_CGKeyboardEventKeycode);
                FortMacInputStateMachineHandleKey(sm, kc, true);
            }
            break;
        case kFM_CGEventKeyUp:
            if (gCG.getInt) {
                uint16_t kc = (uint16_t)gCG.getInt(event, kFM_CGKeyboardEventKeycode);
                FortMacInputStateMachineHandleKey(sm, kc, false);
            }
            break;

        default:
            break;
    }

    return event;
}

#pragma mark - Opt-in Mobile Touch HUD Suppression (Catalyst UIView only)

static BOOL ClassNameLooksLikeTouchHUD(Class cls) {
    if (!cls) return NO;
    const char *name = class_getName(cls);
    if (!name) return NO;
    return (strstr(name, "TouchControl") != NULL ||
            strstr(name, "VirtualJoystick") != NULL ||
            strstr(name, "MobileHUD") != NULL ||
            strstr(name, "TouchOverlay") != NULL ||
            strstr(name, "TouchButton") != NULL);
}

static BOOL ViewUsesMetalLayer(id view) {
    if (!view) return NO;
    SEL layerSel = NSSelectorFromString(@"layer");
    if (![view respondsToSelector:layerSel]) return NO;
    id layer = ((id (*)(id, SEL))objc_msgSend)(view, layerSel);
    if (!layer) return NO;
    const char *layerName = class_getName([layer class]);
    return (layerName && strstr(layerName, "CAMetalLayer") != NULL);
}

static void (*gOrigUIViewDidMoveToWindow)(id, SEL) = NULL;

static void FortMac_UIView_didMoveToWindow(id self, SEL _cmd) {
    if (gOrigUIViewDidMoveToWindow) {
        gOrigUIViewDidMoveToWindow(self, _cmd);
    }
    if (ClassNameLooksLikeTouchHUD([self class]) && !ViewUsesMetalLayer(self)) {
        SEL setHiddenSel = NSSelectorFromString(@"setHidden:");
        if ([self respondsToSelector:setHiddenSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(self, setHiddenSel, YES);
        }
        SEL setAlphaSel = NSSelectorFromString(@"setAlpha:");
        if ([self respondsToSelector:setAlphaSel]) {
            ((void (*)(id, SEL, double))objc_msgSend)(self, setAlphaSel, 0.0);
        }
    }
}

static void InstallTouchHUDSuppressionIfApplicable(void) {
    Class uiViewCls = NSClassFromString(@"UIView");
    if (!uiViewCls) return;

    SEL sel = NSSelectorFromString(@"didMoveToWindow");
    Method m = class_getInstanceMethod(uiViewCls, sel);
    if (!m) return;

    gOrigUIViewDidMoveToWindow = (void (*)(id, SEL))method_getImplementation(m);
    method_setImplementation(m, (IMP)FortMac_UIView_didMoveToWindow);
    FortMacInputLogEvent("hud_suppress", "installed UIView touch-overlay suppression hook");
}

#pragma mark - Public Bridge Functions

void FortMacNativeBridgeProbeKBMAndHUD(const FortMacInputConfig *cfg) {
    bool hasGCMouse = (NSClassFromString(@"GCMouse") != Nil);
    bool hasGCKeyboard = (NSClassFromString(@"GCKeyboard") != Nil);
    bool hideTouch = cfg ? cfg->hideTouchHUD : true;
    bool preferKBM = cfg ? cfg->preferNativeKBM : true;

    char detail[256];
    snprintf(detail, sizeof(detail),
             "hasGCMouse=%d hasGCKeyboard=%d hideTouchHUD=%d preferNativeKBM=%d",
             hasGCMouse ? 1 : 0, hasGCKeyboard ? 1 : 0,
             hideTouch ? 1 : 0, preferKBM ? 1 : 0);
    FortMacInputLogEvent("input_kbm_probe", detail);

    if (hideTouch) {
        InstallTouchHUDSuppressionIfApplicable();
    }
}

static void ApplyWindowStyleConfig(id nsApp, const FortMacInputConfig *cfg) {
    if (!nsApp || !cfg) return;

    SEL windowsSel = NSSelectorFromString(@"windows");
    if (![nsApp respondsToSelector:windowsSel]) return;
    NSArray *windows = ((id (*)(id, SEL))objc_msgSend)(nsApp, windowsSel);
    if (![windows isKindOfClass:[NSArray class]]) return;

    // AppKit constants (ABI-stable)
    const unsigned long NSWindowStyleMaskFullSizeContentView = (1UL << 15);
    const unsigned long NSWindowCollectionBehaviorFullScreenPrimary = (1UL << 7);
    const unsigned long NSApplicationPresentationHideDock = (1UL << 1);
    const unsigned long NSApplicationPresentationHideMenuBar = (1UL << 3);

    for (id win in windows) {
        SEL setTitleTransSel = NSSelectorFromString(@"setTitlebarAppearsTransparent:");
        if ([win respondsToSelector:setTitleTransSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(win, setTitleTransSel, YES);
        }

        if (cfg->borderlessFullscreen) {
            SEL styleSel = NSSelectorFromString(@"styleMask");
            SEL setStyleSel = NSSelectorFromString(@"setStyleMask:");
            if ([win respondsToSelector:styleSel] && [win respondsToSelector:setStyleSel]) {
                unsigned long mask = ((unsigned long (*)(id, SEL))objc_msgSend)(win, styleSel);
                mask |= NSWindowStyleMaskFullSizeContentView;
                ((void (*)(id, SEL, unsigned long))objc_msgSend)(win, setStyleSel, mask);
            }

            SEL collSel = NSSelectorFromString(@"collectionBehavior");
            SEL setCollSel = NSSelectorFromString(@"setCollectionBehavior:");
            if ([win respondsToSelector:collSel] && [win respondsToSelector:setCollSel]) {
                unsigned long cb = ((unsigned long (*)(id, SEL))objc_msgSend)(win, collSel);
                cb |= NSWindowCollectionBehaviorFullScreenPrimary;
                ((void (*)(id, SEL, unsigned long))objc_msgSend)(win, setCollSel, cb);
            }
        }
    }

    if (cfg->borderlessFullscreen) {
        SEL setPresSel = NSSelectorFromString(@"setPresentationOptions:");
        if ([nsApp respondsToSelector:setPresSel]) {
            unsigned long opts = NSApplicationPresentationHideDock | NSApplicationPresentationHideMenuBar;
            ((void (*)(id, SEL, unsigned long))objc_msgSend)(nsApp, setPresSel, opts);
        }
    }
}

void FortMacNativeBridgeConfigureWindow(FortMacInputStateMachine *sm, const FortMacInputConfig *cfg) {
    gActiveSM = sm;
    if (cfg) {
        gWindowConfig = *cfg;
        gHasWindowConfig = true;
    }

    Class nsAppCls = NSClassFromString(@"NSApplication");
    id nsApp = nil;
    if (nsAppCls) {
        SEL sharedSel = NSSelectorFromString(@"sharedApplication");
        if ([nsAppCls respondsToSelector:sharedSel]) {
            nsApp = ((id (*)(id, SEL))objc_msgSend)(nsAppCls, sharedSel);
        }
    }

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:@"NSApplicationDidResignActiveNotification"
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *note) {
        (void)note;
        if (gActiveSM) {
            FortMacInputStateMachineHandleFocusChanged(gActiveSM, false);
        }
    }];
    [nc addObserverForName:@"NSApplicationDidBecomeActiveNotification"
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *note) {
        (void)note;
        if (gActiveSM) {
            FortMacInputStateMachineHandleFocusChanged(gActiveSM, true);
        }
    }];
    [nc addObserverForName:@"NSApplicationDidFinishLaunchingNotification"
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *note) {
        (void)note;
        if (gHasWindowConfig) {
            Class appCls = NSClassFromString(@"NSApplication");
            id app = (appCls && [appCls respondsToSelector:NSSelectorFromString(@"sharedApplication")])
                ? ((id (*)(id, SEL))objc_msgSend)(appCls, NSSelectorFromString(@"sharedApplication"))
                : nil;
            if (app) {
                ApplyWindowStyleConfig(app, &gWindowConfig);
                FortMacInputLogEvent("window_style_applied", "NSApplicationDidFinishLaunchingNotification");
            }
        }
    }];
    [nc addObserverForName:@"NSWindowDidBecomeMainNotification"
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *note) {
        (void)note;
        if (gHasWindowConfig) {
            Class appCls = NSClassFromString(@"NSApplication");
            id app = (appCls && [appCls respondsToSelector:NSSelectorFromString(@"sharedApplication")])
                ? ((id (*)(id, SEL))objc_msgSend)(appCls, NSSelectorFromString(@"sharedApplication"))
                : nil;
            if (app) {
                ApplyWindowStyleConfig(app, &gWindowConfig);
                FortMacInputLogEvent("window_style_applied", "NSWindowDidBecomeMainNotification");
            }
        }
    }];

    if (nsApp && gHasWindowConfig) {
        ApplyWindowStyleConfig(nsApp, &gWindowConfig);
    }

    char detail[160];
    snprintf(detail, sizeof(detail),
             "nsApp=%d borderless=%d notchMode=%s targetHz=%d",
             nsApp ? 1 : 0,
             (cfg && cfg->borderlessFullscreen) ? 1 : 0,
             cfg ? FortMacNotchModeName(cfg->notchMode) : "edgeToEdge",
             cfg ? cfg->targetRefreshHz : 120);
    FortMacInputLogEvent("window_bridge_ready", detail);
}

void FortMacNativeBridgeApplyCursorLock(bool locked) {
    LoadCoreGraphicsAPI();
    if (!gCG.associateMouse) return;

    gCG.associateMouse(locked ? 0 : 1);

    FM_CGDirectDisplayID mainDisp = gCG.mainDisplayID ? gCG.mainDisplayID() : 0;
    if (locked && !gCursorHidden && gCG.hideCursor) {
        gCG.hideCursor(mainDisp);
        gCursorHidden = true;
    } else if (!locked && gCursorHidden && gCG.showCursor) {
        gCG.showCursor(mainDisp);
        gCursorHidden = false;
    }
}

bool FortMacNativeBridgeStartEventTap(FortMacInputStateMachine *sm) {
    LoadCoreGraphicsAPI();
    if (!gCG.eventTapCreate || !gCG.eventTapEnable) {
        FortMacInputLogEvent("input_tap_unavailable", "CoreGraphics event tap symbols missing");
        return false;
    }

    FM_CGEventMask mask =
        (1ULL << kFM_CGEventLeftMouseDown) |
        (1ULL << kFM_CGEventLeftMouseUp) |
        (1ULL << kFM_CGEventRightMouseDown) |
        (1ULL << kFM_CGEventRightMouseUp) |
        (1ULL << kFM_CGEventMouseMoved) |
        (1ULL << kFM_CGEventLeftMouseDragged) |
        (1ULL << kFM_CGEventRightMouseDragged) |
        (1ULL << kFM_CGEventKeyDown) |
        (1ULL << kFM_CGEventKeyUp);

    gEventTap = gCG.eventTapCreate(
        kFM_CGHIDEventTap,
        kFM_CGHeadInsertEventTap,
        kFM_CGEventTapOptionListenOnly,
        mask,
        &FortMacEventTapCallback,
        sm
    );

    if (!gEventTap) {
        FortMacInputLogEvent(
            "input_tap_permission_needed",
            "CGEventTapCreate returned NULL; grant Accessibility/Input Monitoring in System Settings"
        );
        return false;
    }

    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, gEventTap, 0);
    if (source) {
        CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
        CFRelease(source);
    }
    gCG.eventTapEnable(gEventTap, true);
    FortMacInputLogEvent("input_tap_ready", "raw 1:1 CGEventTap enabled");
    return true;
}
