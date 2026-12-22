/* xt.c — XTEST 模拟输入（鼠标/键盘）用于验证托盘点击弹菜单。
 * 用法: xt click <x> <y> <button>    (button: 1=左 3=右)
 *       xt key <keysym> [down|up]   (keysym 十六进制，如 0xff0d=Return 0xff1b=Escape)
 */
#include <xcb/xcb.h>
#include <xcb/xtest.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <stdlib.h>

static xcb_keycode_t
_find_keycode (xcb_connection_t *c, uint32_t keysym)
{
    const xcb_setup_t *s = xcb_get_setup (c);
    xcb_get_keyboard_mapping_reply_t *r = xcb_get_keyboard_mapping_reply (c,
        xcb_get_keyboard_mapping (c, s->min_keycode,
                                  s->max_keycode - s->min_keycode + 1), NULL);
    if (r == NULL)
        return 0;
    uint8_t per = r->keysyms_per_keycode;
    uint32_t *ks = xcb_get_keyboard_mapping_keysyms (r);
    int n = (s->max_keycode - s->min_keycode + 1) * per;
    xcb_keycode_t found = 0;
    for (int i = 0; i < n; i++) {
        if (ks[i] == keysym) {
            found = (xcb_keycode_t) (s->min_keycode + i / per);
            break;
        }
    }
    free (r);
    return found;
}

int
main (int argc, char **argv)
{
    if (argc < 3) {
        fprintf (stderr, "usage: xt click x y button | xt key keysym [down|up]\n");
        return 2;
    }
    xcb_connection_t *c = xcb_connect (NULL, NULL);
    if (xcb_connection_has_error (c)) {
        fprintf (stderr, "xt: cannot connect X\n");
        return 1;
    }
    const xcb_setup_t *s = xcb_get_setup (c);
    xcb_screen_t *scr = xcb_setup_roots_iterator (s).data;

    if (strcmp (argv[1], "move") == 0 && argc >= 4) {
        int x = atoi (argv[2]), y = atoi (argv[3]);
        xcb_test_fake_input (c, XCB_MOTION_NOTIFY, 0, XCB_CURRENT_TIME,
                             scr->root, x, y, 0);
        xcb_flush (c);
        usleep (80000);
    } else if (strcmp (argv[1], "click") == 0 && argc >= 5) {
        int x = atoi (argv[2]), y = atoi (argv[3]), btn = atoi (argv[4]);
        xcb_test_fake_input (c, XCB_MOTION_NOTIFY, 0, XCB_CURRENT_TIME,
                             scr->root, x, y, 0);
        xcb_flush (c);
        usleep (60000);
        xcb_test_fake_input (c, XCB_BUTTON_PRESS, btn, XCB_CURRENT_TIME,
                             0, 0, 0, 0);
        xcb_flush (c);
        usleep (60000);
        xcb_test_fake_input (c, XCB_BUTTON_RELEASE, btn, XCB_CURRENT_TIME,
                             0, 0, 0, 0);
        xcb_flush (c);
    } else if (strcmp (argv[1], "key") == 0) {
        uint32_t ks = (uint32_t) strtoul (argv[2], NULL, 0);
        xcb_keycode_t kc = _find_keycode (c, ks);
        fprintf (stderr, "xt: keysym=0x%x kc=%d\n", ks, (int) kc);
        if (kc == 0) {
            fprintf (stderr, "xt: keysym 0x%x not found\n", ks);
            xcb_disconnect (c);
            return 1;
        }
        int only_down = (argc >= 4 && strcmp (argv[3], "down") == 0);
        int only_up   = (argc >= 4 && strcmp (argv[3], "up") == 0);
        if (!only_up) {
            xcb_test_fake_input (c, XCB_KEY_PRESS, kc, XCB_CURRENT_TIME,
                                 0, 0, 0, 0);
            xcb_flush (c);
            usleep (60000);
        }
        if (!only_down) {
            xcb_test_fake_input (c, XCB_KEY_RELEASE, kc, XCB_CURRENT_TIME,
                                 0, 0, 0, 0);
            xcb_flush (c);
        }
    } else {
        fprintf (stderr, "xt: bad args\n");
        xcb_disconnect (c);
        return 2;
    }
    free (xcb_get_input_focus_reply (c, xcb_get_input_focus (c), NULL));
    xcb_disconnect (c);
    return 0;
}
