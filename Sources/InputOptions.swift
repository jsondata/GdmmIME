import AppKit

extension CatSettings {
    var canLearn: Bool { learningEnabled && !privateMode }
    var schema: String {
        let name: String
        switch inputScheme {
        case .pinyin: name = correction ? "gdmm" : "gdmm_exact"
        case .wubi: name = "gdmm_wubi"
        case .mixed: name = correction ? "gdmm_mixed" : "gdmm_mixed_exact"
        }
        return name + (canLearn ? "" : "_quiet")
    }

    // Keep this config alive until select_schema has read the requested page size.
    // The quiet schemas cannot access the scheme's personal dictionaries.
    func newSession() -> RimeSessionId {
        let api = rime_get_api_stdbool().pointee
        var config = RimeConfig()
        guard api.schema_open(schema, &config) else { return 0 }
        defer { _ = api.config_close(&config) }
        guard let id = api.config_get_cstring(&config, "schema/schema_id"), String(cString: id) == schema,
              api.config_set_int(&config, "menu/page_size", Int32(pageSize)) else { return 0 }
        if !canLearn {
            let learners: [String]
            switch inputScheme {
            case .pinyin: learners = ["translator", "melt_eng"]
            case .wubi: learners = ["translator"]
            case .mixed: learners = ["translator", "melt_eng", "wubi"]
            }
            for name in learners {
                var enabled = true
                guard api.config_get_bool(&config, name + "/enable_user_dict", &enabled), !enabled else { return 0 }
            }
        }
        let session = api.create_session()
        guard session != 0 else { return 0 }
        var active = [CChar](repeating: 0, count: 64)
        let matches = api.get_current_schema(session, &active, 64) && String(cString: active) == schema
        if !matches && !api.select_schema(session, schema) {
            _ = api.destroy_session(session)
            return 0
        }
        api.set_option(session, "_linear", true)
        return session
    }
}
