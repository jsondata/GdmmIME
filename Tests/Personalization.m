extern void SetPrivacy(int incognito, int learning, int correction);
extern void PrepareLibrary(void);
extern void CheckNoLearning(void);
extern void CheckArchive(void);

static void testPunctuation(IMKInputController *controller, TestEditor *editor) {
    // Disable learning so that Rime cannot learn the displayed choice and mask a regression.
    SetPrivacy(0, 0, 1);
    for (NSArray *row in @[
        @[@"pao", @"跑", @"de", @"得", @"?", @(kVK_ANSI_Slash), @"？"],
        @[@"renzhen", @"认真", @"de", @"地", @"!", @(kVK_ANSI_1), @"！"],
        @[@"wo", @"我", @"de", @"的", @":", @(kVK_ANSI_Semicolon), @"："],
        @[@"", @"", @"gdmm", @"广电猫猫", @":", @(kVK_ANSI_Semicolon), @"："],
        @[@"", @"", @"dakaiQzxPilot", @"打开QzxPilot", @"?", @(kVK_ANSI_Slash), @"？"],
        @[@"", @"", @"gdmm", @"广电猫猫", @"^", @(kVK_ANSI_6), @"……"],
        @[@"", @"", @"gdmm", @"广电猫猫", @",", @(kVK_ANSI_Comma), @"，"]
    ]) {
        editor.string = @"";
        if ([row[0] length]) {
            compose(controller, editor, row[0]);
            NSUInteger i = [controller.visibleWords indexOfObject:row[1]];
            check(i != NSNotFound && SelectPanelCandidate((int)i), @"Missing context word");
        }
        compose(controller, editor, row[2]);
        check([controller.visibleWords.firstObject isEqual:row[3]], @"Unexpected candidate before punctuation");
        BOOL shift = ![row[4] isEqual:@","];
        if (shift) key(controller, editor, kVK_Shift, @"", NSEventModifierFlagShift);
        BOOL handled = key(controller, editor, [row[5] unsignedShortValue], row[4], shift ? NSEventModifierFlagShift : 0);
        if (shift) key(controller, editor, kVK_Shift, @"", 0);
        NSString *expected = [NSString stringWithFormat:@"%@%@%@", row[1], row[3], row[6]];
        check(handled && !editor.hasMarkedText && [editor.string isEqual:expected],
              [NSString stringWithFormat:@"Punctuation expected %@, got %@", expected, editor.string]);
    }
    SetPrivacy(0, 1, 1);
    puts("Punctuation passed: contextual de, shortcuts and preserved English");
}

static void testPersonalization(IMKInputController *controller, TestEditor *editor) {
    ChangeSettings(5, 1, 1);
    PrepareLibrary();
    testPunctuation(controller, editor);
    for (NSArray *sample in @[@[@"dakaiQzxPilot", @"打开QzxPilot"],
                              @[@"woyongMacxiedaima", @"我用Mac写代码"],
                              @[@"dakaiDocker", @"打开Docker"]]) {
        editor.string = @"";
        compose(controller, editor, sample[0]);
        check(key(controller, editor, kVK_Space, @" ", 0) &&
              [editor.string isEqual:PanelVisible() ? [sample[1] stringByAppendingString:@"\u200B"] : sample[1]],
              [NSString stringWithFormat:@"Mixed fallback %@ -> %@", sample, editor.string]);
    }
    editor.string = @"";
    compose(controller, editor, @"gdmm");
    check([controller.visibleWords.firstObject isEqual:@"广电猫猫"] &&
          key(controller, editor, kVK_Space, @" ", 0) &&
          [editor.string isEqual:PanelVisible() ? @"广电猫猫\u200B" : @"广电猫猫"], @"Shortcut failed");
    editor.string = @"";
    compose(controller, editor, @"gdmm");
    check(arrow(controller, editor, NO), @"Shortcut prevented paging");
    NSString *secondPage = controller.visibleWords.firstObject;
    check(key(controller, editor, kVK_ANSI_1, @"1", 0) && [editor.string hasPrefix:secondPage],
          @"Wrong digit after shortcut paging");
    if (editor.hasMarkedText) key(controller, editor, kVK_Escape, @"\033", 0);
    PrepareLibrary();
    SetPrivacy(1, 1, 1);
    editor.string = @"";
    compose(controller, editor, @"gdmm");
    check(![controller.visibleWords containsObject:@"广电猫猫"], @"Private shortcut exposed");
    key(controller, editor, kVK_Escape, @"\033", 0);
    for (int i = 0; i < 4; i++) {
        compose(controller, editor, @"de");
        check(SelectPanelCandidate(1), @"Incognito selection failed");
        typeToday(controller, editor);
        check(SelectPanelCandidate(1), @"Incognito prediction failed");
    }
    compose(controller, editor, @"nihao");
    SetPrivacy(0, 1, 1);
    check(SelectFirst(), @"Could not finish private composition");
    CheckNoLearning();
    SetPrivacy(0, 0, 0);
    compose(controller, editor, @"nihoa");
    check(![controller.visibleWords.firstObject isEqual:@"你好"], @"Correction stayed enabled");
    key(controller, editor, kVK_Escape, @"\033", 0);
    typeToday(controller, editor);
    check(SelectPanelCandidate(1), @"Paused prediction failed");
    CheckNoLearning();
    SetPrivacy(0, 1, 1);
    compose(controller, editor, @"nihoa");
    check([controller.visibleWords.firstObject isEqual:@"你好"], @"Correction did not resume");
    SetPrivacy(1, 1, 1);
    check(SelectFirst(), @"Entering private mode lost pending text");
    CheckNoLearning();
    SetPrivacy(0, 1, 1);
    for (NSArray *example in @[@[@"wo", @"我", @"的"], @[@"pao", @"跑", @"得"],
                               @[@"renzhen", @"认真", @"地"], @[@"nishuo", @"你说", @"得"]]) {
        editor.string = @"";
        compose(controller, editor, example[0]);
        NSUInteger index = [controller.visibleWords indexOfObject:example[1]];
        check(index != NSNotFound && SelectPanelCandidate((int)index), [@"Missing prefix " stringByAppendingString:example[1]]);
        compose(controller, editor, @"de");
        NSString *expected = [example[1] stringByAppendingString:example[2]];
        check([controller.visibleWords.firstObject isEqual:example[2]] &&
              key(controller, editor, kVK_Space, @" ", 0) &&
              [editor.string isEqual:PanelVisible() ? [expected stringByAppendingString:@"\u200B"] : expected],
              [NSString stringWithFormat:@"Context failed %@ %@", example[0], editor.string]);
    }
    for (int i = 0; i < 2; i++) {
        typeToday(controller, editor);
        compose(controller, editor, @"shurufa");
        check(key(controller, editor, kVK_Space, @" ", 0) &&
              [editor.string isEqual:PanelVisible() ? @"今天输入法\u200B" : @"今天输入法"], @"New pair failed");
    }
    typeToday(controller, editor);
    check([controller.visibleWords.firstObject isEqual:@"输入法"], @"Repetition did not create personal prediction");
    TestEditor *other = [[TestEditor alloc] initWithFrame:NSMakeRect(0, 0, 420, 100)];
    other.string = @"其他";
    other.selectedRange = NSMakeRange(2, 0);
    check(!key(controller, other, kVK_ANSI_1, @"1", 0) && [other.string isEqual:@"其他"],
          @"Prediction crossed clients at the same cursor position");
    [controller activateServer:editor];
    CheckArchive();
    typeToday(controller, editor);
    check([controller.visibleWords.firstObject isEqual:@"输入法"], @"Restored prediction missing");
    key(controller, editor, kVK_Escape, @"\033", 0);
    puts("Private/pause switching, shortcut paging, exact mode, contextual de and new pair passed");
}
