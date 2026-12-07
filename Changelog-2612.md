# Changelog 2026-12（docker-x11base 逐日变化概要）

> 基于本地 git 历史（`feat/ai-260925`，12-01 起，按 commit 日期逐日）。

## 主题脉络

- ibus 服务端进度盘点 + xfce4 菜单/确认框（12-01）→ armv7 校验 + sysmonitor 路径改装（12-03）→
- 库路径/dbus-glib/librsvg 依赖环根治（12-04）→ geany filebrowser + xfce 库栈 + engrampa 补全（12-05）→
- mousepad 0.4.2 静态构建 + lxappearance 类型表 + pcmanfm 启动器（12-06）→ xfce4/pcmanfm cross 修复 + 512m 硬约束 + scrot 通知 + dconf 调研（12-07）→
- pcmanfm OpenWith 换 GAppInfo + scrot 通知图标真根因收口 + CI 镜像构建根因（12-08）。

> 注：12-02 无独立工作 commit；另有多量 11 月 commit 因 rebase 刷新 commit 日期落在 12-06，逐日主题以 commit message 内 `2612xx` 日期标记为准。

## 逐日概要（2026-12-01 → 12-08）

### 12-01 · ibus 进度 + xfce4 菜单/确认框
- `12011225-ibusC.md` 新建：客户端 A2 完成、服务端 6 项缺口盘点。
- pcmanfm libfm-app-menu-expand.patch：菜单展开改 `on_menu_cache_reload`（原对空 store 空转）。
- xfce4settings-xfconf-free.patch：Apply 确认框+超时回退+失败回滚（内存存旧配置替代 xfconf/Schemes），倒计时 10→20s。

### 12-03 · armv7 校验 + sysmonitor 路径
- `12031550-cross-check02.md` 新建 armv7 校验章（构建时间/失败组件/dbus-arch-deps.h 根因/三架构对比）。
- v-sysmonitor gtop/wnck 改装 native/sysroot `/usr/local`（对齐 startup-notification；gsm link 收敛 `/usr/local/lib`）。

### 12-04 · 库路径与依赖环根治
- dbus-glib 去 TARGETPATH 改 PREFIX=/usr/local（用户拍板「参考其他库装法」）。
- librsvg pixbuf-free 彻底剔除 gdk-pixbuf（v1→v3）+ u-gtk gdk_pixbuf svg-render-cairo——**gdk_pixbuf↔librsvg 环源头断**。
- gtkbuilder-static-types.patch 补 4 类型（engrampa batch-add-files.ui）；v-sysmonitor 消 make 步 undefined（gtop --disable-introspection + wnck 只编库）；v-engrampa 补装 ui/*.ui。

### 12-05 · geany filebrowser + xfce 库栈 + engrampa 补全
- geany-filebrowser-static.patch：filebrowser 静态代理+树默认激活（目录树链入静态二进制）。
- xfce 库栈+libexif 装默认 `/usr/local`（.pc 不再当组件拷进 rootfs）。
- v-engrampa err-console.patch（压缩失败上屏）+ .desktop + libexec 4 项补装；rootfs clear.sh 补 dbus-1/services 软链规则；rootfs Dockerfile apk add tar（修 BusyBox tar 压缩无产出）；v-pcmanfm libfm 补装 archivers.list+terminals.list。

### 12-06 · mousepad 静态构建 + lxappearance 类型表 + pcmanfm 启动器
- **mousepad 0.4.2 静态构建**（归 v-xfce4）：gtksourceview-2.10.5（最后 GTK2 版）+ xfconf-free/defaults/null-guard/open-tabs-reuse/datadir 五 patch；手动链接（autotools LDADD 缺静态依赖）；14.5M 静态。
- **lxappearance rc=1 崩溃修复**：gtkbuilder-static-types.patch 补 9 类型（GtkHandleBox 等，表 44→53）——GtkBuilder 'Invalid object type' 根因。
- **pcmanfm 启动器补全**：libfm_tools 手动编 libfm-pref-apps/lxshortcut（EXTRA_PROGRAMS 默认不编根因），13.3M 静态。
- v-geany geany-defer-newdoc.patch（窗口可见 771→414ms）；xfce4 cross 走查三处修复；mousepad/thunar/ristretto cross 安装路径分离+架构混串修复。

### 12-07 · xfce4/pcmanfm cross 修复 + 512m 硬约束 + scrot 通知 + dconf 调研
- **xfce4 构建修复**（261206 调整致无二进制）：thunar/ristretto/mousepad DEST 恢复 native + xfce_lib 兜底递归 .a/.pc（garcon-gtk2-1.a 缺）+ gsv 数据 sysroot→native。
- **pcmanfm libfm_tools 交叉链接修复**：`$SYS` 加 `-L$L/lib`（librsvg/croco 在 sysroot `/usr/local/lib`）+ 去链接 `2>/dev/null`（ld 错误可见）。
- **GtkBuilder 静态类型表 53→170**：一把梭正则补 153 项但丢 GtkToolButton（走 `g_type_register_static_simple`）；重做基于 gtktypefuncs.c 权威全集 + dlopen 运行时探针过滤（156 Gtk + 14 atk），二次校对 0 缺失。
- AGENTS.md 最高优先级硬约束：非编译用途调试/验证容器启动必须 `--memory=512m --memory-swap=512m`。
- **scrot 截图通知集成**（libnotify 0.8.9 进程内）：成功/失败通知 + `app_icon=camera-photo` + urgency 分级 + 静默降级；build.sh b_deps 建 libnotify + 应用 patch。配套 **dunst 配置调研**：图标走 `icon_path` 目录列表（关递归），不搜 `/etc/dunst/`，部署由用户 `~/.config/dunst/dunstrc`。
- **GSettings/dconf/keyfile 机制调研**：mousepad 0.4.2 默认 keyfile 后端（无需 dconf daemon）+ override 文件 + 默认值仅首次读取生效。

### 12-08 · pcmanfm OpenWith 换 GAppInfo + scrot 通知图标真根因
- **pcmanfm OpenWith: menu-cache → GAppInfo**（`12080935` 一章）：`fm-app-menu-view.c` 重写 GAppInfo 后端 + `chooser-dlg` 改 `g_app_info_get_all`；`libfm-menu-cache-stub.patch` 条件编译+stub；拆旧依赖（删 menu-cache-menudir/lxmenu-data/libfm-app-menu-expand）；干净环境重编通过。
- **CI 根因**：pcmanfm `fatal error 'libfm/fm-gtk.h'` → libfm 安装补建 `/usr/local/include/libfm→libfm-1.0` 软链。
- **scrot 通知无图标真根因**（`11291300` 三/四章）：三次订正后定案——原版发 `image-path` **相对路径** + dunst 由 D-Bus 服务激活（cwd=`/`）→ 加载失败 → 纯文本无图标。修复：patch 去 `image-path`，用户已确认见图标；四章补证据图方法论 + 排查掉过的坑 9 条。
- 杂项：rootfs 清 `pcmanfm/exif/xfce`；`buildx.sh` 开关（DUNST/COMPILE_XFCE4/DBUS/XFCE4）；`usr-local-static-dir.txt` 加 thunar。
