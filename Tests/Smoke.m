#import <arpa/inet.h>
#import <sys/socket.h>
#import <unistd.h>
static const int releaseMask = 1 << 30;
#define main inputMethodMain
#import "../Sources/main.m"
#undef main

// The headless engine test does not start the input method server.
int RunInputMethod(const char *directory) { (void)directory; return 1; }
static const int shiftMask = 1;
static NSString *textFromRime(const char *text) {
    return text ? ([NSString stringWithUTF8String:text] ?: @"") : @"";
}

static NSString *takeCommit(RimeSessionId session) {
    RIME_STRUCT(RimeCommit, commit);
    if (!rime->get_commit(session, &commit)) return @"";
    NSString *text = textFromRime(commit.text);
    rime->free_commit(&commit);
    return text;
}



static void require(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "%s\n", message.UTF8String);
        exit(1);
    }
}

static void verifyNetworkBlocked(int family) {
    int fd = socket(family, SOCK_STREAM, 0);
    if (fd == -1) {
        require(errno == EPERM || errno == EACCES, @"Unexpected error opening IP socket");
        return;
    }
    struct sockaddr_in address4 = {.sin_len = sizeof(address4), .sin_family = AF_INET,
                                  .sin_port = htons(9), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    struct sockaddr_in6 address6 = {.sin6_len = sizeof(address6), .sin6_family = AF_INET6,
                                    .sin6_port = htons(9), .sin6_addr = IN6ADDR_LOOPBACK_INIT};
    int result = family == AF_INET
        ? connect(fd, (const struct sockaddr *)&address4, sizeof(address4))
        : connect(fd, (const struct sockaddr *)&address6, sizeof(address6));
    int error = errno;
    close(fd);
    require(result == -1 && (error == EPERM || error == EACCES),
            [NSString stringWithFormat:@"IP connection was not denied by the sandbox (errno %d)", error]);
}

static void type(RimeSessionId session, NSString *input) {
    for (const char *letter = input.UTF8String; *letter; ++letter) {
        int modifiers = (*letter >= 'A' && *letter <= 'Z') ? shiftMask : 0;
        require(rime->process_key(session, *letter, modifiers),
                [NSString stringWithFormat:@"Rime did not accept %c in %@", *letter, input]);
    }
}

static int candidateIndex(RimeSessionId session, NSString *word) {
    RimeCandidateListIterator items = {0};
    if (!rime->candidate_list_begin(session, &items)) return -1;
    int index = -1;
    while (items.index < 50 && rime->candidate_list_next(&items)) {
        if ([textFromRime(items.candidate.text) isEqualToString:word]) {
            index = items.index;
            break;
        }
    }
    rime->candidate_list_end(&items);
    return index;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 4) return 2;
        require(restrictNetwork(), @"Sandbox could not be applied");
        verifyNetworkBlocked(AF_INET);
        verifyNetworkBlocked(AF_INET6);
        NSString *home = @(argv[1]);
        NSString *support = [home stringByAppendingPathComponent:@"Library/Application Support"];
        NSString *modern = [support stringByAppendingPathComponent:@"GdmmIME"];
        NSString *legacy = [support stringByAppendingPathComponent:@"GuangdianCatIME"];
        if (strcmp(argv[3], "learn") == 0) {
            require([profileDirectory(home) isEqual:modern], @"Fresh installation picked an incorrect profile");
            require([NSFileManager.defaultManager createDirectoryAtPath:legacy withIntermediateDirectories:YES
                                                            attributes:nil error:NULL], @"Cannot stage an old profile");
        }
        require([profileDirectory(home) isEqual:legacy], @"Upgrade did not reuse the old profile");
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        require(startRime(profileDirectory(home), @(argv[2])), @"Rime initialization failed");
        CFAbsoluteTime ready = CFAbsoluteTimeGetCurrent();
        for (int i = 0; i < 20; ++i) {
            RimeSessionId temporary = createSession();
            require(temporary && rime->destroy_session(temporary), @"Could not cycle input sessions");
        }
        printf("Rime startup %.1f ms, average session cycle %.1f ms\n",
               (ready - start) * 1000, (CFAbsoluteTimeGetCurrent() - ready) * 50);
        RimeSessionId session = createSession();
        require(session != 0, @"Cannot select input schema");
        type(session, @"nihao");
        require(candidateIndex(session, @"你好") == 0, @"Expected 你好 first for nihao");
        require(rime->process_key(session, ' ', 0) && [takeCommit(session) isEqualToString:@"你好"],
                @"Space did not commit the first candidate");
        type(session, @"github");
        int englishIndex = candidateIndex(session, @"GitHub");
        require(englishIndex >= 0, @"GitHub missing from English candidates");
        require(rime->select_candidate(session, englishIndex) && [takeCommit(session) isEqualToString:@"GitHub"],
                @"English candidate did not commit");
        type(session, @"zuogeDNAjiance");
        require(candidateIndex(session, @"做个DNA检测") >= 0, @"Mixed candidate 做个DNA检测 is missing");
        rime->clear_composition(session);
        type(session, @"upan");
        require(candidateIndex(session, @"U盘") >= 0, @"Mixed table failed to load");
        rime->clear_composition(session);
        NSDictionary *phrases = @{
            @"jintianbaReleasefadaoGitHub": @"今天把Release发到GitHub",
            @"woyongmac": @"我用Mac", @"bzhan": @"B站",
            @"zhongguo": @"中国", @"ni": @"你", @"wo": @"我", @"shi": @"是"
        };
        for (NSString *keys in phrases) {
            type(session, keys);
            require(candidateIndex(session, phrases[keys]) == 0,
                    [NSString stringWithFormat:@"%@ should start with %@", keys, phrases[keys]]);
            rime->clear_composition(session);
        }
        // Keep this selection independent of the default ranking checks after restart.
        type(session, @"feng");
        require(rime->process_key(session, '=', 0), @"Could not page through candidates");
        RIME_STRUCT(RimeContext, page);
        require(rime->get_context(session, &page) && page.menu.page_no == 1 &&
                page.menu.num_candidates == 5, @"Wrong candidate page");
        NSString *second = textFromRime(page.menu.candidates[1].text);
        rime->free_context(&page);
        require(rime->process_key(session, '2', 0) && [takeCommit(session) isEqualToString:second],
                @"Selection did not use the visible page");
        type(session, @"nihao");
        require(rime->process_key(session, 0xff1b, 0) && !takeCommit(session).length &&
                !textFromRime(rime->get_input(session)).length, @"Escape did not cancel cleanly");
        type(session, @"WangCatLocal");
        require(rime->process_key(session, 0xff0d, 0) && [takeCommit(session) isEqualToString:@"WangCatLocal"],
                @"Return did not commit the original English spelling");
        // The macOS frontend owns Shift, and Caps Lock switches system input sources.
        for (int symbol = 0xffe1; symbol <= 0xffe5; ++symbol) {
            rime->process_key(session, symbol, symbol <= 0xffe2 ? shiftMask : 0);
            rime->process_key(session, symbol, releaseMask);
            require(!rime->get_option(session, "ascii_mode") && !takeCommit(session).length,
                    @"A bare modifier changed the engine's language or inserted text");
        }
        type(session, @"nihao");
        require(rime->process_key(session, ' ', 0) && [takeCommit(session) isEqualToString:@"你好"],
                @"Modifiers prevented a return to pinyin");

        type(session, @"shishi");
        NSString *learned = @"世事";
        int rank = candidateIndex(session, learned);
        if (strcmp(argv[3], "learn") == 0) {
            require(rank > 0, @"Test word must start below the first candidate");
            printf("Before learning: 世事 rank %d\n", rank + 1);
            for (int count = 0; count < 12; ++count) {
                require(rime->select_candidate(session, rank) && [takeCommit(session) isEqualToString:learned],
                        @"Learning selection did not commit");
                type(session, @"shishi");
                rank = candidateIndex(session, learned);
                require(rank >= 0, @"Test word disappeared");
            }
        } else {
            require(rank == 0, @"Learned word did not retain rank 1 after restarting");
            puts("After restart: 世事 rank 1");
        }
        rime->destroy_session(session);
        rime->destroy_session(warmSession);
        rime->finalize();
        puts("Full pinyin, English, mixed input, and IPv4/IPv6 sandbox checks passed.");
    }
}
