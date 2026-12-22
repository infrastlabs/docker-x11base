#include <stdio.h>
#include <string.h>
#include <rime_api.h>

int main(int argc, char *argv[]) {
    const char *user_dir = argc > 1 ? argv[1] : "/root/.config/ibus/rime";
    const char *shared_dir = argc > 2 ? argv[2] : "/usr/local/static/ibus/share/rime-data";
    printf("user_dir=%s\nshared_dir=%s\n", user_dir, shared_dir);
    fflush(stdout);
    RimeTraits traits;
    RIME_STRUCT_INIT(RimeTraits, traits);
    traits.shared_data_dir = shared_dir;
    traits.user_data_dir = user_dir;
    traits.app_name = "rime-probe";
    traits.distribution_name = "Rime";
    traits.distribution_code_name = "rime";
    traits.distribution_version = "1.9.0";
    const char *mods[] = {NULL};
    traits.modules = mods;
    RimeInitialize(&traits);
    printf("init ok\n"); fflush(stdout);
    RimeSessionId sid = RimeCreateSession();
    printf("session=%d\n", sid); fflush(stdout);
    if (!sid) { printf("create_session FAIL\n"); return 1; }
    const char *keys[] = {"n","i","h","a","o",NULL};
    for (int k = 0; keys[k]; k++) {
        Bool r = RimeProcessKey(sid, keys[k][0], 0);
        printf("key %s -> %d\n", keys[k], r); fflush(stdout);
        RimeContext ctx;
        RIME_STRUCT_INIT(RimeContext, ctx);
        if (RimeGetContext(sid, &ctx)) {
            printf("  num_cand=%d\n", ctx.menu.num_candidates);
            for (int i = 0; i < ctx.menu.num_candidates; i++) {
                RimeCandidate *c = &ctx.menu.candidates[i];
                printf("  cand[%d] text=[%s] comment=[%s]\n", i,
                       c->text ? c->text : "(null)",
                       c->comment ? c->comment : "");
            }
            RimeFreeContext(&ctx);
        }
        fflush(stdout);
    }
    RimeDestroySession(sid);
    return 0;
}
