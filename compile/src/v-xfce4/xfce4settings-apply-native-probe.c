/*
 * xfce4settings-apply-native-probe.c —— xfce4-display-settings 调试探针（留存）
 *
 * 用途：复刻 xfce_randr_apply_native() 的 XRandR 调用（XRRSetCrtcConfig），
 *       验证"改分辨率点 Apply 不生效"根因——apply_native 缺 XRRSetScreenSize
 *       （Xvnc 改分辨率须先设 screen 尺寸，2026-11-30 确凿）。
 *       依据：docs/2026/11280955-cross-check01.md 三章 1.1（订正）。
 *
 * 逻辑：完整复刻 xrandr apply() 三步骤（xrandr-1.5.4/xrandr.c L1720-1755）：
 *   1. crtc_disable：XRRSetCrtcConfig(mode=None, outputs=NULL, 0)
 *   2. screen_apply：XRRSetScreenSize(新尺寸)
 *   3. crtc_apply：  XRRSetCrtcConfig(mode=新mode, &out_id, 1)
 *
 * 编译（builder-g224 静态，musl；hdmi 为 glibc 需静态才能跑）：
 *   gcc -static xfce4settings-apply-native-probe.c -o /tmp/xds-c \
 *     -Wl,--start-group -lX11 -lXrandr -lxcb -lXext -lXrender -lXau -lXdmcp -Wl,--end-group
 *   注意：hdmi 旧 libXrandr 无 XRRGetModeInfo/XRRGetScreenSize 符号，故不调用；
 *         用 res->modes[] 遍历找 mode + DisplayWidth/DisplayHeight 读回 screen。
 *
 * 调试（hdmi 容器 :1，headless live 桌面；Xvnc 需 -ac 免访问控制）：
 *   DISPLAY=:1 /tmp/xds-c
 *   先 `xrandr | grep current` 记原分辨率；跑后 `xrandr | grep current` 看变化。
 *   注意：会改 :1 分辨率（验证 XRRSetScreenSize 生效），
 *         用完 `xrandr --output VNC-0 --mode <原分辨率>` 还原。
 */
#include <X11/Xlib.h>
#include <X11/extensions/Xrandr.h>
#include <stdio.h>

/* 决定性验证：完整复刻 xrandr 三步骤
 * 1. crtc_disable: XRRSetCrtcConfig(mode=None)
 * 2. screen_apply: XRRSetScreenSize(新尺寸)
 * 3. crtc_apply:   XRRSetCrtcConfig(mode=新mode)
 */
int main(int argc, char **argv) {
    Display *d = XOpenDisplay(NULL);
    if (!d) { printf("XOpenDisplay FAIL\n"); return 1; }
    Window root = DefaultRootWindow(d);
    XRRScreenResources *res = XRRGetScreenResourcesCurrent(d, root);
    if (!res) { printf("GetScreenResources FAIL\n"); return 1; }

    int w0, h0; w0 = DisplayWidth(d, 0); h0 = DisplayHeight(d, 0);
    printf("screen before: %dx%d\n", w0, h0);

    for (int n = 0; n < res->noutput; n++) {
        RROutput out_id = res->outputs[n];
        XRROutputInfo *oi = XRRGetOutputInfo(d, res, out_id);
        if (!oi || oi->connection != RR_Connected) { if (oi) XRRFreeOutputInfo(oi); continue; }
        RRCrtc crtc = oi->crtc;
        XRRCrtcInfo *ci = XRRGetCrtcInfo(d, res, crtc);
        if (!ci) { XRRFreeOutputInfo(oi); continue; }
        RRMode newmode = None;
        for (int m = 0; m < res->nmode; m++)
            if (res->modes[m].width == 1024 && res->modes[m].height == 768)
                newmode = res->modes[m].id;
        printf("out=%u crtc=%u cur_mode=%lu newmode=%lu rot=%u\n",
               (unsigned)out_id, (unsigned)crtc, (unsigned long)ci->mode, (unsigned long)newmode, (unsigned)ci->rotation);
        /* 1. 禁用 crtc（xrandr crtc_disable: outputs=NULL, noutput=0） */
        Status s1 = XRRSetCrtcConfig(d, res, crtc, CurrentTime, 0, 0, None, RR_Rotate_0, NULL, 0);
        printf("  1.disable st=%d\n", s1);
        /* 2. screen 尺寸（mm 用当前值，xrandr screen_apply 同款） */
        XRRSetScreenSize(d, root, 1024, 768, DisplayWidthMM(d, 0), DisplayHeightMM(d, 0));
        printf("  2.XRRSetScreenSize done\n");
        /* 3. 启用 crtc 新 mode */
        Status s3 = XRRSetCrtcConfig(d, res, crtc, CurrentTime, 0, 0, newmode, ci->rotation, &out_id, 1);
        printf("  3.enable st=%d\n", s3);
        XFlush(d);
        int w1, h1; w1 = DisplayWidth(d, 0); h1 = DisplayHeight(d, 0);
        printf("  screen after: %dx%d\n", w1, h1);
        XRRFreeCrtcInfo(ci);
        XRRFreeOutputInfo(oi);
    }
    printf("DONE\n");
    return 0;
}
