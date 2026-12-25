//
//  BootShim.m
//  FortMac — Milestone 1 Runtime Adaptation & Telemetry Shim
//
//  Responsibilities:
//   1. JSONL boot-stage telemetry (stderr + optional FORTMAC_TELEMETRY_LOG file).
//   2. os_proc_available_memory() interposition (fixes Catalyst 0.0GB memory check).
//   3. exit/_exit/abort interposition with ARM64/x86_64 backtrace capture.
//   4. AVAudioSession swizzling (48 kHz normalization + FORTMAC_NO_AUDIO=1 test mode).
//   5. NSFileManager App Group container redirection for ad-hoc signed builds.
//

#import <Foundation/NSObject.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSException.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSString.h>
#import <Foundation/NSThread.h>
#import <Foundation/NSURL.h>
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#include <TargetConditionals.h>
#include <execinfo.h>
#if TARGET_OS_MACCATALYST || TARGET_OS_IOS
#include <os/proc.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/time.h>

// Mach-O __DATA,__interpose descriptor
typedef struct fortmac_interpose_s {
    const void *replacement;
    const void *replacee;
} fortmac_interpose_t;

#define FORTMAC_INTERPOSE(_replacement, _replacee) \
    __attribute__((used)) static const fortmac_interpose_t _fortmac_interpose_##_replacee \
    __attribute__((section("__DATA,__interpose"))) = { (const void *)(unsigned long)&_replacement, (const void *)(unsigned long)&_replacee }

static _Thread_local int gInExitTrap = 0;

static void FortMacLogEvent(const char *stage, const char *detail) {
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

        const char *logPath = getenv("FORTMAC_TELEMETRY_LOG");
        if (logPath && logPath[0] != '\0') {
            FILE *fp = fopen(logPath, "a");
            if (fp) {
                fwrite(line, 1, (size_t)len, fp);
                fclose(fp);
            }
        }
    }
}

static void FortMacDumpBacktrace(const char *reason) {
    void *frames[64];
    int count = backtrace(frames, 64);
    char **syms = backtrace_symbols(frames, count);
    FortMacLogEvent("exit_trap", reason);
    if (syms) {
        for (int i = 0; i < count; i++) {
            fprintf(stderr, "  [frame %02d] %s\n", i, syms[i]);
        }
        fflush(stderr);
        free(syms);
    }
}

#pragma mark - 1. Memory API Interposition (Catalyst 0.0GB Fix)

#if TARGET_OS_MACCATALYST || TARGET_OS_IOS
static size_t fortmac_os_proc_available_memory(void) {
    size_t realAvail = os_proc_available_memory();
    if (realAvail >= (size_t)(512ULL * 1024ULL * 1024ULL)) {
        return realAvail;
    }

    unsigned long long phys = [[NSProcessInfo processInfo] physicalMemory];
    // Report 65% of physical RAM, clamped to [2 GB, 12 GB] for sane UE pool budgets.
    unsigned long long budget = (phys * 65ULL) / 100ULL;
    const unsigned long long minBudget = 2ULL * 1024ULL * 1024ULL * 1024ULL;
    const unsigned long long maxBudget = 12ULL * 1024ULL * 1024ULL * 1024ULL;
    if (budget < minBudget) budget = minBudget;
    if (budget > maxBudget) budget = maxBudget;

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        char buf[128];
        snprintf(buf, sizeof(buf), "real=%zu spoofed_budget_mb=%llu", realAvail, budget / (1024ULL * 1024ULL));
        FortMacLogEvent("memory_interpose", buf);
    });
    return (size_t)budget;
}

FORTMAC_INTERPOSE(fortmac_os_proc_available_memory, os_proc_available_memory);
#endif

#pragma mark - 2. Exit / Abort Backtrace Traps

static void fortmac_exit(int status) {
    if (!gInExitTrap) {
        gInExitTrap = 1;
        char buf[64];
        snprintf(buf, sizeof(buf), "exit(status=%d)", status);
        FortMacDumpBacktrace(buf);
    }
    exit(status);
}

static void fortmac__exit(int status) {
    if (!gInExitTrap) {
        gInExitTrap = 1;
        char buf[64];
        snprintf(buf, sizeof(buf), "_exit(status=%d)", status);
        FortMacDumpBacktrace(buf);
    }
    _exit(status);
}

static void fortmac_abort(void) {
    if (!gInExitTrap) {
        gInExitTrap = 1;
        FortMacDumpBacktrace("abort()");
    }
    abort();
}

FORTMAC_INTERPOSE(fortmac_exit, exit);
FORTMAC_INTERPOSE(fortmac__exit, _exit);
FORTMAC_INTERPOSE(fortmac_abort, abort);

#pragma mark - 3. ObjC Swizzling Helpers

static BOOL FortMacSwizzleInstance(Class cls, SEL origSel, SEL swizSel) {
    if (!cls) return NO;
    Method orig = class_getInstanceMethod(cls, origSel);
    Method swiz = class_getInstanceMethod(cls, swizSel);
    if (!orig || !swiz) return NO;
    method_exchangeImplementations(orig, swiz);
    return YES;
}

#pragma mark - 4. AVAudioSession Deadlock Guard (Dynamic — Safe on Mac Catalyst)

@interface NSObject (FortMacAudioGuard)
- (BOOL)fortmac_setActive:(BOOL)active error:(NSError **)outError;
- (BOOL)fortmac_setPreferredSampleRate:(double)sampleRate error:(NSError **)outError;
@end

@implementation NSObject (FortMacAudioGuard)
- (BOOL)fortmac_setActive:(BOOL)active error:(NSError **)outError {
    const char *noAudio = getenv("FORTMAC_NO_AUDIO");
    if (noAudio && strcmp(noAudio, "1") == 0) {
        FortMacLogEvent("audio_guard", "setActive bypassed (FORTMAC_NO_AUDIO=1)");
        if (outError) *outError = nil;
        return YES;
    }

    // Avoid main-thread deadlock during Catalyst audio route initialization.
    if ([NSThread isMainThread]) {
        __block BOOL ok = YES;
        __block NSError *capturedErr = nil;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            ok = [self fortmac_setActive:active error:&capturedErr];
            dispatch_semaphore_signal(sem);
        });
        long timedOut = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)));
        if (timedOut != 0) {
            FortMacLogEvent("audio_guard", "setActive timed out on background thread; returning YES to prevent deadlock");
            if (outError) *outError = nil;
            return YES;
        }
        if (outError) *outError = capturedErr;
        return ok;
    }

    return [self fortmac_setActive:active error:outError];
}

- (BOOL)fortmac_setPreferredSampleRate:(double)sampleRate error:(NSError **)outError {
    // Normalize to macOS standard 48 kHz to prevent AUHAL / Catalyst sample-rate stalls.
    double normalized = (sampleRate < 44100.0 || sampleRate > 96000.0) ? 48000.0 : 48000.0;
    char buf[96];
    snprintf(buf, sizeof(buf), "requested=%.0f normalized=%.0f", sampleRate, normalized);
    FortMacLogEvent("audio_guard", buf);
    return [self fortmac_setPreferredSampleRate:normalized error:outError];
}
@end

#pragma mark - 5. App Group Container Redirection (Ad-Hoc Signing Compatibility)

@interface NSFileManager (FortMacContainerRedirect)
- (NSURL *)fortmac_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier;
@end

@implementation NSFileManager (FortMacContainerRedirect)
- (NSURL *)fortmac_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier {
    if (!groupIdentifier || groupIdentifier.length == 0) {
        return nil;
    }

    const char *allowSys = getenv("FORTMAC_ALLOW_SYSTEM_GROUP_CONTAINER");
    if (allowSys && strcmp(allowSys, "1") == 0) {
        NSURL *realURL = [self fortmac_containerURLForSecurityApplicationGroupIdentifier:groupIdentifier];
        if (realURL != nil) {
            return realURL;
        }
    }

    NSString *appSupport = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *safeName = [groupIdentifier stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    NSString *dir = [[appSupport stringByAppendingPathComponent:@"FortMac/Containers"] stringByAppendingPathComponent:safeName];
    [self createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

    FortMacLogEvent("container_redirect", safeName.UTF8String);
    return [NSURL fileURLWithPath:dir isDirectory:YES];
}
@end

static void FortMacUncaughtExceptionHandler(NSException *exception) {
    FortMacLogEvent("uncaught_exception", [[exception name] UTF8String]);
    fprintf(stderr, "Reason: %s\nStack: %s\n",
            [[exception reason] UTF8String],
            [[[exception callStackSymbols] description] UTF8String]);
    fflush(stderr);
}

#pragma mark - Constructor

__attribute__((constructor))
static void FortMacBootShimInit(void) {
    @autoreleasepool {
        FortMacLogEvent("dyld_init", "FortMac BootShim v1 loaded");

        // Install App Group container redirect for ad-hoc signed builds.
        FortMacSwizzleInstance(
            [NSFileManager class],
            @selector(containerURLForSecurityApplicationGroupIdentifier:),
            @selector(fortmac_containerURLForSecurityApplicationGroupIdentifier:)
        );

        // Install AVAudioSession guard if AVAudioSession exists in this runtime.
        Class audioSessionCls = NSClassFromString(@"AVAudioSession");
        if (audioSessionCls) {
            BOOL s1 = FortMacSwizzleInstance(
                audioSessionCls,
                NSSelectorFromString(@"setActive:error:"),
                @selector(fortmac_setActive:error:)
            );
            BOOL s2 = FortMacSwizzleInstance(
                audioSessionCls,
                NSSelectorFromString(@"setPreferredSampleRate:error:"),
                @selector(fortmac_setPreferredSampleRate:error:)
            );
            char buf[64];
            snprintf(buf, sizeof(buf), "AVAudioSession hooks: active=%d rate=%d", s1, s2);
            FortMacLogEvent("audio_guard", buf);
        } else {
            FortMacLogEvent("audio_guard", "AVAudioSession class not present yet");
        }

        // Log uncaught Objective-C exceptions cleanly.
        NSSetUncaughtExceptionHandler(&FortMacUncaughtExceptionHandler);

        FortMacLogEvent("objc_ready", "BootShim initialization complete");
    }
}
