//
//  main.m
//  FortMac — Harness/DummyCatalystApp
//
//  Minimal synthetic app used to verify repack, LC_BUILD_VERSION rewriting,
//  ad-hoc signing with SIP enabled, @rpath/BootShim.dylib loading, App Group
//  container redirection, os_proc_available_memory interposition, and JSONL
//  boot telemetry end-to-end without any external or copyrighted binaries.
//

#import <Foundation/NSFileManager.h>
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSObject.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSString.h>
#import <Foundation/NSURL.h>
#include <TargetConditionals.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if TARGET_OS_MACCATALYST || TARGET_OS_IOS
#include <os/proc.h>
#endif

// Diagnostic anchors used to verify Recipes/recipes.v1.json matching (expectedMatches == 1).
__attribute__((used))
static const char kFortMacAnchorMemory[] = "os_proc_available_memory";

__attribute__((used))
static const char kFortMacAnchorPlatform[] = "isMacCatalystApp";

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;

    @autoreleasepool {
        printf("[DummyCatalystApp] started\n");
        fflush(stdout);

#if TARGET_OS_MACCATALYST || TARGET_OS_IOS
        size_t avail = os_proc_available_memory();
        printf("[DummyCatalystApp] os_proc_available_memory=%zu bytes (%.1f MB)\n",
               avail, (double)avail / (1024.0 * 1024.0));
        fflush(stdout);
        if (avail == 0) {
            fprintf(stderr, "[DummyCatalystApp] ERROR: os_proc_available_memory returned 0\n");
            return 2;
        }
#endif

        NSURL *containerURL = [[NSFileManager defaultManager]
            containerURLForSecurityApplicationGroupIdentifier:@"group.com.fortmac.harness"];
        if (containerURL && containerURL.path) {
            printf("[DummyCatalystApp] container=%s\n", containerURL.path.UTF8String);
        } else {
            printf("[DummyCatalystApp] container=(nil)\n");
        }
        fflush(stdout);

        const char *testTrap = getenv("FORTMAC_TEST_EXIT_TRAP");
        if (testTrap && strcmp(testTrap, "1") == 0) {
            printf("[DummyCatalystApp] triggering FORTMAC_TEST_EXIT_TRAP exit(0)\n");
            fflush(stdout);
            exit(0);
        }
    }

    return 0;
}
