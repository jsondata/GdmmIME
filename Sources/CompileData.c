#include "rime_api.h"
#include <stdio.h>

// Only the build uses Rime's deployer. Installed input sources load these tables directly.
int main(int argc, char **argv) {
    if (argc != 3) return 2;
    RIME_STRUCT(RimeTraits, traits);
    traits.shared_data_dir = argv[1];
    traits.user_data_dir = argv[2];
    traits.app_name = "rime.gdmm.build";
    traits.min_log_level = 2;
    traits.log_dir = "";
    RimeApi *api = rime_get_api();
    api->setup(&traits);
    api->deployer_initialize(&traits);
    if (!api->deploy()) {
        fputs("Failed to compile local Rime resources.\n", stderr);
        return 1;
    }
    return 0;
}
