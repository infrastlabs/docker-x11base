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
#include "ibus-i18n.h"
#include <ibus.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <unistd.h>
#include <signal.h>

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
#define RIME_ICONS_DIR "/usr/local/static/ibus/share/ibus-rime/icons"
/* 无输入法状态默认键盘图标：仿 Ubuntu 22.04 蓝色（#3584E4），配黑底直接贴 tint2 黑栏 */
#define TRAY_KB_BLUE_R 0x35
#define TRAY_KB_BLUE_G 0x84
#define TRAY_KB_BLUE_B 0xE4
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
    gboolean          lookup_visible;  /* 逻辑可见（update/show/hide-lookup-table 维护） */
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
    guint             tray_unmap_timer;  /* UNMAP/REPARENT 去抖定时器（fluxbox dock 后 unmap 重排容忍） */
    xcb_atom_t        atom_tray_sel;
    xcb_atom_t        atom_xembed;
    xcb_atom_t        atom_xembed_info;
    xcb_atom_t        atom_tray_opcode;
    gchar            *prop_icon;   /* 当前属性图标路径（zh/abc/disabled.png） */
    gchar            *prop_label;  /* 当前属性 label（中文/Abc/维护） */

    /* 关于提示框（override-redirect 自绘） */
    xcb_window_t      about_win;
    gboolean          about_visible;
    int               about_w, about_h;
    guint             about_timer;

    /* 引擎属性列表（register-properties / update-property） */
    IBusPropList     *prop_list;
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

    int preedit_w = 0, preedit_h = 0, aux_w = 0, aux_h = 0;
    if (_panel.preedit_text != NULL && *_panel.preedit_text != '\0') {
        int w, h;
        _text_size (_panel.preedit_text, FALSE, &w, &h);
        preedit_w = w; preedit_h = h;
    }
    if (_panel.aux_text != NULL && *_panel.aux_text != '\0') {
        int w, h;
        _text_size (_panel.aux_text, FALSE, &w, &h);
        aux_w = w; aux_h = h;
    }
    /* 固定最小宽度：8 个汉字宽（当前字体 Pango 实测），内容超出再实时扩展 */
    int minw = 0;
    {
        int mw, mh;
        _text_size ("字字字字字字字字", FALSE, &mw, &mh);
        minw = mw;
    }
    int n = (end > start) ? (int)(end - start) : 0;
    int content_w;
    if (_panel.orient_v) {
        int hh = aux_h + preedit_h + n * maxh + (n > 0 ? (n - 1) * GAP : 0) + 2 * PAD;
        content_w = maxw;
        if (preedit_w > content_w) content_w = preedit_w;
        if (aux_w > content_w) content_w = aux_w;
        if (content_w < minw) content_w = minw;
        *ow = content_w + 2 * PAD;
        *oh = hh;
    } else {
        content_w = sumw + (n > 0 ? (n - 1) * GAP : 0);
        if (preedit_w > content_w) content_w = preedit_w;
        if (aux_w > content_w) content_w = aux_w;
        if (content_w < minw) content_w = minw;
        *ow = content_w + 2 * PAD;
        *oh = maxh + aux_h + preedit_h + 2 * PAD;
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

    /* 外边框：对齐右键菜单 rofi 默认主题 window { border: 1px; border-color: foreground; } */
    _rounded_rect (cr, 0.5, 0.5, w - 1, h - 1,
                   _panel.has_argb ? RADIUS : 0);
    cairo_set_line_width (cr, 1.0);
    cairo_set_source_rgb (cr, FG_R / 255.0, FG_G / 255.0, FG_B / 255.0);
    cairo_stroke (cr);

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

/* 当前 root 尺寸：Xvnc 被 VNC 客户端动态 resize（RandR）后 xcb_setup 里的
 * screen->width/height 不会更新（仍是最初连接时的尺寸），必须实时查 root geometry，
 * 否则候选窗/菜单/关于框的屏幕边界夹取会用旧尺寸导致越界/跑偏。 */
static void
_root_size (int *w, int *h)
{
    xcb_get_geometry_reply_t *g = xcb_get_geometry_reply (_panel.conn,
        xcb_get_geometry (_panel.conn, _panel.root), NULL);
    *w = (g != NULL && g->width > 0) ? g->width : _panel.screen->width_in_pixels;
    *h = (g != NULL && g->height > 0) ? g->height : _panel.screen->height_in_pixels;
    free (g);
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

    int sx, sy;
    _root_size (&sx, &sy);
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
    /* 显式置顶：XMapWindow 不改变兄弟窗口叠放次序；候选窗在 panel 启动时就已创建，
     * 晚于它 map 的 override-redirect 窗口（如 rofi）会盖在候选窗上面→候选窗"不见"。
     * 每次 show 都 stack above 保证浮窗可见。 */
    {
        uint32_t stack = XCB_STACK_MODE_ABOVE;
        xcb_configure_window (_panel.conn, _panel.win,
                              XCB_CONFIG_WINDOW_STACK_MODE, &stack);
    }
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

/* ---- 点击选词：发官方 CandidateClicked(index=页内索引, button, state) ----
 * ibus-rime 的 candidate_clicked 直接 select_candidate 上屏（不再用 cursor_up/down，
 * rime 未实现 cursor_up/down 且不会提交）。 */
static void
_click_row (int row, guint button, guint state)
{
    if (_panel.service == NULL || _panel.current_table == NULL || row < 0)
        return;
    ibus_panel_service_candidate_clicked (_panel.service, (guint) row, button, state);
}

/* ==== 关于提示框（自绘 override-redirect，不抢焦点；点击/超时关闭） ==== */
static void
_about_win_create (void)
{
    if (_panel.about_win != 0)
        return;
    uint32_t mask = XCB_CW_OVERRIDE_REDIRECT | XCB_CW_EVENT_MASK;
    uint32_t vals[3];
    vals[0] = 1;
    vals[1] = XCB_EVENT_MASK_EXPOSURE | XCB_EVENT_MASK_BUTTON_PRESS |
              XCB_EVENT_MASK_BUTTON_RELEASE;
    int depth = _panel.has_argb ? 32 : _panel.screen->root_depth;
    if (_panel.has_argb) {
        mask |= XCB_CW_COLORMAP;
        vals[2] = _panel.cmap;
    }
    _panel.about_win = xcb_generate_id (_panel.conn);
    xcb_create_window (_panel.conn, depth, _panel.about_win, _panel.root,
                       0, 0, 1, 1, 0, XCB_WINDOW_CLASS_INPUT_OUTPUT,
                       _panel.vis, mask, vals);
    xcb_flush (_panel.conn);
}

static void
_about_draw (void)
{
    if (!_panel.about_visible || _panel.about_win == 0 ||
        _panel.about_w <= 0 || _panel.about_h <= 0)
        return;
    int w = _panel.about_w, h = _panel.about_h;
    int depth = _panel.has_argb ? 32 : _panel.screen->root_depth;
    xcb_visualtype_t *vt = _find_visual (_panel.screen, depth);
    if (vt == NULL)
        return;
    cairo_surface_t *surface =
        cairo_xcb_surface_create (_panel.conn, _panel.about_win, vt, w, h);
    cairo_t *cr = cairo_create (surface);
    if (_panel.has_argb) {
        cairo_set_operator (cr, CAIRO_OPERATOR_SOURCE);
        cairo_set_source_rgba (cr, 0, 0, 0, 0);
        cairo_paint (cr);
    }
    cairo_set_operator (cr, CAIRO_OPERATOR_OVER);
    _rounded_rect (cr, 0.5, 0.5, w - 1, h - 1, _panel.has_argb ? RADIUS : 0);
    cairo_set_source_rgb (cr, BG_R / 255.0, BG_G / 255.0, BG_B / 255.0);
    cairo_fill (cr);
    _rounded_rect (cr, 0.5, 0.5, w - 1, h - 1, _panel.has_argb ? RADIUS : 0);
    cairo_set_line_width (cr, 1.0);
    cairo_set_source_rgb (cr, FG_R / 255.0, FG_G / 255.0, FG_B / 255.0);
    cairo_stroke (cr);

    const char *lines[] = {
        "IBus Panel",
        "ibus 1.5.35 / ibus-rime 1.6.1 / librime 1.9.0",
        NULL
    };
    int y = PAD;
    int i;
    for (i = 0; lines[i] != NULL; i++) {
        PangoLayout *l = _new_layout (cr, lines[i], FALSE);
        int tw, th;
        pango_layout_get_pixel_size (l, &tw, &th);
        cairo_move_to (cr, (w - tw) / 2.0, y);
        pango_cairo_show_layout (cr, l);
        g_object_unref (l);
        y += th + GAP;
    }
    cairo_destroy (cr);
    cairo_surface_destroy (surface);
    xcb_flush (_panel.conn);
}

static gboolean
_about_timeout_cb (gpointer data)
{
    _panel.about_timer = 0;
    xcb_unmap_window (_panel.conn, _panel.about_win);
    xcb_flush (_panel.conn);
    _panel.about_visible = FALSE;
    DBG ("panel: about hide (timeout)\n");
    return FALSE;
}

static void
_about_hide (void)
{
    if (_panel.about_timer != 0) {
        g_source_remove (_panel.about_timer);
        _panel.about_timer = 0;
    }
    if (!_panel.about_visible)
        return;
    xcb_unmap_window (_panel.conn, _panel.about_win);
    xcb_flush (_panel.conn);
    _panel.about_visible = FALSE;
    DBG ("panel: about hide\n");
}

static void
_about_show (void)
{
    _about_win_create ();
    if (_panel.about_win == 0)
        return;
    const char *lines[] = {
        "IBus Panel",
        "ibus 1.5.35 / ibus-rime 1.6.1 / librime 1.9.0",
        NULL
    };
    int maxw = 0, hsum = 0, i;
    for (i = 0; lines[i] != NULL; i++) {
        int tw, th;
        _text_size (lines[i], FALSE, &tw, &th);
        if (tw > maxw) maxw = tw;
        hsum += th + (i > 0 ? GAP : 0);
    }
    int minw = 0;
    {
        int mw, mh;
        _text_size ("字字字字字字字字", FALSE, &mw, &mh);
        minw = mw;
    }
    int w = (maxw > minw ? maxw : minw) + 2 * PAD;
    int h = hsum + 2 * PAD;
    int sx, sy;
    _root_size (&sx, &sy);
    int x = (sx - w) / 2;
    int y = (sy - h) / 2;
    if (x < 0) x = 0;
    if (y < 0) y = 0;
    _panel.about_w = w;
    _panel.about_h = h;
    uint32_t vals[4] = { (uint32_t)x, (uint32_t)y, (uint32_t)w, (uint32_t)h };
    xcb_configure_window (_panel.conn, _panel.about_win,
                          XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y |
                          XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT,
                          vals);
    xcb_map_window (_panel.conn, _panel.about_win);
    {
        uint32_t stack = XCB_STACK_MODE_ABOVE;
        xcb_configure_window (_panel.conn, _panel.about_win,
                              XCB_CONFIG_WINDOW_STACK_MODE, &stack);
    }
    xcb_flush (_panel.conn);
    _panel.about_visible = TRUE;
    if (_panel.about_timer != 0)
        g_source_remove (_panel.about_timer);
    _panel.about_timer = g_timeout_add (5000, _about_timeout_cb, NULL);
    DBG ("panel: about show %dx%d+%d+%d\n", w, h, x, y);
    _about_draw ();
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
_tray_create_win (void)
{
    uint32_t vals[] = { XCB_EVENT_MASK_EXPOSURE | XCB_EVENT_MASK_BUTTON_PRESS |
                        XCB_EVENT_MASK_BUTTON_RELEASE | XCB_EVENT_MASK_STRUCTURE_NOTIFY };
    /* 托盘窗必须用 root depth + root visual；不能用 _panel.vis（可能仍是 depth-32 ARGB
     * visual，候选窗回退未触发时 depth 与 visual 不匹配会 BadMatch，托盘窗创建失败→无图标）。 */
    xcb_visualtype_t *rvt = _find_visual (_panel.screen, _panel.screen->root_depth);
    xcb_visualid_t rvis = rvt != NULL ? rvt->visual_id : _panel.screen->root_visual;
    _panel.tray_win = xcb_generate_id (_panel.conn);
    xcb_create_window (_panel.conn, _panel.screen->root_depth, _panel.tray_win,
                       _panel.root, 0, 0, TRAY_ICON_SIZE, TRAY_ICON_SIZE, 0,
                       XCB_WINDOW_CLASS_INPUT_OUTPUT, rvis,
                       XCB_CW_EVENT_MASK, vals);
    /* XEmbed 规范：客户端在 dock 前设置 _XEMBED_INFO（type/format/version/mapped）。
     * 之前只在 EMBEDDED_NOTIFY 后设置且 type 写成 CARDINAL，非 tint2 的 tray host
     * （按规范读 flags 才 map）可能不显示图标。 */
    uint32_t info[2] = { 0, XEMBED_MAPPED };
    xcb_change_property (_panel.conn, XCB_PROP_MODE_REPLACE, _panel.tray_win,
                         _panel.atom_xembed_info, _panel.atom_xembed_info,
                         32, 2, info);
    xcb_flush (_panel.conn);
}

static void _tray_recheck_soon (void);

/* 丢弃当前托盘窗：存在则销毁（避免换 owner 时旧 tray 里残留重复图标），
 * 同时清 docked 状态。窗口已随 tray host 销毁时不重复 destroy（避免 BadWindow）。 */
static void
_tray_destroy_win (void)
{
    if (_panel.tray_win != 0) {
        xcb_get_window_attributes_reply_t *a = xcb_get_window_attributes_reply (
            _panel.conn, xcb_get_window_attributes (_panel.conn, _panel.tray_win), NULL);
        gboolean exists = (a != NULL);
        free (a);
        if (exists) {
            xcb_destroy_window (_panel.conn, _panel.tray_win);
            xcb_flush (_panel.conn);
        }
        _panel.tray_win = 0;
    }
    _panel.tray_docked = FALSE;
}

/* 轮询 systray selection owner：首次出现/变化/重启（tint2 重启）后重建托盘窗并重新 dock */
static void
_tray_ensure (void)
{
    xcb_get_selection_owner_reply_t *r = xcb_get_selection_owner_reply (_panel.conn,
        xcb_get_selection_owner (_panel.conn, _panel.atom_tray_sel), NULL);
    xcb_window_t owner = r != NULL ? r->owner : 0;
    free (r);
    if (owner == 0) {
        if (_panel.tray_owner != 0 || _panel.tray_win != 0 || _panel.tray_docked) {
            DBG ("panel: tray owner lost, wait for re-dock\n");
            _panel.tray_owner = 0;
            _tray_destroy_win ();
        }
        return;
    }
    if (_panel.tray_win != 0 && _panel.tray_owner == owner && _panel.tray_docked) {
        /* tint2 在 RandR/resize 后会把已嵌入的托盘窗 unmap+reparent 回 root（不销毁），
         * selection owner 也不变。若只看 owner/tray_win，会一直以为还嵌着→图标消失。
         * 兜底检查窗口映射状态：仅 UNMAPPED（自身被卸载/销毁）算失效；UNVIEWABLE 是
         * 祖先（tint2 面板自动隐藏）被 unmap，不应重建，否则会周期性抖动。 */
        xcb_get_window_attributes_reply_t *a = xcb_get_window_attributes_reply (
            _panel.conn, xcb_get_window_attributes (_panel.conn, _panel.tray_win), NULL);
        gboolean stale = (a == NULL || a->map_state == XCB_MAP_STATE_UNMAPPED);
        free (a);
        if (stale) {
            DBG ("panel: tray win 0x%x unmapped/destroyed, schedule recheck\n", _panel.tray_win);
            _tray_recheck_soon ();   /* 去抖：fluxbox dock 后 unmap 重排（短暂），延迟确认后再重建 */
        }
    }
    if (_panel.tray_owner != owner || _panel.tray_win == 0) {
        if (_panel.tray_win != 0) {
            /* owner 变了但旧窗可能还嵌在旧 tray host 里 → 先销毁，避免双图标 */
            DBG ("panel: tray owner changed 0x%x -> 0x%x, drop old win\n",
                        _panel.tray_owner, owner);
            _tray_destroy_win ();
        }
        DBG ("panel: tray owner 0x%x (re)create tray win\n", owner);
        _panel.tray_owner = owner;
        _panel.tray_docked = FALSE;
        _tray_create_win ();
        _tray_dock ();
        _tray_draw ();   /* 先画一次（即使 embed/Expose 事件被时序吞掉也不至于黑窗无图标） */
    } else if (!_panel.tray_docked) {
        _tray_dock ();
    }
}

/* 2026-12-24: UNMAP/REPARENT 去抖。fluxbox 的 systray 在 dock 客户端后会 unmap 托盘窗
 * 作为重排的一部分（不是卸载），若 panel 收到 UNMAP 立即 destroy+重建会与 fluxbox 重排
 * 竞争成无限循环（实测 64 次/s）。故延迟确认：fluxbox 重新 map 则保留，真 UNMAPPED 才重建。 */
static gboolean
_tray_recheck_cb (gpointer data)
{
    (void) data;
    _panel.tray_unmap_timer = 0;
    if (_panel.tray_win == 0)
        return FALSE;
    xcb_get_window_attributes_reply_t *a = xcb_get_window_attributes_reply (
        _panel.conn, xcb_get_window_attributes (_panel.conn, _panel.tray_win), NULL);
    gboolean still_bad = (a == NULL || a->map_state == XCB_MAP_STATE_UNMAPPED);
    free (a);
    if (still_bad) {
        DBG ("panel: tray win 0x%x still unmapped after debounce, re-dock\n", _panel.tray_win);
        _tray_destroy_win ();
        _tray_ensure ();
    } else {
        DBG ("panel: tray win 0x%x re-mapped (transient unmap, keep)\n", _panel.tray_win);
    }
    return FALSE;
}

static void
_tray_recheck_soon (void)
{
    if (_panel.tray_unmap_timer != 0)
        g_source_remove (_panel.tray_unmap_timer);
    _panel.tray_unmap_timer = g_timeout_add (400, _tray_recheck_cb, NULL);
}

static gboolean
_tray_monitor_cb (gpointer data)
{
    _tray_ensure ();
    return TRUE;
}

static void
_tray_init (void)
{
    _tray_intern ();
    _tray_ensure ();
    g_timeout_add (2000, _tray_monitor_cb, NULL);
}

static void
_tray_on_embedded (void)
{
    if (_panel.tray_docked)
        return;
    _panel.tray_docked = TRUE;
    uint32_t info[2] = { 0, XEMBED_MAPPED };   /* version 0, flags mapped */
    xcb_change_property (_panel.conn, XCB_PROP_MODE_REPLACE, _panel.tray_win,
                         _panel.atom_xembed_info, _panel.atom_xembed_info, 32, 2, info);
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
    if (g == NULL) {
        /* 窗口已被销毁（事件尚未处理完的竞态）：不要对无效 xid 建 cairo surface */
        return;
    }
    int sz = (g->width > 0) ? g->width : TRAY_ICON_SIZE;
    int szh = (g->height > 0) ? g->height : TRAY_ICON_SIZE;
    DBG ("panel: _tray_draw win=0x%x geom=%dx%d\n", _panel.tray_win, sz, szh);
    free (g);
    xcb_visualtype_t *vt = _find_visual (_panel.screen, _panel.screen->root_depth);
    if (vt == NULL)
        return;
    cairo_surface_t *surface = cairo_xcb_surface_create (_panel.conn, _panel.tray_win,
                                                         vt, sz, szh);
    cairo_t *cr = cairo_create (surface);
    /* 图标选择：
     * - 启动后未选中任何输入法（尚无 InputMode 属性）→ 显示键盘图标 keyboard.png
     *   （重着色为蓝色、黑底直出，对齐 Ubuntu apt 版观感，避免黑图标撞 tint2 黑栏）；
     * - rime 首次初始化/维护状态给 disabled.png（灰圈斜杠）→ 显示处理中 reload.png。 */
    const gchar *icon_path = _panel.prop_icon;
    gboolean default_kb = (icon_path == NULL || *icon_path == '\0');
    gchar *icon_tmp = NULL;
    if (default_kb) {
        icon_path = RIME_ICONS_DIR "/keyboard.png";
    } else if (g_str_has_suffix (icon_path, "disabled.png")) {
        icon_tmp = g_strdup (icon_path);
        strcpy (icon_tmp + strlen (icon_tmp) - strlen ("disabled.png"), "reload.png");
        icon_path = icon_tmp;
    }

    /* 背景：默认键盘态黑底（无圆角浅色底，蓝色键盘直接贴在 tint2 黑栏上）；
     * 其它状态整格黑底 + 轻圆角 rofi bg（半径 1.5px，参考 clipit 托盘图标）。 */
    cairo_set_operator (cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_rgb (cr, 0, 0, 0);
    cairo_rectangle (cr, 0, 0, sz, szh);
    cairo_fill (cr);
    if (!default_kb) {
        _rounded_rect (cr, 0, 0, sz, szh, 1.5);
        cairo_set_source_rgb (cr, BG_R/255.0, BG_G/255.0, BG_B/255.0);
        cairo_fill (cr);
    }
    gboolean drew = FALSE;
    const gchar *try_paths[2] = { icon_path, RIME_ICONS_DIR "/keyboard.png" };
    int ti;
    for (ti = 0; ti < 2 && !drew; ti++) {
        if (try_paths[ti] == NULL || *try_paths[ti] == '\0')
            continue;
        if (ti == 1 && icon_path != NULL &&
            strcmp (icon_path, RIME_ICONS_DIR "/keyboard.png") == 0)
            break;   /* 已在 ti=0 试过 keyboard.png */
        cairo_surface_t *img = cairo_image_surface_create_from_png (try_paths[ti]);
        if (cairo_surface_status (img) == CAIRO_STATUS_SUCCESS) {
            if (default_kb) {
                /* 把黑色 keyboard.png 按 alpha 重着色为蓝色（Cairo ARGB32 预乘） */
                cairo_surface_flush (img);
                unsigned char *data = cairo_image_surface_get_data (img);
                int stride = cairo_image_surface_get_stride (img);
                int iw0 = cairo_image_surface_get_width (img);
                int ih0 = cairo_image_surface_get_height (img);
                int yy, xx;
                for (yy = 0; yy < ih0; yy++) {
                    uint32_t *row = (uint32_t *) (data + yy * stride);
                    for (xx = 0; xx < iw0; xx++) {
                        uint32_t a = (row[xx] >> 24) & 0xff;
                        if (a == 0) {
                            row[xx] = 0;
                            continue;
                        }
                        uint32_t r = (TRAY_KB_BLUE_R * a + 127) / 255;
                        uint32_t g = (TRAY_KB_BLUE_G * a + 127) / 255;
                        uint32_t b = (TRAY_KB_BLUE_B * a + 127) / 255;
                        row[xx] = (a << 24) | (r << 16) | (g << 8) | b;
                    }
                }
                cairo_surface_mark_dirty (img);
            }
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
    if (icon_tmp != NULL)
        g_free (icon_tmp);
    if (!drew && _panel.prop_label != NULL && *_panel.prop_label != '\0') {
        /* black 底（默认键盘态）用浅色文字，浅色圆角底用深色文字 */
        PangoLayout *l = _new_layout (cr, _panel.prop_label, default_kb);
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
    if (g_strcmp0 (key, "InputMode") != 0)
        return;   /* 托盘图标/标签只跟随 InputMode；其它属性进菜单 */
    const gchar *icon = ibus_property_get_icon (prop);
    IBusText *lt = ibus_property_get_label (prop);
    const gchar *label = lt != NULL ? ibus_text_get_text (lt) : NULL;
    /* 无条件替换（含清空）：切引擎/引擎暂时无 icon/label 时不能沿用上一个引擎的图标 */
    if (_panel.prop_icon != NULL) g_free (_panel.prop_icon);
    _panel.prop_icon = g_strdup (icon != NULL ? icon : "");
    if (_panel.prop_label != NULL) g_free (_panel.prop_label);
    _panel.prop_label = g_strdup (label != NULL ? label : "");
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

static void
_spawn_setup (void)
{
    const char *bin = "/usr/local/static/ibus/bin/ibus-setup";
    if (access (bin, X_OK) != 0) {
        DBG ("panel: ibus-setup not found: %s\n", bin);
        return;
    }
    gchar *argv[] = { (gchar *) bin, NULL };
    GError *err = NULL;
    if (!g_spawn_async (NULL, argv, NULL,
                        G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL,
                        NULL, NULL, NULL, &err)) {
        DBG ("panel: spawn ibus-setup failed: %s\n",
             err != NULL ? err->message : "?");
        if (err != NULL)
            g_error_free (err);
    }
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
                    if (nm == NULL) {
                        /* skip */
                    } else if (g_str_has_prefix (nm, "@prop:")) {
                        gchar *tmp = g_strdup (nm + strlen ("@prop:"));
                        gchar *colon = strrchr (tmp, ':');
                        if (colon != NULL) {
                            *colon = '\0';
                            guint pstate = (guint) atoi (colon + 1);
                            DBG ("panel: property_activate [%s] state=%u\n", tmp, pstate);
                            ibus_panel_service_property_activate (_panel.service, tmp, pstate);
                        }
                        g_free (tmp);
                    } else if (g_strcmp0 (nm, "@about") == 0) {
                        _about_show ();
                    } else if (g_strcmp0 (nm, "@setup") == 0) {
                        _spawn_setup ();
                    } else if (g_strcmp0 (nm, "@restart") == 0) {
                        DBG ("panel: restart ibus\n");
                        if (_panel.bus != NULL)
                            ibus_bus_exit (_panel.bus, TRUE);
                        if (_main_loop != NULL)
                            g_main_loop_quit (_main_loop);
                    } else if (g_strcmp0 (nm, "@quit") == 0) {
                        if (_main_loop != NULL)
                            g_main_loop_quit (_main_loop);
                    } else if (*nm != '\0') {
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
    if (_panel.tray_win == 0) {
        DBG ("panel: menu requested without tray win, ignore\n");
        return;
    }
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
        g_ptr_array_add (labels, g_strdup (cur_name != NULL ? cur_name : _("Current engine: none")));
    }
    /* 引擎属性项（register-properties 来的 InputMode/部署/同步 等） */
    if (_panel.prop_list != NULL) {
        guint pi;
        for (pi = 0; ; pi++) {
            IBusProperty *prop = ibus_prop_list_get (_panel.prop_list, pi);
            if (prop == NULL)
                break;
            if (!ibus_property_get_visible (prop) ||
                !ibus_property_get_sensitive (prop))
                continue;
            const gchar *key = ibus_property_get_key (prop);
            IBusText *lt = ibus_property_get_label (prop);
            const gchar *lab = lt != NULL ? ibus_text_get_text (lt) : NULL;
            if (key == NULL || *key == '\0' || lab == NULL || *lab == '\0')
                continue;
            IBusPropState pst = ibus_property_get_state (prop);
            gchar *act = g_strdup_printf ("@prop:%s:%d", key, (int) pst);
            gchar *show = (pst == PROP_STATE_CHECKED)
                        ? g_strdup_printf ("%s ✓", lab) : g_strdup (lab);
            g_ptr_array_add (names, act);
            g_ptr_array_add (labels, show);
        }
    }
    /* 系统菜单项 */
    g_ptr_array_add (names,  g_strdup ("@about"));
    g_ptr_array_add (labels, g_strdup (_("About")));
    g_ptr_array_add (names,  g_strdup ("@setup"));
    g_ptr_array_add (labels, g_strdup (_("Preferences")));
    g_ptr_array_add (names,  g_strdup ("@restart"));
    g_ptr_array_add (labels, g_strdup (_("Restart")));
    g_ptr_array_add (names,  g_strdup ("@quit"));
    g_ptr_array_add (labels, g_strdup (_("Quit")));

    GString *in = g_string_new (NULL);
    guint i;
    for (i = 0; i < labels->len; i++) {
        const gchar *lab = g_ptr_array_index (labels, i);
        g_string_append (in, lab);
        g_string_append_c (in, '\n');
        DBG ("panel: menu item %u label=[%s]\n", i, lab);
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

    /* 智能位置（参考 GTK gtk_status_icon_position_menu / clipit·pasystray 托盘菜单自动 clamp）：
     * 托盘靠右、右边空间不够时菜单右缘对齐托盘右缘（east，左移）；托盘靠下、下方不够时菜单
     * 底缘对齐托盘顶（south，上移）。fluxbox 托盘在右下角时 → location: south east（左上方）。 */
    int sw, sh;
    _root_size (&sw, &sh);
    int menu_w = 190;                            /* 与 width: 10em 一致（≈190px） */
    int menu_h = (int) labels->len * 24 + 16;    /* 估算菜单高（行高~24 + padding） */
    gboolean to_east = (ax + iw + menu_w > sw);
    gboolean to_south = (ay + ih + menu_h > sh);
    const char *loc_x = to_east ? "east" : "west";
    int xoff = to_east ? -(sw - (ax + iw)) : ax;
    const char *loc_y = to_south ? "south" : "north";
    int yoff = to_south ? -(sh - ay) : ay + ih;
    gchar theme[512];
    g_snprintf (theme, sizeof theme,
        "window { location: %s %s; x-offset: %dpx; y-offset: %dpx; "
        "width: 10em; } "
        "mainbox { children: [ listview ]; } "
        "listview { scrollbar: false; }",
        loc_y, loc_x, xoff, yoff);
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
    /* 2026-12-21: 关掉 rofi 的 xcb-imdkit（默认 imdkit:true，启动会连 XIM/ibus-x11 建 IC，
     * 导致点菜单触发输入法聚焦）；纯菜单不需要输入法，关掉后不连 ibus、不抢焦点 */
    argv[ai++] = "-no-imdkit";
    argv[ai++] = "-p";
    argv[ai++] = _("Input Method");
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
        if (_panel.about_win != 0 && ee->window == _panel.about_win) {
            _about_draw ();
            return;
        }
        if (ee->window == _panel.tray_win)
            _tray_draw ();
        else
            _render ();
    } else if (t == XCB_BUTTON_PRESS) {
        xcb_button_press_event_t *be = (xcb_button_press_event_t *) ev;
        if (_panel.about_visible) {
            if (be->event == _panel.about_win) {
                _about_hide ();
                return;
            }
            _about_hide ();   /* 点击外部也关闭，继续处理此次点击 */
        }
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
                            _click_row (row, be->detail, be->state);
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
                            _click_row (row, be->detail, be->state);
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
    } else if (t == XCB_DESTROY_NOTIFY) {
        xcb_destroy_notify_event_t *de = (xcb_destroy_notify_event_t *) ev;
        if (de->window == _panel.tray_win) {
            /* tint2 resize/重启 tray 时会销毁旧 tray host（其子窗=我们的托盘窗随
             * 之销毁）。若不重置，_tray_ensure 会以为 tray_win 仍在/tray_docked
             * 仍为真而永不重建→托盘图标永久消失（VNC 连接触发动态 resize 即复现）。 */
            DBG ("panel: tray win 0x%x destroyed, re-dock\n", _panel.tray_win);
            _panel.tray_win = 0;
            _panel.tray_docked = FALSE;
            _tray_ensure ();
        }
    } else if (t == XCB_UNMAP_NOTIFY) {
        xcb_unmap_notify_event_t *ue = (xcb_unmap_notify_event_t *) ev;
        if (ue->window == _panel.tray_win) {
            /* tint2 resize 时把嵌入窗 unmap（并 reparent 回 root），selection owner 不变 */
            DBG ("panel: tray win 0x%x unmapped (debounce check)\n", _panel.tray_win);
            _tray_recheck_soon ();   /* fluxbox dock 后会 unmap 重排：延迟确认，避免 destroy+重建循环 */
        }
    } else if (t == XCB_REPARENT_NOTIFY) {
        xcb_reparent_notify_event_t *re = (xcb_reparent_notify_event_t *) ev;
        if (re->window == _panel.tray_win && re->parent == _panel.root) {
            /* tint2 把托盘窗从 tray 槽里踢回 root（卸载/重建 tray） */
            DBG ("panel: tray win 0x%x reparented to root (debounce check)\n", _panel.tray_win);
            _tray_recheck_soon ();
        }
    } else if (t == XCB_MAP_NOTIFY) {
        xcb_map_notify_event_t *me = (xcb_map_notify_event_t *) ev;
        if (me->window == _panel.tray_win)
            _tray_draw ();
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

/* 兜底轮询：同步 xcb reply（_tray_ensure 选主查询/_tray_draw 几何查询等）等待回包时，
 * XCB 会把 socket 读空、把事件缓存到内部队列，GIOChannel 的 fd 可读通知不再触发，
 * 队列里的事件（EMBEDDED_NOTIFY/Expose/ConfigureNotify）会饿死→托盘窗口留着黑窗/无图标。
 * 定时主动 poll_for_event 把内部队列与 socket 事件都处理掉（100ms 足够无感）。 */
static gboolean
_xcb_poll_timeout_cb (gpointer data)
{
    _on_xcb_io (NULL, 0, NULL);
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
        _panel.lookup_visible = FALSE;
        _hide ();
        return;
    }
    _panel.lookup_visible = TRUE;
    _show ();
}

static void
on_show_lookup_table (IBusPanelService *service)
{
    _panel.lookup_visible = TRUE;
    _show ();
}

static void
on_hide_lookup_table (IBusPanelService *service)
{
    _panel.lookup_visible = FALSE;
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
on_register_properties (IBusPanelService *service, IBusPropList *prop_list)
{
    if (_panel.prop_list != NULL)
        g_object_unref (_panel.prop_list);
    _panel.prop_list = prop_list != NULL
            ? IBUS_PROP_LIST (g_object_ref_sink (prop_list)) : NULL;
    DBG ("panel: register-properties list=%p\n", (void *) prop_list);
    /* 面板重连/启动时 ibus-daemon 可能只发 register-properties（不发 update-property），
     * 需从属性表里取出 InputMode 立即同步托盘图标/标签，否则初始图标不对（旧 rime 状态丢失）。 */
    if (prop_list != NULL) {
        guint i;
        for (i = 0; ; i++) {
            IBusProperty *prop = ibus_prop_list_get (prop_list, i);
            if (prop == NULL)
                break;
            _tray_update (prop);
        }
    }
}

static void
on_update_property (IBusPanelService *service, IBusProperty *prop)
{
    if (_panel.prop_list != NULL)
        ibus_prop_list_update_property (_panel.prop_list, prop);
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
    /* 2026-12-21 b5: 失焦只隐藏窗口；重聚焦时若查找表逻辑上仍可见（未被
     * update/hide-lookup-table visible=false 清掉），重新映射显示。 */
    if (_panel.lookup_visible && _panel.current_table != NULL &&
        ibus_lookup_table_get_number_of_candidates (_panel.current_table) > 0)
        _show ();
}

static void
on_focus_out (IBusPanelService *service, const gchar *input_context_path)
{
    /* 只隐藏窗口，保留 current_table/preedit/aux 与 lookup_visible 供重聚焦恢复 */
    _hide ();
}

static void
on_destroy_context (IBusPanelService *service, const gchar *input_context_path)
{
    _panel.lookup_visible = FALSE;
    _set_table (NULL);
    _hide ();
}

/* ==== 配置 general:preload_engines → daemon PreloadEngines（启动引擎组件/触发 rime 部署）====
 * 官方 GTK3/GTK2 panel 在启动时读配置 preload_engines 并调 ibus_bus_preload_engines()；
 * 自建 xcb panel 之前没有这段，导致 memconf.ini 预设 preload_engines 不会触发 rime 组件启动。 */
static void
_preload_engines_from_variant (GVariant *value, gboolean set_engine)
{
    if (value == NULL || !g_variant_is_of_type (value, G_VARIANT_TYPE_STRING_ARRAY))
        return;
    gsize n = g_variant_n_children (value), i;
    if (n == 0)
        return;
    const gchar **names = g_new0 (const gchar *, n + 1);
    for (i = 0; i < n; i++) {
        const gchar *name = NULL;
        g_variant_get_child (value, i, "&s", &name);
        names[i] = name;
    }
    DBG ("panel: config preload_engines -> %s (n=%u)\n",
                names[0] ? names[0] : "", (unsigned) n);
    gboolean ok = ibus_bus_preload_engines (_panel.bus, names);
    DBG ("panel: preload_engines result=%d\n", ok);
    /* 2026-12-22: 保守自动选中——只在启动首次(set_engine=TRUE)且当前引擎为空/默认键盘
     * (xkb:*)时才切到 preload_engines[0](如 rime)。不覆盖用户已选引擎；value-changed 时
     * 不 set(FALSE)，避免用户改配置覆盖当前选择。 */
    if (set_engine && n > 0) {
        IBusEngineDesc *cur = ibus_bus_get_global_engine (_panel.bus);
        const gchar *cur_name = (cur != NULL) ? ibus_engine_desc_get_name (cur) : NULL;
        gboolean is_default = (cur_name == NULL || *cur_name == '\0' ||
                               g_str_has_prefix (cur_name, "xkb:"));
        if (is_default) {
            gboolean sok = ibus_bus_set_global_engine (_panel.bus, names[0]);
            DBG ("panel: auto set_global_engine [%s] -> %d (was default)\n",
                        names[0], sok);
        } else {
            DBG ("panel: keep current engine [%s] (not default)\n",
                        cur_name != NULL ? cur_name : "");
        }
        if (cur != NULL)
            g_object_unref (cur);
    }
    g_free (names);
}

static void
_on_config_value_changed (IBusConfig *config, const gchar *section,
                          const gchar *name, GVariant *value, gpointer data)
{
    if (g_strcmp0 (section, "general") == 0 &&
        g_strcmp0 (name, "preload_engines") == 0) {
        _preload_engines_from_variant (value, FALSE);
    }
}

static void
_on_config_get_preload_ready (IBusConfig *config, GAsyncResult *res, gpointer data)
{
    GError *error = NULL;
    GVariant *value = ibus_config_get_value_async_finish (config, res, &error);
    if (value != NULL) {
        _preload_engines_from_variant (value, TRUE);
        g_variant_unref (value);
    }
    if (error != NULL)
        g_error_free (error);
}

static void
_preload_init (void)
{
    IBusConfig *config = ibus_bus_get_config (_panel.bus);
    if (config == NULL)
        return;
    g_signal_connect (config, "value-changed",
                      G_CALLBACK (_on_config_value_changed), NULL);
    ibus_config_get_value_async (config, "general", "preload_engines",
                                 -1, NULL,
                                 (GAsyncReadyCallback) _on_config_get_preload_ready,
                                 NULL);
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
    g_signal_connect (service, "register-properties", G_CALLBACK (on_register_properties), NULL);
    g_signal_connect (service, "update-property",     G_CALLBACK (on_update_property), NULL);
    g_signal_connect (service, "focus-in",            G_CALLBACK (on_focus_in), NULL);
    g_signal_connect (service, "focus-out",           G_CALLBACK (on_focus_out), NULL);
    g_signal_connect (service, "destroy-context",     G_CALLBACK (on_destroy_context), NULL);
}

static void
_on_bus_disconnected (IBusBus *bus, gpointer data)
{
    /* ibus-daemon 退出/被重启：旧 panel 必须退出，否则托盘图标残留；新 daemon 再拉起
     * 新 panel 时 tint2 里会同时出现两个 panel 托盘图标（实测 kill daemon 后复现）。 */
    DBG ("panel: ibus bus disconnected, quit\n");
    if (_main_loop != NULL)
        g_main_loop_quit (_main_loop);
}

int
main (int argc, char **argv)
{
    GMainLoop *loop;
    GDBusConnection *conn;
    IBusBus *bus;

    signal (SIGPIPE, SIG_IGN);   /* rofi 提前退出时写 stdin 不能把 panel 弄死 */
    ibus_i18n_init ();
    const char *dbgenv = getenv ("IBUS_PANEL_DEBUG");
    _dbg = (dbgenv != NULL && *dbgenv != '\0');
    const char *orient = getenv ("IBUS_PANEL_ORIENT");
    _panel.orient_v = (orient == NULL || g_ascii_strcasecmp (orient, "h") != 0);
    _panel.hover = -1;

    _init_xcb ();
    _create_win ();
    _tray_init ();

    loop = g_main_loop_new (NULL, FALSE);
    _main_loop = loop;

    ibus_init ();
    bus = ibus_bus_new ();
    if (!ibus_bus_is_connected (bus)) {
        g_printerr ("ibus-panel-xcb: cannot connect to ibus-daemon (set IBUS_ADDRESS)\n");
        return 1;
    }
    _panel.bus = bus;
    g_signal_connect (bus, "disconnected", G_CALLBACK (_on_bus_disconnected), NULL);
    conn = ibus_bus_get_connection (bus);

    IBusPanelService *service = ibus_panel_service_new (conn);
    _panel.service = service;
    _connect_service (service);
    g_object_unref (service);   /* service keeps itself via DBus registration */

    guint32 name_reply = ibus_bus_request_name (bus, IBUS_SERVICE_PANEL,
                                                IBUS_BUS_NAME_FLAG_DO_NOT_QUEUE);
    if (name_reply != 1) {   /* DBus RequestName: 1=PRIMARY_OWNER；非 1 说明已有 panel */
        g_printerr ("ibus-panel-xcb: cannot acquire %s (reply=%u, another panel running?)\n",
                    IBUS_SERVICE_PANEL, (unsigned) name_reply);
        return 1;
    }
    _preload_init ();

    GIOChannel *ch = g_io_channel_unix_new (xcb_get_file_descriptor (_panel.conn));
    g_io_add_watch (ch, G_IO_IN, _on_xcb_io, NULL);
    g_io_channel_unref (ch);
    g_timeout_add (100, _xcb_poll_timeout_cb, NULL);

    g_main_loop_run (loop);
    return 0;
}
