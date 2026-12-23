#include <rime_api.h>
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const char *keys;
    const char *expected;
} Sample;

#define COUNT(array) (sizeof(array) / sizeof(array[0]))

// Baseline from the original 30-item manual review. This is a regression set,
// not an estimate of accuracy on unseen input.
static const Sample phrases[] = {
    {"zaoshanghao", "早上好"}, {"meiwenti", "没问题"}, {"dengyixia", "等一下"},
    {"zhidaole", "知道了"}, {"wode", "我的"}, {"keyima", "可以吗"},
    {"xiabanle", "下班了"}, {"zenmeban", "怎么办"}, {"xiawujian", "下午见"},
    {"shurufa", "输入法"}
};

static const Sample sentences[] = {
    {"womashangjiudao", "我马上就到"}, {"mingtianjidiankaihui", "明天几点开会"},
    {"wojintianwandianhuilai", "我今天晚点回来"},
    {"zhegewentiwozaikankan", "这个问题我再看看"},
    {"nifadewenjianshoudaole", "你发的文件收到了"},
    {"zhegeshurufahenhaoyong", "这个输入法很好用"},
    {"nishuodedui", "你说得对"}, {"tapaodehenkuai", "他跑得很快"},
    {"tamanmandezouguolai", "他慢慢地走过来"},
    {"woxianghuanyigemingzi", "我想换一个名字"}
};

static const Sample mixed[] = {
    {"woyongMacxiedaima", "我用Mac写代码"}, {"baAppdakai", "把App打开"},
    {"zhegeAPIyouwenti", "这个API有问题"}, {"yongChatGPTfanyi", "用ChatGPT翻译"},
    {"badaimachuandaoGitHub", "把代码传到GitHub"},
    {"yongPythonxiegejiaoben", "用Python写个脚本"},
    {"wozaiVSCodelimian", "我在VSCode里面"}, {"baPDFfageiwo", "把PDF发给我"},
    {"bangwokanyixiaExcel", "帮我看一下Excel"}, {"dakaiDocker", "打开Docker"}
};

static const Sample extras[] = {
    {"de", "的"}, {"dei", "得"}, {"ai", "爱"}, {"shi", "是"}, {"ni", "你"},
    {"wo", "我"}, {"nihao", "你好"}, {"jintian", "今天"}, {"zhongguo", "中国"},
    {"zhegehuodongshoudaoleguanzhu", "这个活动受到了关注"},
    {"woyongSwiftUIxiegeapp", "我用SwiftUI写个App"},
    {"kanxiaCloudflare", "看下Cloudflare"}, {"yongSWIFTxiegeapp", "用Swift写个App"},
    {"yongChatgptfanyi", "用ChatGPT翻译"}, {"python", "Python"},
    {"dakaiAppleScript", "打开AppleScript"}
};

static const Sample corrections[] = {
    {"nihoa", "你好"}, {"shurfa", "输入法"}, {"zhognguo", "中国"},
    {"zhogn'guo", "中国"}, {"zhngguo", "中国"}, {"zhonguo", "中国"},
    {"zhnogguo", "中国"}, {"jintain", "今天"}, {"mingtain", "明天"},
    {"beijign", "北京"}, {"shagnhai", "上海"}
};

// Distinguish questions about parking from statements without changing
// the generic ranking of the homophones "哪里" and "那里".
static const Sample locations[] = {
    {"womendechetingzainali", "我们的车停在哪里"},
    {"qingwenchetingzainali", "请问车停在哪里"},
    {"wodechetingzainali", "我的车停在哪里"},
    {"cheyinggaitingzainali", "车应该停在哪里"},
    {"wogaitingzainali", "我该停在哪里"},
    {"womenyinggaitingzainali", "我们应该停在哪里"},
    {"wobachetingzainali", "我把车停在那里"},
    {"chetingzainalile", "车停在那里了"},
    {"chetingzainalihenjiule", "车停在那里很久了"},
    {"chetingzainalide", "车停在那里的"},
    {"qichetingzainali", "汽车停在那里"},
    {"chejiutingzainali", "车就停在那里"},
    {"cheyizhitingzainali", "车一直停在那里"},
    {"chehaitingzainalima", "车还停在那里吗"},
    {"tingzainalideche", "停在那里的车"},
    {"nizainali", "你在哪里"}, {"wojiuzainali", "我就在那里"}
};

static RimeApi *api;
static RimeSessionId session;

static void type(const char *keys) {
    for (const char *key = keys; *key; ++key) {
        if (!api->process_key(session, *key, isupper(*key) ? 1 : 0)) {
            fprintf(stderr, "Rime declined %c in %s\n", *key, keys);
            exit(1);
        }
    }
}

static void first(const char *keys, const char *word, int should_match) {
    type(keys);
    RIME_STRUCT(RimeContext, context);
    if (!api->get_context(session, &context)) exit(1);
    const char *text = context.menu.num_candidates > 0 ? context.menu.candidates[0].text : NULL;
    if (!text || (strcmp(text, word) == 0) != should_match) {
        fprintf(stderr, "%s: expected %s%s, saw %s\n", keys, should_match ? "" : "other than ",
                word, text ? text : "(empty)");
        exit(1);
    }
    api->free_context(&context);
    api->clear_composition(session);
}

static void check_pair(const char *keys, const char *preferred, const char *alternate) {
    type(keys);
    RIME_STRUCT(RimeContext, context);
    if (!api->get_context(session, &context)) exit(1);
    if (context.menu.num_candidates < 2 ||
        strcmp(context.menu.candidates[0].text, preferred) ||
        strcmp(context.menu.candidates[1].text, alternate)) {
        fprintf(stderr, "%s: expected %s and %s as the first two candidates\n",
                keys, preferred, alternate);
        exit(1);
    }
    api->free_context(&context);
    api->clear_composition(session);
}

static void check(const char *label, const Sample *samples, size_t count, int lowercase) {
    for (size_t index = 0; index < count; ++index) {
        const char *keys = samples[index].keys;
        char lowered[128];
        if (lowercase) {
            if (strlen(keys) >= sizeof(lowered)) exit(1);
            size_t j = 0;
            for (; keys[j]; ++j) lowered[j] = (char)tolower(keys[j]);
            lowered[j] = 0;
            keys = lowered;
        }
        first(keys, samples[index].expected, 1);
    }
    printf("%s: %zu/%zu first-choice checks passed\n", label, count, count);
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    RIME_STRUCT(RimeTraits, traits);
    traits.user_data_dir = argv[1];
    traits.shared_data_dir = argv[2];
    traits.app_name = "rime.gdmm.typing";
    traits.min_log_level = 3;
    traits.log_dir = "";
    api = rime_get_api();
    api->setup(&traits);
    api->initialize(&traits);
    session = api->create_session();
    if (!session || !api->select_schema(session, "gdmm")) return 1;
    check("Phrases", phrases, COUNT(phrases), 0);
    check("Sentences", sentences, COUNT(sentences), 0);
    check("Mixed", mixed, COUNT(mixed), 0);
    check("Mixed, lower case", mixed, COUNT(mixed), 1);
    check("Other spellings and collisions", extras, COUNT(extras), 0);
    check("Correction", corrections, COUNT(corrections), 0);
    check("Location questions and statements", locations, COUNT(locations), 0);
    check_pair("tingzainali", "停在那里", "停在哪里");
    check_pair("chetingzainali", "车停在哪里", "车停在那里");

    // Return must commit the actual keystrokes even when the top suggestion differs.
    type("nihoa");
    RIME_STRUCT(RimeCommit, commit);
    if (!api->process_key(session, 0xff0d, 0) || !api->get_commit(session, &commit) ||
        strcmp(commit.text, "nihoa") != 0) return 1;
    api->free_commit(&commit);
    if (!api->select_schema(session, "gdmm_exact")) return 1;
    first("nihoa", "你好", 0);
    first("jintain", "今天", 0);
    first("zhngguo", "中国", 0);
    first("nihao", "你好", 1);
    check("Mixed with correction disabled", mixed, COUNT(mixed), 1);
    check("Locations with correction disabled", locations, COUNT(locations), 0);
    if (!api->select_schema(session, "gdmm")) return 1;
    first("nihoa", "你好", 1);
    api->destroy_session(session);
    api->finalize();
    puts("Raw input and correction toggle passed");
    return 0;
}
