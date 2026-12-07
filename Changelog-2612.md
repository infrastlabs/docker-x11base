# Changelog 2026-12（docker-x11base 逐日变化概要）

> 基于本地 git 历史（`feat/ai-260925`，12-01 起，按 commit 日期逐日）。

## 主题脉络

- ibus 服务端进度盘点 + xfce4 菜单/确认框（12-01）→ armv7 校验 + sysmonitor 路径改装（12-03）→
- 库路径/dbus-glib/librsvg 依赖环根治（12-04）→ geany filebrowser + xfce 库栈 + engrampa 补全（12-05）→
- mousepad 0.4.2 静态构建 + lxappearance 类型表 + pcmanfm 启动器（12-06）→ xfce4/pcmanfm cross 修复 + 512m 硬约束 + scrot 通知 + dconf 调研（12-07）→
- pcmanfm OpenWith 换 GAppInfo + scrot 通知图标真根因收口 + CI 镜像构建根因（12-08）→
- engrampa-server 去除 + 交叉构建补漏 + thunar 入口/图标治理 + bulk-rename 独立程序 + pcmanfm uca 重做 + ibus cross/A2 收口（12-09→12-17）→
- ibus memconf 落盘/内建、CI 链接修复、rime 数据与 setup 修复、x-dbus 重构、uca 图标选择框优化、bulkrename 收尾（12-18→12-19）→
- ibus 无 GTK xcb panel（P0–P3）、librime marisa 对齐修复、memconf 内嵌 daemon 落地、bulkrename 图标与文档收口（12-20）。

> 注：12-02 无独立工作 commit；另有多量 11 月 commit 因 rebase 刷新 commit 日期落在 12-06，逐日主题以 commit message 内 `2612xx` 日期标记为准。

## 逐日概要（2026-12-01 → 12-20）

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

### 12-09 · engrampa-server 去除 + 构建清理
- `v-engrampa`：停编/停装 engrampa-server（14M 静态纯负担，无消费者）。
- 构建链路清理：`common.sh` 去 `CONSOLE_LOG` 分支；`NOCACHE`→`BUILDDATE`；Dockerfile merge 阶段去 `/tmp/NOCACHE`/temp1 冗余拷贝；rootfs clear.sh 日志固定 `.report/_upx.log`。
- `docs/2026/README.md` 章节表补全 11 月 4 篇 + 12 月分组。

### 12-10 · armv7/arm64 构建补漏 + 组件数据/链接修复
- armv7 报告判定修 ELF32（`em32`）；tint2 交叉回归：SVG→PNG 改 cairo、静态链 `--start-group`、toolchain 补 strip。
- arm64 链接/安装补漏：xlunch/fluxbox 补 `-ljpeg`；xfce_lib 加 `xx_la_fix` 与伴生库 `XFCE_LIB_EXTRAS` 校验；libfm 从源头不编 noinst 测试程序；geany 顶层 `install-data` 补 share 数据；tigervnc build 拆 `b_deps`/`oneBuild`。
- rootfs clear.sh 清空目录；lxde zfile 去 lxtask；docs 记录 tint2 rsvg 回归、libfm tests、arm64 报告实查。

### 12-11 · thunar 入口补全 + pcmanfm 初版 uca/bulk-rename
- thunar 入口/运行时补全：xfce4settings desktop、thunar-settings 脚本、Thunar/folder-handler/bulk-rename 三 desktop + ThunarBulkRename 脚本大写修、D-Bus service、exo-open、sbr 静态插件（thunar-static-sbr.patch）。
- fluxbox 静态链补 `-ljpeg`（imlib2 loader_jpeg）；pcmanfm 初版 `uca.xml` 自定义动作 + `--bulk-rename` 接入（后续 12-17 整体撤回）。
- 新建 `12111830-bulk-rename-standalone.md`：thunar bulk-rename 剥离独立程序复杂度分析。

### 12-12 · thunar 图标尺寸/NETWORK 治理 + 文档整理
- thunar 图标偏大 backport `GTK_ICON_LOOKUP_FORCE_SIZE`；工具栏/bulk-rename/侧栏图标 24px→16px 统一。
- thunar 侧栏 NETWORK 整块去掉、USB/CDROM 屏蔽（removable 早返）。
- rootfs clear.sh 删空目录；docs 12080935 记录图标 A/B、侧栏不一致与验证方法。

### 12-13 · bulk-rename 工具栏改造
- thunar bulk-rename 工具栏 `GtkToolbar` → `GtkHBox` + 普通 `GtkButton`（14px 图标、relief=NONE、20×20、图标式 tooltip）。
- docs 12080935 4.5 记录工具栏尺寸调整。

### 12-14 · 发布源回退
- `distros/buildx.sh`：hkccr tag 达 100 上限推送失败，发布源回退阿里云 `$REPO`（缓存镜像名同步调整）。

### 12-15 · gsm CPU 分析与第一批优化
- `gnome-system-monitor` 高 CPU 根因定位（默认 Resources 页 100ms/10fps 全量重绘 + proc 读/wnck 往返）；代码级优化落地 `gsm-cpu-opt.patch`（隐藏列跳过 maps/wnck、图 1fps、expose 只 blit、wchan 跳过）。
- 配置默认值改大（graph 1s→5s、update 3s→10s、disks 5s→10s）；keyfile 指定 interval 被清根因实测。
- docs 12151935 新增 gsm 分析章；build.sh 接入 patch。

### 12-16 · gsm 进程表深度优化 + 屏幕配置持久化
- gsm 进程表三项优化：`GtkTreeModelSort` 排序修复、手读 `/proc/<pid>/stat` 合并读替代 libgtop 多次读、缓存 uid/静态列 + 批量排序（排序场景 CPU 3.3%→1.67%）；x64 实跑收口。
- `xfce4settings` 屏幕配置持久化：patch 写 `~/.config/xfce4/display.conf`（全字段）+ `display-restore` 脚本（单屏/多屏部分接回退策略）+ build.sh 安装；docs 12151935 二章 2.1。
- rootfs zfile 恢复 lxtask；rootfs-v3 buildx 入口调整。

### 12-17 · bulk-rename 剥离为独立程序（v-bulkrename）
- 新增 `v-bulkrename` 组件：Thunar-1.6.18 + 6 个 thunar 补丁 + `bulk-rename-standalone.patch`（去 launcher/application/icon-factory、thunarx 静态化、sbr 枚举）；compat 层自实现 ThunarFile/监控/图标渲染/属性框/exo 绑定/多语言。
- 静态链补 `-lexif`（date renamer EXIF）、装 61 语言 `Thunar.mo` + 60 语言 `bulk-rename.desktop`；Dockerfile 新增 bulkrename stage。
- 撤回 pcmanfm 12-11 的 uca/bulk-rename 五文件与 build.sh 接入（改独立程序承担）；docs 12111830 bulk-rename 文档章节重构。

### 12-18 · pcmanfm 内置 uca + ibus cross/A2 收口
- `pcmanfm-uca.patch` 重做内置自定义动作：uca-model/menu/chooser/editor/icon-chooser、默认 uca.xml、**po-uca 61 语言**；图标按钮 alignment 修铺满、图标选择框重写（懒加载缓存，旧 20–30s 卡顿 → <1s）、分类下拉+搜索。
- pcmanfm 停编 `libfm_tools`（libfm-pref-apps/lxshortcut ~28MB 实际不用）；bulkrename `b_deps` 并行（libexif + Thunar）+ cross 支持。
- v-ibus cross 全链收口（arm64 libgcc_s.a/Vala 裁剪/手工直链/`--enable-memconf`）；`u-gtk` A2 接入（libgtk 合并 im 模块 + `a2prep`/`ibus_tree` 方案 B2）；docs 12011225 记录版本/RSS 与 A2 问答。

### 12-19 · ibus 修复/结构整改 + uca 图标框二次优化 + bulkrename 收尾
- ibus：A2 建树 CI 失败修复（apk 锁/armv7 宿主头文件/arm64 链接）；干净环境 full 修 `apk_add_retry`/icu/gflags/libnotify 桩；build.sh 结构整改、`panel.xml` 组件、rime 数据部署、`ibus-setup` 崩溃与 memconf 落盘修；x-dbus 重构 `app_`/`lib_` 版本化。
- pcmanfm uca 图标选择框二次优化：自写 renderer 懒加载+LRU、图标统一 42px、文本定宽、重建 liststore 替 refilter（切 All Icons 4s→0.37s）、修切分类 GTK 断言。
- bulkrename 目录改名与退出/告警修复；ibusC/相关问答文档落档（含 geany 插件问答）。

### 12-20 · ibus 无 GTK xcb panel + memconf 内嵌 daemon + 文档收口
- ibus panel 方案 C P0–P3：`ibus-panel-xcb.c` 无 GTK 候选窗/系统托盘 XEmbed 动态图标/rofi 托盘菜单/翻页 hover，rofi Solarized 配色，RSS 8.8MB；gtk2 版留 fallback。
- `librime` #1282 marisa 对齐修复（候选文本全 `*` → 正常）；ibus memconf 方案 A 内嵌 daemon 落地（少 1 进程、RSS 省 2.7MB、ValueChanged/落盘保留）。
- bulkrename 窗口图标按 desktop 名 `thunar-bulk-rename` 从系统主题查找；ibusC 文档拆分改名（compile/panel）+ README 索引同步。

### 12-21 · ibus panel 功能补齐 + 多语言/gettext + rime 通知/plum
- panel 补齐 #1/#2/#3/#5（CandidateClicked 上屏/属性菜单/关于首选项重启/tray owner 重建）+ 首启托盘缺失与部署卡 reload 修复 + 默认键盘蓝图标。
- 多语言 en_US/zh_CN 改标准 gettext + `ibus.mo`（15 条）；候选窗细节（外边框/8 汉字宽/竖向高度回退/rofi no-imdkit/librime 键位）。
- rime 通知放开（libnotify→dunst）+ rime plum 集成（vendor legacy + 静态 Git 调研）。

### 12-22 · ibus panel 托盘修复 + 保守自动选中 rime + 调试工具入库
- 托盘菜单超宽/滚动条修复（改回 north west + width 10em=190px + scrollbar:false，1024/1680 完整不越界）+ 托盘健壮性加固（XEMBED/owner 清理/autohide/菜单边界/root 尺寸/防双 panel）。
- panel 内存优化（a1：-Os + --gc-sections；UPX 恢复）+ preload 后保守自动选中 rime（仅启动首次+当前默认才 set_global_engine，托盘变 rime 图标）。
- 调试工具入库（`test_tools` 20 个 .c + build.sh）+ pasystray 通知图标/tooltip 修复 + bulkrename 图标反复后整体 revert。

### 12-24 · ibus panel 实跑反馈处理04（CapsLock 大写/删除 + fluxbox 托盘循环 + 菜单智能位置）
- CapsLock 大写直出/删除失效：`default.yaml` 缺 `Caps_Lock` 绑定 → librime `ProcessCapsLock` 不执行（大写落拼音组词、preedit 卡死 BackSpace 失效）；`rime_data` 注入 `Caps_Lock: clear`；大写靠 `good_old_caps_lock: false`（'a'+LockMask→toupper→'A'），`build.sh` 显式注入防被设 true 反转小写（4.1）。
- fluxbox 托盘图标反复显示/隐藏：systray dock 后 unmap 重排被 `UNMAP_NOTIFY` 误判 → 64 次/s destroy+重建循环（图标跳、Xvnc 64%/fluxbox 28% CPU）；`UNMAP/REPARENT` 400ms 去抖 → re-dock 382→1、panel CPU 9.9%→0%、tray_win 稳定（4.2）。
- 托盘菜单智能位置：参考 clipit/pasystray GTK `gtk_status_icon_position_menu` 自动 clamp，右不够→east、下不够→south；fluxbox 右下角托盘→south east（左上），修此前往右下弹不可见（4.3）。
