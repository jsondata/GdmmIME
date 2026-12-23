#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <InputMethodKit/InputMethodKit.h>
#import <sandbox.h>
#import "rime_api.h"

static RimeApi *rime;
static NSString *const schemaID = @"gdmm";
// Rime shares dictionary mappings between live sessions. Keep one warm for quick focus changes.
static RimeSessionId warmSession;

// Preserve the original profile on upgrades, including learned words,
// suggestion ranking and preferences. Fresh installations use GdmmIME.
static NSString *profileDirectory(NSString *home) {
    NSString *support = [home stringByAppendingPathComponent:@"Library/Application Support"];
    NSString *profile = [support stringByAppendingPathComponent:@"GdmmIME"];
    NSString *legacy = [support stringByAppendingPathComponent:@"GuangdianCatIME"];
    NSFileManager *files = NSFileManager.defaultManager;
    BOOL isDirectory = NO;
    if (![files fileExistsAtPath:profile] && [files fileExistsAtPath:legacy isDirectory:&isDirectory] && isDirectory) {
        return legacy;
    }
    return profile;
}

static RimeSessionId createSession(void) {
    RimeSessionId session = rime->create_session();
    if (!session) return 0;
    char current[128] = {0};
    if (rime->get_current_schema(session, current, sizeof(current)) &&
        strcmp(current, schemaID.UTF8String) == 0) return session;
    if (rime->select_schema(session, schemaID.UTF8String)) return session;
    rime->destroy_session(session);
    return 0;
}

static BOOL restrictNetwork(void) {
    char *error = NULL;
    // Keep local IPC available for InputMethodKit while blocking IPv4 and IPv6.
    const char *profile =
        "(version 1)(allow default)"
        "(deny network-outbound (remote ip))"
        "(deny network-inbound (local ip))"
        "(deny network-bind (local ip))";
    if (sandbox_init(profile, 0, &error) == 0) return YES;
    fprintf(stderr, "Cannot apply offline sandbox: %s\n", error ?: "unknown error");
    if (error) sandbox_free_error(error);
    return NO;
}

static BOOL startRime(NSString *userPath, NSString *shared) {
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:userPath
                                 withIntermediateDirectories:YES
                                                  attributes:@{NSFilePosixPermissions: @0700}
                                                       error:&error]) {
        fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
        return NO;
    }
    // Use the signed tables even if an older installation left a local build directory.
    NSString *tables = [shared stringByAppendingPathComponent:@"build"];
    if (![NSFileManager.defaultManager fileExistsAtPath:[tables stringByAppendingPathComponent:@"gdmm.schema.yaml"]]) return NO;
    rime = rime_get_api();
    RIME_STRUCT(RimeTraits, traits);
    traits.shared_data_dir = shared.fileSystemRepresentation;
    traits.user_data_dir = userPath.fileSystemRepresentation;
    traits.distribution_name = "猫猫输入法";
    traits.distribution_code_name = "gdmm";
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    traits.distribution_version = version.UTF8String;
    traits.staging_dir = tables.fileSystemRepresentation;
    traits.prebuilt_data_dir = traits.staging_dir;
    traits.app_name = "rime.gdmm";
    traits.min_log_level = 3;
    traits.log_dir = "";
    rime->setup(&traits);
    rime->initialize(&traits);
    warmSession = createSession();
    return warmSession != 0;
}

#import "RimeLexicon.m"

extern int RunInputMethod(const char *directory);

static TISInputSourceRef findInputSource(NSString *identifier, BOOL includeDisabled) CF_RETURNS_RETAINED {
    // After an upgrade macOS can map the new source ID to the old bundle.
    // Never request activation or report success for that stale mapping.
    NSDictionary *filter = @{(__bridge NSString *)kTISPropertyInputSourceID: identifier,
                             (__bridge NSString *)kTISPropertyBundleID: identifier};
    NSArray *sources = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter, includeDisabled));
    return sources.count == 1 ? (TISInputSourceRef)CFRetain((__bridge CFTypeRef)sources.firstObject) : NULL;
}

static int registerInputSource(void) {
    OSStatus result = TISRegisterInputSource((__bridge CFURLRef)NSBundle.mainBundle.bundleURL);
    if (result != noErr) {
        fprintf(stderr, "Input source registration error: %d\n", (int)result);
        return 1;
    }
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier;
    TISInputSourceRef source = findInputSource(identifier, YES);
    for (NSUInteger attempt = 0; !source && attempt < 10; attempt++) {
        // Registration can finish updating the list shortly after the call returns.
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.2, false);
        source = findInputSource(identifier, YES);
    }
    if (!source) {
        fprintf(stderr, "macOS has not registered the input source.\n");
        return 1;
    }
    if (TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled) == kCFBooleanTrue) {
        CFRelease(source);
        return 0;
    }
    result = TISEnableInputSource(source);
    CFRelease(source);
    if (result != noErr) fprintf(stderr, "Enable failed: %d\n", (int)result);
    return result == noErr ? 0 : 2;
}

static int checkInputSource(void) {
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier;
    TISInputSourceRef source = findInputSource(identifier, NO);
    if (!source) return 2;
    BOOL ready = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled) == kCFBooleanTrue &&
                 TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable) == kCFBooleanTrue;
    CFRelease(source);
    if (!ready) return 2;

    // Newer systems keep third-party methods in their own preference domain.
    // These lists are observational only. Neither proves the menu is visible.
    NSArray *lists = @[
        CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("AppleEnabledThirdPartyInputSources"),
                                                   CFSTR("com.apple.inputsources"))) ?: @[],
        CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("AppleEnabledInputSources"),
                                                   CFSTR("com.apple.HIToolbox"))) ?: @[]
    ];
    for (id list in lists) {
        if (![list isKindOfClass:NSArray.class]) continue;
        for (id entry in list) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            if ([entry[@"InputSourceKind"] isEqual:@"Keyboard Input Method"] &&
                [entry[@"Bundle ID"] isEqual:identifier]) {
                puts("猫猫输入法已登记在启用列表中。请以菜单栏实际显示为准。");
                return 0;
            }
        }
    }
    return 2;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--register") == 0) return registerInputSource();
        if (argc == 2 && strcmp(argv[1], "--check") == 0) return checkInputSource();
        if (!restrictNetwork()) return 1;
        if (argc == 2 && strcmp(argv[1], "--show-preferences") == 0) {
            [NSDistributedNotificationCenter.defaultCenter
                postNotificationName:@"com.gdmm.inputmethod.gdmm.showPreferences"
                              object:nil userInfo:nil deliverImmediately:YES];
            return 0;
        }
        NSString *userPath = profileDirectory(NSHomeDirectory());
        NSString *shared = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/SharedSupport"];
        if (!startRime(userPath, shared)) {
            fprintf(stderr, "Cannot load the local Rime schema.\n");
            return 1;
        }
        return RunInputMethod(userPath.fileSystemRepresentation);
    }
}
