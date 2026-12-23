// Imported by Frontend.m. Use real AppKit editors, but never post key events
// or change the system input source. Anonymous pipes emulate an IMK proxy,
// not the macOS input server's own event routing or a particular web browser.
#import <poll.h>
#import <unistd.h>

static void hostSend(int fd, NSArray *payload) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
    // One request outstanding. Keep packets within the pipe's atomic-write limit.
    check(data.length > 0 && data.length <= PIPE_BUF &&
          write(fd, data.bytes, data.length) == (ssize_t)data.length, @"Test editor send failed");
}

static NSArray *hostReceive(int fd) {
    struct pollfd probe = { fd, POLLIN, 0 };
    check(poll(&probe, 1, 10000) == 1, @"Test editor IPC timed out");
    char bytes[PIPE_BUF];
    ssize_t count = read(fd, bytes, sizeof(bytes));
    check(count > 0, @"Test editor pipe closed");
    NSData *data = [NSData dataWithBytes:bytes length:(NSUInteger)count];
    NSArray *payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    check([payload isKindOfClass:NSArray.class] && payload.count, @"Bad test editor packet");
    return payload;
}

static int runIsolatedEditor(void) {
    alarm(30);
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 480, 140)];
    for (;;) {
        @autoreleasepool {
            NSArray *args = hostReceive(STDIN_FILENO);
            if ([args[0] isEqual:@"close"]) return 0;
            if ([args[0] isEqual:@"mark"]) {
                [view setMarkedText:args[1] selectedRange:NSRangeFromString(args[2])
                    replacementRange:NSRangeFromString(args[3])];
            } else if ([args[0] isEqual:@"insert"]) {
                [view insertText:args[1] replacementRange:NSRangeFromString(args[2])];
            } else {
                return 2;
            }
            hostSend(STDOUT_FILENO, @[view.string, NSStringFromRange(view.selectedRange), @(view.hasMarkedText)]);
        }
    }
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wprotocol"
@interface HostClient : NSObject <IMKTextInput>
@property(nonatomic, strong) NSTextView *view;
@property(nonatomic, strong) NSPipe *requests;
@property(nonatomic, strong) NSPipe *responses;
@property(nonatomic, copy) NSArray *snapshot;
@property(nonatomic) NSRect caret;
@end

@implementation HostClient
- (void)send:(NSArray *)payload {
    hostSend(self.requests.fileHandleForWriting.fileDescriptor, payload);
    self.snapshot = hostReceive(self.responses.fileHandleForReading.fileDescriptor);
}
- (void)setMarkedText:(id)text selectionRange:(NSRange)selection replacementRange:(NSRange)range {
    if (self.view) [self.view setMarkedText:text selectedRange:selection replacementRange:range];
    else [self send:@[@"mark", [text isKindOfClass:NSString.class] ? text : [text string],
                      NSStringFromRange(selection), NSStringFromRange(range)]];
}
- (void)insertText:(id)text replacementRange:(NSRange)range {
    if (self.view) [self.view insertText:text replacementRange:range];
    else [self send:@[@"insert", [text isKindOfClass:NSString.class] ? text : [text string],
                      NSStringFromRange(range)]];
}
- (NSRange)selectedRange {
    return self.view ? self.view.selectedRange : NSRangeFromString(self.snapshot[1]);
}
- (BOOL)hasMarkedText { return self.view ? self.view.hasMarkedText : [self.snapshot[2] boolValue]; }
- (NSString *)string { return self.view ? self.view.string : self.snapshot[0]; }
- (NSString *)bundleIdentifier { return @"local.GdmmIME.HostTest"; }
- (CGWindowLevel)windowLevel { return NSNormalWindowLevel; }
- (NSDictionary *)attributesForCharacterIndex:(NSUInteger)index lineHeightRectangle:(NSRect *)rect {
    if (rect) *rect = self.caret;
    return @{};
}
@end
#pragma clang diagnostic pop

static void checkRemoteHost(Class cls) {
    HostClient *remote = [HostClient new];
    remote.requests = [NSPipe pipe];
    remote.responses = [NSPipe pipe];
    remote.snapshot = @[@"", NSStringFromRange(NSMakeRange(0, 0)), @NO];
    NSTask *task = [NSTask new];
    task.executableURL = NSBundle.mainBundle.executableURL;
    task.arguments = @[@"--isolated-editor"];
    task.standardInput = remote.requests;
    task.standardOutput = remote.responses;
    NSError *error = nil;
    check([task launchAndReturnError:&error], [NSString stringWithFormat:@"Test host startup failed: %@", error]);
    IMKInputController *controller = [[cls alloc] initWithTestEditor:remote];
    [controller activateServer:remote];
    typePinyin(controller, (id)remote);
    check(PanelVisible() && key(controller, (id)remote, kVK_Space, @" ", 0) &&
          !remote.hasMarkedText && [remote.string isEqual:@"你好"], @"Remote UTF-16 confirmation failed");
    compose(controller, (id)remote, @"jintian");
    check(key(controller, (id)remote, kVK_Escape, @"\033", 0) &&
          !remote.hasMarkedText && [remote.string isEqual:@"你好"], @"Remote cancellation failed");
    compose(controller, (id)remote, @"ni");
    [controller deactivateServer:remote];
    check(!remote.hasMarkedText && [remote.string isEqual:@"你好ni"], @"Remote focus loss dropped text");
    [controller inputControllerWillClose];
    hostSend(remote.requests.fileHandleForWriting.fileDescriptor, @[@"close"]);
    [task waitUntilExit];
    check(task.terminationStatus == 0, @"Remote AppKit test editor failed");
}

static void testHostCompatibility(Class cls) {
    SwitchAway();
    ChangeSettings(5, 1, 0);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 480, 140)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 440, 24)];
    field.usesSingleLineMode = YES;
    [window.contentView addSubview:field];
    HostClient *line = [HostClient new];
    line.view = (NSTextView *)[window fieldEditor:YES forObject:field];
    check([line.view isKindOfClass:NSTextView.class] && line.view.isFieldEditor,
          @"Missing native single-line field editor");
    [field.cell setUpFieldEditorAttributes:line.view];
    line.caret = NSZeroRect;
    HostClient *rich = [HostClient new];
    rich.view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 450, 120)];
    rich.view.richText = YES;
    rich.caret = NSMakeRect(-999999, -999999, 1, 18);
    IMKInputController *one = [[cls alloc] initWithTestEditor:line];
    IMKInputController *two = [[cls alloc] initWithTestEditor:rich];
    [two activateServer:rich];
    rich.view.string = @"第一行\n🐱替换👩‍💻";
    rich.view.selectedRange = [rich.string rangeOfString:@"替换"];
    typePinyin(two, (id)rich);
    check(PanelVisible() && SelectFirst() && !rich.hasMarkedText &&
          [rich.string isEqual:@"第一行\n🐱你好👩‍💻"], @"Rich text replacement split UTF-16 neighbors");
    [two deactivateServer:rich];

    NSMutableArray<NSNumber *> *samples = [NSMutableArray array];
    const unsigned short codes[] = {kVK_ANSI_N, kVK_ANSI_I, kVK_ANSI_H, kVK_ANSI_A, kVK_ANSI_O, kVK_Space};
    // Alternate clients repeatedly, without activating, registering or displaying any editor window.
    for (int n = 0; n < 32; ++n) {
        @autoreleasepool {
            HostClient *active = n % 2 ? rich : line;
            HostClient *inactive = n % 2 ? line : rich;
            NSString *unchanged = inactive.string.copy;
            IMKInputController *controller = n % 2 ? two : one;
            [controller activateServer:active];
            check(!PanelVisible() && !key(controller, (id)active, kVK_ANSI_1, @"1", 0),
                  @"Previous host's prediction leaked into a different editor");
            NSString *prefix = [NSString stringWithFormat:@"🐱%d ", n];
            active.view.string = prefix;
            active.view.selectedRange = NSMakeRange(prefix.length, 0);
            for (NSUInteger i = 0; i < 6; ++i) {
                NSString *letter = [@"nihao " substringWithRange:NSMakeRange(i, 1)];
                NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
                BOOL handled = key(controller, (id)active, codes[i], letter, 0);
                NSTimeInterval elapsed = NSProcessInfo.processInfo.systemUptime - start;
                check(handled, @"Unconsumed host test key");
                if (n >= 2) [samples addObject:@(elapsed * 1000.0)];
                if (i == 4) check(active.hasMarkedText && PanelVisible(), @"Missing candidate with absent caret");
            }
            check([active.string isEqual:[prefix stringByAppendingString:@"你好"]] &&
                  !active.hasMarkedText && PanelVisible(), @"Confirmation in wrong host or no predictions");
            [controller deactivateServer:active];
            check([inactive.string isEqual:unchanged] && !PanelVisible(), @"Focus change modified the other editor");
        }
    }
    [one inputControllerWillClose];
    [two inputControllerWillClose];
    [samples sortUsingSelector:@selector(compare:)];
    printf("AppKit: 32 alternating host activations. nihao + Space, %zu controller calls, p50 %.2f ms, p95 %.2f ms\n",
           (size_t)samples.count, samples[(samples.count - 1) / 2].doubleValue,
           samples[(samples.count * 95 + 99) / 100 - 1].doubleValue);
    checkRemoteHost(cls);
    puts("Field editor, multiline rich text, emoji selection, fallback caret and separate-process pipe client passed");
}
