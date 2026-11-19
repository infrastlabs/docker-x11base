# Changelog 2026-11（docker-x11base 逐日变化概要）

> 基于本地 git 历史（`feat/ai-260925`，11-04 起约 251 commit，按 commit 日期逐日）。

## 主题脉络

- 组件版本选型（11-05）→ 各组件静态构建收口（11-07～11-15：doExec 重构、gitclone 缓存、svg 库层根治）→ 
- 构建基建/CI（11-09/11-13）→ D-Bus 桌面会话/通知（11-17）→ 文档收口+版本对齐+安全守则（11-19）→ 
- 中文本地化+版本升级大日（11-20～11-23）→ 文档拆分收口（11-24）→ 交叉编译改造（11-25）→ 
- 方案A/B 落地+CI 验证（11-26～11-27）→ native 补装+交叉假失败清扫（11-28）→ 
- xlunch 修复+通知/标注调研（11-29）→ 产物分析报告体系+xfconf-free 收口+交叉/UPX 适配（11-30）。

> 注：另有少量 commit 带旧 author 日期（02-04 等，属 rebase 历史），但 commit 日期均在 11-04 后，为本次分支工作的一部分；逐日主题以 commit 内容为准。


## 逐日概要（2026-11-04 → 11-30）

### 11-04 · 起步
- `AGENTS.md` 新建（项目信息 + 静态构建避坑手册：oneBuild 吞错 / LDFLAGS 勿覆盖 / --start-group / gdk-pixbuf 图标坑等）。
- lxtask 文档复核：github 源已通、硬阻塞解除、0.1.12 静态 35.9M 成功，订正 7 处。

### 11-05 · 组件铺开 + 版本选型
- 新建大量文档：engrampa（libtool `--start-group` 根因）、geany 1.34.0、pavucontrol（GTK2 最后版 3.0）、feh/xlunch imlib2 loader、pcmanfm 新库（Greybird+Papirus）、v-oth 重命名。
- `vers.txt` 大补：geany/engrampa/scrot/gsysmonitor/dbus 1.12.26/dbus-glib 0.112/pasystray 0.8.2/xbindkeys 1.8.7/xrandr 1.5.4/hsetroot 1.0.5/gpicview 0.2.5。
- `compile/src/Dockerfile`：接入 geany/pavucontrol/xbindkeys/xrandr + 新增 xfce4 stage + 补 10 无 stage 组件入口 + 镜像更名 gtk224→gtk224-2。

### 11-06 · ibus 开工
- ibus/ibus-rime 静态构建调试记录（impl02）新建，ibus01 拆出（ch1+ch2）。

### 11-07 · ibus 栈 + 无 GTK 组件
- `v-ibus/build.sh` 新建：ibus 栈静态构建；panel 源 + ibus main.c 补丁（方案B候选窗/A2 im 模块）；ibus-setup C 重写；panel 托盘菜单（当前引擎/切换/退出）。
- 新增静态构建：rofi 2.0.0、dunst 1.13.2、gpicview 0.2.5、hsetroot 1.0.5、xbindkeys 1.8.7。

### 11-08 · GTK2 库改造 + xfce4
- `u-gtk.md` GTK2 库静态改造总结（图标/主题/免环境变量/中文/xim/ibus）。
- xfce4：thunar 双修复（D-Bus 单实例改名 + UCA 静态内链）；ristretto/display-settings 免 xfconf patch；gsm 磁盘 tab 卡顿（VolumeMonitor 枚举）patch。
- engrampa 去 multiple-definition（main.c 重复定义 patch）；pavucontrol glade expand + 中文 locale。

### 11-09 · CI 基建
- `buildx.sh` 补齐 17 stage 的 `COMPILE_*=no` 开关（默认不建）；`Dockerfile.builder.gtk224` 烘焙 gtkmm 栈+ICU；`ensure_gtk_libs`（判 patch hash 自动重编 .a）；README/syncer 镜像更名 gtk224→gtk224-2。

### 11-10 · gtkmm 容器
- `Dockerfile.builder.gtkmm224` 新建（gtkmm 基准）；u-gtkmm pangomm 头路径修复（自编库头不在标准位）；容器备份（obox 删、awe 留）。

### 11-11 · doExec 重构 + u-gtk 修复
- `common.sh` 新增 doExec 公共执行包装（分层日志/白名单回显/错误码）；`oneBuild` 吞错修复（mktemp 捕获真实退出码，弃 `|tee` 假绿）。
- u-gtk 三类错误修（并行→串行、--disable-shared、只建库目标）+ gdkenumtypes.h 生成修复；pixbuf theme engine 转 patch（弃 ar 魔改）。

### 11-12 · CI fresh 修复
- u-gtk gdk/x11 子库缺失 + BUILT_SOURCES 生成修复；oneBuild 复用 doExec；Dockerfile 拆 basemm。

### 11-13 · 峰值：缓存机制 + doExec 全适配
- `common.sh` 新增 `gitclone`（GITCACHE>tar.gz 快照>网络，解决 CI gitee/github 抖动）；`down_catfile` 接 tarsrc 缓存。
- doExec 适配 17 个 build.sh（b_deps/full 调入口、DOEXEC_CALLER、并行组 doExec_mark/check）。
- u-gtk `-Dbuiltin_loaders=png,jpeg,svg`（svg loader 生效根因）；w-tint2 librsvg `.pc` Requires 补全 + xcbutil m4 submodule 修复；空组件 stage 加 `test -x` 硬断言。
- 大量文档拆分（ci-builder-gtk-app 等）。

### 11-14 · git clone 替换 + svg 库层根治
- 约 18 个 build.sh `git clone`→`gitclone` 全量替换；gitclone 打 tar.gz 快照缓存 + cachesrc 日志。
- gdk_pixbuf svg loader **库层根治**（方案A：io.c 导出 init_builtin + get_type 调用 + build.sh 内联 python）；lxtask 去 `-u`；pcmanfm/libfm 补 loader 依赖；engrampa GSettings schema patch；AGENTS.md 3.1 文件中转规则。

### 11-15 · 组件源头消错 + 注入库
- v-pcmanfm/libfm 源头消错（跳过非核心工具/共享模块、补头/.pc、--disable-shared 消 .so）；w-xlunch imlib2 注入版覆盖 `/usr/local/lib/libImlib2.a`（5 个 w-xxx 裸链取注入库）；w-tint2 librsvg -ljpeg + .la 修元数据；x-rofi 4 处修复；v-geany/v-engrampa 链接修复；README 真机验证表新建。

### 11-16 · 版本漂移根因 + 多版本支持
- pulseaudio `git-version-gen failed` 根因（.tarball-version）；pasystray/pavucontrol static-link 根因（硬编码 pulsecommon 版本→动态 PULSECOMMON + 覆盖程序专属 LINK）；x-dropbear 多版本支持（2024.86/2026.94）+ libcrypt whole-archive 前置；u-gtkmm GTKMM_LIBS 修；rootfs 组装段打开 10 COPY。

### 11-17 · D-Bus 桌面会话 + 通知
- `rootfs/src/entry.sh` 方案A 落地（拉起 D-Bus 会话总线 + export `DBUS_SESSION_BUS_ADDRESS`）；x-dbus `dbus_send()`、x-dunst `notify_send()` + notify-send.c 新建；v-pasystray libnotify 静态化；v-sysmonitor gsm-tab-order.patch；11170850-selected-app-use.md 新建。

### 11-18 · 收尾修复
- v-pasystray libnotify 下载改 down_catfile（tarsrc 缓存）；v-sysmonitor gsm-exit-crash/gconf-keyfile/column-persist 三 patch；v-xfce4 make 只编 .o 不触发 CCLD（libtool .la 缺失）。

### 11-19 · 文档收口 + 安全章节 + 版本对齐
- dbus-launch 静态化（dbus_launch() + full-launch + 去 --disable-x11-autolaunch）；AGENTS.md 新增**四章安全守则** + swap 订正；README 状态勾上色 + **真机验证表版本列**（对齐 compile/tarsrc）；ibus01 零章设计/关系链梳理 + panel 官方 Python 标记；ibus02 3.1/3.2/3.3 大重构（fcitx 细化/跨发行版可用性/结论汇合）。

### 11-20 · 中文本地化落地 + 默认会话
- 六组件中文 `.mo` 自足：lxtask/pcmanfm/engrampa/gpicview/gsm/xfce4-settings 改 `localedir=$TARGETPATH/share/locale` + msgfmt 装 `.mo`（thunar 大写 domain `Thunar.mo` 双输出；产物自足可迁移，无 XDG 环境可用）。
- v-pasystray `pasystray-no-icon-tooltip.patch`（修 `--no-icon-tooltip` 上游 no-op——G_OPTION_ARG_NONE 无法置 default-TRUE 变量）；rfs/entry.sh + dcp 默认 `START_SESSION=openbox-session`。

### 11-21 · ibus 接入矩阵评估
- ibusB 五章总结篇（2026-11-21）：静态/动态 ibus 服务 × 动/静态应用接入矩阵——A2 标准路径 vs XIM 转接，`ibus:xim` 回退列表消「未 A2 静默降级 simple」风险；建议先 XIM 顶上、按待办闭环 A2 后切标准配置。

### 11-22 · gpicview 修复 + 发行版调整
- v-gpicview 手装段补 `pref-dlg.ui`（GtkBuilder 运行时加载，漏装点 Preferences 崩）；11170850 4.1 根因落档。
- ibusB 五章 1.1：librime-data-wubi 在 Alpine 无包的安装方案（plum/跨发行版拷 schema）。
- dist/alpine/ubt/opsuse + dist/oth/debian 补 ibus/notes；rfs/xconf.sh core 加 dbus/ibus；rfs dockeffile 换 infrasync v2025 alpine-3.12。

### 11-23 · 版本升级大日（GTK2 最后版全线对齐）
- **版本升级**：thunar 1.6.3→1.6.18、tint2 16.1→16.7、rofi 2.0.0→2.1.1（开 imdkit/xim，自建 xcb-imdkit 静态库）、imlib2 1.7.4→1.12.7 + xlunch v4.7.5→v5.10.6 + feh→3.13.1 + hsetroot→1.1.0 + scrot 重链、geany 1.34.0→1.37.1、gpicview 0.2.5→0.3.1、dbus 1.12.26→1.16.4（方案C Meson，多版本构建）、pcmanfm 1.3.1→1.4.0 + libfm 1.4.1 + menu-cache 1.1.1、lxtask 改 0.1.12 tag。
- imlib2 1.12.7 适配：loader_svg.c 改写 2.40 兼容 + loaders.c 锚点迁移 + `-Dloader=png_loader` 重命名 + 补编 ldrs_util.c/exif.c；feh/hsetroot 需删 tarsrc-git 缓存强制网络 clone tag。
- pcmanfm 右键菜单/OpenWith 修复：menu-cached 静态链 + 菜单数据 + `menu-cache-menudir.patch`（MENU_CONFIG_DIR env 优先）+ OpenWith 对话框截图验证。
- tarsrc 落仓（compile/tarsrc 源码包 + _cache_repo 快照）；README 真机验证表版本列对齐；gsm/pavucontrol 最新 GTK2 版评估。

### 11-24 · 文档拆分收口
- `11170850-selected-app-use.md` 一章 1-3 节（gsm/dbus-dunst/pasystray）拆出至 `11170851-selected-app-modifyA.md`（保留标题序号+去向/来源块引用+3/4级章节表）；三级标题补齐日期；章节表两层/表随正文修正。
- rfs/dockerfile link usr/share/applications + fix/drop；cpl/dockerfile xfce4 full；gitac buildx compile/gtkmm224。

### 11-25 · 交叉编译改造启动
- README 真机验证表加 clipit 行（44ece608 11-25 10:42，版本标最新）。
- 交叉编译方案一：剩余组件交叉适配（二章 4，11-25 15:20）；方案二进展、方案三落地、方案一收尾（二章 2-3）。
- xdpyprobe 交叉缺 X11：修复+依赖清单（三章 1，11-25 19:01）；GTK2 应用交叉失败：烤基础镜像方案（三章 2，11-25 21:49）。

### 11-26 · 排错日志获取 + 方案A 落地
- 排错日志获取优化（三章 3.4）：A+B 组合——b_deps 直通 stdout + 末尾验产物 + .logs 随镜像留存。
- `u-gtk/analyze.sh` 新增：单架构静态产物分析报告（关键产物 + archcheck + .a 清单 + 失败定位 + CONCLUSION）。
- `Dockerfile.builder.gtk224.xx` 方案A 落地：RUN 包子 shell（失败也 exit 0、镜像无条件建成）+ 末尾 analyze 循环写 `/report/u-gtk-$tag.txt` + 并行 intermediate 清理加成功门。
- `build-local.sh`/`buildx.sh` 外层读 `/report/u-gtk-*.txt` 判成败；修正 ARCHS 赋值作用域（sed 提到子 shell 外）。

### 11-27 · 方案B 公共库统一装 + CI 全量验证 + arm64 双失败修复
- 方案B 实施：`u-gtk/build.sh` b_deps 尾部 xx-apk 统一装公共库（44 包），16 组件 build.sh 移除公共库；apk 基础库梳理（公共 58 / 单次 30）。
- 三架构验证：lxtask/gpicview/lxappearance/pcmanfm/geany 全 xx-verify pass。
- CI 全量重跑（run 1057，success）：amd64 全组件产出。
- arm64 双失败修复：x-rofi 换 automake 1.16 config.sub；v-engrampa 补 `xx-apk add musl`。

### 11-28 · 方案B native 补装 + arm64 TARGETPATH 修复 + 交叉假失败清扫
- 方案B native 补装公共库：u-gtk（openssl/lzo/libxkbcommon）、u-misc tinc、x-xrdp openssl、x-x11vnc amd64 静态、rofi libxkbcommon。
- arm64 交叉产物装最终 TARGETPATH（问题③拍板A）：x-dbus / v-pcmanfm / x-pulseaudio（去 DESTDIR）。
- 交叉假失败清扫：v-engrampa gschema native 编译、v-pasystray `-lnotify`、suckless tic、w-xlunch imlib2 heredoc、v-clipit libXtst 复用。
- 文档：第四章 4 节三架构分析清单；新建 `11280955-cross-check01.md` 交叉核对清单；AGENTS.md 三章 0 节硬性规则（表达清晰禁过度思考）。

### 11-29 · xlunch 退出码 69 修复 + scrot 通知/标注调研
- xlunch 退出码 69（LOCALEERROR）：rootfs res 段拷 libx11-data locale + dejavu 字体（4.3.9 根因）。
- 交叉补 sysroot 库/头：x-pulseaudio（拍板A）、w-tint2 startup-notification、w-feh/x-x11vnc。
- scrot 通知/标注调研：新建 `11291300-scrot-notify-annotate.md`（六章）+ README 索引。
- 通知库选型：libnotify 0.8.9 已就绪（证伪 gio-unix 顾虑）+ GDBus 直发，两条零新增依赖路线；3.7 两者对比选型。
- gdk-pixbuf 图标坑订正：已根治免 dlopen（builtin_loaders png/jpeg/svg），订正 AGENTS.md + 文档。

### 11-30 · 产物分析报告体系 + xfconf-free 收口 + 交叉/UPX 适配
- 产物分析报告体系：`report-lib.sh` 迁根 + 新建 `report-app.sh`；Dockerfile 加 BUILDID + `buildinfo_write`。
- xfce4-settings xfconf-free 收口：apply_native 补 `XRRSetScreenSize`（点 Apply 不生效真源）+ XSetErrorHandler 捕获 BadMatch。
- 交叉/UPX 适配：x-dbus 补 `dbus-arch-deps.h`；rootfs files1 amd64 upx；fluxbox native 静态传递组。
- v-pcmanfm menu-cache-gen 静态链（OpenWith 列表空根因）。
