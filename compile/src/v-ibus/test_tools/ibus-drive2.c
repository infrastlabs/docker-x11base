/* ibus-drive.c — 程序化驱动 rime 引擎：连 daemon、设 rime、建 IC、敲 "nihao"，
 * 使 daemon 向 panel 发 UpdateLookupTable（候选窗显示）。不依赖 X 输入/应用。 */
#include <ibus.h>
#include <stdio.h>
#include <unistd.h>
#include <xcb/xcb.h>
#include <string.h>
#include <stdlib.h>

static void
_on_lookup (IBusInputContext *ic, IBusLookupTable *table, gboolean visible,
            gpointer user_data)
{
    if (!visible || table == NULL) { g_printerr ("drive: lookup hidden\n"); return; }
    guint n = ibus_lookup_table_get_number_of_candidates (table);
    g_printerr ("drive: lookup visible ncand=%u\n", n);
    for (guint i = 0; i < n; i++) {
        IBusText *cand = ibus_lookup_table_get_candidate (table, i);
        IBusText *label = ibus_lookup_table_get_label (table, i);
        const char *ct = cand ? ibus_text_get_text (cand) : "(null)";
        const char *lt = label ? ibus_text_get_text (label) : NULL;
        g_printerr ("drive:   cand[%u] label=%s text=[%s]\n",
                    i, lt ? lt : "", ct);
    }
}

static void
_walk (const char *disp)
{
    int s;
    xcb_connection_t *c = xcb_connect (disp, &s);
    if (!c || xcb_connection_has_error (c)) {
        g_printerr ("walk: xcb_connect %s failed\n", disp ? disp : "default");
        return;
    }
    const xcb_setup_t *st = xcb_get_setup (c);
    xcb_screen_t *scr = xcb_setup_roots_iterator (st).data;
    xcb_query_tree_reply_t *tr = xcb_query_tree_reply (c, xcb_query_tree (c, scr->root), NULL);
    if (tr) {
        int i;
        xcb_window_t *kids = xcb_query_tree_children (tr);
        int nkids = xcb_query_tree_children_length (tr);
        for (i = 0; i < nkids; i++) {
            xcb_window_t w = kids[i];
            xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (c, xcb_get_geometry (c, w), NULL);
            xcb_get_window_attributes_reply_t *a =
                xcb_get_window_attributes_reply (c, xcb_get_window_attributes (c, w), NULL);
            g_printerr ("walk: win 0x%x geom %dx%d+%d+%d map=%d override=%d\n",
                        w, g ? g->width : -1, g ? g->height : -1,
                        g ? g->x : -1, g ? g->y : -1,
                        a ? a->map_state : -1, a ? a->override_redirect : -1);
            free (g); free (a);
        }
        free (tr);
    }
    xcb_disconnect (c);
}

static void
_xdepth (const char *disp)
{
    int s;
    xcb_connection_t *c = xcb_connect (disp, &s);
    if (!c || xcb_connection_has_error (c)) { g_printerr ("xdepth: connect fail\n"); return; }
    xcb_screen_t *scr = xcb_setup_roots_iterator (xcb_get_setup (c)).data;
    xcb_depth_iterator_t di = xcb_screen_allowed_depths_iterator (scr);
    g_printerr ("xdepth: root=%d root_depth=%d\n", scr->root, scr->root_depth);
    for (; di.rem > 0; xcb_depth_next (&di)) {
        int d = di.data->depth;
        int n = di.data->visuals_len;
        xcb_visualtype_t *first = NULL;
        if (n > 0) first = xcb_depth_visuals_iterator (di.data).data;
        g_printerr ("xdepth: depth=%d nvis=%d first_vis=0x%x class=%d\n",
                    d, n, first ? first->visual_id : 0, first ? first->_class : 0);
    }
    xcb_disconnect (c);
}

static void
_test32 (const char *disp)
{
    int s;
    xcb_connection_t *c = xcb_connect (disp, &s);
    if (!c || xcb_connection_has_error (c)) { g_printerr ("t32: connect fail\n"); return; }
    xcb_screen_t *scr = xcb_setup_roots_iterator (xcb_get_setup (c)).data;
    /* depth-32 visual */
    xcb_depth_iterator_t di = xcb_screen_allowed_depths_iterator (scr);
    xcb_visualid_t vis32 = 0;
    for (; di.rem > 0; xcb_depth_next (&di)) {
        if (di.data->depth == 32 && di.data->visuals_len > 0) {
            vis32 = xcb_depth_visuals_iterator (di.data).data->visual_id;
            break;
        }
    }
    /* depth-16 root visual */
    xcb_visualid_t vis16 = scr->root_visual;
    xcb_window_t w32 = xcb_generate_id (c);
    xcb_window_t w16 = xcb_generate_id (c);
    xcb_colormap_t cmap = xcb_generate_id (c);
    xcb_create_colormap (c, XCB_COLORMAP_ALLOC_NONE, cmap, scr->root, vis32);
    /* A: create depth-32 window 带 colormap */
    xcb_create_window (c, 32, w32, scr->root, 0, 0, 10, 10, 0,
                       XCB_WINDOW_CLASS_INPUT_OUTPUT, vis32,
                       XCB_CW_OVERRIDE_REDIRECT | XCB_CW_COLORMAP,
                       (uint32_t[]){1, cmap});
    /* C: depth-32 window 不带 colormap */
    xcb_window_t w32b = xcb_generate_id (c);
    xcb_create_window (c, 32, w32b, scr->root, 0, 0, 10, 10, 0,
                       XCB_WINDOW_CLASS_INPUT_OUTPUT, vis32,
                       XCB_CW_OVERRIDE_REDIRECT, (uint32_t[]){1});
    xcb_create_window (c, scr->root_depth, w16, scr->root, 0, 0, 10, 10, 0,
                       XCB_WINDOW_CLASS_INPUT_OUTPUT, vis16,
                       XCB_CW_OVERRIDE_REDIRECT, (uint32_t[]){1});
    xcb_flush (c);
    {
        xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (c, xcb_get_geometry (c, w32), NULL);
        g_printerr ("t32: depth32 win+cmap vis=0x%x -> %s\n", vis32,
                    g ? "OK" : "FAIL (get_geometry NULL)");
        free (g);
    }
    {
        xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (c, xcb_get_geometry (c, w32b), NULL);
        g_printerr ("t32: depth32 win NO-cmap -> %s\n", g ? "OK" : "FAIL (get_geometry NULL)");
        free (g);
    }
    {
        xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (c, xcb_get_geometry (c, w16), NULL);
        g_printerr ("t32: depth16 win vis=0x%x -> %s\n", vis16,
                    g ? "OK" : "FAIL (get_geometry NULL)");
        free (g);
    }
    xcb_disconnect (c);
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

int
main (void)
{
    IBusBus *bus;
    IBusInputContext *ic;
    static const char keys[] = "ni";
    int i;

    ibus_init ();
    bus = ibus_bus_new ();
    if (!ibus_bus_is_connected (bus)) {
        g_printerr ("drive: cannot connect to ibus-daemon\n");
        return 1;
    }
    ic = ibus_bus_create_input_context (bus, "drive");
    if (!ic) {
        g_printerr ("drive: create_input_context failed\n");
        return 1;
    }
    ibus_input_context_set_capabilities (ic, IBUS_CAP_FOCUS | IBUS_CAP_PREEDIT_TEXT |
                                           IBUS_CAP_LOOKUP_TABLE | IBUS_CAP_AUXILIARY_TEXT);
    g_signal_connect (ic, "update-lookup-table", G_CALLBACK (_on_lookup), NULL);
    ibus_input_context_focus_in (ic);
    { const char *cx = getenv("CURSOR_X"), *cy = getenv("CURSOR_Y");
      int vx = cx ? atoi(cx) : 40, vy = cy ? atoi(cy) : 200;
      ibus_input_context_set_cursor_location (ic, vx, vy, 1, 16); }
    _pump (300);

    if (!ibus_bus_set_global_engine (bus, "rime"))
        g_printerr ("drive: WARN set_global_engine(rime) returned FALSE\n");
    else
        g_printerr ("drive: set_global_engine(rime) OK\n");
    _pump (1500);
    {   IBusEngineDesc *d = ibus_input_context_get_engine (ic);
        g_printerr ("drive: IC engine = %s\n", d ? ibus_engine_desc_get_name (d) : "(NULL)");
    }

    for (i = 0; i < 5; i++) {
        guint key = (guint) keys[i];
        ibus_input_context_process_key_event (ic, key, 0, 0);
        _pump (120);
        ibus_input_context_process_key_event (ic, key, 0, 1);
        _pump (80);
    }
    g_printerr ("drive: sent nihao, waiting for panel render...\n");
    _pump (800);
    _xdepth (getenv ("DISPLAY"));
    _test32 (getenv ("DISPLAY"));
    _walk (getenv ("DISPLAY"));
    _pump (1200);
    g_object_unref (ic);
    g_object_unref (bus);
    return 0;
}
