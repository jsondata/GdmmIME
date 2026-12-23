#define main inputMethodMain
#import "../Sources/main.m"
#undef main
int RunInputMethod(const char *directory) { (void)directory; return 1; }

extern void ExerciseLexicon(void);
static int teachInSchema(const char *schema, const char *input, const char *word, int times) {
    RimeSessionId session = createSession();
    if (!session || !rime->select_schema(session, schema)) return -1;
    int index = -1;
    for (int i = 0; i < MAX(times, 1); i++) {
        if (!rime->simulate_key_sequence(session, input)) return -1;
        index = -1;
        RimeCandidateListIterator items = {0};
        if (!rime->candidate_list_begin(session, &items)) return -1;
        while (items.index < 50 && rime->candidate_list_next(&items)) {
            if (strcmp(items.candidate.text, word) == 0) { index = items.index; break; }
        }
        rime->candidate_list_end(&items);
        if (index < 0 || (times && !rime->select_candidate(session, index))) return -1;
    }
    rime->destroy_session(session);
    return index;
}

int TeachWord(const char *input, const char *word, int times) {
    return teachInSchema("gdmm", input, word, times);
}

int TeachWubi(const char *input, const char *word, int times) {
    return teachInSchema("gdmm_wubi", input, word, times);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3 || !restrictNetwork() || !startRime(@(argv[1]), @(argv[2]))) return 1;
        RimeConfig panel = {0};  // Squirrel also keeps this handle across maintenance.
        if (!rime->config_open("squirrel", &panel)) return 2;
        ExerciseLexicon();
        if (!rime->config_close(&panel) || !rime->find_session(warmSession)) return 3;
        rime->finalize();
    }
}
