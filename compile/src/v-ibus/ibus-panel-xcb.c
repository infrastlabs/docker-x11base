/* ibus-panel-xcb.c — 方案 C：无 GTK 的 IBusPanelService 候选窗（xcb + cairo + pango）
 *
 * P0：候选窗（横/竖）+ preedit/aux 文本行；托盘/引擎切换菜单在 P1/P2。
 * 依赖：libibus（静态，glib/gio）、cairo-xcb、pango/pangocairo、libxcb 本体。
 * 约束：不用 xcb-util/xcb-icccm/xcb-ewmh（构建镜像无 .a，见 2.10.1#4）；
 *       只用 libxcb 的 create_window/change_property/send_event。
 */
#include <xcb/xcb.h>
#include <cairo/cairo.h>
#include <cairo/cairo-xcb.h>
#include <pango/pangocairo.h>
#include <glib.h>
#include <ibus.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <unistd.h>

/* rofi 默认主题（Solarized Light）配色：与托盘弹出菜单一致。
 * 取自 rofi 1.7.1 默认主题 -dump-theme：
 *   background #FDF6E3 / foreground #002B36
 *   选中行 background #586875 / 选中行 foreground #EEE8D5 */
#define BG_R     0xfd
#define BG_G     0xf6
#define BG_B     0xe3
#define FG_R     0x00
#define FG_G     0x2b
#define FG_B     0x36
#define SEL_R    0x58
#define SEL_G    0x68
#define SEL_B    0x75
#define SEL_FG_R 0xee
#define SEL_FG_G 0xe8
#define SEL_FG_B 0xd5
#define PAD      6      /* 内边距 */
#define GAP      4      /* 候选行间距 */
#define RADIUS   4.0    /* 圆角 */
#define ICON_GAP 4      /* 光标下方偏移 */

/* 托盘 XEmbed */
#define TRAY_ICON_SIZE 24
#define XEMBED_EMBEDDED_NOTIFY   0
#define XEMBED_WINDOW_ACTIVATE   1
#define XEMBED_WINDOW_DEACTIVATE 2
#define XEMBED_MAPPED            1
#define SYSTEM_TRAY_REQUEST_DOCK 0

typedef struct {
    xcb_connection_t *conn;
    xcb_screen_t     *screen;
    xcb_window_t      root;
    gboolean          has_argb;
    xcb_visualid_t    vis;
    xcb_colormap_t    cmap;

    xcb_window_t      win;
    gboolean          win_visible;
    int               win_w, win_h;
    int               hover;      /* -1 无 */
    cairo_t          *meas_cr;    /* 测量用（1x1 image surface） */

    IBusBus          *bus;
    IBusPanelService *service;
    IBusLookupTable  *current_table;
    gchar            *preedit_text;
    gchar            *aux_text;
    gchar            *prop_text;
    gint              cur_x, cur_y, cur_w, cur_h;
    gboolean          orient_v;   /* TRUE=竖向（默认） */

    /* 托盘 XEmbed */
    xcb_window_t      tray_win;
    xcb_window_t      tray_owner;
    gboolean          tray_docked;
    gboolean          tray_retry;
    xcb_atom_t        atom_tray_sel;
    xcb_atom_t        atom_xembed;
    xcb_atom_t        atom_xembed_info;
    xcb_atom_t        atom_tray_opcode;
    gchar            *prop_icon;   /* 当前属性图标路径（zh/abc/disabled.png） */
    gchar            *prop_label;  /* 当前属性 label（中文/Abc/维护） */
} Panel;

static Panel _panel;
static GMainLoop *_main_loop = NULL;
static gboolean _dbg = FALSE;
#define DBG(...) do { if (_dbg) g_printerr (__VA_ARGS__); } while (0)

static void _show (void);
static void _hide (void);

static xcb_visualtype_t *
_find_visual (xcb_screen_t *screen, int depth)
{
    xcb_depth_iterator_t di = xcb_screen_allowed_depths_iterator (screen);
    for (; di.rem > 0; xcb_depth_next (&di)) {
        if (di.data->depth != depth)
            continue;
        xcb_visualtype_iterator_t vi = xcb_depth_visuals_iterator (di.data);
        for (; vi.rem > 0; xcb_visualtype_next (&vi)) {
            if (vi.data->_class == XCB_VISUAL_CLASS_TRUE_COLOR)
                return vi.data;
        }
    }
    return NULL;
}

static void
_init_xcb (void)
{
    _panel.conn = xcb_connect (NULL, NULL);
    if (xcb_connection_has_error (_panel.conn)) {
        g_printerr ("ibus-panel-xcb: cannot connect to X server\n");
        exit (1);
    }
    _panel.screen = xcb_setup_roots_iterator (xcb_get_setup (_panel.conn)).data;
    _panel.root   = _panel.screen->root;

    /* 优先 depth-32 TrueColor（圆角透明）；回退根 depth */
    xcb_visualtype_t *vt = _find_visual (_panel.screen, 32);
    if (vt != NULL) {
        _panel.has_argb = TRUE;
        _panel.vis      = vt->visual_id;
        _panel.cmap     = xcb_generate_id (_panel.conn);
        xcb_create_colormap (_panel.conn, XCB_COLORMAP_ALLOC_NONE,
                             _panel.cmap, _panel.root, _panel.vis);
    } else {
        vt = _find_visual (_panel.screen, _panel.screen->root_depth);
        _panel.has_argb = FALSE;
        _panel.vis      = vt->visual_id;
    }

    _panel.meas_cr = cairo_create (cairo_image_surface_create (CAIRO_FORMAT_ARGB32, 1, 1));
    xcb_flush (_panel.conn);
}

static gboolean
_win_ok (void)
{
    xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (
        _panel.conn, xcb_get_geometry (_panel.conn, _panel.win), NULL);
    if (g == NULL)
        return FALSE;
    free (g);
    return TRUE;
}

static void
_create_win (void)
{
    uint32_t mask = XCB_CW_OVERRIDE_REDIRECT | XCB_CW_EVENT_MASK;
    uint32_t vals[3];
    int depth = _panel.has_argb ? 32 : _panel.screen->root_depth;

    vals[0] = 1;   /* override-redirect */
    vals[1] = XCB_EVENT_MASK_EXPOSURE | XCB_EVENT_MASK_BUTTON_PRESS |
              XCB_EVENT_MASK_BUTTON_RELEASE | XCB_EVENT_MASK_POINTER_MOTION |
              XCB_EVENT_MASK_ENTER_WINDOW | XCB_EVENT_MASK_LEAVE_WINDOW |
              XCB_EVENT_MASK_STRUCTURE_NOTIFY;

    if (_panel.has_argb) {
        mask |= XCB_CW_COLORMAP;
        vals[2] = _panel.cmap;
    }
    _panel.win = xcb_generate_id (_panel.conn);
    xcb_create_window (_panel.conn, depth, _panel.win, _panel.root,
                       0, 0, 1, 1, 0, XCB_WINDOW_CLASS_INPUT_OUTPUT,
                       _panel.vis, mask, vals);
    xcb_flush (_panel.conn);

    /* 某些 X 服务器（如 Xvnc）暴露 depth-32 visual 但创建 depth-32 窗口
     * BadMatch 失败（实测: get_geometry NULL）。此时降级到根 depth（非 ARGB，
     * 无圆角透明），否则候选窗永不显示。 */
    if (_panel.has_argb && !_win_ok ()) {
        DBG ("ibus-panel-xcb: depth-32 window create failed, fallback to root depth\n");
        _panel.has_argb = FALSE;
        xcb_visualtype_t *vt = _find_visual (_panel.screen, _panel.screen->root_depth);
        _panel.vis = vt->visual_id;
        mask &= ~XCB_CW_COLORMAP;
        _panel.win = xcb_generate_id (_panel.conn);
        xcb_create_window (_panel.conn, _panel.screen->root_depth, _panel.win, _panel.root,
                           0, 0, 1, 1, 0, XCB_WINDOW_CLASS_INPUT_OUTPUT,
                           _panel.vis, mask, vals);
        xcb_flush (_panel.conn);
    }
}

/* ---- 文本测量/绘制 ---- */

static PangoLayout *
_new_layout (cairo_t *cr, const char *text, gboolean selected)
{
    PangoLayout *layout = pango_cairo_create_layout (cr);
    PangoFontDescription *fd = pango_font_description_from_string ("Sans 10");
    PangoAttrList *attrs = pango_attr_list_new ();
    PangoAttribute *a = pango_attr_foreground_new (
        selected ? SEL_FG_R * 0x101 : FG_R * 0x101,
        selected ? SEL_FG_G * 0x101 : FG_G * 0x101,
        selected ? SEL_FG_B * 0x101 : FG_B * 0x101);
    pango_attr_list_insert (attrs, a);
    pango_layout_set_attributes (layout, attrs);
    pango_attr_list_unref (attrs);
    pango_layout_set_font_description (layout, fd);
    pango_font_description_free (fd);
    pango_layout_set_text (layout, text, -1);
    return layout;
}

static void
_text_size (const char *text, gboolean selected, int *w, int *h)
{
    PangoLayout *layout = _new_layout (_panel.meas_cr, text, selected);
    pango_layout_get_pixel_size (layout, w, h);
    g_object_unref (layout);
}

/* ---- 翻页按钮（多页时底部：◀ 页/总 ▶）与布局辅助 ---- */
static void
_page_info (guint *page_size, guint *ncand, guint *cursor, guint *start, guint *end,
            guint *page_no, guint *total_pages)
{
    guint ps = 1, n = 0, cur = 0;
    if (_panel.current_table != NULL) {
        ps = ibus_lookup_table_get_page_size (_panel.current_table);
        if (ps == 0) ps = 1;
        n = ibus_lookup_table_get_number_of_candidates (_panel.current_table);
        cur = ibus_lookup_table_get_cursor_pos (_panel.current_table);
    }
    guint pno = cur / ps + 1;
    guint tp  = (n + ps - 1) / ps;
    if (tp == 0) tp = 1;
    if (page_size) *page_size = ps;
    if (ncand) *ncand = n;
    if (cursor) *cursor = cur;
    if (start) *start = (cur / ps) * ps;
    if (end) *end = MIN (((cur / ps) * ps) + ps, n);
    if (page_no) *page_no = pno;
    if (total_pages) *total_pages = tp;
}

/* 翻页按钮可用性：prev（◀）/next（▶）。
 * rime 引擎每页只发本页候选（page_size 条）+ 更多页时尾部追加空候选占位，
 * 中间页 is_round=true；通用引擎发全量候选 → 用 start>0 / end<ncand 判断。 */
static void
_page_nav (gboolean *has_prev, gboolean *has_next)
{
    guint ps, n, cur, start, end;
    _page_info (&ps, &n, &cur, &start, &end, NULL, NULL);
    gboolean round = (_panel.current_table != NULL)
                   ? ibus_lookup_table_is_round (_panel.current_table) : FALSE;
    if (has_next) *has_next = (end < n) || round;
    if (has_prev) *has_prev = (start > 0) || round;
}

/* footer 高度 / 箭头宽（◀/▶） */
static void
_footer_size (int *fh, int *aw)
{
    int w, h;
    _text_size ("◀", FALSE, &w, &h);
    *fh = h;
    *aw = w;
}

/* 候选行起点 y（PAD + aux/preedit 行高，与 _draw_panel 一致） */
static int
_rows_top (void)
{
    int y = PAD;
    if (_panel.aux_text != NULL && *_panel.aux_text != '\0') {
        int w, h;
        _text_size (_panel.aux_text, FALSE, &w, &h);
        y += h + GAP;
    }
    if (_panel.preedit_text != NULL && *_panel.preedit_text != '\0') {
        int w, h;
        _text_size (_panel.preedit_text, FALSE, &w, &h);
        y += h + GAP;
    }
    return y;
}

static void
_rounded_rect (cairo_t *cr, double x, double y, double w, double h, double r)
{
    if (r > 0 && w >= 2 * r && h >= 2 * r) {
        cairo_new_sub_path (cr);
        cairo_arc (cr, x + w - r, y + r, r, -M_PI / 2, 0);
        cairo_arc (cr, x + w - r, y + h - r, r, 0, M_PI / 2);
        cairo_arc (cr, x + r, y + h - r, r, M_PI / 2, M_PI);
        cairo_arc (cr, x + r, y + r, r, M_PI, 3 * M_PI / 2);
        cairo_close_path (cr);
    } else {
        cairo_rectangle (cr, x, y, w, h);
    }
}

/* 计算窗口尺寸（含 preedit/aux + 候选行，横/竖），返回行高/列宽基线 */
static void
_compute_size (int *ow, int *oh, int *row_h, int *col_w)
{
    guint page_size = 1, ncand = 0, cursor = 0, cip = 0;
    if (_panel.current_table != NULL) {
        page_size = ibus_lookup_table_get_page_size (_panel.current_table);
        if (page_size == 0) page_size = 1;
        ncand  = ibus_lookup_table_get_number_of_candidates (_panel.current_table);
        cursor = ibus_lookup_table_get_cursor_pos (_panel.current_table);
        cip    = ibus_lookup_table_get_cursor_in_page (_panel.current_table);
    }
    guint start = (cursor / page_size) * page_size;
    guint end   = MIN (start + page_size, ncand);

    int maxw = 0, maxh = 0, sumw = 0, sumh = 0;
    guint i;
    for (i = start; i < end; i++) {
        IBusText *cand = ibus_lookup_table_get_candidate (_panel.current_table, i);
        const char *ct = (cand != NULL) ? ibus_text_get_text (cand) : "";
        IBusText *label = ibus_lookup_table_get_label (_panel.current_table, i - start);
        const char *lt = (label != NULL) ? ibus_text_get_text (label) : NULL;
        gchar *str;
        if (lt != NULL && *lt != '\0')
            str = g_strdup_printf ("%s  %s", lt, ct);
        else
            str = g_strdup_printf ("%d.  %s", i - start + 1, ct);
        gboolean sel = ibus_lookup_table_is_cursor_visible (_panel.current_table) &&
                       (i - start) == cip;
        int w, h;
        _text_size (str, sel, &w, &h);
        g_free (str);
        if (w > maxw) maxw = w;
        if (h > maxh) maxh = h;
        sumw += w; sumh += h;
    }
    *row_h = maxh;
    *col_w = maxw;

    int preedit_h = 0, aux_h = 0;
    if (_panel.preedit_text != NULL && *_panel.preedit_text != '\0') {
        int w, h;
        _text_size (_panel.preedit_text, FALSE, &w, &h);
        preedit_h = h;
    }
    if (_panel.aux_text != NULL && *_panel.aux_text != '\0') {
        int w, h;
        _text_size (_panel.aux_text, FALSE, &w, &h);
        aux_h = h;
    }
    int n = (end > start) ? (int)(end - start) : 0;
    if (_panel.orient_v) {
        int hh = aux_h + preedit_h + n * maxh + (n > 0 ? (n - 1) * GAP : 0) + 2 * PAD;
        *ow = maxw + 2 * PAD;
        *oh = hh;
    } else {
        int ww = sumw + (n > 0 ? (n - 1) * GAP : 0) + 2 * PAD;
        *oh = maxh + aux_h + preedit_h + 2 * PAD;
        *ow = ww;
    }
    gboolean hp, hn;
    _page_nav (&hp, &hn);
    if (hp || hn) {
        int fh, aw;
        _footer_size (&fh, &aw);
        *oh += GAP + fh;
        int need = 2 * PAD + aw + ((hp && hn) ? (GAP + aw) : 0);
        if (*ow < need) *ow = need;
    }
}

static void
_draw_panel (cairo_t *cr, int w, int h)
{
    if (_panel.has_argb) {
        cairo_set_operator (cr, CAIRO_OPERATOR_SOURCE);
        cairo_set_source_rgba (cr, 0, 0, 0, 0);
        cairo_paint (cr);
    }
    /* 背景圆角 */
    cairo_set_operator (cr, CAIRO_OPERATOR_OVER);
    _rounded_rect (cr, 0.5, 0.5, w - 1, h - 1,
                   _panel.has_argb ? RADIUS : 0);
    cairo_set_source_rgb (cr, BG_R / 255.0, BG_G / 255.0, BG_B / 255.0);
    cairo_fill (cr);

    int y = PAD;
    /* aux 行 */
    if (_panel.aux_text != NULL && *_panel.aux_text != '\0') {
        PangoLayout *l = _new_layout (cr, _panel.aux_text, FALSE);
        int tw, th;
        pango_layout_get_pixel_size (l, &tw, &th);
        cairo_move_to (cr, PAD, y);
        pango_cairo_show_layout (cr, l);
        g_object_unref (l);
        y += th + GAP;
    }
    /* preedit 行 */
    if (_panel.preedit_text != NULL && *_panel.preedit_text != '\0') {
        PangoLayout *l = _new_layout (cr, _panel.preedit_text, FALSE);
        int tw, th;
        pango_layout_get_pixel_size (l, &tw, &th);
        cairo_move_to (cr, PAD, y);
        pango_cairo_show_layout (cr, l);
        g_object_unref (l);
        y += th + GAP;
    }

    guint page_size = 1, ncand = 0, cursor = 0, cip = 0;
    if (_panel.current_table != NULL) {
        page_size = ibus_lookup_table_get_page_size (_panel.current_table);
        if (page_size == 0) page_size = 1;
        ncand  = ibus_lookup_table_get_number_of_candidates (_panel.current_table);
        cursor = ibus_lookup_table_get_cursor_pos (_panel.current_table);
        cip    = ibus_lookup_table_get_cursor_in_page (_panel.current_table);
    }
    guint start = (cursor / page_size) * page_size;
    guint end   = MIN (start + page_size, ncand);

    if (_panel.orient_v) {
        guint i;
        int row_y = y;
        for (i = start; i < end; i++) {
            IBusText *cand = ibus_lookup_table_get_candidate (_panel.current_table, i);
            const char *ct = (cand != NULL) ? ibus_text_get_text (cand) : "";
            IBusText *label = ibus_lookup_table_get_label (_panel.current_table, i - start);
            const char *lt = (label != NULL) ? ibus_text_get_text (label) : NULL;
            gchar *str;
            if (lt != NULL && *lt != '\0')
                str = g_strdup_printf ("%s  %s", lt, ct);
            else
                str = g_strdup_printf ("%d.  %s", i - start + 1, ct);
            gboolean sel = ibus_lookup_table_is_cursor_visible (_panel.current_table) &&
                           (i - start) == cip;
            int tw, th;
            _text_size (str, sel, &tw, &th);
            if (sel || (int)(i - start) == _panel.hover) {
                cairo_set_source_rgb (cr, SEL_R / 255.0, SEL_G / 255.0, SEL_B / 255.0);
                cairo_rectangle (cr, PAD - 2, row_y - 1,
                                 w - 2 * (PAD - 2), th + 2);
                cairo_fill (cr);
            }
            PangoLayout *l = _new_layout (cr, str, sel);
            cairo_move_to (cr, PAD, row_y);
            pango_cairo_show_layout (cr, l);
            g_object_unref (l);
            g_free (str);
            row_y += th + GAP;
        }
    } else {
        guint i;
        int col_x = PAD;
        int row_y = y;
        for (i = start; i < end; i++) {
            IBusText *cand = ibus_lookup_table_get_candidate (_panel.current_table, i);
            const char *ct = (cand != NULL) ? ibus_text_get_text (cand) : "";
            IBusText *label = ibus_lookup_table_get_label (_panel.current_table, i - start);
            const char *lt = (label != NULL) ? ibus_text_get_text (label) : NULL;
            gchar *str;
            if (lt != NULL && *lt != '\0')
                str = g_strdup_printf ("%s  %s", lt, ct);
            else
                str = g_strdup_printf ("%d.  %s", i - start + 1, ct);
            gboolean sel = ibus_lookup_table_is_cursor_visible (_panel.current_table) &&
                           (i - start) == cip;
            int tw, th;
            _text_size (str, sel, &tw, &th);
            if (sel || (int)(i - start) == _panel.hover) {
                cairo_set_source_rgb (cr, SEL_R / 255.0, SEL_G / 255.0, SEL_B / 255.0);
                cairo_rectangle (cr, col_x - 2, row_y - 1, tw + 4, th + 2);
                cairo_fill (cr);
            }
            PangoLayout *l = _new_layout (cr, str, sel);
            cairo_move_to (cr, col_x, row_y);
            pango_cairo_show_layout (cr, l);
            g_object_unref (l);
            g_free (str);
            col_x += tw + GAP;
        }
    }

    /* 翻页按钮：有前/后页才画 ◀（左）/▶（右） */
    gboolean hp, hn;
    _page_nav (&hp, &hn);
    if (hp || hn) {
        int fh, aw;
        _footer_size (&fh, &aw);
        int fy = h - PAD - fh;
        PangoLayout *l;
        if (hp) {
            l = _new_layout (cr, "◀", FALSE);
            cairo_move_to (cr, PAD, fy);
            pango_cairo_show_layout (cr, l);
            g_object_unref (l);
        }
        if (hn) {
            l = _new_layout (cr, "▶", FALSE);
            cairo_move_to (cr, w - PAD - aw, fy);
            pango_cairo_show_layout (cr, l);
            g_object_unref (l);
        }
    }
}

static void
_render (void)
{
    if (!_panel.win_visible || _panel.win_w <= 0 || _panel.win_h <= 0)
        return;

    int depth = _panel.has_argb ? 32 : _panel.screen->root_depth;
    xcb_visualtype_t *vt = _find_visual (_panel.screen, depth);
    cairo_surface_t *surface =
        cairo_xcb_surface_create (_panel.conn, _panel.win, vt,
                                  _panel.win_w, _panel.win_h);
    cairo_t *cr = cairo_create (surface);
    _draw_panel (cr, _panel.win_w, _panel.win_h);
    cairo_destroy (cr);
    cairo_surface_destroy (surface);
    xcb_flush (_panel.conn);

    /* 离屏 ARGB32 写 PNG（默认关；验证时设 IBUS_PANEL_DUMP_PNG=<路径> 开启，
     * scrot 不捕获 override-redirect 窗口，用离屏渲染保证颜色正确）。 */
    const char *fn = getenv ("IBUS_PANEL_DUMP_PNG");
    if (fn != NULL && *fn != '\0') {
        cairo_surface_t *img = cairo_image_surface_create (CAIRO_FORMAT_ARGB32,
                                                           _panel.win_w, _panel.win_h);
        cairo_t *icr = cairo_create (img);
        _draw_panel (icr, _panel.win_w, _panel.win_h);
        if (cairo_surface_write_to_png (img, fn) == CAIRO_STATUS_SUCCESS)
            DBG ("panel: PNG saved %s (%dx%d)\n", fn, _panel.win_w, _panel.win_h);
        else
            g_printerr ("panel: PNG write FAILED %s\n", fn);
        cairo_destroy (icr);
        cairo_surface_destroy (img);
    }
}

static void
_show (void)
{
    int ow, oh, row_h, col_w;
    _compute_size (&ow, &oh, &row_h, &col_w);
    if (ow <= 0 || oh <= 0) {
        _hide ();
        return;
    }
    _panel.win_w = ow;
    _panel.win_h = oh;

    int sx = _panel.screen->width_in_pixels;
    int sy = _panel.screen->height_in_pixels;
    int x = _panel.cur_x;
    int y = _panel.cur_y + _panel.cur_h + ICON_GAP;
    if (y + oh > sy)
        y = _panel.cur_y - oh - ICON_GAP;
    if (y < 0) y = 0;
    if (x + ow > sx) x = sx - ow;
    if (x < 0) x = 0;
    DBG ("panel: _show cur=(%d,%d,%d,%d) size=%dx%d -> pos(%d,%d)\n",
                _panel.cur_x, _panel.cur_y, _panel.cur_w, _panel.cur_h,
                ow, oh, x, y);

    uint32_t vals[4] = { (uint32_t)x, (uint32_t)y, (uint32_t)ow, (uint32_t)oh };
    xcb_configure_window (_panel.conn, _panel.win,
                          XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y |
                          XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT,
                          vals);
    xcb_map_window (_panel.conn, _panel.win);
    xcb_flush (_panel.conn);
    _panel.win_visible = TRUE;
    /* 自检（仅调试）：确认 configure+map 生效 */
    if (_dbg) {
        xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (_panel.conn,
            xcb_get_geometry (_panel.conn, _panel.win), NULL);
        xcb_get_window_attributes_reply_t *a = xcb_get_window_attributes_reply (_panel.conn,
            xcb_get_window_attributes (_panel.conn, _panel.win), NULL);
        g_printerr ("panel: _show post-check geom %dx%d+%d+%d map=%d\n",
                    g ? g->width : -1, g ? g->height : -1,
                    g ? g->x : -1, g ? g->y : -1, a ? a->map_state : -1);
        free (g); free (a);
    }
    _render ();
}

static void
_hide (void)
{
    if (!_panel.win_visible)
        return;
    DBG ("panel: _hide\n");
    xcb_unmap_window (_panel.conn, _panel.win);
    xcb_flush (_panel.conn);
    _panel.win_visible = FALSE;
    _panel.hover = -1;
}

/* ---- 点击选词（panel 无"选第 N 项"，只能 CursorUp/Down 逐格）---- */
static void
_click_row (int row)
{
    if (_panel.current_table == NULL)
        return;
    guint cip = ibus_lookup_table_get_cursor_in_page (_panel.current_table);
    if (row == (int)cip)
        return;
    if (row < (int)cip) {
        int i;
        for (i = row; i < (int)cip; i++)
            ibus_panel_service_cursor_up (_panel.service);
    } else {
        int i;
        for (i = (int)cip; i < row; i++)
            ibus_panel_service_cursor_down (_panel.service);
    }
}

/* ==== 托盘 XEmbed ==== */

static void _tray_draw (void);

static xcb_atom_t
_atom (const char *name)
{
    xcb_intern_atom_reply_t *r = xcb_intern_atom_reply (_panel.conn,
        xcb_intern_atom (_panel.conn, 0, strlen (name), name), NULL);
    xcb_atom_t a = r != NULL ? r->atom : 0;
    free (r);
    return a;
}

static void
_tray_intern (void)
{
    _panel.atom_tray_sel     = _atom ("_NET_SYSTEM_TRAY_S0");
    _panel.atom_xembed       = _atom ("_XEMBED");
    _panel.atom_xembed_info  = _atom ("_XEMBED_INFO");
    _panel.atom_tray_opcode  = _atom ("_NET_SYSTEM_TRAY_OPCODE");
}

static void
_tray_dock (void)
{
    if (_panel.tray_owner == 0 || _panel.tray_docked)
        return;
    xcb_client_message_event_t cm;
    memset (&cm, 0, sizeof (cm));
    cm.response_type = XCB_CLIENT_MESSAGE;
    cm.window = _panel.tray_owner;
    cm.type   = _panel.atom_tray_opcode;
    cm.format = 32;
    cm.data.data32[0] = 0;                         /* time */
    cm.data.data32[1] = SYSTEM_TRAY_REQUEST_DOCK;  /* opcode */
    cm.data.data32[2] = _panel.tray_win;
    xcb_send_event (_panel.conn, 0, _panel.tray_owner,
                    XCB_EVENT_MASK_NO_EVENT, (char *) &cm);
    xcb_flush (_panel.conn);
    DBG ("panel: tray dock req -> owner 0x%x\n", _panel.tray_owner);
}

static void
_tray_find_owner (void)
{
    xcb_get_selection_owner_reply_t *r = xcb_get_selection_owner_reply (_panel.conn,
        xcb_get_selection_owner (_panel.conn, _panel.atom_tray_sel), NULL);
    _panel.tray_owner = r != NULL ? r->owner : 0;
    free (r);
    if (_panel.tray_owner != 0) {
        DBG ("panel: tray owner 0x%x\n", _panel.tray_owner);
        _tray_dock ();
    } else if (_panel.tray_retry) {
        DBG ("panel: tray owner not found, retry\n");
    }
}

static gboolean
_tray_retry_cb (gpointer data)
{
    if (_panel.tray_owner == 0 && !_panel.tray_docked)
        _tray_find_owner ();
    return (_panel.tray_owner == 0 && !_panel.tray_docked);   /* TRUE=继续 */
}

static void
_tray_init (void)
{
    _tray_intern ();
    uint32_t vals[] = { XCB_EVENT_MASK_EXPOSURE | XCB_EVENT_MASK_BUTTON_PRESS |
                        XCB_EVENT_MASK_BUTTON_RELEASE | XCB_EVENT_MASK_STRUCTURE_NOTIFY };
    _panel.tray_win = xcb_generate_id (_panel.conn);
    xcb_create_window (_panel.conn, _panel.screen->root_depth, _panel.tray_win,
                       _panel.root, 0, 0, TRAY_ICON_SIZE, TRAY_ICON_SIZE, 0,
                       XCB_WINDOW_CLASS_INPUT_OUTPUT, _panel.vis,
                       XCB_CW_EVENT_MASK, vals);
    xcb_flush (_panel.conn);
    _panel.tray_retry = TRUE;
    _tray_find_owner ();
    if (_panel.tray_owner == 0)
        g_timeout_add (2000, _tray_retry_cb, NULL);
}

static void
_tray_on_embedded (void)
{
    if (_panel.tray_docked)
        return;
    _panel.tray_docked = TRUE;
    uint32_t info[2] = { 0, 0 };   /* version 0, flags 0 */
    xcb_change_property (_panel.conn, XCB_PROP_MODE_REPLACE, _panel.tray_win,
                         _panel.atom_xembed_info, XCB_ATOM_CARDINAL, 32, 2, info);
    xcb_client_message_event_t cm;
    memset (&cm, 0, sizeof (cm));
    cm.response_type = XCB_CLIENT_MESSAGE;
    cm.window = _panel.tray_win;
    cm.type   = _panel.atom_xembed;
    cm.format = 32;
    cm.data.data32[0] = XEMBED_WINDOW_ACTIVATE;
    cm.data.data32[1] = 0;   /* time */
    xcb_send_event (_panel.conn, 0, _panel.tray_win,
                    XCB_EVENT_MASK_NO_EVENT, (char *) &cm);
    xcb_flush (_panel.conn);
    DBG ("panel: tray embedded\n");
    _tray_draw ();
}

static void
_tray_draw (void)
{
    if (_panel.tray_win == 0)
        return;
    /* 实际窗口尺寸：tint2 会把嵌入窗口 resize 到 systray icon_size
     * （实测 16x16，非创建时的 24）。按实际尺寸绘制，否则图标被裁。 */
    xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (_panel.conn,
        xcb_get_geometry (_panel.conn, _panel.tray_win), NULL);
    int sz = (g != NULL && g->width > 0) ? g->width : TRAY_ICON_SIZE;
    int szh = (g != NULL && g->height > 0) ? g->height : TRAY_ICON_SIZE;
    DBG ("panel: _tray_draw win=0x%x geom=%dx%d (fallback=%d)\n",
                _panel.tray_win, sz, szh, g == NULL);
    free (g);
    xcb_visualtype_t *vt = _find_visual (_panel.screen, _panel.screen->root_depth);
    cairo_surface_t *surface = cairo_xcb_surface_create (_panel.conn, _panel.tray_win,
                                                         vt, sz, szh);
    cairo_t *cr = cairo_create (surface);
    /* 背景：整格黑底（模拟透明圆角外露面板底色）+ 轻圆角 rofi bg（半径 1.5px）。
     * 参考旁边 clipit 托盘图标：角点灰约 (123,121,123)、次角 (222,222,222)、
     * 其余全 230 —— 约 1.5px 抗锯齿圆角；RADIUS=4 太大成四角黑块，故取 1.5。 */
    cairo_set_operator (cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_rgb (cr, 0, 0, 0);
    cairo_rectangle (cr, 0, 0, sz, szh);
    cairo_fill (cr);
    _rounded_rect (cr, 0, 0, sz, szh, 1.5);
    cairo_set_source_rgb (cr, BG_R/255.0, BG_G/255.0, BG_B/255.0);
    cairo_fill (cr);

    gboolean drew = FALSE;
    if (_panel.prop_icon != NULL && *_panel.prop_icon != '\0') {
        cairo_surface_t *img = cairo_image_surface_create_from_png (_panel.prop_icon);
        if (cairo_surface_status (img) == CAIRO_STATUS_SUCCESS) {
            double iw = cairo_image_surface_get_width (img);
            double ih = cairo_image_surface_get_height (img);
            if (iw > 0 && ih > 0) {
                /* 图标填满托盘窗（参考 GTK StatusIcon/pasystray/clipit：按托盘窗尺寸
                 * 绘制，不留 padding；32→16 是 0.5x 干净下采样，无锯齿）。 */
                double s = MIN (sz / iw, szh / ih);
                double dw = iw * s, dh = ih * s;
                /* cairo_paint 不缩放 pattern（1:1 用户坐标，只显左上角）。
                 * 用 rectangle+fill 限定图案区域，图标完整缩放显示。 */
                cairo_set_operator (cr, CAIRO_OPERATOR_OVER);
                cairo_save (cr);
                cairo_translate (cr, (sz - dw) / 2, (szh - dh) / 2);
                cairo_scale (cr, s, s);
                cairo_set_source_surface (cr, img, 0, 0);
                cairo_pattern_set_filter (cairo_get_source (cr), CAIRO_FILTER_BEST);
                cairo_rectangle (cr, 0, 0, iw, ih);
                cairo_fill (cr);
                cairo_restore (cr);
                drew = TRUE;
            }
        }
        cairo_surface_destroy (img);
    }
    if (!drew && _panel.prop_label != NULL && *_panel.prop_label != '\0') {
        PangoLayout *l = _new_layout (cr, _panel.prop_label, FALSE);
        int tw, th;
        pango_layout_get_pixel_size (l, &tw, &th);
        cairo_set_operator (cr, CAIRO_OPERATOR_OVER);
        cairo_move_to (cr, (sz - tw) / 2.0, (szh - th) / 2.0);
        pango_cairo_show_layout (cr, l);
        g_object_unref (l);
    }
    cairo_destroy (cr);
    cairo_surface_destroy (surface);
    xcb_flush (_panel.conn);
}

static void
_tray_update (IBusProperty *prop)
{
    const gchar *key = ibus_property_get_key (prop);
    if (key == NULL || *key == '\0')
        return;
    const gchar *icon = ibus_property_get_icon (prop);
    IBusText *lt = ibus_property_get_label (prop);
    const gchar *label = lt != NULL ? ibus_text_get_text (lt) : NULL;
    if (icon != NULL && *icon != '\0') {
        if (_panel.prop_icon != NULL) g_free (_panel.prop_icon);
        _panel.prop_icon = g_strdup (icon);
    }
    if (label != NULL && *label != '\0') {
        if (_panel.prop_label != NULL) g_free (_panel.prop_label);
        _panel.prop_label = g_strdup (label);
    }
    DBG ("panel: tray prop key=[%s] icon=[%s] label=[%s]\n",
                key, icon ? icon : "", label ? label : "");
    _tray_draw ();
}

/* ==== P2：托盘菜单（rofi dmenu，贴托盘下方，引擎列表 + 退出）==== */
static struct {
    gboolean    active;
    GIOChannel *ch;
    guint       watch;
    GString    *out;
    GPtrArray  *names;    /* 行 → 引擎名；"__quit__" 为退出项 */
    GPtrArray  *labels;   /* 行 → 显示文本（与 names 对齐） */
    pid_t       pid;
} _menu;

static void
_menu_free (void)
{
    if (_menu.ch != NULL) {
        g_io_channel_unref (_menu.ch);
        _menu.ch = NULL;
    }
    if (_menu.out != NULL) {
        g_string_free (_menu.out, TRUE);
        _menu.out = NULL;
    }
    if (_menu.labels != NULL) {
        g_ptr_array_free (_menu.labels, TRUE);
        _menu.labels = NULL;
    }
    if (_menu.names != NULL) {
        g_ptr_array_free (_menu.names, TRUE);
        _menu.names = NULL;
    }
    _menu.watch = 0;
    _menu.active = FALSE;
}

static gboolean
_menu_read_cb (GIOChannel *src, GIOCondition cond, gpointer data)
{
    gchar buf[512];
    gsize n = 0;
    GIOStatus st = g_io_channel_read_chars (src, buf, sizeof buf, &n, NULL);
    if (n > 0)
        g_string_append_len (_menu.out, buf, n);
    if (st == G_IO_STATUS_EOF || st == G_IO_STATUS_ERROR ||
        (cond & (G_IO_HUP | G_IO_ERR))) {
        gchar *sel = g_strstrip (g_strdup (_menu.out->str));
        DBG ("panel: menu select=[%s]\n", sel != NULL ? sel : "");
        if (sel != NULL && *sel != '\0') {
            guint i;
            for (i = 0; i < _menu.labels->len; i++) {
                const gchar *lab = g_ptr_array_index (_menu.labels, i);
                if (g_strcmp0 (lab, sel) == 0) {
                    const gchar *nm = g_ptr_array_index (_menu.names, i);
                    if (nm != NULL && g_strcmp0 (nm, "__quit__") == 0) {
                        if (_main_loop != NULL)
                            g_main_loop_quit (_main_loop);
                    } else if (nm != NULL && *nm != '\0') {
                        gboolean ok = ibus_bus_set_global_engine (_panel.bus, nm);
                        DBG ("panel: set_global_engine [%s] -> %d\n", nm, ok);
                    }
                    break;
                }
            }
        }
        g_free (sel);
        _menu.watch = 0;
        _menu_free ();
        return FALSE;
    }
    return TRUE;
}

static void
_menu_child_cb (pid_t pid, gint status, gpointer data)
{
    DBG ("panel: rofi exit pid=%d status=%d\n", (int) pid, status);
}

static void
_tray_show_menu (void)
{
    if (_menu.active) {
        DBG ("panel: menu already open, ignore\n");
        return;
    }

    GList *engines = ibus_bus_list_engines (_panel.bus);
    IBusEngineDesc *cur = ibus_bus_get_global_engine (_panel.bus);
    const gchar *cur_name = (cur != NULL) ? ibus_engine_desc_get_name (cur) : NULL;

    GPtrArray *names  = g_ptr_array_new_with_free_func (g_free);
    GPtrArray *labels = g_ptr_array_new_with_free_func (g_free);
    gint sel = 0;
    GList *l;
    for (l = engines; l != NULL; l = l->next) {
        IBusEngineDesc *d = IBUS_ENGINE_DESC (l->data);
        const gchar *en = ibus_engine_desc_get_name (d);
        const gchar *ln = ibus_engine_desc_get_longname (d);
        if (en == NULL || g_str_has_prefix (en, "xkb:"))
            continue;   /* 跳过键盘布局（非输入法引擎） */
        const gchar *show = (ln != NULL && *ln != '\0') ? ln : en;
        if (cur_name != NULL && g_strcmp0 (cur_name, en) == 0)
            sel = (gint) names->len;
        g_ptr_array_add (names,  g_strdup (en));
        g_ptr_array_add (labels, g_strdup (show));
    }
    if (cur != NULL)
        g_object_unref (cur);
    if (engines != NULL)
        g_list_free_full (engines, g_object_unref);
    if (names->len == 0) {
        g_ptr_array_add (names,  g_strdup (""));
        g_ptr_array_add (labels, g_strdup (cur_name != NULL ? cur_name : "当前引擎: 无"));
    }
    /* 退出项 */
    g_ptr_array_add (names,  g_strdup ("__quit__"));
    g_ptr_array_add (labels, g_strdup ("退出"));

    GString *in = g_string_new (NULL);
    guint i;
    for (i = 0; i < labels->len; i++) {
        g_string_append (in, (const gchar *) g_ptr_array_index (labels, i));
        g_string_append_c (in, '\n');
    }

    /* 托盘图标在 root 坐标（菜单贴在图标下方） */
    xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (_panel.conn,
        xcb_get_geometry (_panel.conn, _panel.tray_win), NULL);
    int iw = (g != NULL && g->width > 0) ? g->width : 16;
    int ih = (g != NULL && g->height > 0) ? g->height : 16;
    free (g);
    xcb_translate_coordinates_reply_t *tr = xcb_translate_coordinates_reply (_panel.conn,
        xcb_translate_coordinates (_panel.conn, _panel.tray_win, _panel.root, 0, 0), NULL);
    int ax = (tr != NULL) ? tr->dst_x : 0;
    int ay = (tr != NULL) ? tr->dst_y : 0;
    free (tr);
    (void) iw;

    gchar theme[256];
    g_snprintf (theme, sizeof theme,
        "window { location: north west; x-offset: %dpx; y-offset: %dpx; }",
        ax, ay + ih);
    gchar selrow[16], lrows[16];
    g_snprintf (selrow, sizeof selrow, "%d", sel);
    g_snprintf (lrows, sizeof lrows, "%u", labels->len);

    const gchar *rofi = getenv ("IBUS_PANEL_ROFI");
    if (rofi == NULL || *rofi == '\0')
        rofi = (access ("/usr/local/static/rofi/bin/rofi", X_OK) == 0)
             ? "/usr/local/static/rofi/bin/rofi" : "rofi";

    const gchar *argv[24];
    int ai = 0;
    argv[ai++] = rofi;
    argv[ai++] = "-dmenu";
    argv[ai++] = "-i";
    argv[ai++] = "-no-custom";
    argv[ai++] = "-p";
    argv[ai++] = "输入法";
    argv[ai++] = "-l";
    argv[ai++] = lrows;
    argv[ai++] = "-selected-row";
    argv[ai++] = selrow;
    argv[ai++] = "-theme-str";
    argv[ai++] = theme;
    /* 与 GTK 菜单一致：鼠标单击行直接接受（rofi 默认单击仅选中、双击才接受） */
    argv[ai++] = "-me-select-entry";
    argv[ai++] = "";
    argv[ai++] = "-me-accept-entry";
    argv[ai++] = "MousePrimary";
    argv[ai++] = NULL;

    int in_fd = -1, out_fd = -1;
    pid_t pid = 0;
    GError *err = NULL;
    gboolean ok = g_spawn_async_with_pipes (NULL, (gchar **) argv, NULL,
        G_SPAWN_DO_NOT_REAP_CHILD, NULL, NULL, &pid,
        &in_fd, &out_fd, NULL, &err);
    if (!ok) {
        g_printerr ("panel: spawn rofi failed: %s\n", err != NULL ? err->message : "?");
        if (err != NULL)
            g_error_free (err);
        g_string_free (in, TRUE);
        g_ptr_array_free (labels, TRUE);
        g_ptr_array_free (names, TRUE);
        return;
    }

    size_t off = 0, len = in->len;
    while (off < len) {
        ssize_t w = write (in_fd, in->str + off, len - off);
        if (w <= 0)
            break;
        off += (size_t) w;
    }
    close (in_fd);
    g_string_free (in, TRUE);

    _menu.active = TRUE;
    _menu.out    = g_string_new (NULL);
    _menu.names  = names;
    _menu.labels = labels;
    _menu.pid    = pid;
    _menu.ch = g_io_channel_unix_new (out_fd);
    g_io_channel_set_encoding (_menu.ch, NULL, NULL);
    g_io_channel_set_buffered (_menu.ch, FALSE);
    g_io_channel_set_close_on_unref (_menu.ch, TRUE);
    _menu.watch = g_io_add_watch (_menu.ch, G_IO_IN | G_IO_HUP | G_IO_ERR,
                                  _menu_read_cb, NULL);
    g_child_watch_add (pid, _menu_child_cb, NULL);
    DBG ("panel: menu open rofi pid=%d items=%u pos=(%d,%d) sel=%d\n",
                (int) pid, labels->len, ax, ay + ih, sel);
}

static void
_process_event (xcb_generic_event_t *ev)
{
    uint8_t t = ev->response_type & 0x7f;
    if (t == XCB_EXPOSE) {
        xcb_expose_event_t *ee = (xcb_expose_event_t *) ev;
        if (ee->window == _panel.tray_win)
            _tray_draw ();
        else
            _render ();
    } else if (t == XCB_BUTTON_PRESS) {
        xcb_button_press_event_t *be = (xcb_button_press_event_t *) ev;
        if (be->event == _panel.tray_win) {
            DBG ("panel: tray click button=%u\n", be->detail);
            if (be->detail == 1 || be->detail == 3)
                _tray_show_menu ();   /* 左键/右键均弹菜单 */
        } else if (be->detail == 4) {
            ibus_panel_service_page_up (_panel.service);
        } else if (be->detail == 5) {
            ibus_panel_service_page_down (_panel.service);
        } else if (be->detail == 1) {
            /* 先判翻页按钮（footer ◀/▶） */
            gboolean hp, hn;
            _page_nav (&hp, &hn);
            gboolean handled = FALSE;
            if (hp || hn) {
                int fh, aw;
                _footer_size (&fh, &aw);
                int fy = _panel.win_h - PAD - fh;
                if ((int) be->event_y >= fy && (int) be->event_y < fy + fh) {
                    if (hp && (int) be->event_x >= PAD && (int) be->event_x < PAD + aw) {
                        ibus_panel_service_page_up (_panel.service);
                        handled = TRUE;
                    } else if (hn && (int) be->event_x >= _panel.win_w - PAD - aw &&
                               (int) be->event_x < _panel.win_w - PAD) {
                        ibus_panel_service_page_down (_panel.service);
                        handled = TRUE;
                    }
                }
            }
            if (!handled) {
                /* 找行索引：按行高/间距反推 */
                guint page_size, ncand, cursor, start, end;
                _page_info (&page_size, &ncand, &cursor, &start, &end, NULL, NULL);
                if (_panel.orient_v) {
                    int y = _rows_top ();
                    int row = 0;
                    guint i;
                    for (i = start; i < end; i++) {
                        IBusText *cand = ibus_lookup_table_get_candidate (_panel.current_table, i);
                        const char *ct = (cand != NULL) ? ibus_text_get_text (cand) : "";
                        IBusText *label = ibus_lookup_table_get_label (_panel.current_table, i - start);
                        const char *lt = (label != NULL) ? ibus_text_get_text (label) : NULL;
                        gchar *str;
                        if (lt != NULL && *lt != '\0')
                            str = g_strdup_printf ("%s  %s", lt, ct);
                        else
                            str = g_strdup_printf ("%d.  %s", i - start + 1, ct);
                        int w, h;
                        _text_size (str, FALSE, &w, &h);
                        g_free (str);
                        if (be->event_y >= (int16_t)y && be->event_y < (int16_t)(y + h)) {
                            _click_row (row);
                            break;
                        }
                        y += h + GAP;
                        row++;
                    }
                } else {
                    int x = PAD;
                    int row = 0;
                    guint i;
                    for (i = start; i < end; i++) {
                        IBusText *cand = ibus_lookup_table_get_candidate (_panel.current_table, i);
                        const char *ct = (cand != NULL) ? ibus_text_get_text (cand) : "";
                        IBusText *label = ibus_lookup_table_get_label (_panel.current_table, i - start);
                        const char *lt = (label != NULL) ? ibus_text_get_text (label) : NULL;
                        gchar *str;
                        if (lt != NULL && *lt != '\0')
                            str = g_strdup_printf ("%s  %s", lt, ct);
                        else
                            str = g_strdup_printf ("%d.  %s", i - start + 1, ct);
                        int w, h;
                        _text_size (str, FALSE, &w, &h);
                        g_free (str);
                        if (be->event_x >= (int16_t)x && be->event_x < (int16_t)(x + w)) {
                            _click_row (row);
                            break;
                        }
                        x += w + GAP;
                        row++;
                    }
                }
            }
        }
    } else if (t == XCB_MOTION_NOTIFY) {
        xcb_motion_notify_event_t *me = (xcb_motion_notify_event_t *) ev;
        int newhover = -1;
        if (_panel.current_table != NULL) {
            guint page_size, ncand, cursor, start, end;
            _page_info (&page_size, &ncand, &cursor, &start, &end, NULL, NULL);
            int row = 0;
            guint i;
            if (_panel.orient_v) {
                int y = _rows_top ();
                for (i = start; i < end; i++) {
                    IBusText *cand = ibus_lookup_table_get_candidate (_panel.current_table, i);
                    const char *ct = (cand != NULL) ? ibus_text_get_text (cand) : "";
                    IBusText *label = ibus_lookup_table_get_label (_panel.current_table, i - start);
                    const char *lt = (label != NULL) ? ibus_text_get_text (label) : NULL;
                    gchar *str;
                    if (lt != NULL && *lt != '\0')
                        str = g_strdup_printf ("%s  %s", lt, ct);
                    else
                        str = g_strdup_printf ("%d.  %s", i - start + 1, ct);
                    int w, h;
                    _text_size (str, FALSE, &w, &h);
                    g_free (str);
                    if (me->event_y >= (int16_t)y && me->event_y < (int16_t)(y + h)) {
                        newhover = row;
                        break;
                    }
                    y += h + GAP;
                    row++;
                }
            } else {
                int x = PAD;
                for (i = start; i < end; i++) {
                    IBusText *cand = ibus_lookup_table_get_candidate (_panel.current_table, i);
                    const char *ct = (cand != NULL) ? ibus_text_get_text (cand) : "";
                    IBusText *label = ibus_lookup_table_get_label (_panel.current_table, i - start);
                    const char *lt = (label != NULL) ? ibus_text_get_text (label) : NULL;
                    gchar *str;
                    if (lt != NULL && *lt != '\0')
                        str = g_strdup_printf ("%s  %s", lt, ct);
                    else
                        str = g_strdup_printf ("%d.  %s", i - start + 1, ct);
                    int w, h;
                    _text_size (str, FALSE, &w, &h);
                    g_free (str);
                    if (me->event_x >= (int16_t)x && me->event_x < (int16_t)(x + w)) {
                        newhover = row;
                        break;
                    }
                    x += w + GAP;
                    row++;
                }
            }
        }
        if (_panel.hover != newhover) {
            _panel.hover = newhover;
            _render ();
        }
    } else if (t == XCB_LEAVE_NOTIFY) {
        if (_panel.hover != -1) {
            _panel.hover = -1;
            _render ();
        }
    } else if (t == XCB_CONFIGURE_NOTIFY) {
        xcb_configure_notify_event_t *ce = (xcb_configure_notify_event_t *) ev;
        if (ce->window == _panel.tray_win)
            _tray_draw ();   /* tint2 resize 后按新尺寸重绘 */
    } else if (t == XCB_CLIENT_MESSAGE) {
        xcb_client_message_event_t *cm = (xcb_client_message_event_t *) ev;
        if (cm->window == _panel.tray_win && cm->type == _panel.atom_xembed) {
            if (cm->data.data32[0] == XEMBED_EMBEDDED_NOTIFY)
                _tray_on_embedded ();
        }
    }
}

static gboolean
_on_xcb_io (GIOChannel *src, GIOCondition cond, gpointer data)
{
    xcb_generic_event_t *ev;
    while ((ev = xcb_poll_for_event (_panel.conn)) != NULL) {
        _process_event (ev);
        free (ev);
    }
    xcb_flush (_panel.conn);
    return TRUE;
}

/* ==== PanelService 信号回调 ==== */

static void
_set_table (IBusLookupTable *table)
{
    if (_panel.current_table != table) {
        if (_panel.current_table != NULL)
            g_object_unref (_panel.current_table);
        _panel.current_table = table != NULL ? IBUS_LOOKUP_TABLE (g_object_ref (table)) : NULL;
    }
}

static void
on_update_lookup_table (IBusPanelService *service, IBusLookupTable *table, gboolean visible)
{
    _set_table (table);
    DBG ("panel: update-lookup-table visible=%d table=%p ncand=%d\n",
                visible, (void*)table,
                table ? ibus_lookup_table_get_number_of_candidates (table) : -1);
    if (!visible || table == NULL ||
        ibus_lookup_table_get_number_of_candidates (table) == 0) {
        _hide ();
        return;
    }
    _show ();
}

static void
on_show_lookup_table (IBusPanelService *service)
{
    _show ();
}

static void
on_hide_lookup_table (IBusPanelService *service)
{
    _hide ();
}

static void
on_update_auxiliary_text (IBusPanelService *service, IBusText *text, gboolean visible)
{
    if (_panel.aux_text != NULL)
        g_free (_panel.aux_text);
    _panel.aux_text = g_strdup (text != NULL ? ibus_text_get_text (text) : "");
    if (visible && _panel.win_visible)
        _render ();
}

static void
on_show_auxiliary_text (IBusPanelService *service)
{
    if (_panel.win_visible)
        _render ();
}

static void
on_hide_auxiliary_text (IBusPanelService *service)
{
    if (_panel.aux_text != NULL) { g_free (_panel.aux_text); _panel.aux_text = NULL; }
    if (_panel.win_visible)
        _render ();
}

static void
on_update_preedit_text (IBusPanelService *service, IBusText *text, guint cursor_pos, gboolean visible)
{
    if (_panel.preedit_text != NULL)
        g_free (_panel.preedit_text);
    _panel.preedit_text = g_strdup (text != NULL ? ibus_text_get_text (text) : "");
    if (visible && _panel.current_table != NULL)
        _show ();
}

static void
on_show_preedit_text (IBusPanelService *service)
{
    if (_panel.current_table != NULL)
        _show ();
}

static void
on_hide_preedit_text (IBusPanelService *service)
{
    if (_panel.preedit_text != NULL) { g_free (_panel.preedit_text); _panel.preedit_text = NULL; }
    if (_panel.win_visible)
        _render ();
}

static void
on_set_cursor_location (IBusPanelService *service, gint x, gint y, gint w, gint h)
{
    _panel.cur_x = x;
    _panel.cur_y = y;
    _panel.cur_w = w;
    _panel.cur_h = h;
    if (_panel.win_visible)
        _show ();
}

static void
on_update_property (IBusPanelService *service, IBusProperty *prop)
{
    IBusText *text = ibus_property_get_label (prop);
    const gchar *label = (text != NULL) ? ibus_text_get_text (text) : NULL;
    if (label != NULL && *label != '\0') {
        if (_panel.prop_text != NULL)
            g_free (_panel.prop_text);
        _panel.prop_text = g_strdup (label);
    }
    _tray_update (prop);
}

static void
on_focus_in (IBusPanelService *service, const gchar *input_context_path)
{
}

static void
on_focus_out (IBusPanelService *service, const gchar *input_context_path)
{
    _hide ();
}

static void
on_destroy_context (IBusPanelService *service, const gchar *input_context_path)
{
    _hide ();
}

static void
_connect_service (IBusPanelService *service)
{
    g_signal_connect (service, "update-lookup-table", G_CALLBACK (on_update_lookup_table), NULL);
    g_signal_connect (service, "show-lookup-table",   G_CALLBACK (on_show_lookup_table), NULL);
    g_signal_connect (service, "hide-lookup-table",   G_CALLBACK (on_hide_lookup_table), NULL);
    g_signal_connect (service, "update-auxiliary-text", G_CALLBACK (on_update_auxiliary_text), NULL);
    g_signal_connect (service, "show-auxiliary-text", G_CALLBACK (on_show_auxiliary_text), NULL);
    g_signal_connect (service, "hide-auxiliary-text", G_CALLBACK (on_hide_auxiliary_text), NULL);
    g_signal_connect (service, "update-preedit-text", G_CALLBACK (on_update_preedit_text), NULL);
    g_signal_connect (service, "show-preedit-text",   G_CALLBACK (on_show_preedit_text), NULL);
    g_signal_connect (service, "hide-preedit-text",   G_CALLBACK (on_hide_preedit_text), NULL);
    g_signal_connect (service, "set-cursor-location", G_CALLBACK (on_set_cursor_location), NULL);
    g_signal_connect (service, "update-property",     G_CALLBACK (on_update_property), NULL);
    g_signal_connect (service, "focus-in",            G_CALLBACK (on_focus_in), NULL);
    g_signal_connect (service, "focus-out",           G_CALLBACK (on_focus_out), NULL);
    g_signal_connect (service, "destroy-context",     G_CALLBACK (on_destroy_context), NULL);
}

int
main (int argc, char **argv)
{
    GMainLoop *loop;
    GDBusConnection *conn;
    IBusBus *bus;

    const char *dbgenv = getenv ("IBUS_PANEL_DEBUG");
    _dbg = (dbgenv != NULL && *dbgenv != '\0');
    const char *orient = getenv ("IBUS_PANEL_ORIENT");
    _panel.orient_v = (orient == NULL || g_ascii_strcasecmp (orient, "h") != 0);
    _panel.hover = -1;

    _init_xcb ();
    _create_win ();
    _tray_init ();

    ibus_init ();
    bus = ibus_bus_new ();
    if (!ibus_bus_is_connected (bus)) {
        g_printerr ("ibus-panel-xcb: cannot connect to ibus-daemon (set IBUS_ADDRESS)\n");
        return 1;
    }
    _panel.bus = bus;
    conn = ibus_bus_get_connection (bus);

    IBusPanelService *service = ibus_panel_service_new (conn);
    _panel.service = service;
    _connect_service (service);
    g_object_unref (service);   /* service keeps itself via DBus registration */

    ibus_bus_request_name (bus, IBUS_SERVICE_PANEL, 0);

    GIOChannel *ch = g_io_channel_unix_new (xcb_get_file_descriptor (_panel.conn));
    g_io_add_watch (ch, G_IO_IN, _on_xcb_io, NULL);
    g_io_channel_unref (ch);

    loop = g_main_loop_new (NULL, FALSE);
    _main_loop = loop;
    g_main_loop_run (loop);
    return 0;
}
