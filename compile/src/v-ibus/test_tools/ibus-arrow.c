/* ibus-arrow.c — 验证 rime 候选翻页键位：Up/Down=选候选, Left/Right=翻页 */
#include <ibus.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *g_tag = "init";

static void
_on_lookup (IBusInputContext *ic, IBusLookupTable *t, gboolean visible, gpointer d)
{
    if (t == NULL) return;
    guint n = ibus_lookup_table_get_number_of_candidates (t);
    guint cur = ibus_lookup_table_get_cursor_pos (t);
    guint ps = ibus_lookup_table_get_page_size (t);
    guint cip = ibus_lookup_table_get_cursor_in_page (t);
    const char *c0 = "";
    if (n > 0) {
        IBusText *c = ibus_lookup_table_get_candidate (t, 0);
        if (c) c0 = ibus_text_get_text (c);
    }
    g_printerr ("ARROW[%s] visible=%d ncand=%u ps=%u cursor=%u cip=%u c0=[%s]\n",
                g_tag, visible, n, ps, cur, cip, c0 ? c0 : "");
}

static void
_pump (int ms)
{
    gint64 end = g_get_monotonic_time () + ms * 1000;
    while (g_get_monotonic_time () < end) {
        while (g_main_context_iteration (NULL, FALSE)) {}
        g_usleep (20 * 1000);
    }
}

static void
_key (IBusInputContext *ic, guint kv, const char *tag)
{
    g_tag = tag;
    ibus_input_context_process_key_event (ic, kv, 0, 0);
    _pump (150);
    ibus_input_context_process_key_event (ic, kv, 0, 1);
    _pump (350);
}

int
main (void)
{
    IBusBus *bus;
    IBusInputContext *ic;
    ibus_init ();
    bus = ibus_bus_new ();
    if (!ibus_bus_is_connected (bus)) { g_printerr ("cannot connect\n"); return 1; }
    ic = ibus_bus_create_input_context (bus, "arrow-test");
    ibus_input_context_set_capabilities (ic, IBUS_CAP_FOCUS | IBUS_CAP_PREEDIT_TEXT | IBUS_CAP_LOOKUP_TABLE);
    g_signal_connect (ic, "update-lookup-table", G_CALLBACK (_on_lookup), NULL);
    ibus_input_context_focus_in (ic);
    ibus_input_context_set_cursor_location (ic, 100, 200, 1, 16);
    _pump (300);
    ibus_bus_set_global_engine (bus, "rime");
    _pump (1500);
    const char *s = "nihao";
    for (int i = 0; s[i]; i++) {
        char tg[16]; snprintf (tg, sizeof tg, "key-%c", s[i]);
        _key (ic, (guint) s[i], tg);
    }
    _key (ic, 0xff54, "Down(期望 candidate+1)");
    _key (ic, 0xff52, "Up(期望 candidate-1)");
    _key (ic, 0xff53, "Right(期望 下一页)");
    _key (ic, 0xff51, "Left(期望 上一页)");
    _key (ic, 0xff56, "Page_Down(期望下一页)");
    _key (ic, 0xff55, "Page_Up(期望上一页)");
    _pump (500);
    g_object_unref (ic);
    g_object_unref (bus);
    return 0;
}
