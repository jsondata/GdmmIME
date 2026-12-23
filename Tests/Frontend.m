#define main inputMethodMain
#import "../Sources/main.m"
#undef main

// Direct calls to the actual input controller. No keystrokes are posted to any app.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wprotocol"
@interface TestEditor : NSTextView <IMKTextInput>
@end
@implementation TestEditor
- (void)setMarkedText:(id)text selectionRange:(NSRange)selection replacementRange:(NSRange)replacement {
    [self setMarkedText:text selectedRange:selection replacementRange:replacement];
}
- (NSString *)bundleIdentifier { return NSBundle.mainBundle.bundleIdentifier; }
- (CGWindowLevel)windowLevel { return NSNormalWindowLevel; }
- (NSDictionary *)attributesForCharacterIndex:(NSUInteger)index lineHeightRectangle:(NSRect *)rect {
    if (rect) *rect = NSMakeRect(200, 300, 1, 20);
    return @{};
}
@end
#pragma clang diagnostic pop

static void check(BOOL success, NSString *message) {
    if (!success) {
        fprintf(stderr, "%s\n", message.UTF8String);
        exit(1);
    }
}

static BOOL sendEventToController(IMKInputController *controller, TestEditor *editor, NSEventType type,
                                  unsigned short code, NSString *text, NSEventModifierFlags modifiers,
                                  NSTimeInterval timestamp) {
    NSEvent *event = [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:modifiers
                                     timestamp:timestamp windowNumber:0
                                       context:nil characters:text charactersIgnoringModifiers:text
                                     isARepeat:NO keyCode:code];
    return [controller handleEvent:event client:editor];
}

static BOOL key(IMKInputController *controller, TestEditor *editor, unsigned short code,
                NSString *text, NSEventModifierFlags modifiers) {
    NSEventType type = code == kVK_Shift || code == kVK_RightShift || code == kVK_CapsLock
                     ? NSEventTypeFlagsChanged : NSEventTypeKeyDown;
    return sendEventToController(controller, editor, type, code, text, modifiers,
                                 NSProcessInfo.processInfo.systemUptime);
}

static void flags(IMKInputController *controller, TestEditor *editor, unsigned short code,
                  NSEventModifierFlags modifiers, NSTimeInterval timestamp) {
    check(!sendEventToController(controller, editor, NSEventTypeFlagsChanged, code, @"", modifiers, timestamp),
          @"A modifier change was swallowed");
}

static void typePinyin(IMKInputController *controller, TestEditor *editor) {
    unsigned short codes[] = {kVK_ANSI_N, kVK_ANSI_I, kVK_ANSI_H, kVK_ANSI_A, kVK_ANSI_O};
    for (NSUInteger i = 0; i < 5; i++) {
        check(key(controller, editor, codes[i], [@"nihao" substringWithRange:NSMakeRange(i,1)], 0),
              @"Controller failed to consume a letter");
    }
    check(editor.hasMarkedText, @"Expected marked text before confirmation");
}

extern void ConfigureTestApp(void);
extern int PanelVisible(void);
extern int PanelRowCount(void);
extern int PanelNumbersAreOnRow(int index, int count);
extern int CheckExampleGrid(const char *input, int index, int count);
extern int SelectPanelCandidate(int index);
extern double PanelHeight(void);
extern int SelectFirst(void);
extern void SwitchAway(void);
extern void ChangeSettings(int size, int predict, int learn);
extern void ChangeExpandedRows(int count);
extern void ResetLearning(void);
extern int PersistedChoiceIsDe(void);
@interface IMKInputController (LocalTest)
- (instancetype)initWithTestEditor:(id<IMKTextInput>)editor;
- (NSArray<NSString *> *)visibleWords;
@end

static void compose(IMKInputController *controller, TestEditor *editor, NSString *text) {
    static const unsigned short codes[] = {
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
        kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
        kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
        kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z
    };
    for (NSUInteger i = 0; i < text.length; ++i) {
        NSString *letter = [text substringWithRange:NSMakeRange(i,1)];
        unichar ch = [letter.lowercaseString characterAtIndex:0];
        check(ch >= 'a' && ch <= 'z', @"Expected a Latin letter");
        BOOL shift = ![letter isEqual:letter.lowercaseString];
        if (shift) key(controller, editor, kVK_Shift, @"", NSEventModifierFlagShift);
        check(key(controller, editor, codes[ch - 'a'], letter, shift ? NSEventModifierFlagShift : 0),
              [@"Letter declined in " stringByAppendingString:text]);
        if (shift) key(controller, editor, kVK_Shift, @"", 0);
    }
    check(editor.hasMarkedText, @"Missing composing text");
}

static void typeToday(IMKInputController *controller, TestEditor *editor) {
    editor.string = @"";
    compose(controller, editor, @"jintian");
    check(key(controller, editor, kVK_Space, @" ", 0) &&
          [editor.string isEqual:PanelVisible() ? @"今天\u200B" : @"今天"],
          [@"Could not commit 今天: " stringByAppendingString:editor.string]);
}

static BOOL arrow(IMKInputController *controller, TestEditor *editor, BOOL up) {
    return key(controller, editor, up ? kVK_UpArrow : kVK_DownArrow, up ? @"\uF700" : @"\uF701",
               NSEventModifierFlagFunction | NSEventModifierFlagNumericPad);
}

static void testQuickLearning(IMKInputController *controller, TestEditor *editor) {
    ChangeSettings(5, 0, 0);
    const unsigned short digits[] = {kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5};
    RimeSessionId olderSession = createSession();
    check(olderSession != 0, @"Could not recreate existing Rime preference");
    // Train the engine alone, to simulate selecting 得 before upgrading.
    for (int i = 0; i < 12; i++) {
        check(rime->process_key(olderSession, 'd', 0) && rime->process_key(olderSession, 'e', 0),
              @"Rime could not compose de");
        RIME_STRUCT(RimeContext, context);
        check(rime->get_context(olderSession, &context), @"Rime did not return a candidate page");
        int chosen = -1;
        for (int index = 0; index < context.menu.num_candidates; index++) {
            if (context.menu.candidates[index].text && !strcmp(context.menu.candidates[index].text, "得")) {
                chosen = index;
                break;
            }
        }
        rime->free_context(&context);
        check(chosen >= 0 && rime->select_candidate_on_current_page(olderSession, chosen), @"得 was unavailable");
        RIME_STRUCT(RimeCommit, commit);
        check(rime->get_commit(olderSession, &commit) && !strcmp(commit.text, "得"), @"Could not train 得");
        rime->free_commit(&commit);
    }
    rime->destroy_session(olderSession);

    for (int i = 0; i < 3; i++) {
        editor.string = @"";
        compose(controller, editor, @"de");
        check([controller.visibleWords.firstObject isEqual:@"得"], @"The older Rime preference was not in effect");
        NSUInteger position = [controller.visibleWords indexOfObject:@"的"];
        check(position < 5, @"的 was missing");
        BOOL handled = i == 1 ? SelectPanelCandidate((int)position) :
            key(controller, editor, digits[position], @(position + 1).stringValue, 0);
        check(handled && [editor.string isEqual:@"的"], @"Digit or click selected the wrong pinyin candidate");
    }
    editor.string = @"";
    compose(controller, editor, @"de");
    check([controller.visibleWords.firstObject isEqual:@"的"] && PersistedChoiceIsDe(),
          @"Three explicit choices did not persist the new first candidate");
    check(key(controller, editor, kVK_Space, @" ", 0) && [editor.string isEqual:@"的"],
          @"Space did not select the new first candidate");
    editor.string = @"";
    compose(controller, editor, @"dei");
    check([controller.visibleWords.firstObject isEqual:@"得"], @"Learning de changed the separate spelling dei");
    check(key(controller, editor, kVK_Escape, @"\033", 0), @"Could not cancel dei");

    compose(controller, editor, @"de");
    NSUInteger position = [controller.visibleWords indexOfObject:@"得"];
    check(position > 0 && position < 5 && key(controller, editor, digits[position], @(position + 1).stringValue, 0) &&
          [editor.string isEqual:@"得"], @"The original first candidate could no longer be selected");
    editor.string = @"";
    compose(controller, editor, @"de");
    check([controller.visibleWords.firstObject isEqual:@"的"] &&
          key(controller, editor, kVK_ForwardDelete, @"\uF728", NSEventModifierFlagControl) &&
          !PersistedChoiceIsDe(), @"One selection reset the preference, or manual demotion did not clear it");
    check(key(controller, editor, kVK_Escape, @"\033", 0), @"Could not finish the learning test");
    puts("Quick learning: three explicit choices, persistent ranking, Space, separate pronunciations and demotion passed");
}

static void testExpandedRows(IMKInputController *controller, TestEditor *editor) {
    ChangeSettings(5, 0, 0);
    editor.string = @"";
    compose(controller, editor, @"shi");
    check(PanelRowCount() == 1 && arrow(controller, editor, NO) &&
          PanelRowCount() == 5 && PanelNumbersAreOnRow(1, 5), @"Default expansion did not show five rows");
    for (int row = 2; row <= 4; row++) {
        check(arrow(controller, editor, NO) && PanelNumbersAreOnRow(row, 5), @"Down did not move the active row");
    }
    check(arrow(controller, editor, NO) && PanelRowCount() == 5 && PanelNumbersAreOnRow(4, 5) &&
          arrow(controller, editor, YES) && PanelNumbersAreOnRow(3, 5),
          @"Scrolling past the fifth row or returning up failed");
    ChangeExpandedRows(3);
    check(PanelRowCount() == 5, @"Changing preferences resized a window already in use");
    NSString *expected = controller.visibleWords.firstObject;
    check(key(controller, editor, kVK_ANSI_1, @"1", 0) && [editor.string isEqual:expected],
          @"Numeric selection did not follow the active row after scrolling");
    editor.string = @"";
    compose(controller, editor, @"shi");
    check(arrow(controller, editor, NO) && PanelRowCount() == 3 && PanelNumbersAreOnRow(1, 5) &&
          key(controller, editor, kVK_Escape, @"\033", 0) && !PanelVisible(),
          @"Three-row preference or cancellation failed");
    ChangeExpandedRows(8);
    compose(controller, editor, @"shi");
    check(arrow(controller, editor, NO) && PanelRowCount() == 8 && PanelNumbersAreOnRow(1, 5),
          @"Eight-row expansion did not use the selected setting");
    for (int index = 0; index < 6; index++) {
        check(arrow(controller, editor, NO), @"Unable to move to the eighth row");
    }
    expected = controller.visibleWords.firstObject;
    check(PanelNumbersAreOnRow(7, 5) && arrow(controller, editor, YES) && SelectPanelCandidate(35) &&
          [editor.string isEqual:expected], @"Clicking a candidate on the inactive eighth row failed");
    ChangeExpandedRows(5);
    for (NSString *input in @[@"zhes", @"woxiang"]) {
        int columns = [input isEqual:@"zhes"] ? 7 : 6;
        ChangeSettings(columns, 0, 0);
        editor.string = @"";
        compose(controller, editor, input);
        for (int row = 1; row <= 2; ++row) {
            check(arrow(controller, editor, NO) && PanelRowCount() == 5 &&
                  CheckExampleGrid(input.UTF8String, row, columns),
                  [NSString stringWithFormat:@"%@ moved or misaligned column(s) on row %d", input, row + 1]);
        }
        check(key(controller, editor, kVK_Escape, @"\033", 0), @"Could not close the example grid");
    }
    puts("Expansion tests: default five rows, configurable limits, scrolling, number keys and clicking other rows passed");
}

static void testSettings(IMKInputController *controller, TestEditor *editor) {
    NSMenuItem *settings = [controller.menu itemWithTitle:@"偏好设置…"];
    check(settings && settings.target == controller && [controller respondsToSelector:settings.action],
          @"Preferences menu action missing");
    ChangeExpandedRows(2);
    ChangeSettings(5, 0, 0);
    typeToday(controller, editor);
    check(!PanelVisible(), @"Prediction switch off failed");
    check(!arrow(controller, editor, YES) && !arrow(controller, editor, NO), @"Idle arrows were swallowed");
    unsigned short digits[] = {0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                               kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9};
    BOOL testedScrolling = NO;
    for (int n = 3; n <= 9; n++) {
        editor.string = @"";
        ChangeSettings(n, 0, 0);
        compose(controller, editor, @"feng");
        NSArray *firstPage = controller.visibleWords;
        check(firstPage.count == (NSUInteger)n && PanelVisible(), @"Page length did not update");
        ChangeSettings(n == 9 ? 3 : n+1, 0, 0);
        check([firstPage isEqual:controller.visibleWords], @"An active composition was renumbered");
        check(arrow(controller, editor, YES) && [firstPage isEqual:controller.visibleWords],
              @"Up on page 1 disturbed the candidate list");
        check(PanelRowCount() == 1, @"A new composition had an expanded layout");
        double compactHeight = PanelHeight();
        check(arrow(controller, editor, NO) && PanelNumbersAreOnRow(1, n) && PanelHeight() > compactHeight,
              @"Down did not activate and number the second row");
        NSArray *secondPage = controller.visibleWords;
        check(secondPage.count == (NSUInteger)n && ![firstPage isEqual:secondPage], @"Down did not move to the second page");
        check(arrow(controller, editor, NO), @"Second Down did not reach the controller");
        NSArray *thirdPage = controller.visibleWords;
        if (![thirdPage isEqual:secondPage]) {
            testedScrolling = YES;
            check(PanelNumbersAreOnRow(1, (int)thirdPage.count), @"Numbering did not follow scrolling to the third page");
            check(arrow(controller, editor, YES) && [controller.visibleWords isEqual:secondPage] &&
                  PanelNumbersAreOnRow(0, n), @"Up did not return to the upper row in view");
        } else {
            check(PanelNumbersAreOnRow(1, n), @"Down at the last row changed the numbering");
        }
        check(arrow(controller, editor, YES) && [controller.visibleWords isEqual:firstPage] &&
              PanelNumbersAreOnRow(0, n) && arrow(controller, editor, YES) && PanelRowCount() == 1 &&
              key(controller, editor, kVK_ANSI_Equal, @"=", 0) && [controller.visibleWords isEqual:secondPage],
              @"Up did not collapse on the first page, or direct paging broke");
        check(key(controller, editor, digits[n], @(n).stringValue, 0) &&
              [editor.string isEqual:secondPage.lastObject] && !editor.hasMarkedText, @"Wrong numeric selection");
    }
    check(testedScrolling, @"The test dictionary did not exercise scrolling");
    ChangeSettings(5, 0, 0);
    editor.string = @"";
    compose(controller, editor, @"feng");
    check(arrow(controller, editor, NO), @"Could not activate the second row");
    NSString *firstOfSecondRow = controller.visibleWords.firstObject;
    check(key(controller, editor, kVK_ANSI_1, @"1", 0) &&
          [editor.string isEqual:firstOfSecondRow], @"Number 1 did not select the active lower row");
    editor.string = @"";
    compose(controller, editor, @"feng");
    NSString *firstOfFirstRow = controller.visibleWords.firstObject;
    check(PanelRowCount() == 1 && arrow(controller, editor, NO) && SelectPanelCandidate(0) &&
          [editor.string isEqual:firstOfFirstRow], @"Clicking the inactive upper row failed");
    editor.string = @"";
    compose(controller, editor, @"feng");
    check(arrow(controller, editor, NO), @"Could not inspect the second row");
    firstOfSecondRow = controller.visibleWords.firstObject;
    check(arrow(controller, editor, YES) && PanelNumbersAreOnRow(0, 5) && SelectPanelCandidate(5) &&
          [editor.string isEqual:firstOfSecondRow], @"Clicking the inactive lower row failed");
    puts("Settings: 3–9 candidates, active row numbering, paging, number keys and mouse selection passed");

    ChangeExpandedRows(5);
    ChangeSettings(7, 1, 0);
    editor.string = @"";
    typePinyin(controller, editor);
    check(key(controller, editor, kVK_Space, @" ", 0) && [editor.string isEqual:@"你好\u200B"] &&
          arrow(controller, editor, NO) && PanelRowCount() == 2 && PanelNumbersAreOnRow(1, 6) &&
          key(controller, editor, kVK_ANSI_1, @"1", 0) && [editor.string isEqual:@"你好请稍等\u200B"],
          @"After Down, number 1 did not select the first candidate on the second 你好 row");
    editor.string = @"";
    typePinyin(controller, editor);
    check(key(controller, editor, kVK_Space, @" ", 0) && arrow(controller, editor, NO) &&
          arrow(controller, editor, YES) && PanelNumbersAreOnRow(0, 7) &&
          key(controller, editor, kVK_ANSI_1, @"1", 0) &&
          [editor.string isEqual:PanelVisible() ? @"你好啊\u200B" : @"你好啊"],
          @"Up did not return numbers to the upper 你好 row");

    ChangeSettings(3, 1, 0);
    typeToday(controller, editor);
    check(PanelVisible() && [controller.visibleWords isEqual:@[@"天气", @"下午", @"晚上"]],
          @"Expected the first three predictions");
    check(arrow(controller, editor, NO) && PanelNumbersAreOnRow(1, 3) &&
          [controller.visibleWords.firstObject isEqual:@"早上"] &&
          arrow(controller, editor, YES) && [controller.visibleWords.firstObject isEqual:@"天气"] &&
          PanelNumbersAreOnRow(0, 3) && arrow(controller, editor, YES) && PanelRowCount() == 1,
          @"Prediction paging with arrows failed");
    check(arrow(controller, editor, NO) && key(controller, editor, kVK_ANSI_1, @"1", 0) &&
          [editor.string isEqual:@"今天早上\u200B"], @"Number 1 did not select the active prediction row");
    typeToday(controller, editor);
    // Simulate a host whose selectedRange updates asynchronously after insertText.
    editor.selectedRange = NSMakeRange(0, 0);
    check(arrow(controller, editor, NO) && PanelVisible() &&
          [controller.visibleWords.firstObject isEqual:@"早上"] &&
          arrow(controller, editor, YES) && PanelVisible() &&
          [controller.visibleWords.firstObject isEqual:@"天气"] &&
          arrow(controller, editor, NO) && PanelVisible() &&
          [controller.visibleWords.firstObject isEqual:@"早上"],
          @"Prediction paging closed after Down, Up, Down or drifted selection");
    typeToday(controller, editor);
    check(key(controller, editor, kVK_ANSI_Equal, @"=", 0) && key(controller, editor, kVK_ANSI_Minus, @"-", 0),
          @"Prediction paging with = and - failed");
    check(key(controller, editor, kVK_ANSI_RightBracket, @"]", 0) && PanelVisible(), @"] did not keep panel visible");
    check(PanelRowCount() > 1 && PanelNumbersAreOnRow(1, 3) &&
          [controller.visibleWords.firstObject isEqual:@"早上"],
          [NSString stringWithFormat:@"] expand failed: rows=%d first=%@", PanelRowCount(), controller.visibleWords.firstObject]);
    check(key(controller, editor, kVK_ANSI_LeftBracket, @"[", 0) && PanelVisible() &&
          PanelNumbersAreOnRow(0, 3) &&
          [controller.visibleWords.firstObject isEqual:@"天气"],
          [NSString stringWithFormat:@"[ move up failed: rows=%d first=%@", PanelRowCount(), controller.visibleWords.firstObject]);
    check(key(controller, editor, kVK_ANSI_LeftBracket, @"[", 0) && PanelRowCount() == 1,
          [NSString stringWithFormat:@"[ collapse failed: rows=%d", PanelRowCount()]);
    check(sendEventToController(controller, editor, NSEventTypeKeyDown, kVK_ANSI_1, @"1", 0,
                                NSProcessInfo.processInfo.systemUptime) == YES &&
          [editor.string isEqual:@"今天天气\u200B"] &&
          [controller.visibleWords.firstObject isEqual:@"不错"] && SelectFirst() &&
          [editor.string isEqual:@"今天天气不错\u200B"], @"Chained keyboard and click predictions failed");
    typeToday(controller, editor);
    editor.selectedRange = NSMakeRange(0, 0);
    check(key(controller, editor, kVK_ANSI_RightBracket, @"]", 0) && PanelVisible() &&
          [controller.visibleWords.firstObject isEqual:@"早上"] &&
          key(controller, editor, kVK_ANSI_LeftBracket, @"[", 0) && PanelVisible() &&
          [controller.visibleWords.firstObject isEqual:@"天气"],
          @"Prediction paging with [ and ] closed on drifted selection");
    check(key(controller, editor, kVK_RightArrow, @"\uF703", NSEventModifierFlagFunction | NSEventModifierFlagNumericPad) &&
          PanelVisible() &&
          key(controller, editor, kVK_LeftArrow, @"\uF702", NSEventModifierFlagFunction | NSEventModifierFlagNumericPad) &&
          PanelVisible(),
          @"Prediction navigation with Left/Right arrows closed the panel");
    typeToday(controller, editor);
    check(editor.selectedRange.location == 3 &&
          key(controller, editor, kVK_RightArrow, @"\uF703", NSEventModifierFlagFunction | NSEventModifierFlagNumericPad) &&
          editor.selectedRange.location == 3 &&
          key(controller, editor, kVK_Space, @" ", 0) &&
          [editor.string isEqual:@"今天下午\u200B"],
          @"Right arrow moved cursor or Space did not select highlighted prediction");
    typeToday(controller, editor);
    editor.selectedRange = NSMakeRange(0, 0);
    check(key(controller, editor, kVK_ANSI_2, @"2", 0) &&
          [editor.string containsString:@"下午"] && ![editor.string containsString:@"2"],
          @"Prediction digit selection failed on drifted selection");
    typeToday(controller, editor);
    check(key(controller, editor, kVK_ANSI_2, @"2", 0) && [editor.string isEqual:@"今天下午\u200B"],
          @"Prediction selection failed");
    typeToday(controller, editor);
    check([controller.visibleWords.firstObject isEqual:@"天气"], @"Disabled learning still changed the order");
    ChangeSettings(9, 1, 1);
    check(!PanelVisible(), @"Stale suggestions after settings change");
    typeToday(controller, editor);
    check(key(controller, editor, kVK_ANSI_2, @"2", 0) &&
          [controller.visibleWords.firstObject isEqual:@"有空吗"], @"Long context did not take precedence");
    typeToday(controller, editor);
    check([controller.visibleWords.firstObject isEqual:@"下午"], @"Learning did not promote the selected phrase");
    check(key(controller, editor, kVK_Escape, @"\033", 0) && !PanelVisible() && [editor.string isEqual:@"今天"],
          @"Escape changed the committed phrase");
    ResetLearning();
    typeToday(controller, editor);
    check([controller.visibleWords.firstObject isEqual:@"天气"], @"Clear learning failed");
    check(!key(controller, editor, kVK_ANSI_1, @"1", NSEventModifierFlagCommand) &&
          !PanelVisible() && [editor.string isEqual:@"今天"], @"Shortcut accepted a prediction");
    typeToday(controller, editor);
    check(!key(controller, editor, kVK_UpArrow, @"\uF700", NSEventModifierFlagShift | NSEventModifierFlagFunction)
          && !PanelVisible() && [editor.string isEqual:@"今天"], @"Shift-Up should select text in the client");
    typeToday(controller, editor);
    check(!key(controller, editor, kVK_Return, @"\r", 0) && !PanelVisible() && [editor.string isEqual:@"今天"],
          @"Return swallowed by predictions");
    typeToday(controller, editor);
    check(key(controller, editor, kVK_Space, @" ", 0) && [editor.string isEqual:@"今天天气\u200B"],
          @"Space did not select the first prediction");
    typeToday(controller, editor);
    typePinyin(controller, editor);
    check(key(controller, editor, kVK_Space, @" ", 0) &&
          [editor.string isEqual:PanelVisible() ? @"今天你好\u200B" : @"今天你好"],
          @"Typing new Pinyin did not replace the suggestions");
    [controller deactivateServer:editor];
    check(!PanelVisible(), @"Focus change left suggestions visible");
    [controller activateServer:editor];
    check(!key(controller, editor, kVK_ANSI_1, @"1", 0) && [editor.string isEqual:@"今天你好"],
          @"Suggestions carried over to the next editor");
    typeToday(controller, editor);
    ChangeSettings(5, 0, 1);
    check(!PanelVisible(), @"Toggle left predictions on screen");
    puts("Prediction tests: chain, Up/Down paging, mouse action, learning, switch, clear, focus, Space, Enter and shortcuts passed");
}

#import "Personalization.m"
#import "HostCompatibility.m"

int main(int argc, char **argv) {
    @autoreleasepool {
        // Keep the controller and the isolated editor off the user's desktop.
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        check(NSApp.activationPolicy == NSApplicationActivationPolicyProhibited, @"Cannot disable test app activation");
        if (argc == 2 && !strcmp(argv[1], "--isolated-editor")) return runIsolatedEditor();
        if (argc != 3) return 2;
        check(restrictNetwork() && startRime(@(argv[1]), @(argv[2])), @"Rime startup failed");
        ConfigureTestApp();
        NSBundle *bundle = NSBundle.mainBundle;
        Class cls = NSClassFromString([bundle objectForInfoDictionaryKey:@"InputMethodServerControllerClass"]);
        check([cls isSubclassOfClass:IMKInputController.class], @"Missing input controller");
        NSString *connection = [bundle objectForInfoDictionaryKey:@"InputMethodConnectionName"];
        IMKServer *server = [[IMKServer alloc] initWithName:connection bundleIdentifier:bundle.bundleIdentifier];
        check(server != nil, @"Unable to create isolated IMK server");
        TestEditor *editor = [[TestEditor alloc] initWithFrame:NSMakeRect(0, 0, 420, 100)];
        IMKInputController *controller = [[cls alloc] initWithTestEditor:editor];
        check(controller != nil, @"Unable to initialize input controller");
        [controller activateServer:editor];
        typePinyin(controller, editor);
        check(PanelVisible(), @"Candidate panel failed to appear");
        check(key(controller, editor, kVK_Escape, @"\033", 0) && !editor.hasMarkedText &&
              !editor.string.length && !PanelVisible(), @"Cancellation failed");
        typePinyin(controller, editor);
        check(key(controller, editor, kVK_Space, @" ", 0) &&
              [editor.string isEqual:@"你好\u200B"], [@"Commit failed: " stringByAppendingString:editor.string]);
        key(controller, editor, kVK_Shift, @"", NSEventModifierFlagShift);
        key(controller, editor, kVK_Shift, @"", NSEventModifierFlagShift);
        key(controller, editor, kVK_Shift, @"", 0);
        check(!key(controller, editor, kVK_ANSI_N, @"n", 0), @"Duplicate Shift events broke the English toggle");
        check(PanelVisible(), @"English mode indicator missing");
        key(controller, editor, kVK_Shift, @"", NSEventModifierFlagShift);
        key(controller, editor, kVK_Shift, @"", 0);
        typePinyin(controller, editor);
        check(key(controller, editor, kVK_Return, @"\r", 0) && [editor.string isEqual:@"你好nihao"],
              @"Return failed to accept literal input");
        typePinyin(controller, editor);
        [controller deactivateServer:editor];
        check([editor.string isEqual:@"你好nihaonihao"] && !editor.hasMarkedText,
              @"Unconfirmed pinyin was lost or incorrectly converted on focus change");
        [controller activateServer:editor];
        editor.string = @"保留";
        editor.selectedRange = NSMakeRange(0, 2);
        check(!key(controller, editor, kVK_ANSI_C, @"c", NSEventModifierFlagCommand) &&
              !key(controller, editor, kVK_ANSI_E, @"e", NSEventModifierFlagControl) &&
              !key(controller, editor, kVK_ANSI_N, @"n", NSEventModifierFlagOption) &&
              [editor.string isEqual:@"保留"] && editor.selectedRange.length == 2,
              @"Application shortcut consumed or selected text lost");
        typePinyin(controller, editor);
        check(SelectFirst() && [editor.string isEqual:@"你好\u200B"] && PanelVisible(),
              @"Panel did not confirm the candidate over the selection");
        check(key(controller, editor, kVK_ANSI_N, @"n", 0) &&
              key(controller, editor, kVK_Delete, @"\177", 0) && !editor.hasMarkedText &&
              [editor.string isEqual:@"你好"], @"Backspace deleted committed text");
        check(key(controller, editor, kVK_ANSI_F, @"f", 0) &&
              key(controller, editor, kVK_ANSI_E, @"e", 0) &&
              key(controller, editor, kVK_ANSI_N, @"n", 0) &&
              key(controller, editor, kVK_ANSI_G, @"g", 0) &&
              key(controller, editor, kVK_ANSI_Equal, @"=", 0) && PanelVisible() &&
              key(controller, editor, kVK_ANSI_2, @"2", 0) && !editor.hasMarkedText &&
              editor.string.length == 3 && ![editor.string hasSuffix:@"2"], @"Paging or numeric selection failed");
        key(controller, editor, kVK_Shift, @"", NSEventModifierFlagShift);
        check(key(controller, editor, kVK_ANSI_M, @"M", NSEventModifierFlagShift),
              @"Shift-letter did not enter a capital");
        key(controller, editor, kVK_Shift, @"", 0);
        check(key(controller, editor, kVK_ANSI_A, @"a", 0) &&
              key(controller, editor, kVK_ANSI_C, @"c", 0) &&
              key(controller, editor, kVK_Return, @"\r", 0) &&
              [editor.string hasSuffix:@"Mac"], @"Shift-letter unexpectedly switched input modes");
        editor.string = @"";
        flags(controller, editor, 0, NSEventModifierFlagShift, 10.0);
        flags(controller, editor, 0, 0, 10.1);
        check(!key(controller, editor, kVK_ANSI_N, @"n", 0) && !editor.string.length,
              @"Shift flag transition without a key code failed");
        [controller deactivateServer:editor];
        SwitchAway();
        [controller activateServer:editor];
        flags(controller, editor, kVK_RightShift, NSEventModifierFlagShift, 11.0);
        flags(controller, editor, kVK_RightShift, 0, 11.1);
        flags(controller, editor, kVK_Shift, NSEventModifierFlagShift, 12.0);
        flags(controller, editor, kVK_Shift, NSEventModifierFlagShift, 12.8);
        flags(controller, editor, kVK_Shift, 0, 12.9);
        typePinyin(controller, editor);
        check(key(controller, editor, kVK_Space, @" ", 0) && [editor.string isEqual:@"你好\u200B"],
              @"Right Shift, a held Shift, or returning from ABC changed Chinese input");
        flags(controller, editor, kVK_Shift, NSEventModifierFlagShift, 13.0);
        flags(controller, editor, kVK_Command, NSEventModifierFlagCommand | NSEventModifierFlagShift, 13.01);
        flags(controller, editor, kVK_Command, NSEventModifierFlagShift, 13.02);
        flags(controller, editor, kVK_Shift, 0, 13.1);
        typePinyin(controller, editor);
        flags(controller, editor, kVK_CapsLock, NSEventModifierFlagCapsLock, 14.0);
        flags(controller, editor, kVK_CapsLock, NSEventModifierFlagCapsLock, 14.01);
        check(!editor.hasMarkedText && [editor.string isEqual:@"你好nihao"] && !PanelVisible(),
              @"Caps Lock left a candidate behind or changed the pending pinyin");
        check(!key(controller, editor, kVK_ANSI_N, @"N", NSEventModifierFlagCapsLock) &&
              !key(controller, editor, kVK_ANSI_I, @"I", NSEventModifierFlagCapsLock) &&
              !key(controller, editor, kVK_Space, @" ", NSEventModifierFlagCapsLock) &&
              !editor.hasMarkedText && [editor.string isEqual:@"你好nihao"],
              @"Locked uppercase key was swallowed");
        flags(controller, editor, kVK_CapsLock, 0, 14.5);
        flags(controller, editor, kVK_CapsLock, 0, 14.6);
        typePinyin(controller, editor);
        check(key(controller, editor, kVK_Space, @" ", 0) && [editor.string isEqual:@"你好nihao你好\u200B"],
              @"Chinese input did not resume after unlocking Caps Lock");
        puts("Modifier tests passed: repeated and missing Shift codes, shortcuts, Caps Lock passthrough, ABC return");
        testExpandedRows(controller, editor);
        testSettings(controller, editor);
        testQuickLearning(controller, editor);
        testPersonalization(controller, editor);
        [controller deactivateServer:editor];
        [controller inputControllerWillClose];
        testHostCompatibility(cls);
        puts("Controller + NSTextView: composition, cancel, 你好, Shift, Return, focus, shortcuts, panel, paging, selection and deletion passed");
    }
    return 0;
}
