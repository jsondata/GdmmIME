// Included by main.m. These calls share the one Rime runtime and its warm session.
// The caller releases the input controllers' sessions before entering maintenance.
#import "rime_levers_api.h"

int GdmmLexiconProfile(char *path, size_t length) {
    if (!rime || !NSThread.isMainThread || rime->is_maintenance_mode()) return 0;
    rime->get_user_data_dir_s(path, length);
    return *path == '/' && strnlen(path, length) < length - 1;
}

static RimeLeversApi *lexiconAPI(void) {
    RimeModule *module = rime->find_module("levers");
    return module && module->get_api ? (RimeLeversApi *)module->get_api() : NULL;
}

static BOOL lexiconDeployerActive = NO;

// Run levers in a private temporary profile. The stock snapshot writer targets a
// relative path by default. Bind it to our scratch directory without changing the
// application's working directory or reading an installation.yaml from the user.
int GdmmLexiconBegin(const char *scratch) {
    rime->finalize();
    warmSession = 0;
    RIME_STRUCT(RimeTraits, traits);
    traits.user_data_dir = scratch;
    rime->deployer_initialize(&traits);
    lexiconDeployerActive = YES;
    if (!lexiconAPI() || !rime->run_task("installation_update")) return 0;
    char path[PATH_MAX] = {0};
    rime->get_user_data_sync_dir(path, sizeof(path));
    return [@(path) isEqualToString:[@(scratch) stringByAppendingPathComponent:@"sync/unknown"]];
}

int GdmmLexiconSnapshot(const char *name, const char *check) {
    RimeLeversApi *api = lexiconAPI();
    if (!api || !api->backup_user_dict(name)) return -1;
    // The TSV snapshot API returns a bool even if a write was truncated.
    // Independently count all non-deleted rows via the table exporter.
    return api->export_user_dict(name, check);
}

int GdmmLexiconRestore(const char *path) {
    RimeLeversApi *api = lexiconAPI();
    return api && api->restore_user_dict(path);
}

int GdmmLexiconEnd(const char *profile) {
    // Restore the default deployer settings from the scratch file, then reopen
    // the original user folder. Shared tables and distribution metadata persist.
    if (lexiconDeployerActive) {
        rime->run_task("installation_update");
        lexiconDeployerActive = NO;
    }
    rime->finalize();
    RIME_STRUCT(RimeTraits, traits);
    traits.user_data_dir = profile;
    rime->initialize(&traits);
    warmSession = createSession();
    return warmSession != 0;
}
