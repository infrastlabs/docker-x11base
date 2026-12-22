/* redwin.c — 创建 override-redirect 红色窗口，验证 get_image 字节序与 scrot 捕获。 */
#include <xcb/xcb.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main (void)
{
    int s;
    xcb_connection_t *c = xcb_connect (NULL, &s);
    if (xcb_connection_has_error (c)) { fprintf (stderr, "connect fail\n"); return 1; }
    const xcb_setup_t *setup = xcb_get_setup (c);
    xcb_screen_t *scr = xcb_setup_roots_iterator (setup).data;
    fprintf (stderr, "redwin: image_byte_order=%d\n",
             setup->image_byte_order);
    xcb_format_iterator_t fi = xcb_setup_pixmap_formats_iterator (setup);
    for (; fi.rem > 0; xcb_format_next (&fi)) {
        fprintf (stderr, "redwin: fmt depth=%d bpp=%d scanline_pad=%d\n",
                 fi.data->depth, fi.data->bits_per_pixel, fi.data->scanline_pad);
    }

    xcb_colormap_t cmap = xcb_generate_id (c);
    xcb_create_colormap (c, XCB_COLORMAP_ALLOC_NONE, cmap, scr->root, scr->root_visual);
    xcb_alloc_color_reply_t *red = xcb_alloc_color_reply (c,
        xcb_alloc_color (c, cmap, 65535, 0, 0), NULL);

    xcb_window_t w = xcb_generate_id (c);
    uint32_t mask = XCB_CW_OVERRIDE_REDIRECT | XCB_CW_BACK_PIXEL;
    uint32_t vals[2] = { 1, red ? red->pixel : 0 };
    xcb_create_window (c, scr->root_depth, w, scr->root,
                       200, 300, 100, 100, 0, XCB_WINDOW_CLASS_INPUT_OUTPUT,
                       scr->root_visual, mask, vals);
    xcb_clear_area (c, 0, w, 0, 0, 100, 100);
    xcb_map_window (c, w);
    xcb_flush (c);
    usleep (300 * 1000);

    fprintf (stderr, "redwin: mapped 100x100+200+300 pixel=0x%x\n", red ? red->pixel : 0);
    /* 读回自身像素，打印原始 16bpp 值 */
    xcb_get_image_reply_t *gi = xcb_get_image_reply (c,
        xcb_get_image (c, XCB_IMAGE_FORMAT_Z_PIXMAP, w, 0, 0, 2, 2, ~0U), NULL);
    if (gi) {
        const uint8_t *d = xcb_get_image_data (gi);
        fprintf (stderr, "redwin: get_image(2x2) bytes=%02x %02x %02x %02x datalen=%d\n",
                 d[0], d[1], d[2], d[3], xcb_get_image_data_length (gi));
        uint16_t v0 = d[0] | ((uint16_t)d[1] << 8);
        uint16_t v1 = d[2] | ((uint16_t)d[3] << 8);
        fprintf (stderr, "redwin: LE16 v0=0x%04x v1=0x%04x (expect red 0xf800)\n", v0, v1);
        uint16_t v0b = ((uint16_t)d[0] << 8) | d[1];
        fprintf (stderr, "redwin: BE16 v0=0x%04x\n", v0b);
        free (gi);
    }
    /* scrot 验证：截 root，报告 (200,300) 区域红像素（由外部脚本检查） */
    sleep (6);
    xcb_disconnect (c);
    return 0;
}
