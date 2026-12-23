#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>

static NSString *const inputSourceID = @"com.gdmm.inputmethod.gdmm";

// An ordinary AppKit client. Only the system input method handles keystrokes.
@interface TextHost : NSObject <NSApplicationDelegate>
@end

@implementation TextHost {
    NSWindow *_window;
    NSTextField *_single;
    NSTextView *_multiple;
    NSTextField *_singleResult;
    NSTextField *_multipleResult;
    NSTextField *_status;
    NSTextField *_frontApp;
    NSButton *_start;
    NSButton *_finish;
    NSButton *_cross;
    BOOL _crossTesting;
    TISInputSourceRef _previous;
    NSTimer *_timeout;
}

static void configureEditor(NSTextView *editor) {
    editor.automaticSpellingCorrectionEnabled = NO;
    editor.continuousSpellCheckingEnabled = NO;
    editor.automaticQuoteSubstitutionEnabled = NO;
    editor.automaticDashSubstitutionEnabled = NO;
    editor.automaticTextReplacementEnabled = NO;
}

static void installMenus(void) {
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app = [[NSMenu alloc] initWithTitle:@"输入测试"];
    [app addItemWithTitle:@"退出" action:@selector(terminate:) keyEquivalent:@"q"];
    [bar addItemWithTitle:app.title action:NULL keyEquivalent:@""].submenu = app;
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"编辑"];
    [edit addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"拷贝" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    [bar addItemWithTitle:edit.title action:NULL keyEquivalent:@""].submenu = edit;
    NSApp.mainMenu = bar;
}

- (NSTextField *)label:(NSString *)text atY:(CGFloat)y {
    NSTextField *label = [NSTextField labelWithString:text];
    label.frame = NSMakeRect(20, y, 640, 22);
    [_window.contentView addSubview:label];
    return label;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    installMenus();
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 680, 465)
                                         styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                           backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"猫猫输入法 · 本地输入测试";
    _window.restorable = NO;
    _window.releasedWhenClosed = NO;

    _start = [NSButton buttonWithTitle:@"开始实测" target:self action:@selector(beginTest:)];
    _start.frame = NSMakeRect(15, 417, 100, 32);
    [_window.contentView addSubview:_start];
    _finish = [NSButton buttonWithTitle:@"结束实测" target:self action:@selector(finishTest:)];
    _finish.frame = NSMakeRect(120, 417, 100, 32);
    [_window.contentView addSubview:_finish];
    _cross = [NSButton buttonWithTitle:@"跨应用实测" target:self action:@selector(beginTest:)];
    _cross.frame = NSMakeRect(15, 379, 100, 32);
    [_window.contentView addSubview:_cross];
    [self label:@"本窗口失焦或 45 秒恢复，跨应用实测 3 分钟后恢复" atY:355];
    _frontApp = [self label:@"" atY:384];
    _frontApp.frame = NSMakeRect(130, 384, 520, 22);
    _status = [self label:@"" atY:422];
    _status.frame = NSMakeRect(235, 422, 430, 22);
    [NSDistributedNotificationCenter.defaultCenter addObserver:self
        selector:@selector(updateSource:) name:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged
        object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
        selector:@selector(updateSource:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [self updateSource:nil];

    [self label:@"单行输入 · NSTextField" atY:329];
    _single = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 292, 640, 32)];
    _single.accessibilityLabel = @"单行输入";
    _single.font = [NSFont systemFontOfSize:19];
    [_window.contentView addSubview:_single];
    _singleResult = [self label:@"" atY:264];

    [self label:@"多行输入 · NSTextView" atY:235];
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(20, 55, 640, 175);
    scroll.borderType = NSBezelBorder;
    _multiple = (NSTextView *)scroll.documentView;
    _multiple.richText = NO;
    _multiple.accessibilityLabel = @"多行输入";
    _multiple.font = _single.font;
    _multiple.textContainerInset = NSMakeSize(5, 5);
    [_window.contentView addSubview:scroll];
    _multipleResult = [self label:@"" atY:22];

    configureEditor(_multiple);
    configureEditor((NSTextView *)[_window fieldEditor:YES forObject:_single]);
    [_window center];
    [_window makeFirstResponder:_single];
    [_window makeKeyAndOrderFront:nil];
}

static NSString *sourceID(TISInputSourceRef source) {
    return source ? (__bridge NSString *)TISGetInputSourceProperty(source, kTISPropertyInputSourceID) : nil;
}

- (void)updateSource:(id)sender {
    (void)sender;
    TISInputSourceRef current = TISCopyCurrentKeyboardInputSource();
    _status.stringValue = [@"当前输入源  " stringByAppendingString:sourceID(current) ?: @"不可用"];
    if (current) CFRelease(current);
    _start.enabled = !_previous;
    _cross.enabled = !_previous;
    _finish.enabled = _previous != NULL;
    NSString *front = NSWorkspace.sharedWorkspace.frontmostApplication.localizedName ?: @"—";
    _frontApp.stringValue = [NSString stringWithFormat:@"前台应用  %@  ·  %@", front,
                             !_previous ? @"待测" : (_crossTesting ? @"跨应用实测中" : @"单窗口实测中")];
}

- (void)beginTest:(id)sender {
    if (_previous) return;
    _crossTesting = sender == _cross;
    if (!_crossTesting && !NSApp.active) {
        [NSApp activateIgnoringOtherApps:YES];
        _status.stringValue = @"请在测试窗口获得焦点后，再点一次开始实测";
        return;
    }
    NSDictionary *filter = @{(__bridge NSString *)kTISPropertyInputSourceID: inputSourceID,
                             (__bridge NSString *)kTISPropertyBundleID: inputSourceID};
    NSArray *sources = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter, false));
    if (!sources.count) {
        NSDictionary *byID = @{(__bridge NSString *)kTISPropertyInputSourceID: inputSourceID};
        NSArray *installed = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)byID, true));
        NSString *bundle = installed.count ? (__bridge NSString *)TISGetInputSourceProperty(
            (__bridge TISInputSourceRef)installed.firstObject, kTISPropertyBundleID) : nil;
        _status.stringValue = [bundle isEqualToString:inputSourceID] ? @"猫猫输入法尚未启用" :
                              (bundle ? @"输入源仍关联其他版本，需重新登录后再试" : @"系统尚未识别猫猫输入法");
        return;
    }
    _previous = TISCopyCurrentKeyboardInputSource();
    if (!_previous) {
        _status.stringValue = @"无法保存原输入源";
        return;
    }
    if (!_crossTesting) [_window makeFirstResponder:_multiple];
    OSStatus status = TISSelectInputSource((__bridge TISInputSourceRef)sources.firstObject);
    if (status != noErr) {
        [self finishTest:nil];
        _status.stringValue = [NSString stringWithFormat:@"切换失败（%d）", (int)status];
        return;
    }
    _timeout = [NSTimer timerWithTimeInterval:(_crossTesting ? 180 : 45) target:self selector:@selector(finishTest:)
                                    userInfo:nil repeats:NO];
    [NSRunLoop.mainRunLoop addTimer:_timeout forMode:NSRunLoopCommonModes];
    [self updateSource:nil];
}

- (void)finishTest:(id)sender {
    (void)sender;
    if (!_previous) return;
    [_timeout invalidate];
    _timeout = nil;
    TISInputSourceRef current = TISCopyCurrentKeyboardInputSource();
    OSStatus status = noErr;
    if ([sourceID(current) isEqualToString:inputSourceID]) status = TISSelectInputSource(_previous);
    if (current) CFRelease(current);
    if (status == noErr) {
        CFRelease(_previous);
        _previous = NULL;
        [self updateSource:nil];
    } else {
        _status.stringValue = [NSString stringWithFormat:@"恢复失败（%d），请再次结束实测", (int)status];
    }
}

- (void)applicationDidResignActive:(NSNotification *)notification {
    if (!_crossTesting) [self finishTest:notification];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self finishTest:notification];
}

static void showResult(NSTextField *label, NSString *kind, NSString *value, NSRange marked) {
    NSString *composition = @"";
    if (marked.location != NSNotFound && NSMaxRange(marked) <= value.length) {
        composition = [value substringWithRange:marked];
        value = [value stringByReplacingCharactersInRange:marked withString:@""];
    }
    NSString *result = [NSString stringWithFormat:@"%@已上屏「%@」    组字「%@」", kind,
                        [value stringByReplacingOccurrencesOfString:@"\n" withString:@"↵"], composition];
    if (![label.stringValue isEqualToString:result]) label.stringValue = result;
}

- (void)applicationDidUpdate:(NSNotification *)notification {
    (void)notification;
    if (!_multipleResult) return;
    NSTextView *editor = (NSTextView *)_single.currentEditor;
    showResult(_singleResult, @"单行", editor ? editor.string : _single.stringValue,
               editor ? editor.markedRange : NSMakeRange(NSNotFound, 0));
    showResult(_multipleResult, @"多行", _multiple.string, _multiple.markedRange);
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) TextHost *host = [[TextHost alloc] init];
        app.delegate = host;
        [app run];
    }
    return 0;
}
