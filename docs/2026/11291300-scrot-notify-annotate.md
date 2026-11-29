# 11291300 scrot 截图组件解析与截图后通知/标注调研

## 目录

- **一、** scrot 截图组件解析与截图后通知/标注调研
  - 1、本地 scrot 组件现状（实据）
  - 2、scrot 官方仓库生态
  - 3、程序内部集成通知（方向已纠正·libnotify 已就绪 / GDBus 零依赖）
  - 4、纯 C/C++ 轻依赖「截图 + 标注」工具
  - 5、纯图片编辑/标注工具
  - 6、结论与落地建议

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