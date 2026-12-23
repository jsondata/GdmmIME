// Historical reporting set. The parking question is now also a regression
// test in Typing.c. Keep it here for comparison with earlier reports.
#define main regressionMain
#include "Typing.c"
#undef main

static const Sample extra_chinese[] = {
    {"womenmingtianjian", "我们明天见"},
    {"shoujimeidianle", "手机没电了"},
    {"woganggangdaojia", "我刚刚到家"},
    {"xiawuyiqiquhekafei", "下午一起去喝咖啡"},
    {"jintianwaimianzaixiayu", "今天外面在下雨"},
    {"zhejianshiwojide", "这件事我记得"},
    {"womendechetingzainali", "我们的车停在哪里"},
    {"qingbangwoquerenyixia", "请帮我确认一下"},
    {"jidebaocunwenjian", "记得保存文件"},
    {"xiazhouyiyoukongma", "下周一有空吗"}
};
static const Sample extra_mixed[] = {
    {"bangwodakaiXcode", "帮我打开Xcode"},
    {"xiazaizhegePDF", "下载这个PDF"},
    {"zaiMacshangceshi", "在Mac上测试"},
    {"shiyongPythonchulishuju", "使用Python处理数据"},
    {"bangwogengxinNodejs", "帮我更新Node.js"},
    {"yongSwiftkaifayigeApp", "用Swift开发一个App"},
    {"nideiPhonezaima", "你的iPhone在吗"},
    {"yongFigmashejijiemian", "用Figma设计界面"},
    {"shanchuzhegeDockerjingxiang", "删除这个Docker镜像"},
    {"wobaExcelbiaogefageini", "我把Excel表格发给你"}
};
static void report(const char *name, const Sample *cases, size_t n) {
    unsigned int correct = 0;
    for (size_t i = 0; i < n; ++i) {
        type(cases[i].keys);
        RIME_STRUCT(RimeContext, context);
        if (!api->get_context(session, &context)) exit(1);
        const char *text = context.menu.num_candidates ? context.menu.candidates[0].text : "";
        if (text && !strcmp(text, cases[i].expected)) ++correct;
        else printf("  %s → %s (expected %s)\n", cases[i].keys, text ? text : "", cases[i].expected);
        api->free_context(&context);
        api->clear_composition(session);
    }
    printf("%s %u/%zu\n", name, correct, n);
}
int main(int argc, char **argv) {
    if (argc != 3) return 2;
    RIME_STRUCT(RimeTraits, traits);
    traits.user_data_dir = argv[1];
    traits.shared_data_dir = argv[2];
    traits.app_name = "rime.gdmm.sample";
    traits.min_log_level = 3;
    traits.log_dir = "";
    api = rime_get_api();
    api->setup(&traits);
    api->initialize(&traits);
    session = api->create_session();
    if (!session || !api->select_schema(session, "gdmm")) return 1;
    report("Additional Chinese sentences", extra_chinese, COUNT(extra_chinese));
    report("Additional mixed sentences", extra_mixed, COUNT(extra_mixed));
    api->destroy_session(session);
    api->finalize();
    return 0;
}
