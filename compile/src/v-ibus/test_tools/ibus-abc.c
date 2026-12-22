/* ibus-abc.c — 触发 rime ascii_mode（Ctrl+Shift+2 → InputMode 图标 abc.png）。
 * 基于 ibus-drive.c 流程：连 daemon、建 IC、focus_in、设 rime 引擎、发切换键。 */
#include <ibus.h>
#include <stdio.h>
#include <unistd.h>

static void
_pump (int ms)
{
    gint64 end = g_get_monotonic_time () + ms * 1000;
    while (g_get_monotonic_time () < end) {
        while (g_main_context_iteration (NULL, FALSE)) {}
        g_usleep (20 * 1000);
    }
}

int
main (void)
{
    IBusBus *bus;
    IBusInputContext *ic;
    ibus_init ();
    bus = ibus_bus_new ();
    if (!ibus_bus_is_connected (bus)) {
        g_printerr ("abc: cannot connect to ibus-daemon\n");
        return 1;
    }
    ic = ibus_bus_create_input_context (bus, "abc");
    if (!ic) {
        g_printerr ("abc: create_input_context failed\n");
        return 1;
    }
    ibus_input_context_set_capabilities (ic, IBUS_CAP_FOCUS | IBUS_CAP_PREEDIT_TEXT |
                                            IBUS_CAP_LOOKUP_TABLE | IBUS_CAP_AUXILIARY_TEXT);
    ibus_input_context_focus_in (ic);
    ibus_input_context_set_cursor_location (ic, 40, 200, 1, 16);
    _pump (300);
    if (!ibus_bus_set_global_engine (bus, "rime"))
        g_printerr ("abc: WARN set_global_engine(rime) FALSE\n");
    else
        g_printerr ("abc: set_global_engine(rime) OK\n");
    _pump (1500);
    /* Ctrl+Shift+2 = ascii_mode 切换（rime default.yaml:123）。
     * 只按一次（press + release）；连发两次会切到 abc 再切回 zh。 */
    ibus_input_context_process_key_event (ic, 0x32, 0,
                                          IBUS_SHIFT_MASK | IBUS_CONTROL_MASK);
    _pump (150);
    ibus_input_context_process_key_event (ic, 0x32, 0,
                                          IBUS_SHIFT_MASK | IBUS_CONTROL_MASK |
                                          IBUS_RELEASE_MASK);
    _pump (200);
    g_printerr ("abc: sent Ctrl+Shift+2, waiting for property update...\n");
    _pump (1200);
    g_object_unref (ic);
    g_object_unref (bus);
    return 0;
}
