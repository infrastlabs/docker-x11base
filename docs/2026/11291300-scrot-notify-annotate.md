# 11291300 scrot 截图组件解析与截图后通知/标注调研

## 目录

- **一、** scrot 截图组件解析与截图后通知/标注调研
  - 1、本地 scrot 组件现状（实据）
  - 2、scrot 官方仓库生态
  - 3、程序内部集成通知（方向已纠正·libnotify 已就绪 / GDBus 零依赖）
  - 4、纯 C/C++ 轻依赖「截图 + 标注」工具
  - 5、纯图片编辑/标注工具
  - 6、结论与落地建议

- **二、** scrot 截图通知集成（施工方案 + 实施，2026-12-07 11:24）
  - 1、施工方案（libnotify 0.8.9 路线）
  - 2、通知带系统活动主题截图图标（思路 → 实施 → dunst 配置路径调研，2026-12-07 19:02）

- **三、** rootfs-v3 镜像实测——scrot UPX 压缩、通知无图标（真根因=scrot 通知带 image-path 黑桌面预览，2026-12-08 18:17 订正3）
  - 1、用户反馈与复现
  - 2、镜像 scrot = 最新 + UPX 压缩（通知功能在）
  - 3、构建无错误（回答「编译错误？」）
  - 4、通知无图标根因 = dunst 配置（非 scrot）
  - 5、结论与处置
  - 6、订正3——真根因 = scrot 通知带 image-path（截图黑桌面预览）

- **四、** 没有通知图标的详细排查（2026-12-08 19:19）
  - 0、证据图/拼图制作方法论（工具明细 + 步骤）
  - 1、排查过程与证据链
  - 2、排查掉过的坑 + 最终结论（真根因：image-path 相对路径 + dunst cwd=/ 加载失败，2026-12-08 21:02）

---

## 一、scrot 截图组件解析与截图后通知/标注调研（2026-11-29 13:10，本轮）

### 1、本地 scrot 组件现状（实据）

| 项 | 内容 |
|---|---|
| 位置 | `compile/src/w-scrot/build.sh`（103 行，autotools + `scrot_cross()`） |
| 版本 | **1.12.1**，源取 `resurrecting-open-source-projects/scrot` 1.12.1 tag（`vers.txt:30`；build.sh 实际走 gitee 镜像 `g-system/fk-scrot`） |
| 依赖 | `deps.pc`：`x11 imlib2>=1.11.0 xcomposite>=0.2 xfixes>=5.0.1 xrandr>=1.5`；实际链接 `-lImlib2 -lXcomposite -lXfixes -lXinerama -lXext -lX11`，**无 ImageMagick** |
| 许可 | MIT-feh（静态分发最宽松） |
| 交叉 | 已做 arm64/armv7（`xx_config_sub_fix` 替换旧 config.sub + `ac_cv_func_mmap_fixed_mapped=yes` 等跨 configure run-test 缓存） |
| 关键坑 | **必须用自建 imlib2**（内嵌 png/jpeg/svg loader）——链 Alpine 系统 `libImlib2.a` 会运行时 `failed to save image`；根因见下方第 2 节 musl/imlib2 静态 |
| 通知相关组件 | `x-dunst`（dunst 1.13.2，静态，`glib/gio + cairo + pango + x11`，**无 GTK**，D-Bus 走 GDBus）；含自研 notify-send，见第 3 节 |

### 2、scrot 官方仓库生态

**家谱（修正一个前提）**：**`GNOME/scrot` 不存在**（网页与 API 双 404），从未托管在 GNOME 名下。原始家是 Tom Gilbert 的 `linuxbrit.co.uk/scrot`（已死），Debian 接手至 `salsa.debian.org/debian/scrot`，Debian/Gentoo/FreeBSD 已集体切到 resurrecting fork（netbsd tech-pkg 2019-08）。

| 仓库 | 状态 |
|---|---|
| `resurrecting-open-source-projects/scrot` | **de-facto 官方接盘**，605★/58 forks/17 open issues，MIT-feh，2019-02 创建。1.12.1 = 2025-04-02，**最新 release 2.0.0 = 2026-03-14**（仍在活跃发版） |
| Debian | stable=1.12.1-1，testing/unstable=2.0.0-1 → **本项目锁 1.12.1 与 Debian stable 同步** |
| 显著 fork | **无 scrot-ng**。同类：`maim`（2284★，C++，自述 "improved scrot"，**无标注**，2013 起低频维护）、`HotShots`（带 arrows/lines/text 标注的命令行）、`escrotum`（PyGTK）、`gscreenshot`（scrot/imlib2 多后端 GUI） |

**关键 issue/讨论**：

- **内置标注**：`discussions/207`「Is the annotation feature really necessary?」已 closed，**决议移除**。1.12.1 的 `-n/--note` 仍可用但已 deprecated（`src/options.c` 里 `warnx("--note is deprecated...")`），**2.0.0 彻底移除 `--note` 与 `--script`**（release notes：`Removed: --note and --script options (#420)`）。官方立场：交给 ImageMagick/编辑器，示例 `scrot - | magick - -pointsize 64 -gravity North -annotate +16+16 'hello' out.png`。**划线/画框本体从不支持**；`-s` 选区模式只有 `capture|hole|hide|blur`。
- **`-e` 机制**：ChangeLog 2000-11-05 原始设计（`$` 前缀因 `%` 被 strftime 占用）；引号被 WM 吞掉的经典坑见 `lxqt/lxqt#1361`。
- **通知集成**：scrot 仓库内**无** notify/dunst/libnotify 集成 issue，全靠 `-e` 外挂脚本。
- **musl/imlib2 静态**：权威答复（Carsten，EFL 作者）——imlib2 loader 是 dlopen 模块，静态库不含 format handler，**只能动态链**；复现 `IMLIB_LOAD_ERROR_NO_LOADER_FOR_FILE_FORMAT`，解法是 `IMLIB2_LOADER_PATH` 或内嵌 loader。**本项目已用内嵌 loader 的自建 imlib2 解决。** 最低依赖：`issues/307`（Imlib2 ≥1.4.7；2.0.0 抬到 1.11.0）。

### 3、程序内部集成通知（2026-11-29 13:10，本轮，方向已纠正）

**问（用户，2026-11-29 13:10）**：截图后通知，方向不是 `scrot -e` 外挂 shell 命令调系统 notify-send（外部衔接）——是截图程序**内部集成通知功能**，如 libnotify 库，或有更合适/更轻量的、能达成一样效果的库。也看官方仓库有无相关讨论（issue/PR），论坛找资料。

**方向纠正**：原稿把通知理解为 `scrot -e` 外挂（外部衔接）——方向错了。正确方向是**进程内链通知库**（`notify_init(...)` + `notify_notification_show(...)` 那种 API）。

> **订正（2026-11-29 13:25，用户指出）**：原稿把 **libnotify 列为「排除」**（依据 `gio-unix-2.0.a` 缺失）——**错了**。翻仓库历史文档证实：gio-unix 顾虑早已**证伪**，且 **libnotify 0.8.9 静态化在仓库已就绪**（`v-pasystray` 的 `libnotify()`）。订正见 3.1/3.2①/3.3/3.6。

#### 3.1、已知实据（决定选型约束）

| 事实 | 出处 | 对选型的含义 |
|---|---|---|
| **libnotify 的 `gio-unix` 顾虑已证伪**：`gio-unix-2.0.pc` **无 `Libs`**（仅 `Requires: gio-2.0`），libnotify 代码**不用 `g_unix_*` 符号**——符号在 `libgio-2.0.a` 里（`nm` 含 364 个），**无需独立 gio-unix.a** | `11170851-selected-app-modifyA.md:754`（坑证伪）、`11051652-v-oth.md:375`、`v-pasystray/build.sh:27-28` | **libnotify 不因 gio-unix 被卡**（早期 `notify-send.c:3-5` 注释与 impl01 的「无 .a 禁用」是过时误判） |
| **libnotify 0.8.9 静态化在仓库已就绪**：`v-pasystray/build.sh:57-104` `libnotify()` patch meson（`shared_library`→`static_library`、删 version/soversion、删 `subdir('tools')`/`subdir('docs')`、`meson_version '>=0.64.0'`→`'>=0.59.0'`）→ 产物 `/usr/lib/libnotify.a` + `libnotify.pc` + headers；交叉 `--cross-file`+`xx_meson_crossfix`+`xx_la_fix` | `v-pasystray/build.sh:57-104,113,225` | **libnotify 可用，落地成本≈0**（`libnotify()` 直接复用） |
| libnotify 依赖 `gio/glib/gobject/gdk-pixbuf`——**gtk2 栈已就位**（pasystray 链 `-lgdk_pixbuf-2.0`） | `v-pasystray/build.sh:28,166` | 截图程序若在 gtk2 栈内，libnotify 零额外依赖 |
| dunstify 依赖 libnotify → 本项目 **`DUNSTIFY=0`** 不构建 dunstify | `x-dunst/build.sh:131` | 不能用 dunstify 二进制路线（但与「进程内链 libnotify」无关） |
| 项目已有 **GDBus 自研 notify-send**（`/src/x-dunst/notify-send.c:87-122`，只链 `gio/glib/gobject`），直发 `org.freedesktop.Notifications.Notify` | `x-dunst/build.sh:138-161` | **零新增依赖的进程内实现**（不引 gdk-pixbuf） |
| `dbus-send`（CLI）**发不了 `a{sv}` hints**；**GDBus 原生能编 `a{sv}`** | `notify-send.c:14-15` + Arch bbs 114632 | 排除 `dbus-send`；GDBus hints 可用 |
| notify-send 与 dunstify 协议层**完全等价**（都走 `org.freedesktop.Notifications`），**无绕过 D-Bus 直连 dunst 的通道** | dunst-project 文档 | 通知必经 D-Bus |
| dunst 静态坑：~~gdk-pixbuf 图标 loader 是 dlopen → 静态下图标空白~~ **已根治**（u-gtk builtin_loaders png/jpeg/svg 免 dlopen，见 3.7 图标行订正）；无 X display 时 core dump（`#1095`/`#1466` 修复）；D-Bus 会话缺失报 Timeout（`#611`） | dunst 仓库 issues + `11170851:451` 订正 | 部署期坑（图标已解） |

#### 3.2、库选型逐个查证（答复，2026-11-29 13:19）

**① libnotify-4（✅ 已在仓库就绪，可行）** — `gitlab.gnome.org/GNOME/libnotify`（镜像 `github.com/GNOME/libnotify`），LGPL-2.1-or-later，最新 0.8.9。
- **依赖面**：`meson.build` `libnotify_deps = [gdk_pixbuf, gio, glib, gio_unix]` 四项——但 **gio-unix 是空依赖**（见 3.1 证伪行），实际只链 `gio+glib+gobject+gdk-pixbuf`。
- **静态化已落地**（`v-pasystray/build.sh:57-104`）：meson patch 四处 → 只编主库 `libnotify.a`；meson 版本门 0.64→0.59（CI 基镜像 meson 0.59.3，0.8.9 未用 0.60+ 特性）；disable tests/introspection/man/gtk_doc/docbook。
- **API 最全**：`notify_init` / `notify_notification_new` / `set_hint_*` / `show` / **`add_action`**（action 需 daemon advertise `actions`，dunst 支持，见 3.4）。
- **代价**：链 `gdk-pixbuf`（若截图程序已在 gtk2 栈，零额外成本；若不在，则引 gdk-pixbuf）。主库原是 `shared_library`，静态化靠 patch（已做）。
- **结论：✅ 可行，仓库已就绪，gtk2 栈内零新增。**

**② libnotify-ng（不存在可用 fork，排除）** — 检索证实 **"libnotify-ng" 是 2005 年 galago-project 的重写版历史名**（后并入 libnotify 0.4+），非现代维护 fork。GNOME/libnotify 的 GitHub fork（sysfce2、MatrixMike、Chainguard-Wolfi-Bites-Back 等）均为镜像/打包 fork，**无「去掉 gio-unix」的功能性 fork**。**结论：无更轻的现成 fork。**

**③ libdbus-1 C API 直发（可行但有代价）** — `freedesktop.org/Software/dbus`，AFL-2.1 OR GPL-2.0-or-later。
- C API 能发 `a{sv}` hints + `u`(replaces_id)（tmisu 接口定义 `type="a{sv}" name="hints"`；fdo Notification spec）。
- **Alpine 静态包**：`dbus-static` 在 **v3.16 存在**（1.14.8，装后 660KiB，Depends 0），但 **edge/v3.24 已无**（404）；伴生 `expat-static` 有（2.10.0）。
- **musl 静态经验**：社区走「vendor 自编 libdbus.a」路线（dbus-rs `vendored`、UniClipboard cc-rs 编 dbus 1.14.4）。
- **代价**：进程内并存 **GDBus 与 libdbus 两套 D-Bus 栈**，体积/维护↑；需手拼 `DBusMessageIter` 构造 `a{sv}`。

**④ sdbus-cpp（排除）** — `Kistler-Group/sdbus-cpp`，**非 header-only**，LGPL-2.1+，2.3.1。包在 **sd-bus** 之上，需 `libsystemd`/`libelogind`/`basu`（min v238）；Alpine `sdbus-cpp-dev` 依赖 `pc:libsystemd`+`so:libstdc++.so.6` → **拖 C++ 运行时 + systemd 栈**，与 musl 全静态冲突。`a{sv}` 支持完善但无关紧要。

**⑤ 直接 GDBus（零新增依赖）** — 只链 `gio/glib/gobject`（已链），**不引 gdk-pixbuf**。
- 官方参考：glib `gio/gfdonotificationbackend.c` 的 `call_notify()`——`g_variant_new("(susssasa{sv}i)",...)` + `g_dbus_connection_call(...,"Notify",...)`，**`a{sv}` 用 `GVariantBuilder` 原生构造**；xdg-desktop-portal-gtk `src/fdonotification.c` 同构（含 `urgency` byte hint、`image-path`、action `as`）。
- **本项目可链证明**：`notify-send.c:87-122` 已用 `G_VARIANT_TYPE("(susssasa{sv}i)")` + `a{sv}` builder + `g_dbus_connection_call_sync` 直发。
- **action**：`g_dbus_connection_signal_subscribe` 监听 `ActionInvoked (u id, s action_key)`，Notify 时 `as actions` 传 `"default",""` 或 `"key","label"` 对。

**⑥ 其他更轻量候选** —
- **libtinynotify**（`projg2/libtinynotify`，BSD-2，mgorny，0.2.1）：动机正是逃离 libnotify 的 gdk-pixbuf/gobject 强依赖，**GLib-free、只用 libdbus**。但 2011–2012 年代、极低活跃、API 自成一派、仍需 `libdbus-1.a`（Alpine 已无 dbus-static）→ 收益不如直接 GDBus/libnotify。
- 检索命中的其余「轻量通知」全是 **daemon/独立程序**（非可进程内链接库），不符场景：`nod`(SDL3 daemon)、`herbe`/`TAAPArthur/notify`(无 D-Bus)、`tmisu`(转 stdout)、`fnott`(Wayland)。`libcnotify`(libyal) 是日志库无关。

#### 3.3、核心对比表（答复）

| 方案 | 新增依赖（相对 gtk2 截图栈） | `a{sv}` hints | action（点击回调） | musl 静态可行性 | 许可证 | 仓库就绪度 |
|---|---|---|---|---|---|---|
| **libnotify 0.8.9** | **无**（gio/glib/gobject/gdk-pixbuf 已在 gtk2 栈） | ✅ | ✅ `add_action`（需 daemon advertise `actions`，dunst 支持） | ✅ **已就绪**（`v-pasystray libnotify()`，patch meson→static） | LGPL-2.1+ | **已落地** `/usr/lib/libnotify.a` |
| **直接 GDBus（gio/glib）** | **无**（且不引 gdk-pixbuf） | ✅ 原生 `GVariantBuilder` | ✅ 订阅 `ActionInvoked` | ✅ **已证明**（notify-send.c） | LGPL-2.1（glib） | 已落地（notify-send.c，外挂形态） |
| libdbus-1 C API | `libdbus-1.a`+`libexpat.a`(需 vendor 自编) | ✅ 手拼 `DBusMessageIter` | ✅ 订阅 `ActionInvoked` | ⚠️ Alpine 已砍 `dbus-static` | AFL-2.1/GPL-2.0+ | 未落地 |
| libtinynotify | `libdbus-1.a`（GLib-free） | ✅ | ✅ | ⚠️ 同上；2011 后低活跃 | BSD-2 | 未落地 |
| libnotify 0.7.x | `gdk-pixbuf-2.0.a`（gtk2 栈有，但 0.7 无 gio-unix） | ✅ | ✅ | ⚠️ 无 alpine static，需同款 patch | LGPL-2.1+ | 未落地 |
| sdbus-cpp | `libsystemd/libelogind`+`libstdc++` | ✅ | ✅ | ❌ 拖 C++ 运行时+systemd 栈 | LGPL-2.1+ | 排除 |
| libnotify-ng | — | — | — | — | — | **不存在可用 fork** |

#### 3.4、官方仓库相关讨论（issue/PR，2026-11-29 13:19）

| 仓库 | issue/PR/NEWS | 状态 | 摘要 |
|---|---|---|---|
| **本项目仓库** | `v-pasystray/build.sh:57-104`、`11170851 modifyA:754`、`11051652 v-oth:375` | — | **libnotify 0.8.9 静态化落地 + gio-unix 坑证伪**（本轮最关键依据，非外部资料） |
| libnotify | README Notice | — | **GLib 应用应用 GNotification 取代 libnotify**（GIO 已在栈内——与 GDBus 路线呼应） |
| libnotify | NEWS | — | 0.8.9 修 portal「default action 多余按钮」`#66`、vfunc 参数名 `#67`；0.8.7 加 `GAppLaunchContext` action token；0.8.3 抬 glib 到 2.62 |
| meson | `mesonbuild/meson#6629` `pkg_config_static` | merged | 解释为何 `.a` 缺失时 meson 会漏链接（静态 pkg-config 难题） |
| glib | commits-list 2018-09 | — | glib 为使 gio 可静态链做的对象抽取（gio-unix 静态链背景） |
| **dunst** | **`dunst-project/dunst#234`**「Clickable buttons for actions?」 | **open（2015→2025 仍活跃）** | dunst **不在通知里渲染按钮**，靠中键/dmenu 调 action；default action key 为 `"default"` |
| dunst | `dunst-project/dunst#375` Chrome native notifications | closed | `GetCapabilities` 返回 `['actions','body','body-hyperlinks','body-markup']`，**`action` 是必需 capability** |
| dunst | `dunst-project/dunst#669` Custom global actions | open | **action 逻辑跑在客户端，dunst 只回传所选 action** |
| dunst | D-Bus 接口文档 | — | `Notify` 参数、`ActionInvoked(u id, s action_key)` 信号、capabilities 含 `actions` |
| dbus | — | — | 无专门静态 issue；实践见 SSLproxy 讨论里 `libdbus-1.a` 静态链接 + arm64 交叉实录 |

#### 3.5、论坛资料（2026-11-29 13:19）

| 来源 | url | 要点 |
|---|---|---|
| Arch bbs #114632 | `bbs.archlinux.org/viewtopic.php?id=114632` | **证实 dbus-send 判断**：`#25` 贴 `dbus-send` 报错 `Type of message '(susssasi)' does not match expected type '(susssasa{sv}i)'`，引 fdo 邮件「dict:string:variant dbus-send 尚不支持」 |
| Arch bbs #248321 | `...?id=248321` | 用库经 dbus 发通知、daemon 对 hints 支持参差；「没有 daemon 完整支持 spec 的 sound-name」 |
| Arch bbs #303003 | `...?id=303003` | 单文件脚本经 `dbus.Interface(...).Notify(APP,0,icon,summary,body,[],hints,-1)` 进程内发通知范式 |
| ArchWiki | `wiki.archlinux.org/title/Desktop_notifications` | libnotify / notification server / D-Bus 激活机制总览 |
| unix.stackexchange 685247 | `.../questions/685247/...` | `gdbus call --session ... Notify` 逐参数解释，`[]`=actions、`{}`=hints |
| gist 908158 | `gist.github.com/908158` | 无 X 环境 `gdbus call` 发通知，靠 `DBUS_SESSION_BUS_ADDRESS` |
| kio.dev | `kio.dev/thoughts/custom-notifications-with-gdbus-call` | `gdbus call` 自定义通知，`{'value':<58>}`/`{'image-path':<'file://...'>}` 的 **a{sv} hints 实际写法**、replaces_id 原地刷新 |
| sylvaindurand.org | `sylvaindurand.org/update-notifications-with-libnotify/` | 脱离 notify-send、用 gdbus 自发 Notify 并取回/复用 id 实现通知更新 |
| fdo spec | `specifications.freedesktop.org/notification/latest/protocol.html` | `Notify` 签名 `(susssasa{sv}i)`、`as actions` 成对、`a{sv} hints`、`GetCapabilities` |
| GNOME Discourse | `discourse.gnome.org/t/...22952` | GDBus 监听 Notify / BecomeMonitor，含 `"(susssasa{sv}i)"` 解析 |

#### 3.6、结论与推荐排序（答复）

1. **libnotify 0.8.9（推荐，仓库已就绪）** —— 截图程序若在 gtk2 栈内（如 `v-*` 截图器），**零新增依赖**（gio/glib/gobject/gdk-pixbuf 已就位），`libnotify()` 直接复用 `v-pasystray/build.sh:57-104`；API 成熟（`notify_init`/`show`/`add_action`），action 开箱即用。**这是「内部集成 libnotify」路线，且已验证可静态交叉。**
2. **直接 GDBus（并列首选，最轻）** —— **零新增依赖且不引 gdk-pixbuf**，`a{sv}` 原生；把 `notify-send.c:87-122` 的「拼参数+`call_sync`」内联进截图程序（函数化 `notify_show(title,body,hints,actions)`），action 走 `signal_subscribe(ActionInvoked)`，对齐 glib `gfdonotificationbackend.c`。适合非 gtk2 栈、要最小体积的场景。
3. **libdbus-1 C API / libtinynotify（备选观察）** —— 仅当要彻底脱离 glib；均需 vendor 自编 libdbus.a（Alpine 已砍 `dbus-static`），收益不抵成本。
4. **sdbus-cpp、libnotify-ng（排除）** —— systemd/C++ 栈；不存在可用 fork。

**一句话结论**：**两条可行路线，都零新增依赖**——(a) **libnotify 0.8.9**（仓库已就绪，gtk2 栈内直接用，API 最省事）；(b) **GDBus 直发**（不引 gdk-pixbuf，最轻）。**libnotify 不再是排除项**——早期「gio-unix 缺 .a」判断已被仓库文档证伪，静态化已由 pasystray 落地验证。

#### 3.7、libnotify vs GDBus 直发：优缺点对比与选型考量（2026-11-29 13:51，本轮）

**优缺点对比**：

| 维度 | libnotify 0.8.9 | GDBus 直发 |
|---|---|---|
| 依赖 | gio/glib/gobject/**gdk-pixbuf**（gtk2 栈已就位） | gio/glib/gobject（**不引 gdk-pixbuf**） |
| 二进制体积 | 较大（多 libnotify.a + gdk-pixbuf 链入） | 最小 |
| API 层次 | 高层（`notify_init`/`new`/`show`/`add_action`），语义清晰 | 低层（手拼 `(susssasa{sv}i)` 签名 + `GVariantBuilder` 构造 hints/actions） |
| 业务侧代码量 | 少（几行发一条通知） | 多（~50–80 行样板：签名/hints/reply/error） |
| 图标 | libnotify 封装 icon 参数。**gdk-pixbuf 图标 loader 已根治免 dlopen**：u-gtk `-Dbuiltin_loaders=png,jpeg,svg` + patch 注入 `gdk_pixbuf_io_init_builtin()`，`libgdk_pixbuf-2.0.a`（1.1M，`ar t` 自证含 `io-png/jpg/svg.c.o`）静态下 PNG/JPEG/SVG 图标直接可用，**不再空白**（`11170851:451` 订正，AGENTS 已同步）。仅 png/jpeg/svg 之外格式（gif/tiff/bmp/webp）仍 dlopen → 空白 | 自己传 `image-path`/`icon` hint，同样走 builtin loader（png/jpeg/svg 可用） |
| action（点击回调） | `add_action` 封装，需挂 glib main loop 等 `ActionInvoked` | `signal_subscribe(ActionInvoked)`，同样需 main loop |
| 落地成本 | ≈0（复用 `v-pasystray libnotify()`，已交叉验证 arm64/armv7） | 低（复用 `notify-send.c:87-122` 逻辑，已证明可链） |
| 构建维护点 | meson patch（shared→static/删 tools·docs/版本门）——换 libnotify 版本要重验 | 无（不编第三方库） |
| 错误处理/超时/retry | libnotify 内部封装 | 自己管 |
| 与 daemon 兼容细节 | libnotify 抹平（跨 notification daemon 不改码） | 自己兜（个别 daemon 不支持某 hint） |
| 许可证 | LGPL-2.1+（静态链合规考量，但项目已大量用 LGPL glib/gtk，非新增负担） | 无新增（glib 已链） |
| 掌控度 | 受 libnotify 抽象约束 | 全程掌控，可发任意 hints/自定义字段 |

**选型考量（按场景）**：

1. **截图程序在 gtk2 栈内**（如 `v-*` 截图器，已链 gdk-pixbuf）→ **libnotify 更省事**：零新增依赖 + 高层 API + 落地≈0（复用 `libnotify()`）。代价：体积略大；**图标已非问题**（gdk-pixbuf png/jpeg/svg builtin 免 dlopen，见 3.7 图标行）。
2. **要最小体积 / 非 gtk2 栈 / 只发纯文字通知** → **GDBus 直发**：不引 gdk-pixbuf，体积最小，全程掌控。
3. **要 action（点击通知打开图片）** → 两者都支持，都需挂 glib main loop；libnotify 的 `add_action` 更省代码。
4. **折中（推荐）**：把 `notify-send.c:87-122` 的 GDBus 逻辑封成 `notify_show(title, body, hints, actions)` 复用——等于**自建迷你 libnotify**（只链 gio/glib），兼得 API 便利与零 pixbuf 依赖。

**决策要点**：两者**都不引入新的第三方静态库**，故决策不在「依赖多少」，而在**「业务代码量 vs 二进制体积 vs 掌控度」**三角——图省事/快落地选 **libnotify**；图最小/最可控选 **GDBus 直发**（或自建 `notify_show()` 折中）。

### 4、纯 C/C++ 轻依赖「截图 + 标注」工具

**核心结论：flameshot 式「截完图同界面划线/文字/画框」的 C/C++ 实现，在「纯 X11 + 轻依赖 + musl 静态」约束下没有现成答案**——所有带交互标注的 C 工具都拖 GTK3/GTK4 或 Qt6；所有纯 X11 C 工具都是命令行截图、无内建标注。

| 工具 | 语言/构建 | 依赖 | 标注 | 判定 |
|---|---|---|---|---|
| **[scrot 1.12.1](https://github.com/resurrecting-open-source-projects/scrot)** | C / autotools | imlib2+x11 系（5 个 X 库） | 无（`-s` 仅 capture/hole/hide/blur） | **推荐截图层**——已在本项目验证静态+交叉 |
| [maim 5.8.2](https://github.com/naelstrof/maim)（非 TheOfficialBeav） | C++17 / CMake | PNG/JPEG/WebP/XRandr/XRender/XFixes/XComposite/X11/**SLOP**/Threads/**GLM**，可选 **ICU** | 无（区域选择靠 slop 弹层） | 可考虑——纯 C++ 质量好但依赖偏重，**ICU 对 arm 交叉静态是硬骨头** |
| [xsnip](https://github.com/ws-kj/xsnip) | C / Makefile，单文件 | `pkg-config x11 + libpng`（+xclip） | 无 | 可考虑——**依赖最轻**，仅截图层 |
| [quadro](https://github.com/thalting/quadro) | C / Makefile | libpng + Xlib，区域靠 slop/hacksaw | 无 | 可考虑，仅截图层 |
| [xwd/xwud](https://gitlab.freedesktop.org/xorg/app/xorg-apps) | C | X11/Xext/Xpm | 无 | 不推荐——输出 **XWD 非 PNG**，需再 convert |
| [import](https://github.com/ImageMagick/ImageMagick)（ImageMagick） | C | MagickCore 全家桶 | 无 | 不推荐——太重 |
| [pinsel](https://github.com/Nooo37/pinsel) | C+Lua | **GTK3** + X11 + Lua | **有**（矩形/箭头/线/文本，Lua 可配） | 不推荐——标注正中需求但 GTK3 违反轻依赖 |
| [swappy](https://github.com/jtheoof/swappy)（1524★） | C / CMake | **Wayland + Qt6** | flameshot 式全（线/箭头/矩形/椭圆/文本/模糊） | 不推荐——Wayland-only，X11 场景无关 |
| [swash](https://github.com/ItsLemmy/swash) | C / meson | **GTK4 + libadwaita**，可选 tesseract | 最全（自由画/高亮/箭头/形状/编号/裁剪/旋转/模糊/擦除/OCR） | 不推荐——GTK4 静态不现实 |
| [freeshooter](https://github.com/henrypp/freeshooter)（243★） | C | Win32 | 无内建 | 不推荐——**Windows-only** |
| dustman-screenshot / shotu / slingshot | — | — | — | **查无此仓库**（GitHub 搜索 0 条、crates.io 0 条、AUR 无、GitLab 0 条，均 404） |

### 5、纯图片编辑/标注工具

| 工具 | 语言/构建 | 依赖 | 标注能力 | 判定 |
|---|---|---|---|---|
| **[xournalpp 1.3.8](https://github.com/xournalpp/xournalpp)** | C++20 / CMake≥3.13+ninja | 已从 GTK2 **迁到 GTK3**，alpine 包 **27 个 so**（gtk-3/gtksourceview-4/poppler-glib/portaudio/libsndfile/qpdf/libzip/lua/rsvg/pango…） | 笔迹/形状/文本齐全，可把图片/PDF 当背景页 | **排除**——需新建整套 GTK3 静态栈，与现有 gtk-x11-2.0/gtkmm-2.4 双栈冲突；musl 还需 libexecinfo（`#1462`） |
| **[gpicann](https://github.com/masm11/gpicann)** | C / autotools | **Gtk+3 + Cairo + Pango** | 功能与需求**几乎 1:1**：直线/箭头/矩形/椭圆/文字/markup、undo/redo、Ctrl-F/B 升降层、存 PNG | **排除**——功能最契合但需 GTK3（项目只有 gtk-x11-2.0） |
| [imagnoter](https://github.com/raduprv/imagnoter) | C / 单文件 | **GTK4** | 只有 YOLO 框 | 排除 |
| [xfig/xfigedit 3.2.5](https://github.com/hhoeflin/xfig) | C / imake | `libXaw/Xaw3d + libXmu + libXt + libXpm + X11 + libpng + zlib + libjpeg`；**导出 PNG/JPEG 必须调 fig2dev(TransFig)+ghostscript+netpbm 外部程序** | 图片可作 PICTURE 背景，其上画线/箭头/矩形/椭圆/文字，官方 howto 明确「标注照片」 | **排除**——三重新依赖（Xaw + ghostscript + fig2dev），容器内无法自洽 |
| **[gmic 3.7.6/4.0.8](https://github.com/GreycLab/gmic)** | C++11 / Makefile 或 CMake≥3.14（有 `BUILD_LIB_STATIC`） | CImg+GMicStdlib+ZLIB；**X11 可裁**（找不到即编成 `-Dcimg_display=0`） | Image Drawing 内建 line/line_aa/thickline/ellipse/thickellipse/rectangle/polygon/arrow/circle/curve/spline/**text**/text_outline，全覆盖 | 🟡 **可用但非交互**（CLI/脚本按坐标标注）；CeCILL-2.1，alpine 有 armv7/aarch64 包 |
| **[ImageMagick 7.1.2-36](https://github.com/ImageMagick/ImageMagick)** | C / autotools | `--without-x --without-modules --without-fontconfig` 可大幅裁剪 | `-annotate x,y 文字` + `-draw "line/rectangle/ellipse/arc/freehand"` 全覆盖 | ✅ **最强零自研兜底**——**官方已发布 musl 静态便携包**：`...-portable-Q16-HDRI-linux-musl-arm64.tar.xz` 9.67MB / x64 12.8MB（**仅 x64/arm64，无 armv7 → 需自编**）；坑：Alpine GCC15 `-static` 默认 static-pie 需加 `-no-pie`，musl 静态库曾 OpenPixelCache 段错误（`#5964`） |
| **[potlot](https://github.com/ariaghora/potlot)** | C / header-only 单头文件 | 无（可选 stb_image） | circle/rectangle/line + 半透明填充 + 内置位点字体 + `plt_text_draw_scaled`；作者自述就是「给图片加注释」 | 🟢 **DIY 标注器的绘图层参考** |
| [xv 3.10a/6.2](https://github.com/jasper-software/xv) | C | libtiff/libpng/**libjasper/libwebp/libexif** | 无（仅查看） | **排除**——**shareware**（商用/机构须注册，修改版不得再分发）→ 打进容器镜像有法律风险 |
| xview | — | SGI 生态 | 无现代标注 | 排除——1990s 遗产，无可维护构建 |
| [imgp](https://github.com/jarun/imgp)/[imgcat](https://github.com/eddieantonio/imgcat)/imgpop | — | — | — | **候选名不成立**：`jarun/imgp` 是 Python 批量缩放器，`eddieantonio/imgcat` 是 iTerm 工具（CImg+ncurses）；同类极简 C 查看器只有 `vpng`（X11+libpng ~300 行，仅查看不可标注） |

### 6、结论与落地建议

**截图 + 通知（内部集成方向，已定案）**：方向为截图程序**进程内链通知库**直发 XDG Notifications，非 `-e` 外挂命令。选型对比见第 3 节（3.1 实据 / 3.2 逐库查证 / 3.3 对比表 / 3.4 官方讨论 / 3.5 论坛 / 3.6 结论）。**两条可行路线均零新增依赖**：**(a) libnotify 0.8.9**（仓库已就绪，`v-pasystray libnotify()` 直接复用，gtk2 栈内 gio/glib/gobject/gdk-pixbuf 已就位，API 最省事）；**(b) GDBus 直发**（不引 gdk-pixbuf，最轻）。**libnotify 不再是排除项**——早期「gio-unix 缺 .a」判断已被仓库文档证伪（`11170851:754`），静态化已由 pasystray 落地验证。排除项仅剩 sdbus-cpp（systemd/C++ 栈）与 libnotify-ng（无可用 fork）。

**`-e/--exec` 源码级语义**（`src/scrot.c` 1.12.1，即便走外挂也需知）：
- 触发时机：`scrotSaveImage()` → 缩略图保存 → `if (opt.exec) scrotExecApp(...)`，**即"保存完成后"触发**
- 执行方式：`system(imPrintf(opt.exec, ...))` → `/bin/sh -c`（容器内须有 sh）；`$f` 在 `system()` 前已被展开成**完整输出路径**
- 变量表：`$f` 完整路径 / `$m` 缩略图 / `$n` basename / `$s` 字节数 / `$w`/`$h` 尺寸 / `$W` 窗口名 / `$$` 字面量
- **坑①**：`else if (!WIFEXITED(ret) || WEXITSTATUS(ret) != 0) exit(69 /* EX_UNAVAILABLE */)` —— **`-e` 子命令非零退出会让 scrot 本身返回 69**，误导上层判定"截图失败"；需要"截图成功即算成功"时写 `-e 'notify-send ... "$f" || true'`
- **坑②**：`system()` 同步 wait → 链式调前台编辑器会让 scrot 阻塞到编辑器退出

**截图 + 编辑**分三条路径（按"新增依赖"排序）：

1. **主选：自写极小标注器**（~300–500 行 C）——`X11`（窗口/鼠标拖拽）+ `cairo`（`move_to/line_to/rectangle/arc` 即划线/画框/画圈）+ `pango`（文字，中文免费）+ `gdk-pixbuf`/`libpng`（读写 PNG）。**这四样全部是项目已有静态 `.a`**，与 w-feh/v-* 现有构建方式同构，arm64/armv7 交叉无额外坑。**唯一不新增依赖的交互式方案。**
2. **兜底（零自研）**：ImageMagick `magick in.png -draw "line x1,y1 x2,y2" -draw "ellipse ..." -annotate x,y "文字" out.png`——官方 musl 静态便携包（arm64/x64 直接下，**armv7 自编**）。代价：体积数十 MB，且**非交互**（坐标靠脚本喂）。
3. **中间方案**：gmic（`-Dcimg_display=0` 去 X11，CeCILL-2.1），批量/脚本化标注，同样无鼠标交互。

**若要交互体验又不想自研**，只能放宽依赖引入 GTK3 标注器（`gpicann`，功能 1:1 契合但需新建 GTK3 静态栈）。

---
## 二、scrot 截图通知集成（施工方案 + 实施，2026-12-07 11:24）

### 1、施工方案（2026-12-07 11:24，用户拍板 libnotify 0.8.9 路线）

#### 1.1、选型与依赖

- **路线**：libnotify 0.8.9（用户拍板，非 GDBus 直发）——高层 API（`notify_init`/`new`/`set_hint_*`/`show`）、**图标免 dlopen 已根治**（u-gtk builtin loader png/jpeg/svg）、静态化机制已就绪（`v-pasystray/build.sh:57-104 libnotify()`）。
- **前提**：builder `/usr/lib/libnotify.a` **未构建**（v-pasystray b_deps 未跑）→ 施工第一步必须先建 `libnotify()`（约 30s，对齐 `v-pasystray/build.sh:113` 缺即建先例）。
- **依赖闭包**（相对 scrot 现有 imlib2+X11 新增）：`-lnotify -lgdk_pixbuf-2.0 -lgio-2.0 -lgobject-2.0 -lglib-2.0` + glib/gdk-pixbuf 传递（`-lpng -ljpeg -lfreetype -lfontconfig -lfribidi -lharfbuzz -lgraphite2 -lpixman -lexpat -lz -llzma -lbz2 -lbrotli* -lpcre -lffi` 等，照抄 `v-pasystray` PST_LIBS / `x-dunst` 闭包）。

#### 1.2、实现（w-scrot）

- **通知代码**（独立 `src/notify.c` 或并入 `scrot.c`）：`notify_init("scrot")`（失败降级返回）→ `notify_notification_new(summary, body, icon)` + `notify_notification_set_hint_byte(NOTIFY_HINT_URGENCY, 2)` + `set_hint_string(category=screenshot)` + `set_hint_string(image-path=截图路径)` + `set_timeout` → `notify_notification_show()` → `notify_uninit()`。
- **图标**：`image-path` hint（通知 daemon/dunst 读截图文件显示，免 gdk-pixbuf 运行时解码）。
- **触发点**：`scrotSaveImage()` 保存成功后（与现有 `-e` 同位置，一、6 已明示）发成功通知（summary=截图完成 / body=`<文件名> <WxH> <路径>`）；保存失败分支发错误通知。
- **构建**（`w-scrot/build.sh`）：b_deps 先 `[ -f /usr/lib/libnotify.a ] || bash /src/v-pasystray/build.sh libnotify`；configure 加 `pkg-config libnotify`；LIBS 加闭包（`--start-group` 包裹）；`xx-verify --static` 兜底。

#### 1.3、验证（AGENTS 3.4）

1. builder-g224：`libnotify()` → 重编 `w-scrot` → `xx-verify --static` + `file` statically linked。
2. rootfs-v3-dbg：dunst + dbus session 确认；headless 跑 `scrot` 截图 → 通知出现（含文件名/尺寸/路径，dunst 显示 image-path 缩略图）。
3. 交叉 arm64/armv7 走查（`scrot_cross` 已有；libnotify 已交叉验证；glib/gdk-pixbuf 交叉静态已就位）。
4. 无 D-Bus session 场景：`scrot` 仍正常截图（通知静默不崩）。

#### 1.4、拍板记录（2026-12-07 11:24，用户五点）

1. **默认开**：截图后默认发通知（不加 `-N/--no-notify` 开关？——**按用户拍板「开」= 默认开**）。
2. **action 不做**（CLI 一次性，无 main loop）。
3. **图标按建议**：`image-path` hint（免解码）。
4. **失败也通知**：保存失败分支发错误通知。
5. **落档**：本方案二章 1 节。

> **注**：用户拍板「1 开」——默认截图后发通知。是否加关闭开关用户未指定，按默认开实现（如需关闭后续可加 `-N`）。

#### 1.5、实施结果（2026-12-07 12:03，本轮实跑）

**构建链路（builder-g224，`alpine-builder-gtk224-3`）**：

| 步 | 结果 | 实据 |
|---|---|---|
| `libnotify()` 静态化 | ✅ | `/usr/lib/libnotify.a` **238936B**（tarsrc 缓存命中，约 5s，复用 `v-pasystray/build.sh:57-104`） |
| `scrot-notify.patch` 应用 | ✅ | 62 行，`notify_send()` + 成功/失败双触发点（幂等：`grep -q notify_send` skip） |
| `scrot` 重链 | ✅ | **9.7M statically linked, stripped**，`xx-verify --static` 过，`RC=0` |
| 二进制自证 | ✅ | `strings` 含 `image-path`/`screenshot` |

**编译坑（新发现）**：`pkg-config --cflags libnotify` 输出含 **`-DG_LOG_DOMAIN=libnotify`**（libnotify 内部 `.c` 用的 `G_LOG_DOMAIN` 宏）。该宏若透传给 `scrot.c` 编译，`gobject.h` 展开时报 `use of undeclared identifier 'libnotify'`。**必须在 build.sh 里 `sed 's/-DG_LOG_DOMAIN=libnotify//g'` 剔除**（`w-scrot/build.sh:86`）。

**提交**：`c7b30ccf`（`w-scrot/scrot-notify.patch`）+ `a462c255`（`w-scrot/build.sh`），分支 `feat/ai-260925` 已推送。

#### 1.6、验证结果（rootfs-v3-dbg，`scrot-verify` 容器，Xvnc `:10`，2026-12-07 12:03）

**验证方法**：`dbus-monitor --session` 监听 `org.freedesktop.Notifications` + headless 跑 scrot。**关键坑：dbus-monitor 必须以 headless 身份跑**——session bus 属 headless，root 跑连的是另一个 bus，v1 脚本因此空捕获（误判"通知没发出"）。

**成功通知（dbus-monitor 原始捕获，ground truth）**：

| 字段 | 值 |
|---|---|
| `app_name` | `scrot` |
| `summary` | `截图完成` |
| `body` | `/var/tmp/shot.png  1024x768` |
| hints | `image-path`=`/var/tmp/shot.png`、`category`=`screenshot`、`urgency`=`byte 1`(Normal)、`sender-pid`（libnotify 自动加） |

**失败通知**（`-o /root/noperm/shot.png`，Permission denied，`scrot_rc=1`）：

| 字段 | 值 |
|---|---|
| `summary` | `截图失败` |
| `body` | `/root/noperm/shot.png` |
| hints | `image-path`=`/root/noperm/shot.png`、`category`=`scrot-error`、`urgency`=`byte 2`(Critical) |

**dunst 渲染确认（OCR，非纯像素）**：通知栈出现在右上角，tesseract(eng) 识别出 body 文本 `/var/tmp/shot.png 1024x768`、`/root/noperm/shot.png`，含 dunst 老化标记 `(1m 22s old)`；中文 summary 因仅装 `eng` 训练包显示为乱码字形（4 个 CJK 字框），但 dbus-monitor 已证 summary 字节流正确（`截图完成`/`截图失败`）。urgency 颜色分级生效：Normal(1)→蓝灰底、Critical(2)→红底，两条通知并存堆叠。

#### 1.7、⚠️ image-path 缩略图在本镜像未渲染（本轮发现，影响拍板第 3 点）

**事实**：`image-path` hint **已正确送达 D-Bus**（dbus-monitor 可证），但 **dunst 未画出缩略图**（通知体行像素分析：仅红底 + 白字抗锯齿 `238,210,213`，无照片多色块）。

**根因（静态字符串走查）**：容器内 `dunst` 二进制 `strings` 扫描 **`image`/`icon` 命中 0 条**，且 **未链任何图片解码库**（`gdk_pixbuf`/`rsvg`/`cairo_surface_load_from`/`stb_image` 均 0 命中）。无解码器则无法按路径加载图片 → 缩略图不画。容器内**无 dunst.conf**（`find / -name dunst.conf` 空），dunst 以纯默认参数起。

**结论**：scrot 侧实现符合 XDG 规范（hint 已发）；缩略图不显示是 **dunst 构建侧**能力缺失，非 scrot 缺陷。**如需真缩略图**，两条路：(a) 重建 dunst 时链图片解码（gdk-pixbuf 静态栈已就位，`u-gtk` builtin loader 已免 dlopen）；(b) 换支持 image hint 的 daemon。当前**文本通知已可用**（文件名/尺寸/路径齐全），缩略图列为后续增强。

> **订正（2026-12-07 19:10，用户指正）**：本节**根因结论错误**——dunst **实际支持图标**，不存在「未链解码库」。实据：`11170851-selected-app-modifyA.md` **2.2.9（2026-11-17 实跑）**载明新 dunst（**UPX 压缩 4M**，含 librsvg/io-svg）**SVG+PNG 图标渲染正常**；`x-dunst/build.sh:110-113` 明确链 `gdk-pixbuf-2.0 + librsvg-2.0 + libcroco-0.6`（builtin png/jpeg/svg loader，`u-gtk/build.sh:88`）。
> **我的 `strings` 方法无效**：容器内 dunst 二进制 4.0M = 上述 **UPX 压缩版**（9.6M→4M），**UPX 压缩使 `strings`/`nm` 失效**——字符串被压缩后扫不出，`image`/`icon`/`gdk_pixbuf` 0 命中是**假阴性**，不能据此断言「无解码器」。
> **「重建 dunst」阻塞不存在**：dunst 已支持图标（2.2.9 证）。scrot 侧 image-path 缩略图在我测试里未显示，原因待另查（通知体仅 42px 高、dunst 默认 `image_position` 配置、或 UPX 版渲染细节），**非 daemon 无图标能力**。

#### 1.8、交叉 arm64/armv7 走查（2026-12-07 12:03）

**静态走查（未实跑交叉构建）**：

| 检查项 | 结果 |
|---|---|
| `w-scrot/build.sh:113` b_deps guard | `[ -f ${XX_SYSROOT:-}/usr/lib/libnotify.a ]` —— **按架构 + 查 `.a` 本体**，正确 |
| arm64/armv7 sysroot 现状 | `libnotify.pc` **在**（`gmm224_backup/{aarch64,armv7}-.../usr/lib/pkgconfig/`），但 **`libnotify.a` 缺失** |
| 含义 | 正是 `v-pasystray` 记录的陷阱：**`.pc` 存活、`.a` 被 `xx-clear` 清掉** → pkg-config 解析出 `-lnotify` 但链接器 `cannot find -lnotify`。guard 查 `.a` 而非 `.pc`，故**漏跑即触发重建**，已覆盖 |
| libnotify 交叉能力 | `v-pasystray libnotify()` 已支持（`ps_cross` + `meson --cross-file` + `xx_meson_crossfix`），非新增风险 |
| scrot 交叉既有路径 | `scrot_cross()`/`xx_config_sub_fix`（config.sub 不识 musl triple、`PKG_CONFIG_SYSROOT_DIR`、mmap/realloc 缓存）为 2026-11-25 既有代码，本轮未改 |

**未实跑的原因**：宿主磁盘 **99%（余 932M）**，交叉需先还原 arm64 sysroot（几百 MB 级）→ 有耗尽磁盘风险；内存充足（available 938Mi > 500Mi 红线）但磁盘是硬阻塞。**建议**：磁盘清理后由 CI 实跑一轮 arm64/armv7 交叉构建终审。

#### 1.9、⚠️ 项目内两条通知路径并存（选型一致性提示）

- `v-pasystray` → **libnotify.a** ✓（0.8.9 静态化已落地，`build.sh:57-104`）
- `w-scrot`（本轮）→ **libnotify.a** ✓（与 pasystray 一致）
- `x-dunst/notify-send` → **GDBus 直发**（不链 libnotify，`build.sh:138-144`）

`x-dunst/build.sh:141` 注释「**为什么不用 libnotify：0.8.9 硬依赖 gio-unix-2.0.a（静态栈缺、无 glib 源码）**」——该前提**已被证伪**：`builder-g224` 至今**无 `/usr/lib/libgio-unix-2.0.a`**，而 `libnotify.a` 由 `v-pasystray libnotify()` 成功产出（meson `shared_library→static_library` patch 后主库不再硬链 gio-unix）。**notify-send 不必因此改造**（GDBus 直发是其既有最小依赖路线，合理），但该注释是**历史快照**，后续组件选型时不应据此排除 libnotify。
### 2、通知带系统活动主题截图图标（2026-12-07 19:02，思路——未开工）

#### 2.1、实现思路（用户问「能否按系统激活主题取截图图标」，2026-12-07 19:02）

- **结论**：**能，且只需改 scrot 侧**——dunst **已支持图标**（2.2.9 实跑证 SVG+PNG 渲染正常），scrot 发 `icon-name` 即可显示；**无 daemon 侧阻塞**。
- **核心机制（XDG 通知规范）**：通知带主题图标有两种标准方式，均走 libnotify（已就位）——daemon 按**活动图标主题**解析图标名，或 scrot 侧解析后发原始像素。

**方案 A（推荐）：`icon` 参数填图标名，daemon 按活动主题解析**

- `notify_notification_new(summary, body, "<icon-name>")` 第 3 参（`app_icon` 字段）填**图标主题名**而非路径——规范里"非路径字符串即当图标主题名"，由 daemon 用活动图标主题查找。
- 或更显式：`notify_notification_set_hint_string(n, NOTIFY_HINT_ICON_NAME, "<icon-name>")`（等价，语义更明确）。
- **改动量**：scrot.c 一两行（现在是 `""` → 固定图标名）；libnotify 已链、零新增库。
- **图标名**：固定 `camera-photo`（hicolor / Adwaita / Papirus 都有的「相机/截图」标准名，最通用）；备选 `camera` / `screenshot` / `scrot`。开工前用 `gtk-icon-theme-name` + 活动主题目录确认存在（或给 daemon 留 hicolor 兜底）。
- **优点**：scrot 零主题解析代码；主题查找逻辑归 daemon（它本来就有 GTK/图标主题上下文）；最贴合"按系统激活主题取"。

**方案 B（备选，不推荐）：scrot 侧自己解析主题 → 发 `image-data`**

- scrot 链 GTK2 的 `GtkIconTheme` 查活动主题 → gdk-pixbuf 解码 → `notify_notification_set_image_from_pixbuf()` 发原始像素。
- 代价：scrot 从「imlib2+X11」升级为**链 GTK2 整个栈**（体积大涨）；且 scrot 不 init GTK，得**自己读 gtkrc 取 icon-theme-name**（重复 GTK 主题逻辑，还要踩 `GTK_DATA_PREFIX=/usr` 的静态主题路径坑，见 AGENTS「GTK2 主题坑」）。
- **不推荐**：违背"通知零新增依赖"初衷；且 daemon 侧缺解码器时白费。

**⚠️ 订正（2026-12-07 19:10）：dunst 画得出图标，无 daemon 侧阻塞**

- 1.7「dunst 无图片解码库」**错误**（1.7 已加订正）：容器内 dunst 二进制是 **UPX 压缩版**（9.6M→4M），UPX 使 `strings`/`nm` 失效 → 0 命中是假阴性。`x-dunst/build.sh:110-113` 链 `gdk-pixbuf-2.0 + librsvg-2.0 + libcroco-0.6`；`11170851-selected-app-modifyA.md` 2.2.9（2026-11-17 实跑）证 SVG+PNG 图标渲染正常。

**只需改 scrot 一侧**：

| 层 | 改动 | 说明 |
|---|---|---|
| scrot 侧 | `icon` 参数填 `camera-photo`（或 `icon-name` hint） | 一行，零新依赖 |
| dunst 侧 | **无需改** | 已支持主题图标（builtin png/jpeg/svg loader + 活动主题目录） |

**建议顺序**：

1. 确认用户环境活动主题里 `camera-photo` 存在（`gtk-icon-theme-name` + `find /usr/share/themes`）。
2. scrot 侧发 `camera-photo`（`icon-name` hint）→ 重编 → 验证 D-Bus 上 `icon-name` 到位。
3. 实跑验证图标渲染（dunst 已支持，仅确认，无需重建）。

#### 2.2、残留问题 + 实施计划（2026-12-07 19:20，用户指示保存上述订正回复并说明开工）

**残留问题（`image-path` 缩略图未显示，原因待查）**：1.7 订正后，「dunst 无解码器」不再能解释 scrot 测试里 image-path 缩略图未画出。可能原因（按概率）：
- dunst 默认配置下通知体仅 **42px 高**，图像区/缩略图小或未启用（`image_position`/`image` 相关默认值）；
- 我之前的像素分析**区域/判定**可能不准（UPX 版渲染细节）；
- `image-path` 与 `icon-name` 是**两条不同的显示路径**——`image-path` 走 `icon.c get_pixbuf_from_file()`，`icon-name` 走图标主题查找，行为/配置需求可能不同。

**开工计划（方案 A，仅改 scrot 侧）**：

1. **确认图标名**：在 scrot-verify 容器查活动图标主题（`gtk-icon-theme-name` 或读 gtkrc）+ `find` 确认 `camera-photo` 图标存在（hicolor/Adwaita/Papirus）；不在则定备选（`camera`/`screenshot`）。
2. **改 scrot.c**：`notify_notification_new(summary, body, "")` → 第 3 参填 `camera-photo`（app_icon=图标名）；或显式 `notify_notification_set_hint_string(n, NOTIFY_HINT_ICON_NAME, "camera-photo")`。一行，零新依赖。
3. **重编 scrot**（builder-g224，`TARGETPATH=/usr/local/static/scrot sh /src/w-scrot/build.sh scrot`）→ `xx-verify --static` + `strings` 含 `camera-photo` 自证。
4. **部署 + 验证**（scrot-verify 容器）：cp 新 scrot 进 `/usr/local/static/scrot/bin/`；headless 跑 scrot → dbus-monitor 抓 `icon-name`/`app_icon`=camera-photo + dunst 截图 OCR/像素确认**图标真渲染**（本次用对方法：非 UPX 上 strings、通知区域像素精确）。
5. **交叉走查**：arm64/armv7 仅多链 `camera-photo` 字符串，零新依赖，1.8 结论沿用；CI 实跑终审。
6. **提交**：`w-scrot/scrot-notify.patch`（或 build.sh 若含图标名参数）单 commit + 本文档实施结果追加。
7. **落档**：实施结果（D-Bus `icon-name` 到位、dunst 渲染确认）追加本节。

**预期**：dunst 已支持主题图标（2.2.9 证），scrot 发 `icon-name=camera-photo` 后通知即显示相机/截图图标；**无需动 dunst**。若图标仍未显示 → 转查 2.2 残留问题（默认配置/图像区/icon-name 与 image-path 路径差异）。

#### 2.3、实施结果（2026-12-07 19:40）——scrot 侧已改，dunst 侧缺 icon_path 配置

**scrot 侧（已完成，`c48d7290` 推送）**：

- `notify_notification_new(summary, body, "camera-photo")` **改回 NULL**——libnotify 0.8.9 第 3 参是 `icon-name` 属性，`show()` 时 libnotify 会用 gdk-pixbuf 把名字**解码成 image-data**（`notification.c:942-951`：名字→`g_themed_icon_new`→加载）；静态 scrot 无图标主题上下文 → 解码失败 → 图标**静默丢弃**（D-Bus `app_icon` 空、无 icon-name/image-data hint，实测确认）。
- 改**显式 `notify_notification_set_app_icon(n, "camera-photo")`** → D-Bus `app_icon=camera-photo` 已 dbus-monitor 验证（原 `""`）。
- scrot 重编 9.7M statically linked/stripped，`xx-verify` 过，`strings` 含 `camera-photo`。

**dunst 侧发现（关键）**：

- **dunst 按主题名解析图标，靠 `icon_path` 配置**（非 GTK 图标主题）：`src/icon.c` 用 `gdk_pixbuf_new_from_file_at_scale()` 读文件，名字→在 `icon_path` 目录列表里找 `<name>.svg/png`。
- **当前部署无有效 dunst 配置**：`dunstrc` 只在 `/usr/local/static/dunst/etc/xdg/dunst/dunstrc`（静态目录，**不在 dunst 搜索路径**；dunst 报 `No configuration file found, using defaults`）；默认 `icon_path` = gnome 路径（容器**无 gnome 图标**，实际主题是 Papirus）→ `app_icon=camera-photo` 名字**找不到** → 无图标。
- **2.2.9 当时能渲染**是因为用了 `-i <绝对文件路径>`（`11170850:1065` 实据）——**文件路径直读**，不走 icon_path 名字解析。

**决定性验证（scrot-verify 容器，临时 dunstrc 实测）**：

- 写 `/etc/dunst/dunstrc`（`icon_path=/usr/share/icons/Papirus/16x16/devices/`）→ 重启 dunst → `notify-send -i camera` / `-i camera-photo`（**图标名**）→ **两者都渲染出相机字形**（ASCII 自证：机身+镜头+取景器）。
- 结论：**dunst 配了 icon_path 含活动主题目录后，按主题名解析可行**；`camera-photo`（hicolor/Papirus 截图标准名）在 Papirus 是 16x16 单色（currentColor），`camera`/`camera-web`/`camera-video` 是全彩。

**待定（需用户拍板）**：

1. **dunst 侧配置**：部署需把 dunstrc（含 `icon_path=/usr/share/icons/Papirus/...`）放到 dunst 搜索路径（`/etc/dunst/dunstrc` 或设 `XDG_CONFIG_DIRS` 指向静态 etc/xdg）——rootfs/Dockerfile 改动。
2. **图标名**：`camera-photo`（截图语义，Papirus 单色）vs `camera`（全彩）——当前用 `camera-photo`，若要更醒目可换 `camera`。

#### 2.4、dunst 配置路径调研（2026-12-07 20:15，scrot-verify 实测；待定方案已列，待拍板）

**配置搜索路径实测**（rootfs-v3-dbg 镜像，Xvnc `:10`，headless 身份跑 dunst）：

| 路径 | 加载结果 | 判据 |
|---|---|---|
| `~/.config/dunst/dunstrc`（用户级，`HOME=/home/headless`） | **✅ 加载** | 配置生效、图标渲染 |
| `/etc/dunst/dunstrc`（系统级） | **❌ 不加载** | `No configuration file found, using defaults`——dunst 不搜 `/etc/dunst/` |
| `XDG_CONFIG_DIRS=<dir>` + `<dir>/dunst/dunstrc` | **✅ 加载** | 系统级方案，指向静态包 `etc/xdg` 即可 |
| `-conf <绝对路径>` | ✅ 加载 | 须改启动命令/DBus service |

**`icon_path` 语法与镜像现状**（关键）：

- `icon_path` = 冒号分隔的**目录列表**，dunst 在其中找 `<icon-name>.svg/png`（`src/icon.c` 用 `gdk_pixbuf_new_from_file_at_scale()` 直读文件）。
- **`/usr/share/icons/Papirus/16x16/` 下 devices(186)/status(16)/actions(2301)/mimetypes(972)/categories(8044) 全在**；`camera-photo.svg` 实测位于 `Papirus/16x16/devices/`。
- **静态包自带 dunstrc**（`/usr/local/static/dunst/etc/xdg/dunst/dunstrc`，dunst 1.13.2 默认）：`icon_path = /usr/share/icons/gnome/16x16/status/:/usr/share/icons/gnome/16x16/devices/` + `enable_recursive_icon_lookup = true` + `icon_theme = Adwaita`——**全指 gnome/Adwaita，容器无**（无 Adwaita 主题 → 递归查找报错；gnome 路径不存在）。

**结论**：dunst 侧只需把 `icon_path` 从 gnome 改到 Papirus，其余无需动。三选一部署方案（待拍板）：

| 方案 | 改动 | 优点 | 缺点 |
|---|---|---|---|
| **A** 改 shipped dunstrc + 设 `XDG_CONFIG_DIRS` | ① `x-dunst/build.sh` 安装后 `sed` 把 `icon_path`/`icon_theme`/`enable_recursive_icon_lookup` 改为 Papirus 值；② `entry.sh` 起 dunst 前 `export XDG_CONFIG_DIRS=/usr/local/static/dunst/etc/xdg` | 镜像自带配置即生效，用户可再用 `~/.config/dunst/dunstrc` 覆盖 | 改 shipped 文件（构建期覆盖默认配置，镜像内可接受） |
| **B** 运行时生成用户级 dunstrc | `entry.sh` 写 `/home/headless/.config/dunst/dunstrc`（含 Papirus `icon_path`），不设 `XDG_CONFIG_DIRS` | 完全尊重用户覆盖 | 所有 headless 会话共用同一份，非"用户级" |
| **C** 仅用户级 dunstrc，不改 shipped | 同 B，但 dunstrc 内容更短（只覆盖 `icon_path` 一项） | 改动最小 | 依赖 HOME 存在，多用户需逐个写 |

**建议**：**方案 A**（最贴合"镜像自带配置即完整"的目标，且 XDG_CONFIG_DIRS 有用户覆盖路径）；若不想动 shipped 文件则退 **C**。

#### 2.5、dunst 配置最终结论（路径 + 内容，2026-12-08 00:34 复测；订正 2.3 的 /etc/dunst 误判）

> **订正（2026-12-08 00:34）**：2.3 节「写 `/etc/dunst/dunstrc` 后重启渲染出相机字形」**判据有误**——`/etc/dunst/dunstrc` 并**不是** dunst 的搜索路径（复测 `No configuration file found, using defaults`）；2.3 的渲染结论来自残留配置（当时可能有 `~/.config/dunst/dunstrc` 或旧实例）。**"icon_path 含活动主题目录后按名字解析可行"的结论仍成立**，但**必须写到 dunst 真实搜索路径**。

**① 配置搜索路径（最终，0:32 复测）**：

| 路径 | 加载 | 判据 |
|---|---|---|
| `$XDG_CONFIG_HOME/dunst/dunstrc`（默认 `~/.config/dunst/dunstrc`） | ✅ | 找到文件（C 测试） |
| `$XDG_CONFIG_DIRS/dunst/dunstrc`（默认 `/etc/xdg/dunst/dunstrc`） | ✅ | 加载 shipped 配置（B 测试） |
| `/etc/dunst/dunstrc`（**常见误解**） | ❌ | 复测 `No configuration file found, using defaults`（A 测试）——**dunst 不搜 `/etc/dunst/`**，用 GLib `g_get_system_config_dirs()` 默认 `/etc/xdg` |
| `-conf <绝对路径>` | ✅ | 须改启动命令/DBus service |

**② 配置内容（最终，0:34 复测）**——**必须 `icon_path` 目录列表 + 关闭递归查找**：

- **V1** `[global] icon_path=<Papirus 目录>; enable_recursive_icon_lookup=false` → **0 错误** ✅（推荐）
- **V2** `[global] icon_theme=Papirus; enable_recursive_icon_lookup=true` → **2 错误**（`Could not find theme breeze/hicolor`）❌——即使 Papirus 有 `index.theme`（10574B），递归查找仍会退化到 breeze/hicolor 且失败

**推荐部署内容（方案 A 改 shipped dunstrc，`[global]` 节替换三行）**：

```ini
[global]
    # 关闭递归查找（不可靠，缺主题报错）；图标解析改走 icon_path 目录列表
    enable_recursive_icon_lookup = false
    # icon_theme = Papirus            # 仅递归查找用，这里不用
    # 图标目录：devices(camera-photo)/status/actions 冒号分隔
    icon_path = /usr/share/icons/Papirus/16x16/devices/:/usr/share/icons/Papirus/16x16/status/:/usr/share/icons/Papirus/16x16/actions/
```

**③ 部署方式（方案 A，改动两处）**：

- `x-dunst/build.sh`：装后 `sed` 把 shipped `etc/xdg/dunst/dunstrc` 的三行替换为上述内容（含 `[global]` 节内，`icon_theme` 行可注释掉）。
- `entry.sh`：起 dunst 前 `export XDG_CONFIG_DIRS=/usr/local/static/dunst/etc/xdg`（D-Bus activation 继承 session bus 环境，需在会话环境里设；或直接在 `xvnc.sh`/`xconf.sh` 里给 headless 会话 export）。

**④ 图标名（用户拍板 2026-12-08）**：**保留现有 `camera-photo`**（2.3 待定点 2 关闭，不改 `camera` 全彩）。Papirus `camera-photo.svg` 在 `devices/` 16x16 单色，渲染出相机字形（2.3 OCR/ASCII 已证）。

**⑤ 部署拍板（用户 2026-12-08）**：**不由本仓库改动**——用户自行在目标环境 `~/.config/dunst/dunstrc` 添加配置（方案 C 形态，内容见 ②），`x-dunst/build.sh`/`entry.sh` **不动**。方案 A/B 不再实施。

---

## 三、rootfs-v3 镜像实测——scrot UPX 压缩、通知无图标（2026-12-08 16:29，本轮订正）

> **订正（2026-12-08 16:29）**：本节初稿（12:57）误判「镜像 scrot 旧版无通知」——**scrot 是 UPX 压缩的**（`UPX!` 魔数在 offset 236/4080735/4082807），`strings` 读不出 notify 代码是**假象**；通知功能**一直在**（用户：截图触发通知早已有）。真正问题是**通知无图标**，根因在 **dunst 配置**（icon_path 指向不存在的 gnome/Adwaita + 递归查找开启），**非 scrot**。初稿的「0 个 camera-photo = 无通知能力」「镜像早于补丁」均为 UPX 导致的误判，予以订正。

### 1、用户反馈与复现

用户反馈「截图后通知无图标」；要求用**最新 `rootfs-v3`** 复现（用户实际仓库 = **`hkccr.ccs.tencentyun.com`**，非 aliyun——初稿拉错了仓库，订正）。按 AGENTS 3.4：重新 `docker pull hkccr.../rootfs-v3`（digest `sha256:c29d08e5...`，2026-12-08 05:27 构建）→ 静态检查 `files1` 内 scrot/日志。

### 2、镜像 scrot = 最新 + UPX 压缩（通知功能在）

- hkccr rootfs-v3 scrot：`/rootfs/files1/usr/local/static/scrot/bin/scrot`，2026-12-08 05:27，4.1M（4,082,852B）。
- **UPX 压缩确认**：`UPX!` 魔数在 offset 236/4080735/4082807；构建日志尾部记录原始产物 **9.7M**（`-rwxr-xr-x ... 9.7M Dec 8 05:27`）→ UPX 后 4.1M。
- **`strings` 计数 `camera-photo=0`/`notify=0` 是 UPX 压缩假象，不代表无通知功能**。通知功能在（用户实测：截图触发通知早已有；日志 L9 补丁已应用 + L80 链接含 `-lnotify`）。

### 3、构建无错误（回答「有没有构建的错误？」）

- `_exec_result.txt` = `0|libnotify` + `0|scrot` → 两者 **rc=0，成功**。
- `scrot.log`（12-08 05:27）：L9 `>>> [native] Applying notify patch (libnotify in-process)...`；链接行（L80）含 **`-lnotify`**；尾部记录安装 `9.7M`；全文仅 1 个无害 warning（`util.h:45:9: 'MAX' macro redefined [-Wmacro-redefined]`），**无 error/undefined reference**。
- libnotify 构建：`oneBuild-libnotify.log` 12 秒完成（`Project name: libnotify`，meson 编译 7 步成功）。
- **结论：无编译错误**。

### 4、通知无图标根因 = dunst 配置（非 scrot）

- **shipped dunstrc**（`/usr/local/static/dunst/etc/xdg/dunst/dunstrc`，dunst 1.13.2，2026-11-29 编译）：
  - `icon_path = /usr/share/icons/gnome/16x16/status/:/usr/share/icons/gnome/16x16/devices/`（**gnome 路径容器无**）
  - `enable_recursive_icon_lookup = true` + `icon_theme = Adwaita`（**Adwaita 容器无** → 递归查找报错）
- 通知载荷含 `icon="camera-photo"`（2.5④ 用户拍板）；Papirus `camera-photo.svg` **存在**（`/rootfs/res_ubt_share/usr/share/icons/Papirus/16x16/devices/camera-photo.svg`，1270B）。
- **dunst 解析失败**：icon_path 无 Papirus 目录 + 递归查找依赖不存在的 Adwaita → 图标空白。
- **与 2.5 一致**：V1（`icon_path`=Papirus + `enable_recursive_icon_lookup=false`）= **0 错误** ✅；V2（recursive on + icon_theme=Papirus）= 2 错误（缺 breeze/hicolor）❌。

### 5、结论与处置

- **scrot 没问题**：最新、UPX 压缩、通知触发正常、**无构建错误**。**通知无图标是 dunst 配置问题，非 scrot**。
- **修复**：用户级 `~/.config/dunst/dunstrc` 用 2.5 ② V1 内容（`icon_path` = Papirus 三目录 + `enable_recursive_icon_lookup=false`），**放置后须 reload/重启 dunst**（`dunstctl reload` 或 kill+重启）才生效——dunst **只在启动时读配置**。
- **用户已放置 dunstrc 但仍无图标** → 大概率 **dunst 未 reload**（配置未重读）或内容未含 Papirus `icon_path`（仍 recursive on）。建议用户确认内容 + `dunstctl reload`。
- **验证阶段（初稿 4 节的修版 scrot + Papirus dunstrc 像素分析证实图标渲染）结论仍有效**——证明「Papirus icon_path + recursive off」可让图标渲染，只是**需正确配置 dunst**。

---

### 6、订正3——真根因 = scrot 通知带 image-path（截图黑桌面预览），非 dunst 配置（2026-12-08 18:17）

> **订正（2026-12-08 18:17）**：第 4/5 节「通知无图标根因 = dunst 配置（icon_path→gnome/Adwaita + recursive on）」**结论错误**。实据（本轮 A/B 像素分析 + dbus 抓包）推翻：**① 用户级 dunstrc 已烤进镜像**（`.artwork-main/.config/dunst/dunstrc` 由 `xconf.sh:98 refresh.sh` 部署到 `~/.config/dunst/dunstrc`，`icon_path` = Papirus 三目录 + `enable_recursive_icon_lookup=false`，L235/238）——4/5 节「用户未正确配置」假设**不成立**；② **真根因是 scrot 通知带 `image-path` hint（指向截图文件）**，dunst 优先渲染 `image-path` 预览图，而截图是**黑桌面**→ 图标位显示**黑色块**，被用户误认为「无图标」。**与 dunst 无关**。

**4/5 节原判据错误**：shipped dunstrc（`/usr/local/static/dunst/etc/xdg/dunst/dunstrc`，gnome/Adwaita）只是 **system 缺省**，镜像里**用户级 `~/.config/dunst/dunstrc` 已覆盖**（Papirus）——4 节只看 system 缺省、漏了用户级，故误判「配置错误」。

**真根因证据链（A/B 像素分析，容器 scrot-repro 内 dunst 1.13.2 + Xvnc :311）**：

| 通知载荷 | 通知 bbox H | icon 区 | #444444 像素 | 判定 |
|---|---|---|---|---|
| scrot 实际（icon=camera-photo + `image-path=/tmp/nt/real1.png`） | **96px** | 纯黑 7440px | **0** | 图标位黑块（截图预览黑桌面） |
| `notify-send -i camera-photo`（无 image-path） | 47px | #444444 | **596** | camera-photo 相机图标渲染 ✅ |
| 修复后 scrot（去 image-path） | **48px** | #444444 | **596** | 渲染 ✅ |

- dbus 抓包（`ab_cap.log`）：scrot Notify 载荷 = `icon="camera-photo"` + hints `image-path=/tmp/nt/real1.png` + `category=screenshot` + `urgency=1`——**image-path 指向截图文件本身**。
- dunst 行为：**有 `image-path` 时优先渲染预览图**（`min_icon_size=32` 缩略），截图是黑桌面 → icon 位黑；**无 `image-path` 时用 `icon` 名** → 渲染 camera-photo 相机图标（#444444，Papirus 单色 currentColor）。pasystray 通知（`notify()` 只传 icon=`audio-card`，无 image-path，见 `v-pasystray/src/notify.c`）→ 显示真图标 ✅，与用户「pasystray 带图标」完全自洽。
- **与 2.2 残留问题呼应**：2.2 曾提「image-path 缩略图未显示」，现查明是**显示成黑块**（黑桌面），并非「未显示」。

**修复（已做 + 已验）**：`w-scrot/scrot-notify.patch` **去掉 `image-path` hint**（`notify_send()` 不再传 image_path；成功/失败调用去第 3 参），只保留 `icon=camera-photo`。重建 scrot（builder-g224，新 patch apply + `build.sh scrot` rc=0，产物 10.2M）→ 拷进 scrot-repro 实测：截图通知 **H=48px + #444444 596px 渲染 ✅**（上表第 3 行）。CI 用新 patch 重建即生效。

---

## 四、没有通知图标的详细排查（2026-12-08 19:19）

### 0、证据图/拼图制作方法论（工具明细 + 步骤）

本轮产出 `docs/img/tmp/scrot-icon/` 5 张图：4 张通知证据图（`before_black`/`before_black_2`/`after_camera`/`control_notifysend`）+ 1 张候选图标网格图（`v2_candidates`）。

#### 0.1、环境事实（决定工具选择）

| 环境 | 有什么 | 缺什么 |
|---|---|---|
| 容器 `scrot-repro`（rootfs-v3） | `Xvnc :311`、dbus、`dunst 1.13.2`、部署的 `scrot`、`notify-send` | `import`/`xdpyinfo`/`xwd`/`convert`/`rsvg-convert` **全无** |
| 宿主 | `PIL(Pillow)`、`apt` | `pip`、`cairosvg`、`ImageMagick convert` **全无** |

宿主 `sudo apt-get install -y librsvg2-bin` → 得 `/usr/bin/rsvg-convert`（2.52.5）。**这是唯一新增依赖**（无 pip、无 cairosvg 可用）。

#### 0.2、通知证据图（A/B 截屏对比法）

工具链：`Xvnc :311` + dbus 会话总线 + `dunst 1.13.2` + `scrot -o` + `PIL`。

步骤（容器内 `headless` 用户）：

1. **独立 display**：起 `Xvnc :311`（不复用 live `:1` 与默认 `:10`，避免污染对比）。
2. **dbus 会话总线**：`DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/dbus-*`（被验程序 dunst/scrot 共用同一会话总线，否则抓不到也发不出）。
3. **起 dunst**：`su -s /bin/bash headless -c 'export DISPLAY=:311; export DBUS_SESSION_BUS_ADDRESS=...; export HOME=/home/headless; export TMPDIR=/var/tmp; nohup /usr/local/static/dunst/bin/dunst >log 2>&1 &'`
   - `HOME=/home/headless` → 读镜像烤好的 `~/.config/dunst/dunstrc`（`icon_path`=Papirus 三目录）。
   - `TMPDIR=/var/tmp`：headless 对 `/tmp` 无写权限（bind EACCES）。
4. **发通知**：`notify-send -i <icon>`（简单场景）；要传 hint 必须用 `dbus-send` 直发 `Notify`（容器 `notify-send` 是老版，**不支持 `--hint`**，见 0.4）。
5. `sleep 1` → **`scrot -o` 截图**。关键：scrot 补丁的通知在 `scrotSaveImage()` **之后**才发 → `-o` 捕获的是**截图瞬间的屏幕**，**不含 scrot 自身通知** → **自截图无污染**（这一步省掉了「无 import/xdpyinfo」的死结）。
6. **中转**：`docker exec <c> cat /tmp/nt/x.png > 宿主`（容器**无 `/_ext` 挂载**；本机 `docker cp` 因 mount 故障不可用；宿主目标文件若为 root 644 需先 `rm`，否则重定向 Permission denied）。
7. **PIL 分析**：扫 `#285577`（通知蓝）像素取 bbox → icon 区 = 通知**左 1/3** → 统计 `#444444`（相机图标色）与 `(0,0,0)`（黑块）计数 → `LANCZOS` 4× 放大 → 存 `docs/img/tmp/scrot-icon/`。
   - **判定量**：`#444444` 计数 >0 = 图标渲染成功；icon 区 `(0,0,0)` 大面积 = 黑块（预览图是黑桌面）；**通知 bbox 高度**也参与判定（带预览图时 96px，纯文字 47–48px）。

#### 0.3、候选图标网格图（SVG 拼块法）

工具链：`rsvg-convert` + `PIL ImageDraw/ImageFont` + `DejaVuSans.ttf`。

步骤：

1. **找候选**：`find Papirus -iname "*.svg" | grep -iE "camera|photo|snap|shot|capture|screenshot"`（17 个）。
2. **判彩色/单色**：`grep -oE "#[0-9a-fA-F]{6}" x.svg | sort -u`（有具体色 = 彩色）+ `grep -c currentColor`（>0 = 单色 `#444444` 深灰）。
3. **拷 SVG**：`docker exec <c> cat /usr/share/icons/Papirus/16x16/<d>/<n>.svg > 宿主`（逐个，17 个）。
4. **渲染**：`rsvg-convert -w 128 -h 128 -b white a.svg -o a.png`。`-b white` **必需**——不加则透明背景，贴到白底网格上看不出彩色图标边界。
5. **拼网格**：`PIL` 4 列 × N 行，每格 230×200 白底 + 1px 描边；图标 `paste` 居中（y+8）；`ImageFont.truetype(DejaVuSans.ttf, 15/13)` 标注图标名（y+146，当前用的标红 ★）+ 所在目录名（y+170，灰）。
6. 产物 `v2_candidates.png`（920×1000，86KB）。

#### 0.4、本轮踩的坑

| 坑 | 现象 | 解 |
|---|---|---|
| `pkill -f "static/dunst/bin/dunst"` | **自杀**：匹配到执行它的 `bash -c` 命令行，整段脚本未执行、无产物、无日志 | `pkill -x dunst`（进程名精确匹配，不吃 `-f`） |
| `notify-send --hint=...` | `Unknown option` | 该 `notify-send`（dunst 版）仅 `-a -i -t -u`；hint 走 `dbus-send` 直发 `Notify` |
| `dbus-send` 的 hints | 看似成功，dunst 却未按 `image-path` 渲染（假阳性） | 要做载荷对比，直接用**被验程序自身**触发（scrot 真通知） |
| 容器无截屏工具 | `import`/`xdpyinfo` 不存在 → 无法截图 | 用部署的 `scrot -o`（副作用见 0.2 步骤 5） |
| scrot 触发无通知 | `shot=0` 但抓不到 `Notify` | scrot 进程须带 `DBUS_SESSION_BUS_ADDRESS`，否则 `notify_init` **静默失败** |
| SVG 透明背景 | 贴到白底网格看不出彩色图标边界 | `rsvg-convert -b white` |
| 宿主目标文件 root 644 | `cat > file` 报 Permission denied | 先 `rm` 再写（`/_ext/tmp/svg` 是 777，但既有文件是 root 644） |

### 1、排查过程与证据链

完整分析见三章 1–6 节；本节是「无图标」排查的时间线（6 步，前 4 步均被推翻）。

| # | 疑点 | 证据 | 结论 |
|---|---|---|---|
| 1 | scrot 旧版无通知功能？ | `strings` 读不出 notify 代码 | ❌ 误判——scrot 是 **UPX 压缩**（`UPX!` 魔数 offset 236 等），`strings` **假阴性**（三章 2） |
| 2 | 构建有错误？ | `_exec_result.txt`=`0\|libnotify`+`0\|scrot`；`scrot.log` L9 补丁已应用、L80 链接含 `-lnotify` | ❌ 无错误（三章 3） |
| 3 | dunst 配置（`icon_path`→gnome/Adwaita）？ | 用户级 `~/.config/dunst/dunstrc` **已烤进镜像**（`xconf.sh:98 refresh.sh` 部署，Papirus 三目录 + recursive off） | ❌ 推翻——只看 system 缺省、漏了用户级（三章 6 订正3） |
| 4 | librsvg 剪环（dunst 早于去环）？ | dunst 11-29 构建 < 去环 12-03 | ❌ 推翻——dunst 能渲 SVG（见 #5） |
| 5 | dunst 到底能不能渲图标？ | `notify-send -i camera-photo`（无 `image-path`）→ icon 区 **#444444 596px** 渲染 ✅；用户实证 pasystray 音量通知带图标 | dunst 能渲。两图结构相同（均 currentColor #444444） |
| 6 | 那 scrot 通知为何黑？ | dbus 抓包：scrot 通知带 `image-path=<截图文件>`；通知 H=**96px** + icon 纯黑 **7440px**；去 `image-path` 后 H=**48px** + #444444 **596px** | ✅ **真根因**：dunst 有 `image-path` 时**优先渲预览图**，截图是黑桌面 → icon 位黑块 |

**修复**：`w-scrot/scrot-notify.patch` 去 `image-path`（保留 `icon=camera-photo`）；已重建 + 容器实测（三章 6）。

**图标候选**：另出 `docs/img/tmp/scrot-icon/v2_candidates.png`（17 个截图/相机类候选网格图，做法见 0.3）。**结论：维持 `camera-photo` 不变**（`apps/` 类虽彩色更醒目，但 dunstrc `icon_path` 只列 `devices/status/actions` 三目录，换 `apps/` 需改 scrot 传绝对路径，性价比低）。
### 2、排查掉过的坑 + 最终结论（2026-12-08 21:02）

本节是本轮收口。**四章 1 节行 6 的机制结论（「image-path 优先渲预览图，截图是黑桌面 → icon 位黑块」）已被本轮推翻**——它只在**构造环境**（手工起 dunst + 绝对路径 `image-path` + 黑底 `:311`）下成立，**不是用户实际场景**。用户场景的真根因见 2.2。

#### 2.1、掉过的坑

| # | 坑 | 现象 | 真相 / 教训 |
|---|---|---|---|
| 1 | **UPX 压缩致 `strings` 假阴性** | 镜像原版 scrot `4,082,852B`（UPX），`strings` 读 `notify_send`/`image-path`/`camera-photo` **全 0** → 一度判「镜像里没有 notify 代码」 | UPX 下 `strings`/`nm` **不可信**，取真值必须走 **dbus 抓包**。dunst 二进制**同样是 UPX**（`app-icon-name`/`icon-name`/`image-path` 也全 0），不能靠字符串判断它认不认某个 hint |
| 2 | **拿「我自己 exec 的命令」当用户的现象**（用户两次指正） | 我一直 `docker exec` 手动拼 `su headless -c "scrot ..."`，把**自己构造的路径**得出的结论说成用户的情况 | 用户真实触发是 **xbindkeys `Alt+q`** → `/home/headless/.xbindkeysrc`：`"cd ~/; command -v flameshot >/dev/null 2>&1 && flameshot gui || scrot -s"`（`flameshot` 缺失 → 走 `scrot -s`）。**必须先拿到用户真实命令再复现**，别自己造场景 |
| 3 | **`dbus-monitor` filter 类型写错** | 用 `type=signal,interface=org.freedesktop.Notifications` → **一条 `Notify` 都抓不到** | `Notify` 是 **`method_call`** 不是 signal。正确 filter：`type=method_call,interface=org.freedesktop.Notifications,member=Notify` |
| 4 | **`dbus-monitor` 以 root 连 headless 会话总线** | `Failed to open connection to session bus: Did not receive a reply` | 改 **`su headless -c`** 起 monitor 即通（总线属 headless） |
| 5 | **`docker exec` 里 `setsid bash -c '... &'` 阻塞** | 脚本卡在该行不再往下走、后续输出全无 | 后台进程持有脚本 stdout FD。改用 **`docker exec -d`** 脱离模式起常驻 monitor |
| 6 | **`scrot -s` 需交互拖框，容器无 `xdotool`/`xte`** | 无法模拟鼠标拖选，`scrot -s` 会挂住等选择 | 用 **`scrot -s -a <x,y,w,h>`**（autoselect 免交互，走同分支、同通知代码）。`-a` 是**四值** `200,200,240,160`，写成 `300x200` 直接报 `is not an integer` |
| 7 | **通知长时间不消失 + 多条堆叠** | 观察到通知跨 20 分钟仍堆叠，抓屏里 3~6 条混在一起；按色分段（红/蓝）把多条并成「一条」，色值/高度全错 | 分析前先 **`pkill -x dunst` 清场**（用 `-x` 不用 `-f`，会误杀执行它的 shell），只发一条再抓 |
| 8 | **`grep -q notify_send` 让 build.sh 跳过重打 patch** | `build.sh:56` 见源码树已含 `notify_send` 就跳过 apply | 会编出**旧版** patch 而不自知。重编前须核对源码树实际内容（`grep -n notify_notification_new src/scrot.c`）与当前 patch 一致 |
| 9 | **把构造环境的结论当用户场景** | 三章 6 订正3 的「黑块」A/B：手工起 dunst、`image-path` 用**绝对路径** `/tmp/nt/real1.png`（可解析）+ 黑底 `:311` → 渲出黑块 | 构造环境与真实环境（D-Bus 激活 dunst + **相对路径**）不同，**结论不能迁移**。这正是本轮 1→4 节全部被推翻的原因 |

#### 2.2、最终结论（真根因）

四步证据链，全部在目标镜像（digest `sha256:c29d08e5...` / image id `8216b7cba63a`，2026-12-08 05:27 构建）实测：

| # | 证据 |
|---|---|
| 1 | 镜像原版 scrot = `4,082,852B`（UPX，`strings` 全 0）→ 只能 dbus 抓包取真值 |
| 2 | 原版 `Notify` 载荷：`icon_name="camera-photo"`（第 3 参）+ hints **`image-path="2026-12-08-123620_240x160_scrot.png"`（相对路径，无目录）**、`category=screenshot`、`urgency=1` |
| 3 | dunst 由 D-Bus 激活：`org.knopwob.dunst.service` → `Exec=/usr/local/static/dunst/bin/dunst`（**无 `--config`**），继承 dbus-daemon 的 **cwd=`/`** |
| 4 | 像素：原版通知（h=61, w=309）左侧 80 列**全是文字字形、无任何相机形状**；去 `image-path` 版同一位置出现**相机轮廓**（机身 + 圆形镜头，约 33×25px） |

**机制**：`cd ~/` 后 scrot 默认输出文件名是**纯 basename**（无目录前缀）→ `image-path` 传的是相对路径；D-Bus 激活的 dunst cwd=`/` → 解析成 `/2026-12-08-....png` **不存在** → **图片加载失败** → dunst **既不出预览、也不回退到 `icon`** → **纯文本通知、无图标、无黑块**。

与用户描述（「就是个文本的通知，没有任何图标，也没有任何黑块」）**完全吻合**——加载失败是**空白**，不是黑块。

三章 4/5/6 三节的结论（dunst 配置错 / 黑桌面黑块）在本轮全部作废；三章 6 订正3 的**「去 image-path」修复方向仍正确**，但其机制解释（黑桌面黑块）错误。

#### 2.3、修复与验证

- **改法**：`w-scrot/scrot-notify.patch` 的 `notify_send()` **去掉 `image-path`**，只保留 `icon=camera-photo`（成功/失败两路都不再传 image_path）。
- **重建**：`TARGETPATH=/usr/local/static/scrot CONSOLE_LOG=no sh /src/w-scrot/build.sh scrot`（builder-g224），`BUILD_EXIT=0`、6 秒。
- **验证**：同一镜像容器实测 → **相机图标渲染 ✅**（`fixed_cameraicon.png`）；**用户编译最新代码后确认已看到图标**（2026-12-08 21:00）。
- **副作用说明**：去 `image-path` 后通知**不再带截图缩略图预览**（两者互斥：dunst 有可加载的 `image-path` 时优先渲预览、不渲 icon）。要预览就得自己传**绝对路径**，但那时就没有图标了——按用户诉求取「有图标」。

#### 2.4、证据图

`docs/img/tmp/scrot-icon/` 新增 2 张（同一目标镜像、同一路径 A/B）：

- `original_noicon.png` —— **镜像原版 scrot**（v3-fresh 容器）：通知左侧全文字、**无相机形状**。
- `fixed_cameraicon.png` —— **去 `image-path` 后**：同一位置出现**相机轮廓**。

分析脚本在宿主 `/_ext/tmp/svg/`（`an5.py` 定位通知 bbox + 左侧非背景像素 ASCII 渲染；判据：**有无相机形状**，而非某固定色值计数——Xvnc `-depth 16` 会把颜色量化，色值判据不稳）。
