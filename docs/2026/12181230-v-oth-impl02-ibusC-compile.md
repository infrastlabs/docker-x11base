# v-oth-impl02-ibusC：ibus 输入法客户端/服务端进度盘点（2026-12-01）

> **来处**：接续 `docs/2026/11061251-v-oth-impl02-ibusA.md`（构建实施 + 落仓）与
> `docs/2026/11061251-v-oth-impl02-ibusB.md`（壹期收尾 + 分析 + 配置）。
> 本文档记录用户对 ibus 项目的**现况总结**与答复分析。

## 目录

- 一、现况总结：客户端已完成 / 服务端半成品（2026-12-01 12:27）
  - 1、用户描述 + 答复分析
  - 2、版本特性与运行时内存占用评估（2026-12-18 12:30）
  - 3、v-ibus cross 编译支持调整与验证明细 + 避坑注意项（2026-12-18 13:55）
- 二、A2 接入、验收与 x-dbus 重构（2026-12-18 18:51）
  - 1、A2（ibus im 模块静态并入 libgtk）的作用、跳过的影响与接入方案（问 + 答）
  - 2、A2 接入方案：ibus 树初始化（方案选型 / 方案 B 细化 / 变种 B2，2026-12-18 20:10）
  - 3、rootfs-dbg 验收：pcmanfm / bulkrename 是否带上 A2（问 + 答，2026-12-19 10:44）
  - 4、x-dbus 重构：app_/lib_ 拆分与版本化命名（2026-12-19 11:40）
- 三、CI 链接问题修复（2026-12-19 13:11）
  - 1、arm64 panel/setup/x11 链接失败：cross ld 不搜 sysroot 的 /usr/local/lib
  - 2、干净环境完整编译验证：x64 + arm64 cross
  - 3、v-ibus 结构整改：case 入口 / 部署目录 / 模块并行（2026-12-19 15:50）
  - 4、编译产物 3rd 目录裁剪：运行时需要项与可删项（2026-12-21 09:27）
- 四、ibus 运行时启动与初始配置（2026-12-19 19:01）
  - 1、编译产物就位后如何启动、启动后怎么配置（问 + 答）
  - 2、私有 D-Bus / 组件注册启动 / ibus-setup 崩溃（问 + 答）
  - 3、rime 系统级/用户级数据目录与 dotfiles build/default.yaml 可用性（问 + 答）
  - 4、ibus-memconf 集成到 ibus-daemon 评估（2026-12-20 13:44）
  - 5、ibus-rime 部署通知（notify）与 panel 关系（问 + 答，2026-12-21 18:32）
  - 6、rime plum 工具适用性与集成方案（问 + 答，2026-12-21 23:12）

## 一、现况总结：客户端已完成 / 服务端半成品（2026-12-01 12:27）

### 1、用户描述 + 答复分析

**用户描述原文**：

> 里头的东西太杂了，然后搞到一半就断断续续的。这是对于现况我的总结。
>
> A2（im 模块静态注册进 libgtk），这块我这确认是完全搞掉了的。答复的第四段内容：
> 对于项目内现有的所有静态应用，我去装动态的输入法确认都是可以用的了，
> 后再额外 apt 装动态应用也是能用的。
>
> 也就是说把输入法分成两个板块，客户端这一头跟服务端那一头，
> 客户端这一头都搞掉了。服务端那一头当前还是搞了个半成品。

**答复分析**：

用户的框架清晰——**输入法拆成客户端和服务端，各自独立评估完成度**。

#### 1.1、客户端（✅ 已完成）

A2 把 im 模块焊进 `libgtk-x11-2.0.a`，静态应用 `GTK_IM_MODULE=ibus` 免 dlopen 直通 daemon；
动态应用用系统 im-ibus.so 也走同一个 daemon。两头都验证过能用。

| 维度 | 状态 | 依据 |
|---|---|---|
| 静态 GTK2 应用中文输入 | ✅ 完成 | A2 `do_builtin(ibus)` 补丁 libgtk，`GTK_IM_MODULE=ibus` 免 dlopen |
| 动态 GTK 应用中文输入 | ✅ 完成 | 系统 im-ibus.so 被 GTK dlopen，走同一 daemon |
| 真实应用验证 | ✅ 完成 | pcmanfm 重链后 `Ctrl+L` → `nihao` → 候选 6 → 空格选字 → 剪贴板回读 `你好` |
| 用户确认 | ✅ 已拍板 | 2026-12-01 用户确认「A2 完全搞掉了」 |

#### 1.2、服务端（⚠️ 半成品）

daemon / ibus-x11 / engine-rime / panel / ibus-setup 的静态二进制都编出来了，
也验证过能跑，但**没打成产品**。

| 缺项 | 现状 | 影响 |
|---|---|---|
| **自启动** | 无，手动 `ibus-daemon -p disable -c disable` + `ibus-panel` | 每次启动需手动拉起 |
| **rime 数据** | 只有 12 个基础 yaml，无预编译 `build/`，五笔等 schema 未集成 | 首次输入现场编译词典（慢），五笔不可用 |
| **路径写死** | `rime.xml` 的 `exec` / panel 图标路径绝对路径 | 移动 `/usr/local/static/` 需同步改 |
| **ibus CLI** | 未建（Vala，可选） | 非阻塞 |
| **libpinyin** | 仅动态引擎可切换，静态集成未做 | 多引擎静态版只有 rime |
| **部署脚本** | 没有一键部署 + 自启动的整合 | 部署步骤散在各处 |

**一句话**：构建栈全部静态落地并验证完毕，剩余是非阻塞的功能缺口（其他真实应用重链、libpinyin 静态化、panel 视觉打磨、ibus CLI）+ 部署层整合（自启动、数据预置、路径可配置）。

#### 1.3、服务端实现印象核对（用户反馈，2026-12-01 12:27）

**用户印象原文**：

> 对于服务端这一头，我的印象：
> 1. ibus 核心是 C 写的
> 2. ibus-rime 是 C++ 写的
> 3. 组件下其他模块：比方 panel 面板 + 候选提示词。老版本是用的 py，新版本是好像是用的 vala。这个是改用 C 语言重写。
> 4. 一个输入法设置，官方应该是 py 实现的，也需要改 C 语言重写，可能还没有实施。
>
> 具体的可视化交互方面，感受：
> 3a. 候选提示词的那个框框，出来的效果我是可以接受的了。体的效果当时有做细化的打磨的。
> 3b. panel 面板，对应到那个系统托盘图标，还有托盘的右键菜单。这块我是不满意的，跟原版本的效果完全不一样啊，出入很大。原版本如果是默认的输入法的话，托盘图标是一个键盘图标。然后激活了 rime 输入法，则显示他的图标。且那个右键的菜单项跟原版本的也完全不一样，右键的菜单项只是很浅显/表面的照着原版本去抄了一下，抄的内容还不一致的。

##### 1.3.1、四点印象核对

| 印象 | 判定 | 核对 |
|---|---|---|
| 1. ibus 核心是 C | ✅ 对 | ibus 1.5.35 是 C 实现 |
| 2. ibus-rime 是 C++ | ✅ 对 | ibus-rime 1.6.1 是 C++（`-lstdc++`，链 librime） |
| 3. panel + 候选提示词：老 py / 新 vala，已改 C 重写 | ✅ 对 | 自建 `panel-gtk2-ibus-panel.c`（GTK2 C，方案 B） |
| 4. ibus-setup：官方 py，需改 C 重写，可能没实施 | ⚠️ **已实施** | `ibus-setup-gtk2.c` 已重写交付（ibusA §11.9），hdmi 冒烟窗口弹出+引擎列表加载；可能用户未体验/未感知 |

**注**：印象 4 判定「可能还没有实施」——实际文档记录 `ibus-setup-gtk2.c` 已重写完成（引擎管理：列 preload_engines、add/remove、set_global_engine），`/usr/local/static/ibus/bin/ibus-setup` 冒烟通过。可能是用户未在当前环境部署/未感知，待用户确认现状。

##### 1.3.2、3a 候选提示词框（✅ 可接受）

候选窗深色圆角效果（`PANEL_ROUND` 可调，v5）已验证，用户认可。

##### 1.3.3、3b 托盘图标 + 右键菜单（⚠️ 不满意，重点待办）

源码核对（`compile/src/v-ibus/panel-gtk2-ibus-panel.c`）：

| 项 | 现状（源码行） | 原版行为 | 差距 |
|---|---|---|---|
| **托盘图标** | 先 `input-keyboard`（:328），但**立刻被硬编码 rime.png 覆盖**（:330-346）——`icon_paths[]` 只列 rime 图标，找到即 `set_from_pixbuf`，**无动态切换** | 默认输入法显示**键盘图标**，激活 rime 显示 rime 图标 | 默认键盘图标形同虚设，不随激活引擎切换 |
| **右键菜单** | 引擎列表 + 勾选当前 + 分隔线 + 退出（:259-293） | 完整菜单：当前引擎、输入法列表、**设置**、**重启**、关于等 | 只浅表抄了引擎切换 + 退出，缺设置/重启等关键项，结构/文案与原版不一致 |

**结论**：3b 是服务端当前最大的可视化缺口——托盘图标无动态切换、菜单结构不完整，需对标原版重做。
### 2、版本特性与运行时内存占用评估（2026-12-18 12:30）

**用户问题原文**：

> 现有 ibus/rime 选用的最新版本。
> 1. 回顾一下历史版本到新版本看有哪些新特性的添加，然后判断是否会导致运行时内存的占用大幅度飙升。
> 2. 已知 hdmi 环境下 ubt22 系统 apt 安装的 ibus/rime 后 ibus-ui-gtk3/ibus-extension-gtk3 运行用内存分别到了 109 兆、87 兆。

#### 2.1、版本地图与新增特性、内存影响判定（2026-12-18 12:30）

**版本地图（本项目选用 vs 对照）**：

| 组件 | 本项目选用 | Ubuntu22 apt 实际 | 上游最新 |
|---|---|---|---|
| ibus | 1.5.35 | 1.5.26-4 | 1.5.35 |
| ibus-rime | 1.6.1 | — | 1.6.1 |
| librime | 1.9.0 | — | 1.18.0 |

本项目 ibus/ibus-rime 已是上游最新；librime 停在 1.9.0（落后很多，但 1.9.0 恰是内存优化版）。

**ibus 1.5.26 → 1.5.35 新增特性（标内存相关性）**：

| 版本 | 新增特性 | 内存影响 |
|---|---|---|
| 1.5.27 | IBUS_CAP_OSK、GTK4 新 process_key_event、面板主题可换 | 小 |
| 1.5.28 | EN compose 表转 GResource 内嵌、surrounding text 增强 | 小（数据从文件移进二进制，RSS 略增，可忽略） |
| 1.5.29/30/31 | Plasma Wayland、compose 键更新、Unicode 分类更新 | Wayland 相关，本项目不编 |
| 1.5.32 | Wayland input-method 协议 v2、`ibus start --type wayland` | 本项目不编 |
| 1.5.33 | IBusMessage、preedit 语义 API、**Most memory leak issues are fixed** | **内存变好**（修泄漏） |
| 1.5.34 | Emoji/Unicode 通知增强、input purpose/hints、**Fix memory leaks** | 修泄漏为主 |
| 1.5.35 | Meson 构建、XKB latch keys、use-system-keymap、Wayland 转发键 | 本项目不编 |

**会显著吃内存的两类数据型特性**（官方默认编进去、本项目关掉）：
- **emoji-dict**（emoji 词典，CLDR 编译进二进制，`ibusemojigen.h` 数 MB 级数据）
- **unicode-dict**（`ibusunicodegen.h`，Unicode 14→15 表，MB 级数据）

这两类在官方 apt 包里**默认开启**、常驻内存；本项目 `v-ibus/build.sh:172` 用 `--disable-emoji-dict --disable-unicode-dict` 关了，且 gtk3/gtk4/wayland/vala 全关。

**ibus 1.5.26→1.5.35 判定**：版本升级本身**不会让内存飙升**，1.5.33/1.5.34 反而修了一批泄漏。真正吃内存的是 emoji/unicode 词典和 GTK3/Vala 面板，这两样本项目都没走。

**ibus-rime 1.4 → 1.6.1 新增特性**：

| 版本 | 新增 | 内存影响 |
|---|---|---|
| 1.5.0 | 内部插件加载器、ibus_rime.yaml 默认 UI、preedit/cursor 设置、迁 plum | 极小（配置项） |
| 1.6.0 | 候选横向选择 | 无 |
| 1.6.1 | 切换器方向键修复 | 无 |

ibus-rime 全程无内存相关改动，纯功能/配置。

**librime 1.8 → 1.9.0**：1.9.0 明确是省内存方向——Performance：`release memory of temporary fields`（释放临时字段内存）、`replace rbtree with vector of pair`（结构更紧凑）、`dict: shorten the data struct used by Vocabulary`（词表结构变短）。**升级对内存是正收益**。注意：真正大头是 rime 词典本身（luna_pinyin 等 schema 的 `.bin` 常驻，全拼/五笔词典可占 100MB+），这是 schema 决定的，与 librime/ibus 版本无关。

**对照 109MB / 87MB 判定**：那两个进程 `ibus-ui-gtk3` / `ibus-extension-gtk3` 就是官方 GTK3+Vala 面板（源码树 `ui/gtk3/*.vala`、`ibus-extension-gtk3.desktop.in`，Ubuntu22 的 ibus 1.5.26 里就有）。其内存构成 = GTK3 工具链基线 + Vala/GObject 运行时（~30-50MB 起）+ emoji/unicode 词典数据常驻（官方默认开启）+ 版本差异基本无关。**109/87MB 不是"新版特性涨上来的"，是面板技术栈选择（GTK3/Vala）决定的**。本项目 `v-ibus/build.sh:273 panel()` 用自建 GTK2 C 面板（`panel-gtk2-ibus-panel.c`，静态链 `libibus-1.0.a`），无 Vala 运行时、无 emoji/unicode 词典，天然避开这部分。

**总结判定**：
1. 版本升级本身不会导致内存飙升：ibus 1.5.33/34 修泄漏，librime 1.9.0 是省内存版，ibus-rime 无内存改动。
2. 109/87MB 是官方 GTK3/Vala 面板 + emoji/unicode 词典的固定开销，不是版本新增特性带来的；本项目自建 GTK2 面板 + 关掉 emoji/unicode dict，天然避开这部分。
3. 真正的内存大头是 rime schema 词典（luna_pinyin 等 `.bin` 常驻），由使用的输入方案决定，与三组件版本无关——要控内存应从"按需加载 schema / 精简词典"入手，而非降版本。

#### 2.2、自建 ibus-panel 实测 RSS vs 官方对比（2026-12-18 12:30）

为验证 2.1 的判定，实际编译本项目自建 `ibus-panel` 并测 RSS，与官方面板对比。

**构建**：在 `alpine-builder-gtk224-2` 基准容器起构建容器 `ibus-build`（补 dbus 静态库 + iso-codes），编译 `libibus-1.0.a` + `panel-gtk2-ibus-panel.c` → 静态链 `ibus-panel`（13.7MB，`statically linked, stripped`）。

**运行测量**：把 panel 拷入 `docker-hdmi-desktop-desktop-1`（有 live ibus-daemon 1.5.26-4），以 headless 用户 + 真实 `IBUS_ADDRESS` 启动，实测：

| 指标 | 自建 GTK2 panel | 官方 ibus-ui-gtk3 | 官方 ibus-extension-gtk3 |
|---|---|---|---|
| VmRSS（实测峰值） | **8592 KB ≈ 8.4 MB** | 5424 KB（idle，大量 swap） | 1940 KB（idle，swap） |
| VmSize（地址空间硬上限） | **15.6 MB** | 443 MB | 268 MB |
| 技术栈 | 静态 GTK2 C | GTK3 + Vala | GTK3 + Vala |
| emoji/unicode 词典 | 无（编译关闭） | 有（默认开启） | 有 |

**关键点**：`VmSize` 是进程地址空间的硬上限，RSS 永远 ≤ VmSize。自建 panel 的 VmSize 仅 **15.6MB**，即使满载也**不可能超过 ~15.6MB**；官方 GTK3/Vala 面板 VmSize 高达 443MB/268MB。结构上自建 panel 就比官方 109/87MB 小一个数量级。

**结论**：自建 GTK2 panel 实测 RSS ~8.4MB（峰值），对比官方 GTK3/Vala 面板 109/87MB，**约为其 1/13 ~ 1/10**，且地址空间硬上限仅 15.6MB，无飙升空间。印证 2.1 判定：内存差距来自面板技术栈（GTK2 静态 vs GTK3+Vala+emoji/unicode 词典），与 ibus/rime 版本升级无关。

> **注（2026-12-18 12:30）**：官方进程 idle 时 RSS 显示很小（5MB 级）是页面被 swap 出（VmSwap 20MB/10MB），实际活跃态对应用户观测的 109/87MB；自建 panel 测量时未启用 swap（VmSwap 0），RSS 8.4MB 即真实常驻。

#### 2.3、验证重编译过程复盘：坑/注意项 + 脚本缺口与 cross 修复（2026-12-18 12:50）

**用户提问原文**：

> 你验证的过程是重新编译的吧，编译过程中有遇到坑/注意项？是否脚本有额外需要修复的地方？
> （后续追加）完整的问与答保存到文档尾部 2.3 内 推送。后做脚本的修复吧，同时要考虑到 cross 编译的支持：
> 1 整个这个组件通盘检查一下，跨架构编译的支持，我参考其他组件的 cross 实现。
> 2 apk 可改 apkxx 同一行命令 对 native cross 都支持。

**答复：实际重编译了什么**：

- ✅ `libibus-1.0.a`（ibus 完整 configure + make 到库产出）
- ✅ `panel.o` + 静态链 `ibus-panel`（13.7MB 静态二进制，实跑连上 live daemon 测 RSS）
- ❌ 没编完整 daemon/ibus-x11/ibus-rime/setup（卡在下方坑）

**答复：踩到的坑，分两类**：

A. 验证环境问题（不是脚本 bug，CI 不受影响）：
1. **用错基座镜像**：验证时起的是 `alpine-builder-gtk224-2`，但 CI Dockerfile 第 10 行用 `gtk224-3`（操作失误）。
2. **构建容器缺 dbus 静态库**：从 `rootfs-v3-dbg` 镜像抽 `/rootfs/files1/.../dbus` 补入（CI 里 ibus stage 是 `FROM dbus`，dbus 库现成，无此问题）。
3. **静态 glib 闭包不全**：编 host tool `gen-internal-compose-table` 和 bus 撞 `g_scanner_*`/`libintl_*` undefined——本地容器静态 glib 与 CI base 不一致导致，绕开（动态预建 host tool、手生成 marshalers.h）才推进。
4. `/tmp` 中间文件丢失、`docker exec` 输出被吞/副作用丢失——本机老问题，用 `setsid`+文件中转绕过。

B. 真·脚本/镜像缺口（值得修）：**`iso-codes` 没被安装，但它是 ibus 硬依赖**。
- `ibusA` 文档 L230 明确「必须 `apk add iso-codes iso-codes-dev`」，ibus configure.ac 的 `PKG_CHECK_MODULES(ISOCODES,[iso-codes])` 无条件必需、无 disable 开关。
- 但 `v-ibus/build.sh` 的 `deps()`/`ibus()` 没有这一步（`grep iso-codes build.sh` = 0 命中）；Dockerfile 也没有。
- 重新 pull 最新 `gtk224-3` 实测 `pkg-config --exists iso-codes` → NO（base 镜像里没有）。
- 构建时 configure 直接报 `Package 'iso-codes' ... not found` 失败，手动 `apk add iso-codes iso-codes-dev` 才过。
- **为什么 CI 没炸**：`compile/buildx.sh:333` 是 `--build-arg COMPILE_IBUS=no`——CI 当前**根本不构建 ibus**（ibus stage 里 `test "yes" != "$COMPILE_IBUS" && exit 0` 直接跳过）。缺口现在不触发，但**一旦 CI 重新启用 ibus，会撞同样的 configure 失败**。

**答复：对 RSS 结论的影响**：不受影响。panel 二进制真实编出、真实跑通（连 live daemon、`gtk_main` 阻塞、峰值 RSS 8.4MB），对比数据有效；只是完整 daemon 没在本地复现（受上面环境限制）。

**修复（cross 感知）**：
- 缺口修复：`v-ibus/build.sh` 加 `iso-codes` 安装，且用 `xx-apk`（同一行兼容 native/cross；native 幂等装根文件系统、cross 装 sysroot）。
- cross 通盘检查：v-ibus 当前**无任何 cross 处理**（`grep xx_cross/XX_CROSS/XX_SYSROOT/xx-apk` 仅命中 boost 一行 native apk）。参照 u-misc 的 `um_cross()` 模式（`XX_CROSS_FILE` 分支：`--host`/`CC=xx-clang`/`PKG_CONFIG_LIBDIR`+`PKG_CONFIG_SYSROOT_DIR`/`xx-apk` 装静态库）给 v-ibus 补 cross 支持。

### 3、v-ibus cross 编译支持调整与验证明细 + 避坑注意项（2026-12-18 13:55）

v-ibus 原本无任何 cross 处理（全程硬编码 `/usr/local/static`、`/usr/lib`）。本轮参照 u-misc `um_cross()` / w-tint2 autotools cross 模式补齐 cross，并实跑 native(x64)+arm64 交叉+运行验证。commit：`3c2fdf1c`。

#### 3.1、cross 总体设计：ROOT 前缀 + 三变量（2026-12-18 13:55）

build.sh 顶部加 cross 块（native 零影响）：

```
ROOT="${XX_SYSROOT:-}"            # native=""(路径原样) / cross=$XX_SYSROOT(读写落 sysroot)
CROSS_HOST=""; XX_DESTDIR=""; CMAKE_CROSS=""
if [ -n "$XX_CROSS_FILE" ]; then
  CROSS_HOST="--host=$(xx-info triple)"
  XX_DESTDIR="DESTDIR=$XX_SYSROOT"
  CMAKE_CROSS="-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=$XX_MARCH"
  export CC=xx-clang CXX=xx-clang++
  export PKG_CONFIG=/usr/bin/pkg-config
  export PKG_CONFIG_LIBDIR="$XX_SYSROOT/.../pkgconfig:..."
  export PKG_CONFIG_SYSROOT_DIR="$XX_SYSROOT"
  unset PKG_CONFIG_PATH
fi
```

应用规则：
- 全脚本非注释路径加 `$ROOT` 前缀（读写都落 sysroot）。
- `--prefix` / `CMAKE_INSTALL_PREFIX` / `RIME_DATA_DIR` **保持目标运行时路径**（`/usr/local/static`），不前缀。
- `make install` → `make install $XX_DESTDIR`。
- cmake 收尾 → `$CMAKE_CROSS ..`；`configure`（marisa/ibus）→ 加 `$CROSS_HOST`。
- `xx_cross_init` 由 common.sh 末尾自动调用，导出 `XX_CROSS_FILE/XX_SYSROOT/XX_TRIPLE/XX_MARCH`。

#### 3.2、apk → xx-apk 单行兼容 native/cross（2026-12-18 13:55）

`xx-apk` 的 `cmd()`：native `root="/"`、cross `root="/${XX_TRIPLE}"`(sysroot)——**同一行天然兼容**。deps() 里 boost/iso-codes 全改 `xx-apk`。

**避坑**：`qemu-aarch64` 是**宿主工具**（要跑在 build 机 x64 上模拟执行 aarch64 程序），必须用 **native `apk`**（装根文件系统），**不能用 `xx-apk`**（cross 会把 qemu 装成 aarch64 版进 sysroot，x64 宿主无法执行）。

#### 3.3、逐组件 cross 缺口与修复（2026-12-18 13:55）

| 组件 | 缺口 | 修复 |
|---|---|---|
| **boost** | `find_package(Boost)` 缺头文件（只有 boost1.77-static 的 .a） | deps() 补 `xx-apk add boost-dev`（ibusA L282：头文件需 boost-dev） |
| **iso-codes** | ibus configure 无条件必需，脚本从未装 | deps() 补 `xx-apk add iso-codes iso-codes-dev` |
| **leveldb** | `build_detect_platform` 用 `int main(){}`+`-msse4.2` 探测，aarch64 只警告 rc=0 → 误判支持 SSE → 编 x86 intrinsic 失败 | sed 探测改为真实 `_mm_crc32_u8` intrinsic（aarch64 编译必失败→不启用 SSE；native x86 仍成功） |
| **OpenCC** | 构建期运行 `opencc_dict`(aarch64 二进制) 生成 `.ocd2` 词典，x64 宿主跑不了(Error 127) | cross 加 `-DCMAKE_CROSSCOMPILING_EMULATOR=/usr/bin/qemu-$XX_MARCH;-L;$XX_SYSROOT` |
| **librime** | cmake `find_package(Boost)` cross 下不搜 sysroot；`CMAKE_FIND_ROOT_PATH` 让 cmake 找到 sysroot 里 aarch64 的 `ar`/`ranlib`(x64 无法执行) | cross 加 `-DCMAKE_FIND_ROOT_PATH=$XX_SYSROOT -DBOOST_ROOT=$XX_SYSROOT/usr -DBoost_NO_SYSTEM_PATHS=ON -DCMAKE_AR=/usr/bin/ar -DCMAKE_RANLIB=/usr/bin/ranlib` |
| **ibus** | 预存(非 cross 引入)：tests 静态链失败 / 产 `.so` 非 `.a` / host tool 被 `-static` 波及 / glib 工具是 aarch64 版 | 见 3.4 |

#### 3.4、ibus() 预存问题 + cross 处理（2026-12-18 13:55）

这些是 **native 也存在的预存问题**（CI `COMPILE_IBUS=no` 从没验证过 ibus 全链），native/cross 共用修复：

1. **`--enable-static --disable-shared`**：原 configure 无此二参 → libtool 默认产 `.so`，`libibus-1.0.a MISSING`。
2. **`--disable-tests`**：`src/tests/` 的 `ibus-bus`/`ibus-config` 静态链失败（`g_scanner_*` 等），测试程序非产品，跳过。
3. **host tool 走动态 gcc**：`gen-internal-compose-table` 是构建期宿主工具（生成 compose 表 C 源码），被容器全局 `-static` 波及 → 静态链缺 glib 传递闭包（`g_scanner_*`/`libintl_*`/`inflate*`）。Makefile 内建 `$(noinst_PROGRAMS): CC=$(CC_FOR_BUILD)` 机制原被注释，sed 取消注释启用（`CC_FOR_BUILD=gcc`）。
4. **`--as-needed` 去 `LDFLAGS`**：与 `--start-group` 冲突会丢弃 `-lz/-lintl/-lffi`（ibusA L242）。
5. **cross: glib 工具指宿主版**：`glib-compile-resources`/`glib-genmarshal`/`glib-mkenums` 在 sysroot 里是 aarch64 版，x64 宿主无法执行 → sed 指向 `/usr/bin/` 宿主版（生成 C 源码的工具永远跑 build 机）。

#### 3.5、避坑注意项（踩过的坑，2026-12-18 13:55）

- **`make LDFLAGS=...` 命令行会覆盖 target-specific 变量**：`make LDFLAGS="..."` 盖过 `$(noinst_PROGRAMS): LDFLAGS=$(LDFLAGS_FOR_BUILD)`，把 host tool 也静态化 → 失败。**改用 `export LDFLAGS=...`**：host tool 仍走空 `LDFLAGS_FOR_BUILD`(动态 gcc)、主库对象走静态。native/cross 通用。
- **`XX_SYSROOT` 带尾斜杠**：`XX_SYSROOT=/aarch64-alpine-linux-musl/`（**尾斜杠**）。sed 模式里 `${XX_SYSROOT}/usr/lib` 展开成双斜杠 `/aarch64-...//usr/lib`，与 Makefile 单斜杠 `/aarch64-.../usr/lib` **不匹配** → sed 静默失效。须用 `${XX_SYSROOT%/}` 去尾斜杠。
- **host tool 的 LDADD 变量（`glib_libs`）也含 sysroot -L**：仅去 `_FOR_BUILD` 变量不够，`glib_libs` 等 host 工具链接变量也须去 sysroot `-L`（host gcc 链宿主 glib）。
- **native 展开零回归自检**：native 时 `$ROOT`/`$XX_DESTDIR`/`$CROSS_HOST`/`$CMAKE_CROSS` 全空，路径逐字节等于原文，务必核对。
- **构建环境必须是正确 CI base `gtk224-3`**（不是 gtk224-2），且 ibus stage 在 CI 是 `FROM dbus`（dbus 静态库现成），本地验证需从 rootfs-v3-dbg 抽 dbus 静态库补入。

#### 3.6、验证结果（2026-12-18 13:55）

**x64 native 全链 + 运行**（gtk224-3 容器）：`libibus-1.0.a` 2.38M、`librime.a` 9.5M、`ibus-panel` 13.7MB 静态编出；panel 连 live ibus-daemon 实跑 **VmRSS 8680KB(8.5MB)**、VmSize 15.6MB、3 线程、无报错。

**arm64 交叉**：deps 5/5(glog/leveldb/yaml-cpp/marisa/opencc) + `librime.a` 10.3M + dbus `libdbus-1.a` + `libibus-1.0.a` 1MB，**全部 aarch64**，cross 框架全链验证通过。

**未完成**：arm64 `ibus()` 的 `make install` 端到端卡在子目录 `conf/memconf` 的 `-lgcc_s`（arm64 静态 libgcc 交叉链接细节）。`libibus-1.0.a` 本体已能编出，剩余是 ibus autotools 子目录 host-tool/链接链的深层问题，建议 arm64 sysroot 补齐 gcc 运行时静态库后复验。

> **订正（2026-12-18 17:47）**：上述「未完成」已收口——`-lgcc_s` 只是第一层，后面还有静态闭包与 Vala 裁剪两层；arm64 `ibus()` 现端到端 RC=0（commit `98203e58`），明细与避坑见 3.7。

#### 3.7、arm64 端到端收口：静态闭包根因、手工直链与 Vala 裁剪（2026-12-18 17:47）

**根因三层**（逐层实测排除，不是猜测）：

| 层 | 现象 | 实测结论 |
|---|---|---|
| ① gcc 运行时 | `cannot find -lgcc_s` / `-lgcc_s: Invalid argument` | libtool 的 postdeps 注入 `-lgcc_s`，而 Alpine gcc 运行时只有 `libgcc_s.so`(动态)、无 `libgcc_s.a` |
| ② 静态闭包 | `g_scanner_*`/`libintl_*`/`inflate*` undefined | sysroot `libglib-2.0.a` 里符号**齐全**（`nm` 自证），真因是 libtool 展开 `.la` 后 `-lgmodule-2.0` 排在 `-lglib-2.0` 之后、单趟扫描错过，`--as-needed` 再丢一层 |
| ③ Vala/GIR | `Package 'ibus-1.0' not found in Vala API directories` | `--disable-introspection` 下没有 `ibus-1.0.vapi`/`ibus-immodule-1.0.vapi`，`engine`/`bindings`/`tools`/`portal` 必然失败 |

**修复明细**（`v-ibus/build.sh` 的 `ibus()`，native/cross 共用）：

| 项 | 改动 |
|---|---|
| gcc 运行时 | 把 `libgcc_eh.a` 复制为 `libgcc_s.a` 放 gcc 库目录（`dirname $(xx-clang -print-file-name=libgcc_eh.a)`）；静态 unwinder 符号就在 `libgcc_eh.a` 里 |
| 链接 | `make -k -j$(nproc) LIBS="$IBUS_LIBS"` 只建对象（容忍 daemon/memconf 链接失败）→ 手工直链 `bus/ibus-daemon`、`conf/memconf/ibus-memconf`，全链**单个** `--start-group`：`xx-clang $LDFLAGS -o <out> <objs> -Wl,--start-group src/.libs/libibus-1.0.a $IBUS_DL_LIBS -Wl,--end-group`，其中 `IBUS_DL_LIBS="-L$ROOT/usr/local/static/dbus/lib $IBUS_LIBS -ldbus-1 -lgcc_s -lgcc"` |
| 安装 | 手工产物已就位（时间戳新于 `.o`）→ `make -k install $XX_DESTDIR` 不会再触发 libtool 重链 |
| Vala 裁剪 | top `Makefile` 删 `bindings`/`portal`/`tools` 三行、`ENGINE_DIR =` 置空；`client/Makefile` 的 `X11 =` 置空（ibus-x11 本就由 `x11()` 手工直链，不依赖 client/x11 的 make） |
| memconf | configure 补 `--enable-memconf`：`--disable-dconf` 时配置服务只能由 memconf 提供 |
| 产物校验 | `libibus-1.0.a` + `bin/ibus-daemon` + `libexec/ibus-memconf` + gtk2 im 模块对象，四项缺一即 `exit 1` |

**验证明细**（脚本端到端实跑，非手工步骤）：

| 架构 | ibus-daemon | ibus-memconf | libibus-1.0.a | `xx-verify --static` | 脚本 RC |
|---|---|---|---|---|---|
| arm64（gtk224-3 容器，TARGETARCH=arm64） | 4.0MB，aarch64 静态 stripped | 3.8MB，同上 | 1.0MB | 0 / 0 | 0 |
| x86-64 native | 3.8MB，静态 stripped | 3.6MB，同上 | 946KB | 0 / 0 | 0 |

两份日志里只剩预期两条链接错误（`ibus-memconf` / `ibus-daemon`，随后由手工直链补齐），`make install` 无报错；装出 include 93 头、share 108 文件。

**避坑注意项**（本轮踩过）：

- **libtool 会剥离 `--start-group`**：写进 `LDFLAGS`/`LIBS`/`.la` 的 `dependency_libs` 三条路都试过——`make -n` 里能看到 group，真实 link 命令里没有；直接改 `.la` 还会报 `unhandled argument '-Wl,--start-group'`。静态闭包只能**绕开 libtool 手工直链**。
- **`make -k` 不保证对象齐**：`-k` 会跳过失败目标的依赖，须自己确认 `bus/*.o`（13 个）、`conf/memconf/*.o`（2 个）都在，再手工链。
- **busybox sed 不支持 `\t`**：SUBDIRS 裁剪模式用 `[[:space:]]`；匹配行尾反斜杠要写 `\\$`（写成 `\\\\$` 会匹配两个反斜杠，静默失效）。
- **memconf 默认不装**：`--enable-memconf` 缺省是 `no`，且 `conf/memconf/Makefile` 里 `libexec_PROGRAMS` 被注释（`noinst_PROGRAMS` 才生效）——只「编出来」但 `make install` 不装，`libexec/ibus-memconf MISSING`。
- **`--enable-static --disable-shared` 改了 im 模块对象位置**：libtool 把 `im_ibus_la-*.o` 编到 `client/gtk2/`（`.libs/` 只剩合并的 `im-ibus.a`），u-gtk 的 A2 原只认 `.libs/` 会静默 SKIP → 已在 `u-gtk/build.sh` 加 `IMD` 目录回退（commit `30d8a5cb`）。
- **native 直跑 `ibus()` 前要先装 iso-codes**：CI 由 `b_deps` 装（`xx-apk add iso-codes iso-codes-dev`），只跑 `build.sh ibus` 会在 configure 报 `Package 'iso-codes' not found`。
- **A2 合并未端到端复验**：本轮只验证了对象路径解析（容器里没有 gtk 构建树），完整 `gtk_ibus_a2()` 合并需在 u-gtk 构建环境复跑。

## 二、A2 接入、验收与 x-dbus 重构（2026-12-18 18:51）

### 1、A2（ibus im 模块静态并入 libgtk）的作用、跳过的影响与接入方案（问 + 答，2026-12-18 18:51）

#### 1.1、问（用户原文）

> 你看代码分析与代码的情况为准，然后你看已经构建的库的话，你要判断hkccr那边有没有更新的。排除你本地的环境是旧的情况。
> 你那个改动的话，既然是等价的就留着，我看就是抽取了一下变量。
>
> 真让 CI 带上 A2：compile/builder/Dockerfile.builder.gtk224.xx 在跑 u-gtk b_deps 前先建 ibus（或注入预构建 ibus 树），否则 A2 永远 SKIP
> 1.A2，你先描述一下它具体的作用是干嘛？是当前库用它的时候真的跳过的话，那会怎么样？是有什么影响？输入法完全用不了吗？
> 2.如果要带上它是需要做些什么操作？ibus还需要先完整的编译吗？不应该吧。你说的ibus树是什么意思？是干些啥？

#### 1.2、镜像新旧核对 + 代码级定论

**镜像新旧**

| 检查 | 结果 |
|---|---|
| 重拉 aliyun `infrastlabs/x11-base:alpine-builder-gtk224-3` | `image ID e0d3298ae55b`、`digest sha256:0f34ec08…`、Created 2 周前——**与本地完全一致**，本地不是旧副本 |
| hkccr 同 tag | builder 镜像实际在 aliyun；`distros/buildx.sh:93` 注释：「failed to push hkccr… tag has reached its limit(100)」 |

**代码级定论（与镜像新旧无关）**

- `compile/builder/Dockerfile.builder.gtk224.xx:38-71` 的 arch 循环只跑 `u-gtk/build.sh b_deps`（`apkdeps→group1/2→gdk_pixbuf→gtk→imlib2`），**从不构建 ibus**。
- `gtk_ibus_a2()`（`u-gtk/build.sh:359`）前置是 `$SRCROOT/ibus`（或 `IBUS_BUILD`）里的构建产物 → 该 Dockerfile 建出的**任何**镜像都会 SKIP。

| 证据 | 内容 |
|---|---|
| 镜像内构建日志 `/tmp/ws-gtk224-amd64/logs/amd64.log:84` | `>>> [native] A2 SKIP: ibus module objects NOT found (/tmp/ws-gtk224-amd64/src/ibus)` |
| `nm /usr/lib/libgtk-x11-2.0.a \| grep -c _gtk_immodule_ibus_init` | 0（arm64 sysroot 同名库亦 0） |
| `ar t … \| grep -c libibus_1_0_la` | 0 |
| 同库 murrine 合并 | 正常（`Merged murrine into ./gtk/.libs/libgtk-x11-2.0.a`），说明只有 ibus 这段被跳过 |

`u-gtk` 的 `IMD` 改动保留——等价改动（`.libs/` 有对象时行为不变），只是把目录抽成变量。

#### 1.3、A2 具体作用

| 环节 | 代码 | 做的事 |
|---|---|---|
| 注册 | `u-gtk/gtk-ibus-builtin.patch` | `gtkimmodule.c` 的 builtin 表加 `do_builtin(ibus)`（`-DINCLUDE_IM_ibus` 控制） |
| 符号桥 | `u-gtk/ibus-builtin-glue.c` | 把 ibus im 模块的 `im_module_init/exit/create/list` 重导出为 `_gtk_immodule_ibus_*` |
| 合并 | `u-gtk/build.sh:gtk_ibus_a2()` | `ar r` 把 `ibusim.o`/`ibusimcontext.o`/`iconwidget.o` + `libibus-1.0.a` 全部成员并入 `libgtk-x11-2.0.a` |

→ 效果：静态 GTK2 应用**不用 dlopen `im-ibus.so`**，`GTK_IM_MODULE=ibus` 直接命中内置模块，经 ibus 私有 D-Bus 连 `ibus-daemon`。

#### 1.4、A2 跳过会怎样（`gtkimmodule.c` 的 `lookup_immodule` 逐级回退）

| 顺序 | 行为 | 结果 |
|---|---|---|
| 1 | 按 `GTK_IM_MODULE`（可冒号列表）找模块，`ibus` 没有 | 警告 `No IM module matching GTK_IM_MODULE=ibus found` |
| 2 | XSETTINGS / extension point 扫描 | 无 |
| 3 | 落到 `gtk-im-context-simple` | **只能打 ASCII，中文输入不可用**（程序不崩，是打不出中文/无候选） |

**例外（不受影响）**：① 目标机有 `im-ibus.so`（动态发行版，或我们装了）→ dlopen 成功；② `GTK_IM_MODULE=ibus:xim` + 有 XIM server（`ibus-x11`）→ 落到 libgtk 内置的 xim（legacy 路径）。

**结论**：纯静态 rootfs（无 `im-ibus.so`、无 XIM）下 A2 跳过 = 中文输入用不了；用**动态输入法**验证时完全无感。

#### 1.5、要带上 A2 需要做什么

**不需要完整链**（deps/librime/ibus-rime/panel/setup 都不用），只要一棵**已 configure + make 过的 ibus 源码树**（即「ibus 树」）：

| 树里必须有 | 用途 |
|---|---|
| `client/gtk2/im_ibus_la-ibusim.o`（+ `ibusimcontext.o`、`iconwidget.o`） | 直接合并进 libgtk |
| `src/.libs/libibus-1.0.a` | `ar x` 后合并 |
| 能跑 `make -n -C client/gtk2 im_ibus_la-ibusim.lo` | A2 用该命令重编带 `-DINCLUDE_IM_ibus` 的 `ibusim.o` |

前置与耗时：静态 `libdbus-1.a`（`x-dbus/build.sh dbus`，~30s）、`iso-codes-dev`、gtk2 静态（builder 镜像已有）；`ibus()` 实测 arm64 约 60s（含 configure）、amd64 更快；**每个架构一棵树**（amd64/arm64/armv7 各自，.o/.a 与架构绑定）。

| 方案 | 做法 | 代价 |
|---|---|---|
| **A：构建期现编** | `Dockerfile.builder.gtk224.xx` 的 arch 循环里，`u-gtk b_deps` 之前加 `x-dbus dbus` + `v-ibus ibus`（cross 走 sysroot），A2 自动找到 `$SRCROOT/ibus` | 每 arch +1~2 分钟；镜像层不增 |
| **B：预构建注入** | 每 arch 的 ibus 树打 tarball 放 `tarsrc`（或烤进 base 镜像），构建时解到 `/opt/ibus-$arch`，`IBUS_BUILD=/opt/ibus-$arch sh u-gtk/build.sh b_deps` | 构建几乎零增时，但维护三份预构建产物（占磁盘） |

**建议 A**：不落新产物、不改存储结构，只加构建时间。

#### 1.6、生产镜像 `rootfs` 二进制实测：UPX 解包后无 A2，输入走 XIM（2026-12-18 19:59）

##### 1.6.1、取件与解包方法

- 镜像：`hkccr.ccs.tencentyun.com/infrastlabs/x11-base:rootfs`（**生产**，非 `-dbg`、非 `v3`），`digest sha256:c9c85046…`、image `75523240da9c`、45 小时前（pull 最新）。
- 二进制位置：镜像内 `/rootfs/files1/usr/local/static/...`（`/rootfs/.core-init` 启动时才铺到 `/`，所以直接 `sh -c` 进去看不到 `/usr/local/static`）。
- 解包器用镜像自带 `/rootfs/files1/usr/local/static/3rd/bin/upx`（**UPX 5.3.1**）：

```sh
docker run --rm --entrypoint sh -v /_ext/tmp:/out <img> -c '
  U=/rootfs/files1/usr/local/static/3rd/bin/upx
  $U -d -o /out/x.raw /rootfs/files1/usr/local/static/pcmanfm/bin/pcmanfm
  grep -a -c org.freedesktop.IBus /out/x.raw'
```

- 符号表说明：二进制是 `--strip-all` 的，`nm` 本无符号；改用内容探针 `grep -a`，并在**同一个二进制里同时查到 `im-xim`/`gtk-im-context-simple`**，证明探针有效。

##### 1.6.2、单文件结果

| 二进制 | 日期 | 压缩 → 解包 | `org.freedesktop.IBus` | `IBusIMContext` | `_gtk_immodule_ibus` | `im-xim` | `gtk-im-context-simple` |
|---|---|---|---|---|---|---|---|
| `pcmanfm` | 12-13 02:56 | 6,269,592 → 14,973,448 | **0** | **0** | **0** | 1 | 1 |
| `geany` | 12-10 14:30 | 6,816,396 → 16,498,424 | **0** | **0** | **0** | 1 | 1 |

##### 1.6.3、全量扫描结果（62 个可执行，逐个 UPX 解包 + grep）

| 类别 | 结果 |
|---|---|
| 所有 GTK2 应用（lxtask / mousepad / thunar / pavucontrol / pasystray / gsm / lxappearance / tint2conf / xfce4-display-settings / pcmanfm / geany …） | `ibus=0`、`xim=1` |
| 非 GTK（openbox / tint2 / rofi / scrot / st / Xvnc / xrdp / xrandr …） | `ibus=0`、`xim=0` |

##### 1.6.4、结论与订正

1. **订正（2026-12-18 19:59）**：1.2/1.4 里用「动态 dlopen `im-ibus.so`」解释静态应用的输入体验是**错的**——musl 静态二进制不可能加载 ubt22 的 glibc `im-ibus.so`（用户指正成立）。
2. 生产镜像里的静态程序**确实没有 A2**，只有**内置 xim**。
3. 因此这些程序在 ubt22 上能输入中文，走的是 **XIM 客户端（libgtk 内置）→ `ibus-x11` → 动态 ibus**：`GTK_IM_MODULE=xim` + `XMODIFIERS=@im=ibus` + 服务端 `ibus-daemon -drx`——即「客户端/服务端两家衔接」，只是客户端这家用的是 xim，不是 ibus（用户 2026-12-18 确认「应该走的就是 xim 了」）。
4. 另一条可能：验证时用的是**本地重链过 A2 的那份二进制**（文档记 15.1M）；生产镜像里 pcmanfm 解包后是 **14.97M / 12-13**，A2 验证是 12-01，之后已被非 A2 的新构建覆盖。

### 2、A2 接入方案：ibus 树初始化——方案选型、方案 B 细化与变种 B2（2026-12-18 20:10）

#### 2.1.1、A2 的读取点（代码定位）

| 位置 | 代码 | 说明 |
|---|---|---|
| 调用点 | `u-gtk/build.sh:359` `gtk_ibus_a2`（`gtk()` 末尾，murrine 合并之后） | 只有这一刻需要树 |
| 树路径 | `u-gtk/build.sh:137` `local IBUS="${IBUS_BUILD:-$SRCROOT/ibus}"` | 默认与 `v-ibus/build.sh` 的 `$SRCROOT/ibus` **同一路径** |
| 读取的三样 | `client/gtk2/im_ibus_la-{ibusim,ibusimcontext,iconwidget}.o`、`src/.libs/libibus-1.0.a`、可跑 `make -n -C client/gtk2 im_ibus_la-ibusim.lo` | 最后一条要求树**已 configure**（有 Makefile） |

结论：只要在 `gtk()` 之前把 `$SRCROOT/ibus` 建出来，A2 自动生效，`gtk_ibus_a2()` 逻辑不用改。

#### 2.1.2、三方案对比

| 方案 | 做法 | 新增代码 | 耗时/架构 | 主要缺点 |
|---|---|---|---|---|
| **A 复用 v-ibus `ibus()`** | u-gtk 直接调 `v-ibus/build.sh ibus`（连装带链） | ~15 行 | dbus ~30s + ibus ~60s | 会把 ibus 装进 `$ROOT/usr/local/static/ibus`（副作用）、多链 daemon/memconf 浪费时间 |
| **B u-gtk 内自建树** | u-gtk 新写 configure+`make -C src`+`make -C client/gtk2` | ~80 行 | ~40s | 要复制 cross 全部坑（见 2.1.3 表），两处维护易漂移 |
| **C 预构建注入** | 每 arch 树打 tarball 放 `tarsrc`，`IBUS_BUILD=/opt/ibus-$arch` | 构建侧 ~5 行 | 近 0 | 维护三份产物、占磁盘（当前仅剩 1.5G） |

#### 2.1.3、方案 B 细化（u-gtk 内自建树）

新增 `ibus_a2_prep()`（放在 `gtk_ibus_a2()` 旁边），步骤：

1. **增量判据**：`$SRCROOT/ibus/src/.libs/libibus-1.0.a` 与 `client/gtk2/im_ibus_la-ibusim.o` 都在 → `log "A2: reuse ibus tree"` 返回。
2. **取源**：`/src/v-ibus/ibus-1.5.35.tar.gz` 优先（tarsrc 缓存），否则 `gitclone $GITHUB/ibus/ibus --branch=1.5.35`。
3. **前置**：`libdbus-1.a`（缺则 `x-dbus/build.sh dbus`）、`iso-codes iso-codes-dev`（`xx-apk`/native `apk`）。
4. **补丁（幂等）**：`ibus-1.5.35-main.c.patch`、`u-gtk/ibus-ibusim-gmodule-check-init.patch`。
5. **configure**：`--enable-gtk2 --disable-gtk3 --disable-gtk4 --disable-libnotify --disable-introspection --disable-vala --disable-appindicator --disable-systemd-services --disable-dconf --enable-memconf --disable-wayland --disable-emoji-dict --disable-unicode-dict --enable-xim --enable-static --disable-shared --disable-tests --prefix=/usr/local/static/ibus $CROSS_HOST`。
6. **只编需要的**：`make -C src -j$(nproc)` + `make -C client/gtk2 -j$(nproc)`（不链 daemon/memconf、不 install）。

**必须一起复制的 cross 细节**（否则 cross 架构直接失败）：

| 细节 | 来源 |
|---|---|
| host glib 工具（`glib-compile-resources`/`genmarshal`/`mkenums`）指 `/usr/bin` + 去 sysroot `-L` | v-ibus `ibus()` |
| `$(noinst_PROGRAMS): CC=$(CC_FOR_BUILD)` sed 启用（host tool 走动态 gcc） | v-ibus `ibus()` |
| `export LDFLAGS="${LDFLAGS//--as-needed /}"`（不能写成 `make LDFLAGS=`） | v-ibus `ibus()` |
| `libgcc_s.a` 补桩（`libgcc_eh.a` 复制） | v-ibus 顶部 cross 块 |
| `PKG_CONFIG_LIBDIR`/`PKG_CONFIG_SYSROOT_DIR` + `IBUS_LIBS` 前缀 `-L$ROOT/...` | v-ibus cross 块 |
| `src/ibusemojigen.h`/`ibusunicodegen.h` 空占位 | v-ibus `ibus()` |

→ 这 6 条 = 方案 B 的**主要成本**：复制即漂移风险。

#### 2.1.4、变种 B2：处理块下沉到 `v-ibus/build.sh`，两边复用（推荐）

把「建树」逻辑从 `ibus()` 里抽成可复用函数，放 `v-ibus/build.sh`（单一事实来源），u-gtk 只调用：

| 新增/改动 | 位置 | 内容 |
|---|---|---|
| `a2_prereq()` | `v-ibus/build.sh` | 轻量前置：`libdbus-1.a`（缺则 `x-dbus dbus`）+ `iso-codes iso-codes-dev`（**不**跑 `deps()`，不建 glog/leveldb/yaml/marisa/opencc） |
| `ibus_tree()` | `v-ibus/build.sh` | 取源 → 幂等补丁 → configure → `export LDFLAGS` → `make -k -j$(nproc) LIBS="$IBUS_LIBS"` → 断言 `src/.libs/libibus-1.0.a` + `client/gtk2/im_ibus_la-ibusim.o` 存在 |
| `ibus()` 重构 | 同上 | 改为 `ibus_tree` + 手工直链 daemon/memconf + `make -k install`（消除同文件内重复的 configure/sed 段） |
| case 入口 | 同上 | `a2prep) doExec ibus_tree ;;` |
| `ibus_a2_prep()` | `u-gtk/build.sh` | 增量跳过 → `doExec /src/v-ibus/build.sh a2prep`；`v-ibus/build.sh` 不存在时 `log + return 0`（保持"缺树则 SKIP"的旧行为） |

**B2 相对 A/B 的取舍**

| 维度 | A（复用 ibus()） | B（u-gtk 自建） | **B2（下沉+复用）** |
|---|---|---|---|
| cross 细节维护 | 单一 | 重复两份 | **单一（v-ibus）** |
| 构建耗时/arch | ~90s（dbus+ibus+链接+安装） | ~40s | **~40~60s（只建树）** |
| 副作用 | 安装 ibus 到前缀 | 无 | **无**（只有构建树） |
| 可独立验证 | 是 | 是 | **是（`v-ibus/build.sh a2prep`）** |
| 脚本耦合 | 低 | 无 | 中（u-gtk 依赖 v-ibus 存在，已做降级） |

#### 2.1.5、接线与运行细节（B2）

- **调用点**：`u-gtk/build.sh` 的 `b_deps` 里，`doExec /src/u-gtk/build.sh gdk_pixbuf` 之后、`doExec /src/u-gtk/build.sh gtk` 之前（gtk2/glib/dbus 的 pc 此时已齐）。
- **每架构隔离**：并行模式 `SRCROOT=$WS/src`（`/tmp/ws-gtk224-<arch>/src`），串行 `/tmp`；v-ibus 用同一个 `$SRCROOT`，三架构天然各一棵树。
- **构建期自检**：`gtk()` 的 A2 之后加断言 `nm ./gtk/.libs/libgtk-x11-2.0.a | grep -c ' T _gtk_immodule_ibus_init'` = 1，否则 `exit 1`（防止再出现静默 SKIP）。
- **CI 落点**：`compile/builder/Dockerfile.builder.gtk224.xx` **不用改**——`b_deps` 内部已接线；只有要拆并行粒度时才动它。

#### 2.1.6、成本与风险

| 项 | 估算 |
|---|---|
| 构建时间 | +40~60s/架构（并行模式下被 group 并发掩盖） |
| 体积 | libgtk `.a` +~1MB（3 个模块对象 + libibus 全成员），每个静态应用 +0.5~1MB |
| 磁盘 | 构建树在 `/tmp/ws-.../src/ibus`，收尾被 `xx-clear.sh intermediate` 清掉，不落镜像层 |
| 风险 | `x-dbus dbus` 依赖网络/tarball 缓存；`iso-codes` 需 apk；`v-ibus/build.sh` 缺失时降级为 SKIP |

#### 2.1.7、开工前验证顺序（不改仓库）

1. `br-clean-test`：`v-ibus/build.sh a2prep`（B2 新入口，验证只建树、约 40~60s）。
2. `nm`/`ls` 断言：`src/.libs/libibus-1.0.a`、`client/gtk2/im_ibus_la-ibusim.o`。
3. 有 gtk 构建树则直接跑 `u-gtk gtk()` 的 A2 段；无则 `u-gtk/build.sh gtk`（10~20 分钟，盯内存/磁盘）。
4. 静态探针（GtkEntry）在 Xvnc 上 `GTK_IM_MODULE=ibus` 打 `nihao`，**服务端用动态 ibus**（`ibus-daemon -drx`）——复刻真实场景：静态客户端（A2）+ 动态服务端。
5. 通过后再改两个脚本，各一个单文件 commit。

#### 2.1.8、待拍板

1. **B2 是否定案**（处理块下沉 `v-ibus/build.sh`，u-gtk 只调用）。
2. 是否同时把 `v-ibus/build.sh` 的 `ibus()` 重构为「`ibus_tree` + 链接 + 安装」（消除同文件重复）。
3. A2 带来的 libgtk/应用体积 +0.5~1MB 是否可接受；不可接受则维持现状（生产镜像走 XIM）。

#### 2.1.9、定案：采用 B2（2026-12-18 20:14）

用户 2026-12-18 20:14 拍板：体积与改动均可接受，采用 **B2**——「建树」处理块下沉到 `v-ibus/build.sh`，u-gtk 只留薄封装调用。

| 定案项 | 结论 |
|---|---|
| 方案 | **B2**（`ibus_tree` 放 v-ibus，u-gtk 调 `a2prep`） |
| `ibus()` 重构 | 同意：`ibus()` = `ibus_tree` + 手工直链 daemon/memconf + `make -k install`（configure/sed 只留一份） |
| 体积 | 接受：libgtk `.a` +~1MB，每静态应用 +0.5~1MB |

**代码骨架（待实现）**

```sh
# v-ibus/build.sh
function a2_prereq(){   # 只补两样，不跑 deps()
  [ -f $ROOT/usr/local/static/dbus/lib/libdbus-1.a ] || doExec x-dbus dbus
  xx-apk info -e iso-codes-dev >/dev/null 2>&1 || xx-apk add iso-codes iso-codes-dev
}
function ibus_tree(){   # 只出树：不链 daemon/memconf、不 install
  a2_prereq; ...取源/幂等补丁/占位头...; ./configure <同参数> $CROSS_HOST
  export LDFLAGS="${LDFLAGS//--as-needed /}"
  make -k -j$(nproc) LIBS="$IBUS_LIBS"
  [ -f src/.libs/libibus-1.0.a ] && [ -f client/gtk2/im_ibus_la-ibusim.o ] || exit 1
}
case a2prep) doExec ibus_tree ;;   # u-gtk 调用入口

# u-gtk/build.sh
function ibus_a2_prep(){
  [ -f "$SRCROOT/ibus/src/.libs/libibus-1.0.a" ] && \
  [ -f "$SRCROOT/ibus/client/gtk2/im_ibus_la-ibusim.o" ] && { log "A2: reuse ibus tree"; return 0; }
  [ -f /src/v-ibus/build.sh ] || { log "A2: v-ibus/build.sh absent, keep SKIP"; return 0; }
  doExec /src/v-ibus/build.sh a2prep || exit 1
}
# b_deps: gdk_pixbuf 之后、gtk 之前调用
```

**构建期自检**：`gtk()` 的 A2 之后断言 `nm ./gtk/.libs/libgtk-x11-2.0.a | grep -c ' T _gtk_immodule_ibus_init'` = 1，否则 `exit 1`。

#### 2.1.10、B2 落地与验证结果（2026-12-18 21:18）

**提交**：`20544747`（`compile/src/v-ibus/build.sh`）、`e9147b76`（`compile/src/u-gtk/build.sh`）。

| 文件 | 改动 |
|---|---|
| `v-ibus/build.sh` | 新增 `a2_prereq()`（dbus 静态 + iso-codes，不跑 `deps()`）、`ibus_tree()`（只出树，契约自检）、`case a2prep`；`ibus()` 改为 `ibus_tree` + 手工直链 + `make -k install` |
| `u-gtk/build.sh` | `b_deps` 里 gtk 前调 `ibus_a2_prep()`（增量复用 / 调 `v-ibus a2prep`）；`gtk()` 内加 `_gtk_immodule_ibus_init` 硬断言；修命令捕获与守卫 |

**实测结果**

| 项 | 结果 |
|---|---|
| `v-ibus a2prep`（干净容器，dbus 现建） | RC=0；`libdbus-1.a` 2.05MB、`libibus-1.0.a` 946KB、`im_ibus_la-ibusim.o` 生成 |
| `v-ibus a2prep` arm64（sysroot） | RC=0；`libibus-1.0.a` 1.01MB |
| **A2 合并**（用镜像自带 ws gtk 树实跑 `gtk_ibus_a2`） | RC=0；`_gtk_immodule_ibus_init`=**1**、libibus 对象 **39**、im 模块对象 **4**、库 **9.79MB → 10.79MB**（+1MB，与预估一致） |
| `v-ibus ibus` native 回归 | RC=0；daemon 3.8M / memconf 3.6M / libibus 946K；`xx-verify --static`=0 |
| `v-ibus ibus` arm64 回归 | RC=0；aarch64 静态；`xx-verify --static`=0 |

**测试中揪出并修掉的 4 个坑**

| # | 坑 | 现象 | 修法 |
|---|---|---|---|
| 1 | dbus 装错目录 | `a2_prereq` 调 `x-dbus` 时继承了 `TARGETPATH=/usr/local/static/ibus` → dbus 装进 ibus 前缀，configure 报 `Package 'dbus-1' not found` | 子 shell 内显式 `TARGETPATH=/usr/local/static/dbus` |
| 2 | ibusim 守卫判据错 + patch 不匹配 | `grep g_module_check_init` 在上游文件里本就存在 → 永远"已打补丁"跳过；仓库 `ibus-ibusim-gmodule-check-init.patch` 的上下文对 1.5.35 tarball **不匹配**（Hunk #1 FAILED） | 判 `#ifndef INCLUDE_IM_ibus` + `sed` 就地包裹上游函数（v-ibus / u-gtk 两处同法） |
| 3 | A2 抓不到编译命令 | 树刚编完 `make -n` 报 up-to-date（`make -B` 本机 make 也不打印）→ `IBCMD` 空 → `A2 FAIL: compile cmd NOT captured` | 捕获前 `touch "$IBUS/client/gtk2/ibusim.c"` |
| 4 | cross 编译器名不匹配 | 捕获命令的 sed 只认 `gcc`，cross 树是 `xx-clang` | `sed -n 's#^.* \(xx-clang\|gcc\) #\1 #p'` |

**未验证项**

- **cross 的 A2 合并**未实跑（本机没有 cross 的 gtk 构建树），只验了 native 合并。
- `u-gtk b_deps` 全链未整跑，只单独验证了 `ibus_a2_prep` / `gtk_ibus_a2` / `ibus()` 三段。

#### 2.1.11、CI amd64 失败定位与修复：apk 锁冲突（2026-12-19 02:19）

**现象**：CI 构建 `alpine-builder-gtk224-3` 报 `gtk224 静态产物分析: FAILED`，报告首行 `KEY /usr/lib/libgtk-x11-2.0.a MISSING`（amd64 native，date 17:00 UTC = 02:00 CST，**含 A2 改动**）。

**定位**：拉最新 hkccr 镜像（`46be76e8759a`），读镜像内 `/tmp/ws-gtk224-amd64/logs/amd64.log`：

```
>>> [native] A2: preparing ibus tree via v-ibus/build.sh a2prep
...
ERROR: Unable to lock database: temporary error (try again later)
ERROR: Failed to open apk database: temporary error (try again later)
>>> [native] A2: iso-codes MISSING
== doExec FAIL: bash /src/v-ibus/build.sh a2prep (rc=1) ==
>>> [native] A2: ibus tree prep FAILED
```

即：`b_deps` 在 gtk 之前调 `a2prep` → `a2_prereq` 装 `iso-codes` 时，apk 数据库被**并行构建的其它架构进程**锁住 → `xx-apk add` 直接失败 → `a2prep` 退出 → `gtk()` 从未执行 → `libgtk-x11-2.0.a` 不存在。

**修复**（`compile/src/v-ibus/build.sh`，commit `cf251c8e`）：

| 改动 | 说明 |
|---|---|
| 先查 `.pc` 文件 | `$ROOT/usr/lib/pkgconfig/iso-codes.pc` 或 `$ROOT/usr/share/pkgconfig/iso-codes.pc` 存在 → 完全不碰 apk（常见路径零锁竞争） |
| `xx-apk add` 重试 | 不存在才装；失败重试 40 次 × 3s，仍失败才报 `A2: iso-codes MISSING (…apk 锁冲突)` |

**验证**

| 场景 | 结果 |
|---|---|
| 人为 `flock /lib/apk/db/lock` 占用 20s 后跑 `a2_prereq` | RC=0，日志 `A2: iso-codes installed (apk retry=7)`（等待约 21s 后成功） |
| 已装 iso-codes 再跑 `a2_prereq` | 走 `.pc` 快路径，日志无 `iso-codes installed`（未调用 apk） |
| 新镜像里整跑 `v-ibus/build.sh a2prep` | RC=0，`libibus-1.0.a` 946KB + `im_ibus_la-ibusim.o` 生成 |

**订正**：先前用 `date: 2026-12-18 17:00` 判断"构建早于 A2 提交"是错的——该时间是**容器 UTC**，对应 CST 02:00（12-19），确实包含 A2 改动。

#### 2.2、CI amd64 失败定位与修复（2026-12-19 05:35）

##### 2.2.1、答复全文：现象、根因、修复、验证

**现象**：CI 构建 `alpine-builder-gtk224-3` 报 `gtk224 静态产物分析: FAILED`，报告首行 `KEY /usr/lib/libgtk-x11-2.0.a MISSING`（amd64 native，报告 `date: 2026-12-18 17:00` 是**容器 UTC** = CST 12-19 02:00，确实包含 A2 改动）。

**根因**（拉 hkccr 最新镜像 `46be76e8759a`，读镜像内 `/tmp/ws-gtk224-amd64/logs/amd64.log`）：

```
>>> [native] A2: preparing ibus tree via v-ibus/build.sh a2prep
...
ERROR: Unable to lock database: temporary error (try again later)
ERROR: Failed to open apk database: temporary error (try again later)
>>> [native] A2: iso-codes MISSING
== doExec FAIL: bash /src/v-ibus/build.sh a2prep (rc=1) ==
>>> [native] A2: ibus tree prep FAILED
```

并行构建三个架构时 apk 数据库被其它进程锁住 → `xx-apk add iso-codes` 直接失败 → `a2prep` 退出 → `gtk()` 从未执行 → `libgtk-x11-2.0.a` 不存在。

**第一版修复**（`cf251c8e`）：`a2_prereq` 先查 `.pc`（已装则完全不碰 apk），没装才 `xx-apk add` 并重试 40×3s。

**验证（第一版）**

| 场景 | 结果 |
|---|---|
| 人为 `flock /lib/apk/db/lock` 占用 20s 后跑 `a2_prereq` | RC=0，`A2: iso-codes installed (apk retry=7)`（等约 21s） |
| 已装 iso-codes 再跑 | 走 `.pc` 快路径，未调用 apk |
| 新镜像里整跑 `v-ibus/build.sh a2prep` | RC=0，`libibus-1.0.a` + `im_ibus_la-ibusim.o` 正常 |

##### 2.2.2、项目既有 apk 锁：本来就有，只是没走它

复核 `compile/src/common.sh:211-223`：

| 实现 | 位置 | 行为 |
|---|---|---|
| native `apk()` 包装器 | `common.sh:219-223` | `REAL_APK=$(command -v apk)`；`WS_LOCK` 非空（并行）时 `flock /tmp/apk-parallel.lock "$REAL_APK" "$@"`，串行直通 |
| `xx-apk` | docker-library `xx` wrapper | 自带 `/var/lock/xx-apk` 的 `flock -x`（cross 用） |

即：**native 与 cross 是两把不同的锁**。第一版修复一律调 `xx-apk`，在 native（amd64）上就等于绕开了 `apk()` 包装器 → 仍会与其它架构的 `apk`（持有 `/tmp/apk-parallel.lock`）撞真实 DB 锁，只是靠重试掩盖。

##### 2.2.3、最终修复与验证（走既有锁）

`compile/src/v-ibus/build.sh`（commit `b31f01fc`）：

```sh
_apk_cmd=apk; [ -n "$XX_CROSS_FILE" ] && _apk_cmd=xx-apk
until $_apk_cmd add iso-codes iso-codes-dev >/dev/null 2>&1; do ... done
```

| 场景 | 结果 |
|---|---|
| `WS_LOCK=1` + 人为占住 `/tmp/apk-parallel.lock` 15s 后跑 `a2_prereq` | RC=0，`A2: iso-codes installed (apk retry=0)`（flock 包装器排队，首次即成功，无 ELOCKED） |
| `.pc` 已存在 | 不调用 apk（快路径） |
| cross（arm64） | 仍走 `xx-apk`（其自带 `/var/lock/xx-apk` 串行化） |

保留重试循环作为兜底（例如 xx-apk 的锁与 DB 锁不同源时）。

#### 2.3、armv7 失败定位与修复：宿主工具用了 target 头文件（2026-12-19 06:30）

##### 2.3.1、答复全文：现象、根因、修复、验证

**现象**：最新 CI 镜像（hkccr `94980e404fed`）报告 armv7 失败：

```
FAIL_MODULE  bash /src/v-ibus/build.sh a2prep (rc=1)
FAIL_LOG     /usr/local/static/.temp1/../.logs/armv7l/doExec/u-gtk/bash_src_v-ibus_build.sh_a2prep.log
FAIL_LOG2    /tmp/ws-gtk224-arm-v7/logs/arm-v7.log
```

`arm-v7.log` 关键行：

```
undefined reference to `__stat_time64'
undefined reference to `__lstat_time64'
collect2: error: ld returned 1 exit status
make[3]: *** [Makefile:1261: gen-internal-compose-table] Error 1
>>> [armv7l] ibus tree: libibus-1.0.a MISSING
```

**根因**

| 事实 | 证据 |
|---|---|
| 失败的是**宿主工具** `gen-internal-compose-table`（noinst_PROGRAMS，用 `CC_FOR_BUILD=gcc` 编） | 目标名在报错行里 |
| 该对象是 **x86-64** | `file gen_internal_compose_table-ibuscomposetable.o` → `ELF 64-bit LSB relocatable, x86-64` |
| 但它用 **armv7 sysroot 头文件**编译 | `src/Makefile` 的 `glib_cflags` 全是 `-I/armv7-alpine-linux-musleabihf/usr/include/...` |
| armv7（32 位 musl）头文件把 `stat` 重定向到 `__stat_time64` | `/armv7-.../usr/include/sys/stat.h:114` `__REDIR(stat, __stat_time64);` |
| 宿主 x86-64 musl 没有这些符号 | 链接报 undefined |

arm64/x86_64 头文件没有 time64 重定向，所以只有 armv7 暴露。

**修复**（`compile/src/v-ibus/build.sh`，commit `730818ba`）：cross 时给 noinst_PROGRAMS 覆盖宿主 glib cflags：

```sh
_HGLIBC=$(env -u PKG_CONFIG_LIBDIR -u PKG_CONFIG_SYSROOT_DIR -u PKG_CONFIG_PATH pkg-config --cflags glib-2.0)
sed -i "/^\$(noinst_PROGRAMS): LDFLAGS=\$(LDFLAGS_FOR_BUILD)/a \$(noinst_PROGRAMS): glib_cflags=$_HGLIBC" src/Makefile
```

（`glib_libs` 的 sysroot `-L` 早已由既有 sed 去掉，宿主链接自然用宿主 glib。）

**验证**：新镜像里 `TARGETPLATFORM=linux/arm/v7` 整跑 `v-ibus/build.sh a2prep`：

| 检查 | 结果 |
|---|---|
| RC | 0，日志 `ibus tree ready` |
| `src/.libs/libibus-1.0.a` | 749KB，ar 内含 `libibus_1_0_la-ibuscomposetable.o` |
| `client/gtk2/im_ibus_la-ibusim.o` | 2.3KB（A2 所需） |
| `__stat_time64` 报错 | 0 次 |

### 3、rootfs-dbg 验收：pcmanfm / bulkrename 是否带上 A2（问 + 答，2026-12-19 10:44）

#### 3.1、问（用户原文）

> 你取hkccr最新rootfs-dbg，看pcmanfm是否带上了ibus A2方案的代码符号
>
> （补充）只有pcmanfm bulkrename 新编译了，其他程序是旧的

#### 3.2、镜像与取件方法

| 项 | 值 |
|---|---|
| 镜像 | `hkccr.ccs.tencentyun.com/infrastlabs/x11-base:rootfs-dbg`（**tag 无 v3**，旧的 `rootfs-v3-dbg` 已不再更新） |
| image | `d78eb1933753`，构建于 23 分钟前（302MB） |
| 取件路径 | `/rootfs/files1/usr/local/static/<app>/bin/<bin>`（`/rootfs/.core-init` 启动时才铺到 `/`） |
| 解包器 | `/rootfs/files1/usr/local/static/3rd/bin/upx`（UPX 5.3.1） |

```sh
docker run --rm --entrypoint sh -v /_ext/tmp:/out <img> -c '
  U=/rootfs/files1/usr/local/static/3rd/bin/upx
  $U -d -o /out/x.raw /rootfs/files1/usr/local/static/pcmanfm/bin/pcmanfm
  grep -a -c org.freedesktop.IBus /out/x.raw'
```

符号说明：二进制是 `--strip-all` 的，`_gtk_immodule_ibus_init` 这类**符号名查不到属正常**；判据用内容探针（`org.freedesktop.IBus` / `IBusIMContext`），并以 `im-xim` 作为"探针有效"的对照。

#### 3.3、pcmanfm 结果（A2 已带上）

UPX 解包：6,369,720 → **15,268,536** 字节（上一版 rootfs 里是 14,973,448，**+295KB**）。

| 探针 | 结果 | 判定 |
|---|---|---|
| `org.freedesktop.IBus` | **4** | ✅ |
| `IBusIMContext` | **1** | ✅ |
| `im-xim` | 1 | 内置 xim 仍在 |
| `gtk-im-context-simple` | 1 | 兜底仍在 |
| `_gtk_immodule_ibus_init` | 0 | 二进制 strip 后符号名不可见，正常 |

#### 3.4、其他 GTK 应用（仍为旧构建，无 A2）

| 应用 | 文件日期 | `org.freedesktop.IBus` | `IBusIMContext` | `im-xim` |
|---|---|---|---|---|
| **pcmanfm** | **12-19 02:08** | **4** | **1** | 1 |
| geany | 12-10 14:30 | 0 | 0 | 1 |
| thunar | 12-16 14:10 | 0 | 0 | 1 |
| lxtask(lxde) | 12-09 16:42 | 0 | 0 | 1 |
| mousepad | 12-16 14:09 | 0 | 0 | 1 |
| pavucontrol | 12-09 17:38 | 0 | 0 | 1 |
| lxappearance | 12-09（旧） | 0 | 0 | 1 |
| gpicview / engrampa / gsm | 12-09 / 12-16 | 0 | 0 | 1 |
| xfce4-display-settings | 12-16 | 0 | 0 | 1 |

原因：本次 rootfs 构建只有 `pcmanfm`、`bulkrename` 两个 stage 被重新编译，其余应用命中旧缓存/旧 compile 镜像。

#### 3.5、bulkrename 结果（同样已带上）

| 探针 | 结果 |
|---|---|
| `org.freedesktop.IBus` | **4** |
| `IBusIMContext` | **1** |
| 解包后大小 | 15,063,544 |

同批扫描的非 GTK 二进制（`su-exec` / `lrz` / `lsz`）均为 0，符合预期。

#### 3.6、结论

1. **A2 链路已打通**：新 builder（含 A2）→ pcmanfm / bulkrename 重编 → 二进制里出现 ibus im 模块内容。
2. 其余静态 GTK2 应用仍是旧构建（无 A2），需让 compile 镜像整体重建（不命中旧缓存）后再重建 rootfs。
3. 验收方法：对 `/rootfs/files1/usr/local/static/*/bin/*` 逐个 UPX 解包，统计 `org.freedesktop.IBus` / `IBusIMContext`（`im-xim` 作对照）。

### 4、x-dbus 重构：app_/lib_ 拆分与版本化命名（2026-12-19 11:50）

#### 4.1、最终方法清单（确认版）

**需求（用户 2026-12-19 拍板）**

| # | 要求 |
|---|---|
| 1 | 现有 `dbus` 拆成 `app_dbus` / `lib_dbus`：前者 Dockerfile 建程序用，后者 xfce4/ibus 静态链接用 |
| 2 | 其他程序方法统一前缀 `app_`（如 `dbus_notify` → `app_dbus_notify`；该函数实际不存在，忽略） |
| 3 | `dbus_glib` → `lib_dbus_glib` |
| 4 | 多版本方法带版本号（`1.16.22` → `v116`，去小版本、去小数点、前缀 v），case 里做名字转换 |
| 5 | 内部方法前缀 `base_`（不串 dbus）；不要为「一次能出全」的场景再拆薄壳方法 |

**dbus-glib 定位**

| 问题 | 答案 |
|---|---|
| 是什么 | `dbus-glib` 0.112，GObject 风格的 DBus 绑定库，产物 `libdbus-glib-1.a` |
| 谁用 | 只有 **v-xfce4**（`xfconf`/`exo`/`garcon` 链 `-ldbus-glib-1`）；gsm(v-sysmonitor) 已去掉该依赖 |
| 两个 dbus 版本都要吗 | 它只有 0.112 一个版本，与 dbus 1.12/1.16 无关；两版 dbus 都能配它 |
| 是否合并 | **已合并**：`lib_dbus_v116` / `lib_dbus_v112` 末尾各调一次内部 `base_glib`，外部不再有 `lib_dbus_glib` 入口 |

**内部函数（前缀 `base_`，不串 dbus）**

| 名称 | 作用 |
|---|---|
| `base_cross` | 交叉环境初始化 |
| `base_fetch` | dbus 1.12.26 tarball 获取 |
| `base_fetch_glib` | dbus-glib tarball 获取 |
| `base_src_v116` | 1.16 取源 + expat 补丁 + meson setup |
| `base_glib` | 编/装 `libdbus-glib-1.a`（被两个 lib 函数各调一次） |

**对外函数（每版只有 lib + app 两个）**

| 名称 | 作用 |
|---|---|
| `lib_dbus_v116` | 1.16 库：`libdbus-1.a` + `dbus-1.pc` + 头 + `libdbus-glib-1.a` |
| `app_dbus_v116` | 1.16 程序：先 `lib_dbus_v116`，再一次建 `dbus-daemon`/`dbus-send`/`dbus-launch` + conf |
| `lib_dbus_v112` | 1.12 库：同上（Autotools 路径） |
| `app_dbus_v112` | 1.12 程序：先 `lib_dbus_v112`，再一次建三个程序（原 send/launch 方法已并入） |

**已删除**：`app_dbus_send_v116`、`app_dbus_launch_v116`、`app_dbus_send_v112`、`app_dbus_launch_v112`、`lib_dbus_glib`、`dbus`、`dbus_1_16_4`、`dbus_1_12_26`、`dbus_send_1_12_26`、`dbus_launch_1_12_26`。

**case（6 条有效入口）**

```sh
cache)          down_catfile $DBUS_URL > /dev/null ;;
app_dbus)       doExec app_dbus_v116 || exit 1 ;;   # 默认 1.16
lib_dbus)       doExec lib_dbus_v116 || exit 1 ;;
app_dbus_v112)  oneBuild app_dbus_v112 ;;
lib_dbus_v112)  doExec lib_dbus_v112 || exit 1 ;;
b_deps)         ... ;;
*)              oneBuild $1 ;;
```

**调用处（3 处）**

| 文件 | 调用 | 得到 |
|---|---|---|
| `compile/src/v-ibus/build.sh:208` | `lib_dbus` | 库 + glib |
| `compile/src/v-xfce4/build.sh:775` | `lib_dbus`（原两次调用合成一次） | 库 + glib |
| `compile/src/Dockerfile:594` | `app_dbus`（原三行合成一行） | 库 + glib + 三个程序 |

#### 4.2、实跑验证（2026-12-19 12:00）

**native（amd64，干净目录 `/usr/local/static/dbus` + `/usr/local/lib/libdbus-glib-1.a`）**

| 步骤 | 结果 |
|---|---|
| `lib_dbus` | RC=0；产物只有 `lib/libdbus-1.a`、`lib/pkgconfig/dbus-1.pc`、`include/dbus-1.0/…`、`lib/dbus-1.0/…`；**无 `bin/`** |
| `lib_dbus` 附带 dbus-glib | `/usr/local/lib/libdbus-glib-1.a` 281,874 字节 |
| `app_dbus` | RC=0；`bin/` 9 个程序，`dbus-daemon` 596,136 字节，`file` = 静态 x86-64 |

**cross（arm64，sysroot `/aarch64-alpine-linux-musl`）**

| 步骤 | 结果 |
|---|---|
| `lib_dbus` | RC=0；sysroot `libdbus-1.a` 2,101,344 字节（aarch64）、`/usr/local/lib/libdbus-glib-1.a` 293,890 字节；**sysroot 无 `bin/`** |
| `app_dbus` | RC=0；二进制按设计装最终路径 `/usr/local/static/dbus/bin/dbus-daemon`（aarch64，592,064 字节）；run 测试按 cross 规则 SKIP |

**过程中修的一个 bug**：`app_dbus_v116` 调完 `lib_dbus_v116`（其末尾 `base_glib` 会把 cwd 切到 dbus-glib 源码目录）后直接 `ninja -C build` → `ninja: chdir: No such file or directory`。修法：`app_dbus_v116` 在 `lib_dbus_v116` 之后 `cd $SRCROOT/dbus-build/dbus-$DBUS_VER_NEW`。

## 三、CI 链接问题修复（2026-12-19 13:11）

### 1、arm64 panel/setup/x11 链接失败：cross ld 不搜 sysroot 的 /usr/local/lib（2026-12-19 13:11）

#### 1.1、现象、根因、修复、验证

**现象**（CI arm64，`ibus()` 已 `ibus done` 之后）：`PANEL link FAILED`，日志：

```
/usr/bin/linux-arm64-ld: cannot find -lrsvg-2: Invalid argument
/usr/bin/linux-arm64-ld: cannot find -lcroco-0.6: Invalid argument
clang-12: error: linker command failed with exit code 1
```

**根因**

| 事实 | 证据 |
|---|---|
| `panel()` / `setup()` / `x11()` 的 `xx-clang -static` 链接命令**没有 `-L`** | `v-ibus/build.sh` 三条链接命令 |
| native 不暴露 | native GNU ld 默认搜 `/usr/local/lib` |
| cross 缺 `/usr/local/lib` | `xx-clang -static -Wl,--verbose` 实测 `SEARCH_DIR` 只有 `sysroot/lib`、`sysroot/usr/lib` |
| 而 `librsvg-2.a`/`libcroco-0.6.a` 正在 sysroot `/usr/local/lib` | u-gtk b_deps 产物落点 |

**修复**（`compile/src/v-ibus/build.sh`，commit `825361af`）：三条链接各补 sysroot `-L`：

```sh
xx-clang -static -Wl,--strip-all -L$ROOT/usr/local/lib -L$ROOT/usr/lib -o <out> ...
```

**验证**（arm64 新容器，`TARGETPLATFORM=linux/arm64`）

| 目标 | 结果 |
|---|---|
| `ibus()`（先装出 `ibus-1.0.pc`） | RC=0 |
| `panel()` | RC=0；`libexec/ibus-panel` = ELF 64-bit ARM 静态 |
| `setup()` | RC=0；`bin/ibus-setup` = ELF 64-bit ARM 静态 |
| `x11()` | RC=0；`libexec/ibus-x11` = ELF 64-bit ARM 静态 |

**验证顺序坑**：只跑 `a2prep` 后直接跑 `x11()` 会报 `Package 'ibus-1.0' not found`（`a2prep` 只建树、不装 `.pc`）；须先跑 `ibus()`。

### 2、干净环境完整编译验证：x64 + arm64 cross（2026-12-19 14:36）

#### 2.1、方法与结果

容器：`hkccr.ccs.tencentyun.com/infrastlabs/x11-base:alpine-builder-gtk224-3` 新起、`--network host`、`/src` 软链宿主 `compile/src`；`nproc` 桩成 2（宿主仅约 1G 可用内存）。

| 架构 | 步骤 | 结果 |
|---|---|---|
| x64 | `x-dbus/build.sh app_dbus` | RC=0；`bin/dbus-daemon` 596,136B、`lib/libdbus-1.a` 2,048,216B、`/usr/local/lib/libdbus-glib-1.a` 281,874B |
| x64 | `v-ibus/build.sh full` | **RC=0**；`bin/{ibus-daemon,ibus-setup}`、`libexec/{ibus-memconf,ibus-panel,ibus-x11}`、`ibus-engine-rime` 27,137,056B |
| arm64 | `app_dbus`（cross） | RC=0；`dbus-daemon` aarch64 静态 |
| arm64 | `full`（cross） | **RC=0**；`ibus-panel`/`ibus-x11`/`ibus-setup`/`ibus-engine-rime` 全部 **aarch64 静态**；`librime.a` 10,311,432B |

#### 2.2、干净环境暴露并修掉的 5 个坑

| # | 坑 | 现象 | 修法 |
|---|---|---|---|
| 1 | `set -e` 遇上 `[ ] && cmd` | native 时整条 AND-list 返回 1 → 脚本静默退出（无日志） | 改成 `if ...; then ...; else ...; fi` |
| 2 | libnotify 缺 dev 包 | `pkg_check_modules(LIBNOTIFY REQUIRED)` 失败；`rime_main.c:11` 找不到 `libnotify/notify.h` | ibus_rime 自带最小头 + `libnotify.pc` + 桩库（不依赖 apk/网络）；头里用 `struct _GError` 前置声明避免与 glib 冲突 |
| 3 | ICU 只有 `.so` | `No rule to make target '/usr/lib/libicuuc.a'` | deps / ibus_rime 确保 `icu-static icu-dev` |
| 4 | 缺 `libgflags.a` | `No rule to make target '/usr/local/static/deps/lib/libgflags.a'`（Alpine 只有 gflags-dev 的 .so） | 新增 `deps_gflags()`：源码 v2.2.2 cmake 静态构建，deps 里排在 glog 前 |
| 5 | apk 失败无日志 | `apk add ... FAILED (锁冲突重试 40 次)` 看不到原因 | `apk_add_retry` 落 `.apk_retry.log`，最终失败时 `tail -5` |

**apk 锁**：`apk_add_retry` 按架构选命令——native 走 `common.sh` 的 `apk()`（`WS_LOCK` 时 `flock /tmp/apk-parallel.lock`，与各架构 apkdeps 同一把锁），cross 走 `xx-apk`（自带 `/var/lock/xx-apk`）。

### 3、v-ibus 结构整改：case 入口 / 部署目录 / 模块并行（2026-12-19 15:50）

#### 3.1、诊断、方案与拍板

**0、诊断：compile 镜像里 ibus/ibus-rime/deps 缺失的原因**

| 现象 | 根因 |
|---|---|
| 最终镜像 `/rootfs/usr/local/static` 有 `dbus`，但**没有** `ibus`、`ibus-rime`、`deps` | merge 段：`ls /tmp/usr/local/static/ \| while read one; do test -f $one/.buildinfo.txt \|\| rm -rf $one; done`；v-ibus 走 `doExec` 不产生 `.buildinfo.txt` → 三个目录被删 |
| arm64 即使不删也拿不到 | ibus stage 是 `--platform=$BUILDPLATFORM` + cross，产物装到 **sysroot**，而 merge 只 `COPY /usr/local/static` |

**1、case 入口规范化（对齐 w-tint2 / v-xfce4）**

| 现状 | 目标 |
|---|---|
| 7 个并列产品入口（`ibus/panel/x11/setup/ibus_rime` + `full` + 只做 find 的 `b_deps`） | `b_deps`（并行依赖）+ 组件唯一入口 + `*)` 兜底 |

```sh
case "$1" in
cache)  ... ;;
b_deps)                        # 只放依赖，并行 + 组间依赖
  doExec_mark "v-ibus b_deps grp1"
  doExec deps_gflags & doExec deps_glog & doExec deps_leveldb &
  doExec deps_yaml & doExec deps_marisa &
  wait; doExec_check || exit 1
  doExec_mark "grp2"
  doExec deps_opencc & doExec librime &
  wait; doExec_check || exit 1
  ;;
*)  oneBuild $1 ;;             # 兜底：`ibus` 走总装；模块仍可按名单独调
esac
```

| 现名 | 新名 | 说明 |
|---|---|---|
| `ibus`（daemon/memconf/lib） | `ibus_daemon` | |
| `panel` | `ibus_panel` | |
| `x11` | `ibus_x11` | |
| `setup` | `ibus_setup` | |
| `ibus_rime` | 不变 | |
| `a2prep` | 不变（例外） | u-gtk 的 `ibus_a2_prep` 依赖 |
| `full` | **删除**（用户 2026-12-19 拍板） | Dockerfile 改调 `ibus` |

总装：`ibus() { ibus_daemon; <grp2 并行>; }`

**2、部署目录：合并到 `static/ibus` 一个目录（两步一起做）**

现状 3 个目录：`static/ibus`、`static/ibus-rime`、`static/deps`（grep 确认 `static/deps` 只有 v-ibus 用）。

```
/usr/local/static/ibus/
├── bin/        ibus-daemon, ibus-setup
├── libexec/    ibus-memconf, ibus-panel, ibus-x11, ibus-rime/ibus-engine-rime
├── lib/        libibus-1.0.a + pkgconfig
├── include/
├── share/      ibus/component/{memconf.xml,rime.xml}, ibus-rime/icons/, rime-data/
└── 3rd/        glog/leveldb/yaml/marisa/opencc/librime.a + include（= 现 static/deps）
```

| 步 | 内容 | 风险 |
|---|---|---|
| 第一步 | `ibus-rime` 并入 `static/ibus`（`libexec/ibus-rime/`、`share/ibus/component/rime.xml`、`share/ibus-rime/icons/`） | 低，改 cmake `--prefix` + rime.xml 落点 |
| 第二步 | `deps` → `static/ibus/3rd`、`rime-data` → `static/ibus/share/rime-data` | 中，改 `RIME_DATA_DIR` / deps prefix，需重跑 librime + ibus-rime |

**3、用户拍板与补充（2026-12-19）**

| 项 | 结论 |
|---|---|
| `full` 入口 | **删除**，其他照方案 |
| 目录合并 | **两步一起做**（ibus-rime + deps 全并入 `static/ibus`） |
| `.buildinfo.txt` | 用户补充：`oneBuild` 会自动生成（已核 `common.sh`：`oneBuild` 末尾调 `buildinfo_write "$1"`）→ 改用 `oneBuild ibus` 后无需手工写；但 **cross 回拷仍需**（先回拷 sysroot→`/usr/local/static/ibus`，再由 `oneBuild` 写 buildinfo） |
| 模块并行 | 见下表 |

**模块依赖与并行度**

| 模块 | 依赖 | 可否并行 |
|---|---|---|
| `ibus_daemon` | gtk2/glib/dbus（b_deps）+ 自身源码树 | 组 1（必须最先，产出 `libibus-1.0.a` + `ibus-1.0.pc`） |
| `ibus_panel` | `libibus-1.0.a` + gtk2 | 组 2，与 x11/setup/rime 并行 |
| `ibus_x11` | `libibus-1.0.a` + `ibus-1.0.pc` + IMdkit 源码 | 组 2 |
| `ibus_setup` | `libibus-1.0.a` + `ibus-1.0.pc` + gtk2 | 组 2 |
| `ibus_rime` | `libibus-1.0.a` + `librime.a`（b_deps） | 组 2 |

组 2 四者互不写同一路径（各自 `$SRCROOT/ibus-*-build`），可 `doExec ... & wait; doExec_check`。

#### 3.2、实施与验证：x64 + arm64 干净环境（2026-12-19 17:13）

**实施要点**

| 项 | 内容 |
|---|---|
| case | `cache` / `b_deps`（并行两段）/ `a2prep`（例外）/ `*) oneBuild $1`；**`full` 已删除** |
| b_deps 并行 | grp1：`deps_gflags deps_glog deps_leveldb deps_yaml deps_marisa deps_opencc`；grp2：`librime`（cmake `FindOpencc` 需 opencc 已装，**不能与 opencc 并行**） |
| 模块函数 | `ibus_daemon`（原 `ibus`）、`ibus_panel`、`ibus_x11`、`ibus_setup`、`ibus_rime` |
| 总装 | `ibus(){ ibus_daemon; panel/x11/setup/rime 并行; doExec_check; cross 回拷 }` |
| 目录 | 全部并入 `/usr/local/static/ibus`：`3rd/`（原 static/deps）、`libexec/ibus-rime/`、`share/ibus/component/rime.xml`、`share/rime-data/` |
| Dockerfile | `bash /src/v-ibus/build.sh full` → `... ibus` |

**实施中修掉的 2 个坑**

| 坑 | 现象 | 修法 |
|---|---|---|
| librime 与 opencc 并行 | `FindOpencc.cmake:22 Could not find opencc` | opencc 归 grp1，librime 单独 grp2 |
| sysroot apk 返回 1 | `apk add icu-static icu-dev` 文件已装但 rc=1（`1 error` 无明细）→ 重试 40 次后失败 | `apk_add_retry` 每轮失败后查 `apk info -e`，已注册即视为成功 |

**干净环境独立验证**（新容器、`--network host`、`nproc` 桩 2）

| 架构 | 步骤 | 结果 |
|---|---|---|
| x64 | `app_dbus` / `b_deps` / `ibus` | **0 / 0 / 0**；`xx-verify --static ibus-daemon`=0；`static/ibus` 102.6M；`.buildinfo.txt` 24,720B |
| arm64 | `app_dbus` / `b_deps` / `ibus` | **0 / 0 / 0**；`bin/ibus-daemon`、`libexec/ibus-panel`、`libexec/ibus-rime/ibus-engine-rime` 均 aarch64 静态；`.buildinfo.txt` 24,721B |

布局（两架构一致）：

```
/usr/local/static/ibus/{3rd,bin,include,lib,libexec,share}
libexec/{ibus-memconf,ibus-panel,ibus-x11,ibus-rime/ibus-engine-rime}
share/ibus/component/{memconf.xml,rime.xml}
```

### 4、编译产物 3rd 目录裁剪：运行时需要项与可删项（2026-12-21 09:27）

#### 4.1、答复原文（完整内容，含表格）

不能把 `3rd/` 整个目录当作中间依赖删掉。我实测当前镜像 `/usr/local/static/ibus/3rd/` 共 17.3M，其中只有一小部分是运行时需要的。

**运行时也需要的（必须保留）**：

- **`3rd/share/opencc/`**（约 1.2M）：OpenCC 的配置文件（`t2s.json`、`t2tw.json`、`s2t.json` 等）和词典（`*.ocd2`）。
  - librime 的 simplifier（简繁转换）会通过 OpenCC 读取这里的配置。`luna_pinyin.schema.yaml`（`simplifier@zh_simp` / `zh_tw`，`opencc_config: t2tw.json`）、`wubi_trad.schema.yaml`（`s2t.json`）、`cangjie5.schema.yaml`（`simplifier`）都会用到这套配置。
  - librime 按相对名查找 `t2tw.json`/`s2t.json` 时，OpenCC 根据编译进去的 `PKGDATADIR` 继续查找；实际路径就写死在引擎里：把镜像里的 `ibus-engine-rime` 用 UPX 解压后，`strings` 里确实出现 `/usr/local/static/ibus/3rd/share/opencc/`。
  - 删掉后普通拼音（pinyin_simp）能跑，但简繁转换/`luna_pinyin`/`wubi_trad`/`cangjie5` 的 simplifier 会报 `Error initializing opencc`，相关功能不可用。
  - 说明：`librime`/`ibus` 其它代码不引用 `3rd/`（解压全量二进制检查，除这一处外 `3rd` 引用数 = 0）；`rime-data` 已在 build.sh 里移到 `/usr/local/static/ibus/share/rime-data`，不在 3rd 下。

**完全可以不要的（纯构建期中间产物）**：

| 路径 | 大小 | 原因 |
| --- | --- | --- |
| `3rd/lib/*.a`（librime.a、libopencc.a、libglog.a、libgflags.a、libleveldb.a、libmarisa.a、libyaml-cpp.a、libnotify.a 等） | ~13M | 已全部静态链进 `ibus-engine-rime` 等二进制；运行时不再 dlopen/link |
| `3rd/lib/pkgconfig/`、`3rd/lib/cmake/`、`3rd/share/cmake/`、`3rd/lib/libmarisa.la` | 小 | 构建期 pkg-config/CMake 元数据（含绝对路径，运行无用） |
| `3rd/include/` | ~0.7M | 编译头文件（gflags/glog/leveldb/marisa/opencc/yaml-cpp/rime_api 等） |
| `3rd/bin/`（marisa-*、opencc/opencc_dict/opencc_phrase_extract、gflags_completions.sh） | ~2.6M | 构建/调试工具，无任何运行时脚本引用；引擎用静态库不 exec 它们 |
| `libnotify.a` | 小 | 本来就是我们塞的 stub 静态库 |

**结论**：

- 不是整个 `3rd/` 都能删：**保留 `3rd/share/opencc/`（约 1.2M）**，其余 `bin/ include/ lib/ share/cmake/` 可全删，约省 16M。
- 如果想把 `3rd` 目录彻底清空，需要在编译 OpenCC 时把 `CMAKE_INSTALL_PREFIX` 改到最终路径（如 `/usr/local/static/ibus`），让数据落 `/usr/local/static/ibus/share/opencc` 而不是 `3rd/share/opencc`，再重编 ibus-engine-rime；否则直接用当前产物就必须保留该子目录。

## 四、ibus 运行时启动与初始配置（问 + 答，2026-12-19 19:01）

### 1、编译产物就位后如何启动、启动后怎么配置（问 + 答）

#### 1.1、问（用户原文）

> 编译后有程序了，该怎么出启动以及初始配置呢

#### 1.2、产物位置（新布局）

| 路径 | 内容 |
|---|---|
| `static/ibus/bin/ibus-daemon`、`ibus-setup` | 主进程 / 设置 |
| `static/ibus/libexec/ibus-memconf` | 配置服务（`--enable-memconf`，无 dconf 时唯一后端） |
| `static/ibus/libexec/ibus-panel` | 方案 B 面板（候选/托盘） |
| `static/ibus/libexec/ibus-x11` | XIM server（`-x` 时拉起） |
| `static/ibus/libexec/ibus-rime/ibus-engine-rime` | rime 引擎 |
| `static/ibus/share/ibus/component/{memconf.xml,rime.xml}` | 组件注册（daemon 默认扫这里，**不再需要 `IBUS_COMPONENT_PATH`**） |
| `static/ibus/share/rime-data/` | `RIME_DATA_DIR`（编进引擎） |
| `static/ibus/lib/libibus-1.0.a`、`include/` | 供 A2 / 下游链接 |

#### 1.3、启动前环境变量

| 变量 | 值 | 说明 |
|---|---|---|
| `GTK_IM_MODULE` | `ibus` | 静态 GTK2 走 A2 内置模块；无 A2 的走 `im-ibus.so` |
| `XMODIFIERS` | `@im=ibus` | 非 GTK（st 等）走 XIM；`-x` 时必设 |
| `QT_IM_MODULE` | `ibus` | Qt 应用 |
| `HOME` | 同一用户（如 `/home/headless`） | daemon 把私有 bus 地址写 `~/.config/ibus/bus/<machine>-<display>` |

#### 1.4、启动命令

```sh
# 1) daemon（自带私有 D-Bus，不依赖 session bus）
/usr/local/static/ibus/bin/ibus-daemon -d -R \
  -p /usr/local/static/ibus/libexec/ibus-panel \
  -c /usr/local/static/ibus/libexec/ibus-memconf

# 2) 取地址（命令行查询/调试用；客户端会自动读同一文件）
export IBUS_ADDRESS=$(grep ^IBUS_ADDRESS ~/.config/ibus/bus/* | cut -d= -f2- | tr -d '\n')
```

- `-R`：panel/config 挂了自动重启。
- **必须显式 `-p <路径>`**：`-p default` 是按组件名找 `org.freedesktop.IBus.Panel`，我们没有 panel.xml，会报 `Can not execute default panel program` 直接退出。
- `-c` 可省（`memconf.xml` 已装，`default` 能查到），显式写更稳。
- XIM 兜底：`ibus-daemon -x -p disable -c disable --replace --daemonize`（候选窗由 `ibus-x11` 自绘；`XIM_SERVERS` 残留时 `xprop -root -remove XIM_SERVERS`）。

#### 1.5、启动后必做的初始配置

| # | 事项 | 做法 |
|---|---|---|
| 1 | 引擎注册 | 已自动：`share/ibus/component/rime.xml` 就在 daemon 扫描路径里，无需环境变量 |
| 2 | 全局/预载引擎 | 面板在 `get_global_engine` 为空时主动 `set_global_engine("rime")`；也可用 `ibus-setup`（GTK2 版）改 `preload_engines` |
| 3 | rime 用户数据 | `~/.config/ibus/rime/`：放 schema（`rime-wubi`、`rime-pinyin-simp` 等）+ `default.custom.yaml` 的 `schema_list`；首次输入现场编译词典（慢） |
| 4 | 系统级 rime 数据 | 目录为 `static/ibus/share/rime-data/`（`RIME_DATA_DIR` 编入引擎），多用户共用可往这里放 |
| 5 | 客户端验证 | 同用户运行静态应用 → 输入框内鼠标点击 → `nihao` → 候选 → 空格上屏；`pgrep -a ibus-engine-rime` 可见引擎被拉起 |

#### 1.6、验证命令

```sh
pgrep -a ibus-daemon; pgrep -a ibus-panel; pgrep -a ibus-memconf
su -s /bin/bash headless -c 'A=$(grep ^IBUS_ADDRESS ~/.config/ibus/bus/* | cut -d= -f2-); \
  dbus-send --address="$A" --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.ListNames'
```

应能看到 `org.freedesktop.IBus`、`org.freedesktop.IBus.Panel`、`org.freedesktop.IBus.Config`；`ListEngines` 里应有 rime。

#### 1.7、目前仍缺的（非编译问题）

| 项 | 现状 |
|---|---|
| rime 数据 | `share/rime-data` 目前只有 `ibus_rime.yaml`（librime 不带数据）；五笔/拼音 schema 需另外部署 |
| 自启动 | 无 XDG autostart，需挂进 session 启动脚本（`entry.sh` 或 openbox autostart） |
| 托盘图标/菜单 | 不随引擎切换、菜单缺设置/重启（一章 1.3.3 待办） |

### 2、私有 D-Bus / 组件注册启动 / ibus-setup 崩溃（问 + 答，2026-12-19 19:18）

#### 2.1、问（用户原文）

> a.1) daemon（自带私有 D-Bus，不依赖 session bus）这里为什么要私有的呢？rootfs-dbg 镜像的桌面环境下，会有用户的 dbus 会话啊，不能复用吗？私有的考量点是什么？ibus 用到 dbus 的作用是给了干嘛？
>
> b.必须显式 -p <路径>：-p default 是按组件名找 org.freedesktop.IBus.Panel，我们没有 panel.xml，会报 Can not execute default panel program 直接退出。这里如果走注册的模式，怎么走呢？程序二进制直接运行就好了。不要额外再去指定各种特定路径的参数。
>
> c.还有我按照你前面说的系统命令起来之后用 ibus-setup 列表选 rime 输入法，点击添加后 设置程序直接退，出之后再打开也会退出故障。错：segmentation fault

#### 2.2、答 a·为什么 ibus 用私有 D-Bus

**这是上游设计，不是我们的选择**：ibus 1.5.x 的 `ibus-daemon` 自己起消息总线（`bus/server.c`：`g_dbus_server_new_sync`，socket 在 `$HOME/.cache/ibus/dbus-XXXX`），地址写 `~/.config/ibus/bus/<machine-id>-<display>`，客户端读 `IBUS_ADDRESS` 或该文件连接；**不连 session bus**，1.5.35 也没有"改用 session bus"的开关。

| 考量 | 说明 |
|---|---|
| 按显示/用户隔离 | 每个 `:0`/`:1` 一套 daemon+bus，多会话互不串 |
| 不受 session bus 影响 | session bus 重启/超时/名字冲突都不会打断输入法 |
| 性能 | 按键事件高频同步调用，直连私有 socket 少一跳 |
| 权限 | abstract socket 路径在用户 HOME 下，只有同用户可连 |

**ibus 用 D-Bus 做什么**（同一套私有 bus 上的 IPC）：

| 链路 | 接口 | 用途 |
|---|---|---|
| 客户端 im 模块 → daemon | `IBusInputContext`: `ProcessKeyEvent` / `FocusIn/Out` | 按键与焦点 |
| daemon → 客户端 | `UpdatePreeditText` / `UpdateLookupTable` / `CommitText` | 预编辑、候选、上屏 |
| daemon ↔ panel | `org.freedesktop.IBus.Panel` | 候选窗、托盘、属性 |
| daemon ↔ config | `org.freedesktop.IBus.Config`（memconf） | `preload_engines`、全局引擎 |
| daemon ↔ engine | `IBusEngine` | 引擎进程收发 |
| 注册 | `org.freedesktop.IBus.Registry` / `Factory` | 扫 component XML、拉起引擎 |

#### 2.3、答 b·走组件注册，启动不需要 `-p` 路径

做法：在 `share/ibus/component/` 写 `panel.xml`（**已在 `ibus_daemon()` 构建时生成**）：

```xml
<component>
    <name>org.freedesktop.IBus.Panel</name>
    <exec>/usr/local/static/ibus/libexec/ibus-panel</exec>
    ...
</component>
```

daemon 的 `-p default` 按 `org.freedesktop.IBus.Panel` 查组件表启动 panel（`-c default` 早由 `memconf.xml` 覆盖），启动命令简化为：

```sh
ibus-daemon -d -R
```

与上游发行版部署方式一致，不靠路径参数；优于 `-p disable` + 手动跑 panel（后者 daemon 不管理生命周期）。

#### 2.4、答 c·ibus-setup 添加引擎后 segfault 的根因与修复

**根因**（`ibus-setup-gtk2.c` 的 `_get_preload()`）：

```c
arr = g_variant_get_strv (v, n);   /* 返回"借用"指针 */
g_variant_unref (v);               /* variant 释放 → arr 内指针悬空 */
...
g_strfreev (arr);                  /* 释放后使用 + 非法释放 → SIGSEGV */
```

所以**列表非空时**打开 setup（`_refresh_preload`）或点"添加"都会崩；"添加后再打开也崩"= `preload_engines` 已写入，下次读回即崩。

| 位置 | 改动 |
|---|---|
| `_get_preload()` | `g_variant_get_strv` → **`g_variant_dup_strv`**（自有副本，`g_strfreev` 合法） |
| `_fill_combobox()` | `g_list_free` → `g_list_free_full(engines, g_object_unref)`（泄漏，非崩溃点） |

#### 2.5、修复后的运行验证（rootfs-dbg 桌面，2026-12-19 19:30）

环境：`hkccr:rootfs-dbg` 容器（`VNC_OFFSET=30` → Xvnc `:30`，`START_SESSION=openbox-session`，headless 用户）；把 x64 构建产物 `tar` 进 `/usr/local/static/ibus`。

| 验证项 | 结果 |
|---|---|
| `ibus-daemon -d -R`（**零参数**，走组件注册） | 起 `ibus-daemon` / `ibus-memconf` / `ibus-panel` 三进程；总线名含 `org.freedesktop.IBus`、`org.freedesktop.IBus.Panel`、`org.freedesktop.IBus.Config` |
| `panel.xml` 组件 | 生效（不再需要 `-p <路径>`） |
| `preload_engines=["rime"]` 后打开 `ibus-setup` | 进程存活 5s（timeout KILL → rc=137），**无 139/segfault**；仅日志告警 `No global engine`（正常，尚未切引擎） |


#### 2.6、a/b/c 三问的结论与修复落地（2026-12-19 19:35）

**a、私有 D-Bus**

上游设计，1.5.35 无开关：daemon 自建消息总线（socket `$HOME/.cache/ibus/dbus-XXXX`，地址写 `~/.config/ibus/bus/…`），客户端读 `IBUS_ADDRESS`。考量：

| 考量 | 说明 |
|---|---|
| 按显示/用户隔离 | 每个 `:0`/`:1` 一套，多会话互不串 |
| 不受 session bus 影响 | session bus 重启/超时/名字冲突不打断输入法 |
| 性能 | 按键高频调用，直连少一跳 |
| 权限 | socket 在用户 HOME 下，仅同用户可连 |

承载内容：im 模块↔daemon 的按键/预编辑/候选/上屏、panel 服务、memconf 配置服务、引擎激活与组件注册。

**b、组件注册启动（已实现）**

`ibus_daemon()` 构建时生成 `share/ibus/component/panel.xml`（`name=org.freedesktop.IBus.Panel`、`exec=…/ibus-panel`），启动简化为 `ibus-daemon -d -R`。rootfs-dbg 实测：三进程齐全，总线名含 `.IBus` / `.Panel` / `.Config`。

**c、ibus-setup segfault（已修）**

| 位置 | 改动 |
|---|---|
| `_get_preload()` | `g_variant_get_strv` → `g_variant_dup_strv`（借用指针 → 自有副本） |
| `_fill_combobox()` | `g_list_free` → `g_list_free_full(engines, g_object_unref)` |

实测：写入 `preload_engines=["rime"]` 后打开 setup，存活 5s（timeout KILL，rc=137），无 139。

| commit | 内容 |
|---|---|
| `3c01911c` | `compile/src/v-ibus/ibus-setup-gtk2.c` |
| `649e3a3d` | `compile/src/v-ibus/build.sh`（panel.xml） |
| `4dba7753` | 文档 2.5（运行验证） |

#### 2.7、ibus-memconf 是否只存在内存？能否落盘（2026-12-19 19:35）

**问**：`ibus-memconf` 按字面意思只存在内存吗？能落盘吗？容器重启会丢配置吗？落盘数据文件在哪里？

| 问题 | 答案 |
|---|---|
| 是否只存在内存 | **是**。`conf/memconf` 的实现（组件描述即 "On-memory Config Component"）把配置放在进程内哈希表，不做任何文件 I/O |
| 能否落盘 | 该组件本身不能；上游另有 **dconf 后端**（`ibus-dconf`，落 `~/.config/dconf/user`），但我们 `--disable-dconf` 未构建 |
| 容器/桌面重启会丢吗 | **会**。memconf 随 daemon 退出而清空：`preload_engines`、`global_engine` 等回到默认（面板会在 `get_global_engine` 为空时兜底 `set_global_engine("rime")`，但 preload 列表丢失） |
| 落盘文件在哪 | 当前**没有**；若走 dconf 才是 `~/.config/dconf/user`（二进制格式） |

**可选方案**

| 方案 | 说明 | 成本 |
|---|---|---|
| A. 启动回灌（推荐先做） | session 启动脚本在 daemon 起来后 `SetValue general/preload_engines`（可用 `ibus-setup` 或小工具调用 `ibus_config_set_value`） | 低，无需改 C |
| B. 改 memconf 落盘 | 在 `ibusmemconf.c` 加「启动读 JSON、SetValue 写回」到 `~/.config/ibus/memconf.json` | 中，需改源码重编 |
| C. 换 dconf 后端 | 静态构建 dconf/ibus-dconf，配置落 `~/.config/dconf/user` | 高，依赖链长 |

### 3、rime 系统级/用户级数据目录与 dotfiles build/default.yaml 可用性（问 + 答，2026-12-19 20:04）

#### 3.1、问（用户原文）

> 先处理这一块吧。前面提到的这两个目录，一个是系统级别，一个是用户级别，他们下面都会有哪些文件以及数据呢？文件跟数据在两个目录下面是差异化的，不同的吧？
>
> dotfiles 项目的 .artwork-main/.config/ibus/rime/build/default.yaml 这个位置会有一份 ubt22 对应 apt 安装 ibus/rime 版本的配置文件。看一下这样的一份配置文件能不能对应当前静态最新版本能否用得上，如果不能用，它里头的哪些配置项是需要调整的。

#### 3.2、系统级 vs 用户级目录的文件与数据

| | 系统级 `static/ibus/share/rime-data`（`RIME_DATA_DIR`） | 用户级 `~/.config/ibus/rime` |
|---|---|---|
| 性质 | 只读**基础数据**，所有用户共享 | 个人配置 + 编译缓存 + 用户词典 |
| 典型文件 | `default.yaml`、`key_bindings.yaml`、`punctuation.yaml`、`symbols.yaml`、`essay.txt`；各方案 `*.schema.yaml` + `*.dict.yaml`（`wubi86.*`、`wubi_pinyin.*`、`pinyin_simp.*`）；有时预置 `build/` | `default.custom.yaml`（覆盖系统 default）、`*.custom.yaml`（方案级覆盖）、`installation.yaml`、`user.yaml`、用户词典 `*.userdb/`、`*.userdb.txt`、**编译产物 `build/`**（`*.prism.bin`、`*.table.bin`、`*.reverse.bin`、`build/default.yaml` 快照） |
| 谁写 | 打包/部署时写入，运行时不改 | rime 运行时写（编译、用户学习） |
| 版本相关性 | schema/dict 是文本，跨版本通用 | `build/*.bin` **与 librime 版本强绑定**，不能跨版本拷 |

加载顺序：系统 `default.yaml` → 用户 `default.custom.yaml` 合并 → 系统 schema → 用户 `*.custom.yaml` → 首次使用时在**用户目录** `build/` 生成编译产物。

#### 3.3、dotfiles 里那份 `build/default.yaml` 能不能用

**不能当配置源用**——它是 librime 编译后生成的**快照**（`~/.config/ibus/rime/build/default.yaml`），不是手写配置。

| 问题 | 说明 |
|---|---|
| 它是生成物 | 由 `default.yaml` + `default.custom.yaml` 合并写入 `build/`，rime 按源文件 mtime 判断重建；单独拷贝要么被重建、要么被当成"已编译"跳过 |
| 引用的方案不存在 | 文件内 `schema_list: - schema: wubi_pinyin`，而系统目录当前只有 `ibus_rime.yaml`，无 `wubi_pinyin.schema.yaml`/`wubi86.*` → 加载即报方案缺失 |
| 版本绑定 | 来自 ubt22 的 ibus-rime/librime（1.7.x 系），当前是 **librime 1.9.0**；`build/*.bin` 格式随版本变化，`build/` 整体不可跨版本搬 |
| 内容是合并结果 | 其中 `punctuation`、`recognizer`、`switcher.save_options` 都是系统默认展开值，改它等于改生成物，下次重建即丢 |

**需要调整的项**（应写进 `default.custom.yaml`，而不是改 build 产物）：

| 原文件位置 | 应改成 |
|---|---|
| `schema_list: [wubi_pinyin]` | `default.custom.yaml` 的 `patch: {schema_list: [{schema: wubi_pinyin}]}`，且系统目录必须有 `wubi_pinyin.schema.yaml` + `wubi86.dict.yaml` |
| `switcher.save_options`（`simplification/extended_charset/zh_hant…`） | 由**方案**定义；方案不支持会静默忽略，可保留 |
| `punctuation` / `recognizer` / `key_bindings` 整段 | 属于系统 `default.yaml`，**不要抄进用户目录**；直接用 librime 自带 `data/minimal` |
| `menu/page_size` 等 | 1.9 兼容，但同样应在 `*.custom.yaml` 里 patch |

#### 3.4、落地建议

| 步 | 内容 |
|---|---|
| 1 | 构建时把 librime 自带 `data/minimal/`（`default.yaml`、`key_bindings.yaml`、`punctuation.yaml`、`symbols.yaml`、`essay.txt`）装进 `static/ibus/share/rime-data`（当前缺，只有 `ibus_rime.yaml`） |
| 2 | 系统目录补方案：`rime-wubi`（`wubi86/wubi_pinyin` + dict）与 `rime-pinyin-simp`（`pinyin_simp`） |
| 3 | 用户目录只放 `default.custom.yaml`：`patch: {schema_list: [{schema: wubi_pinyin}]}`；不要拷 `build/` |
| 4 | 首次启动让 rime 在用户目录生成 `build/`（现场编译，首次慢），再做真实上屏验证：`nihao → 候选 → 空格 → 剪贴板回读` |

#### 3.5、落地与验证：rime 数据部署 + 真实输入（2026-12-19 20:33）

**构建改动**（`compile/src/v-ibus/build.sh`，commit `91522828`）

| 改动 | 内容 |
|---|---|
| 新增 `rime_data()` | `ibus()` 里 `ibus_daemon` 之后调用：拷 `librime-1.9.0/data/minimal/` + `rime-wubi`（`wubi86`/`wubi_pinyin`/`wubi_trad`/`cangjie5`/`luna_pinyin`）+ `rime-pinyin-simp`（`pinyin_simp`）到 `static/ibus/share/rime-data` |
| libnotify 桩修复 | `notify_notification_new` 原返回 `(void*)1`；ibus-rime `Service::Notify` 会对返回值 `g_object_unref` → **SIGSEGV**（gdb 栈 `Service::Notify → g_object_unref(0x1)`）。改为返回真实 `g_object_new(G_TYPE_OBJECT,NULL)` |

**部署后系统目录内容**（14 项）：`default.yaml`、`essay.txt`、`symbols.yaml`、`ibus_rime.yaml`、`wubi86.{schema,dict}.yaml`、`wubi_pinyin.schema.yaml`、`wubi_trad.schema.yaml`、`pinyin_simp.{schema,dict}.yaml`、`cangjie5.*`、`luna_pinyin.*`。

**引擎级实跑**（无 GUI，直接走私有 D-Bus）

| 步骤 | 结果 |
|---|---|
| 用户目录只放 `default.custom.yaml`（`schema_list: [wubi_pinyin]`） | — |
| `ibus-daemon -d -R -p disable` 启动 | 正常 |
| 探针建 input context，`set_global_engine("rime")`，逐键发 `n i h a o` | `CAND: 6`（候选出现） |
| 空格选首候选 | `COMMIT: 你好`，`RESULT commits=1` |
| 用户目录 `build/` | 生成 `wubi86.table.bin`、`wubi86.reverse.bin`、`pinyin_simp.{table,prism,reverse}.bin` 等 |

**说明**：`build/` 属用户级编译产物（与 librime 版本绑定），不入系统目录；系统目录只放文本数据。

#### 3.6、用户级配置落地：default.custom.yaml 路径与内容（2026-12-19 20:51）

**路径**（按运行用户取 HOME；rootfs-dbg 的桌面用户是 `headless`）：

```
~/.config/ibus/rime/default.custom.yaml
# 等价绝对路径：
/home/headless/.config/ibus/rime/default.custom.yaml
```

**内容**（只有这一个文件需要手放；**不要拷 `build/`**，`build/` 由 rime 首次运行时生成）：

```yaml
patch:
  schema_list:
    - schema: wubi_pinyin
```

**部署命令**

```sh
mkdir -p /home/headless/.config/ibus/rime
cat > /home/headless/.config/ibus/rime/default.custom.yaml <<'YML'
patch:
  schema_list:
    - schema: wubi_pinyin
YML
chown -R headless:headless /home/headless/.config/ibus/rime
```

**生效方式**：重启 `ibus-daemon`（或删除 `~/.config/ibus/rime/build/` 后重启引擎）；首次会现场编译 `wubi86`/`pinyin_simp` 词典，较慢。

**可选**：要五笔 86 而不是五笔拼音，把 `schema` 换成 `wubi86`（系统目录已含 `wubi86.schema.yaml`）。

#### 3.7、GUI 应用实测：zenity 内中文上屏（2026-12-19 21:17）

**环境**：hdmi Ubuntu 容器 + 新开 Xvnc `:77`；我们的静态 `ibus`（daemon/panel/rime）装到 `/usr/local/static/ibus`；客户端用 GTK3 `zenity --entry`（走系统 `im-ibus.so`，跨 libc 连我们的私有 D-Bus）。

**键盘注入**：rootfs 无 `xdotool`，自建静态 XTest 工具（源码 build 静态 `libXtst.a` → `xtest click X Y` / `xtest nihao` / `xtest key space`），XTest 为真实 X 事件，GTK 正常接收。

| 步骤 | 结果 |
|---|---|
| `SetGlobalEngine("rime")`（memconf 不持久化，必须显式设） | 成功，`ibus-engine-rime` 被拉起 |
| `xdotool windowfocus` + `xtest click` 进入输入框 | 焦点正确 |
| `xtest nihao` → `xtest key space` → `xtest key Return` | zenity 返回 **`e4 bd a0 e5 a5 bd` = `你好`** |

**注意**：无 WM 的裸 Xvnc 上 `xdotool windowactivate` 会失败（无 `_NET_ACTIVE_WINDOW`），改用 `windowfocus` + 鼠标点击；`zenity` 输出受 locale 影响，须 `LANG=C.UTF-8` 否则中文被转成 `?`。

#### 2.8、memconf 落盘实现与验证（方案 B，2026-12-19 21:38）

| 项 | 内容 |
|---|---|
| 补丁 | `compile/src/v-ibus/ibus-memconf-persist.patch`（改 `conf/memconf/config.c`） |
| 落盘文件 | `$XDG_CONFIG_HOME/ibus/memconf.ini`（默认 `~/.config/ibus/memconf.ini`） |
| 格式 | GKeyFile（ini），`[section] name=<GVariant 文本>`，如 `test='hello'`、`preload_engines=['rime']` |
| 触发 | `init` 时加载；`set_value` / `unset_value` 后原子写回（`g_file_set_contents`） |
| 构建接入 | `ibus_tree()` 里幂等 `patch -p1`（grep `_memconf_persist_save` 判已打） |

**验证（x64，干净 HOME）**

| 步骤 | 结果 |
|---|---|
| `SetValue general/test = "hello"`（libibus 客户端） | 文件生成：`[general]\ntest='hello'` |
| 杀 daemon → 重启 → `GetValue general/test` | `value='hello'`（配置未丢） |

**注意**：`dbus-send` 对 memconf 的 `SetValue` 会出现 `NoReply`（变体参数/私有总线兼容问题），验证请用 libibus 客户端（`ibus_config_set_value/get_value`）。

### 4、ibus-memconf 集成到 ibus-daemon 评估（2026-12-20 13:44）

#### 4.1、评估答复（完整内容，含表格）

**用户提问**：

> docs/2026/12181230-v-oth-impl02-ibusC-compile.md 这边，评估下memconf能不能直接集成到daemon程序内，减少一个进程/内存占用，评估可行的方案 代码改动量

**答复**：

评估结论：**可行，而且改动不算大**。`conf/memconf` 核心只有 `main.c`（83 行）+ `config.c`（202 行，加现有落盘补丁约 310 行），它本身就是一个 `IBusConfigService` 子类，真正“进程化”的部分只有 83 行的 `main.c`（建 bus 连接 → new config → RequestName → ibus_main）。直接并入 `ibus-daemon` 没有架构障碍。

##### 4.1.1、现状与集成难点

- `ibus-daemon` 自己实现了一个内嵌 bus（`bus/server.c` 的 `GDBusServer` + `bus/dbusimpl.c` 的 `BusDBusImpl`）。
- 目前 `bus/main.c:283-295` 按 `memconf.xml` 组件 fork/exec `ibus-memconf`；memconf 进程连接 daemon bus，`conf/memconf/main.c` 里 `ibus_config_memconf_new(ibus_bus_get_connection(bus))` + `ibus_bus_request_name(bus, IBUS_SERVICE_CONFIG, 0)`。
- 客户端 `ibus_config_new()`（`src/ibusconfig.c`）用 `g-name=org.freedesktop.IBus.Config` 建 GDBusProxy，并检查 `g_dbus_proxy_get_name_owner()` 非 NULL（否则报 “Configuration daemon is not running”）。
- 方法调用由 bus filter 按 destination 转发给拥有该名字的连接；`ValueChanged` 信号由 memconf 连接发出、经 bus match rule 广播。

所以并入 daemon 的关键不是 config 逻辑本身，而是：**名字 `org.freedesktop.IBus.Config` 的归属/owner 查询** 和 **`ValueChanged` 广播** 要由 daemon 自己兜住。

##### 4.1.2、方案 A：原生内嵌服务（推荐，最省内存）

把 `IBusConfigMemconf` 直接作为 daemon 的 bus object 注册到 `BusDBusImpl`（和 `BusIBusImpl` 同机制：`bus_dbus_impl_register_object()` 会给已有/未来所有 client connection 自动 export），daemon 内部不再起 memconf 进程。

需要改的点：

| 文件 | 改动 | 估计行数 |
|---|---|---:|
| `conf/memconf/config.c`（+ 现有落盘补丁复用） | 支持不绑 connection 构造（`connection=NULL`）；加一个 value-changed 回调钩子：daemon 内嵌时改走 daemon 广播，独立版默认仍走 `ibus_config_service_value_changed()` | ~25–35 |
| 新增 `bus/ibusconfig-builtin.c/.h` | `bus_config_builtin_init()`：创建 `IBusConfigMemconf(NULL)`、装回调、`bus_dbus_impl_register_object()`；回调里构造 `GDBusMessage` signal（`IBUS_PATH_CONFIG` / `IBUS_INTERFACE_CONFIG` / `ValueChanged`，sender=`IBUS_NAME_OWNER_NAME`）并 `bus_dbus_impl_dispatch_message_by_rule()` 广播 | ~70–100 |
| `bus/dbusimpl.c` | ① filter incoming：`destination == IBUS_SERVICE_CONFIG` 且 builtin 时，按 `IBUS_SERVICE_IBUS` 同路径本地 dispatch；② `GetNameOwner`/`NameHasOwner`/`ListNames` 对 Config 返回 daemon 的 `:1.0`（让 `ibus_config_new` 的 owner 检查通过）；③ `RequestName` 保留该名字防外部 memconf 冲突 | ~20–30 |
| `bus/main.c` | `config=="default"` 分支改为调用 builtin init，不再 lookup/start memconf 组件；保留 `-s`、`-c disable`、`-c <自定义命令>` 语义（非 default 时不开 builtin） | ~10–15 |
| `bus/Makefile.am` / 包装源 | 让 `ibus-daemon` 编入 memconf 的 `config.c`（bus 手工直链 `bus/*.o` 会自动带入） | ~5 |
| `compile/src/v-ibus/build.sh` | daemon 校验去掉 `ibus-memconf MISSING`；可去掉 memconf 二进制/组件 XML 的构建或安装，保留旧落盘补丁 | ~15–25 |

**合计：C 代码约 120–170 行新增/修改（含注释 diff 会更大），build.sh 约 20 行。** 不含实跑验证；验证需 x64/arm64 都过。

行为注意点：

- 客户端 watch 信号时 `_signal_subscribe` 用 sender=NULL，匹配规则也不带 sender，所以广播信号 sender 用 `:1.0` 可兼容；但必须走 `dispatch_message_by_rule`，不能 `ibus_service_emit_signal`（内嵌对象没有单一 connection）。
- 必须兼容 `-s`（不启 config）、`-c disable`、`-c <自定义命令>`；只有默认分支启用 builtin。
- 持久化文件路径 `~/.config/ibus/memconf.ini` 和 `ibus-memconf-persist.patch` 完全不变；daemon 启动时加载、set/unset 写回。
- 收益：进程数 3 → 2（daemon + panel，engine 按需）；少一次 fork/exec 和一整套 memconf 的 libibus/glib/gio 运行时；配置服务与 daemon 同生命周期，无竞态/孤儿/`-R` 重启问题。新增常驻内存仅一个服务对象 + hash 表（远小于 100KB）。
- 内存节省：memconf 静态二进制约 3.6–3.8MB，常驻 RSS **未实测**，按同类静态 glib/gio 服务进程预计约 **1.5–3MB**；净省约该量级，实施后需用 `VmRSS` 实测确认。

##### 4.1.3、方案 B：daemon 内 loopback 连接（最小改动备选）

在 daemon 内部起一个连接自己 bus 的 `GDBusConnection`（`g_dbus_connection_new_for_address` + `MESSAGE_BUS_CONNECTION`），然后原样调用 `ibus_config_memconf_new(conn)` + RequestName，等价于把 `memconf/main.c` 搬进 daemon。

| 文件 | 改动 | 估计行数 |
|---|---|---:|
| `bus/main.c` + 新小文件 | 建内部连接、new memconf、RequestName；处理连接异步/启动顺序 | ~50–80 |
| `build.sh` | daemon 手工直链加 `conf/memconf/config.o`；不再要求 memconf 二进制 | ~10–15 |
| `bus/dbusimpl.c` | 基本不用改（名字/转发/信号完全复用现机制） | 0 |

**合计约 60–100 行 C + 15 行脚本。**

- 优点：回归风险最低，`config.c` 业务与信号路径完全不变。
- 缺点：daemon 里仍多一条连接 + GDBus worker 线程/fd，节省少于方案 A（少省约 0.3–0.8MB）；同步建连在 daemon mainloop 运行前可能卡住，需要改成异步启动或先跑一轮 main context，启动顺序要多处理一点。

##### 4.1.4、不推荐方案 C

把 Config 方法合并进 `org.freedesktop.IBus` 接口，改客户端（libibus、A2 进 libgtk 的静态应用、panel/setup）调用路径：要重编/重发全部静态 GTK 应用，还破坏对外部 config 服务的兼容，改动面和风险都大，不建议。

##### 4.1.5、建议

优先做 **方案 A（原生内嵌）**：改动集中（约 150 行 C + 20 行脚本），真正去掉一个进程且运行时开销最小；若想先低风险验证链路，可先做方案 B 过渡，再收敛到 A。验证重点：`ibus-daemon -d -R` 进程只剩 daemon/panel、`GetNameOwner("org.freedesktop.IBus.Config")` 正常、`ibus_config_set/get` + `ValueChanged` watch 正常、持久化文件重启生效、`-s/-c disable/-c <cmd>` 行为不变。

#### 4.2、实现明细与验证总结（2026-12-20 14:07）

##### 4.2.1、实现明细

按方案 A 落地，新增补丁 `compile/src/v-ibus/ibus-memconf-builtin.patch`（基于 ibus 1.5.35 tarball + `ibus-memconf-persist.patch` 之上，共 330 行 diff）：

| 文件 | 改动 |
|---|---|
| `conf/memconf/config.c` | 增加 `value_changed_func` 广播回调钩子与 `ibus_config_memconf_set_value_changed_func()`；`set_value` / `unset_value` 改走 `ibus_config_memconf_emit_value_changed()`：回调未设置时仍走 `ibus_config_service_value_changed()`（独立 memconf 进程兼容），内嵌时走 daemon 广播 |
| `conf/memconf/config.h` | 声明 `IBusConfigMemconfValueChangedFunc` 与设置函数 |
| `bus/ibusconfig-builtin.c/.h` | 新增：`ibus_config_memconf_new(NULL)` 创建无 connection 的 config 服务对象；`bus_dbus_impl_register_object(BUS_DEFAULT_DBUS, IBUS_SERVICE(...))` 注册（已有/未来 client connection 自动 export）；`ValueChanged` 构造 `GDBusMessage`（`IBUS_PATH_CONFIG` / `IBUS_INTERFACE_CONFIG` / `ValueChanged`，sender=`IBUS_NAME_OWNER_NAME`）经 `bus_dbus_impl_dispatch_message_by_rule()` 广播；提供 `bus_config_builtin_init()` / `bus_config_builtin_is_enabled()` |
| `bus/dbusimpl.c` | ① incoming filter：destination=`IBUS_SERVICE_CONFIG` 且 builtin 启用时按 `IBUS_SERVICE_IBUS` 路径本地 dispatch；② `ListNames` / `NameHasOwner` / `GetNameOwner` 对 Config 返回 daemon 的 `:1.0`；③ `RequestName` / `ReleaseName` / `StartServiceByName` 把 Config 视为 IBus 保留名；④ `AddMatch` / `RemoveMatch` 把 sender=`IBUS_SERVICE_CONFIG` 映射为 `:1.0` |
| `bus/main.c` | 默认 `config=="default"` 分支改为调用 `bus_config_builtin_init()`，不再 lookup/start `memconf` 组件；`-s` 跳过、`-c disable` 关闭、`-c <cmd>` 显式外部命令路径保持原样 |
| `bus/Makefile.am` | `ibus_daemon_SOURCES` 增加 `ibusconfig-builtin.c/.h` |

构建脚本改动：`compile/src/v-ibus/build.sh` 的 `ibus_tree()` 在 `ibus-memconf-persist.patch` 之后幂等应用 `ibus-memconf-builtin.patch`（`grep -q ibusconfig-builtin bus/main.c` 判已打）。旧 `ibus-memconf` 二进制仍保留构建与安装，供 `-c /usr/local/static/ibus/libexec/ibus-memconf` 显式回退。

**落仓提交**（已推送 `feat/ai-260925`）：

| 文件 | 远端提交 |
|---|---|
| `compile/src/v-ibus/ibus-memconf-builtin.patch` | `98c4d06d` |
| `compile/src/v-ibus/build.sh` | `d3a99382` |

##### 4.2.2、构建验证（x64，builder-g224）

| 项 | 结果 |
|---|---|
| 命令 | `TARGETPATH=/usr/local/static/ibus CONSOLE_LOG=no bash /src/v-ibus/build.sh ibus_daemon`（已有 ibus 树上幂等应用补丁后增量） |
| 脚本耗时/RC | 50s，`BUILD_RC=0`（`make -k` 仍有 libtool 静态链预期报错，随后手工直链 daemon/memconf 成功） |
| 新增对象 | `bus/ibus_daemon-ibusconfig-builtin.o` 生成并被 `bus/*.o` 手工直链带入 `ibus-daemon` |
| 产物 | `/usr/local/static/ibus/bin/ibus-daemon` 3,843,328B；`xx-verify --static` RC=0；`ibus-memconf` 3,626,208B 同步产出 |

##### 4.2.3、运行时验证

测试环境：`builder-g224`，`HOME=/tmp/ibushome`、`XDG_CONFIG_HOME=/tmp/ibushome/.config`、`DISPLAY=`、`TMPDIR=/tmp`；daemon 用 `ibus-daemon -d -p disable`（跳过 panel，仅测配置服务）。测试客户端为自写静态 libibus 程序（`ibusget`/`ibustest`/`ibuswatch`）。

| 用例 | 结果 |
|---|---|
| 默认模式进程 | 仅 `ibus-daemon` 1 个进程（无 `ibus-memconf`） |
| `ibus_bus_get_config()` | 非空（`GetNameOwner` 保留名生效） |
| `SetValue`/`GetValue` | `general:test='hello'` 写入并读回成功 |
| 跨进程 `ValueChanged` | 一个进程 `ibuswatch` 收到另一个进程 `ibustest` 写值广播的 `SIGNAL general:test='hello'` |
| 落盘与重启 | 生成 `~/.config/ibus/memconf.ini`；杀 daemon 重启后 `GetValue` 仍返回 `'hello'` |
| `-c disable` | 客户端 `get_config()` 返回 NULL（配置服务关闭，行为同旧版） |
| 显式回退 `-c /usr/local/static/ibus/libexec/ibus-memconf` | `ibus-daemon` + `ibus-memconf` 两进程，配置读写与 `ValueChanged` 正常（独立 memconf 回调默认路径也验证通过） |

##### 4.2.4、内存与进程对比（实测 VmRSS）

| 模式 | 进程（`-p disable`） | VmRSS |
|---|---|---:|
| 方案 A 内嵌（默认） | `ibus-daemon` | 3004 kB |
| 旧方式（`-c ibus-memconf`） | `ibus-daemon` 3096 kB + `ibus-memconf` 2652 kB | 5748 kB |

结论：默认模式少 1 个常驻进程，RSS 约省 **2.7 MB**（5748 → 3004 kB）。

##### 4.2.5、未验证项与回退

- 未做：arm64 cross 重编、`build.sh ibus` 全组（panel/xcb/x11/setup/rime）以及 rootfs-dbg 桌面整链（含 panel 启动）实跑；上述改动为纯 C + 编译脚本，风险低，待下一步 CI/镜像验证。
- 回退：启动参数加 `-c /usr/local/static/ibus/libexec/ibus-memconf` 即回到旧外部进程模式（builtin 不启用，独立 memconf 逻辑兼容）。

##### 4.2.6、落盘持久化保留确认（2026-12-20 14:13）

**结论：保留，没有丢。**

| 项 | 说明 |
|---|---|
| 落盘实现位置 | `conf/memconf/config.c`：`ibus-memconf-persist.patch` 的 `_memconf_persist_load()`（`ibus_config_memconf_init` 里调用）与 `_memconf_persist_save()`（`set_value` / `unset_value` 后调用）未改动 |
| 内嵌复用同一份代码 | `bus/ibusconfig-builtin.c` 直接 `#include "../conf/memconf/config.c"`；`ibus_tree()` 构建顺序仍为先打 `ibus-memconf-persist.patch` 再打 `ibus-memconf-builtin.patch`，内置的 `IBusConfigMemconf` 初始化同样执行 `_memconf_persist_load`，写配置同样执行 `_memconf_persist_save` |
| 内置补丁只改信号方式 | `ibus-memconf-builtin.patch` 仅把 `ibus_config_service_value_changed()` 改为可选广播回调；`_memconf_persist_save()` 调用仍保留在 set/unset 之后 |
| 已验证 | 4.2.3：`~/.config/ibus/memconf.ini` 正常生成；杀 daemon 重启后 `GetValue general:test` 仍返回 `'hello'` |
| 文件路径/格式 | 不变：`$XDG_CONFIG_HOME/ibus/memconf.ini`（默认 `~/.config/ibus/memconf.ini`），GKeyFile ini，`[section] name=<GVariant 文本>` |
| 显式回退模式 | `-c /usr/local/static/ibus/libexec/ibus-memconf` 时独立进程走回调未设置的默认分支，原 `ibus_config_service_value_changed()` + `_memconf_persist_save()` 同样保留 |

### 5、ibus-rime 部署通知（notify）与 panel 关系（问 + 答，2026-12-21 18:32）

#### 5.1、问答：notify 是不是 panel 做的、自建面板要不要集成（2026-12-21 18:32）

**问（用户原文）**：

> apt动态版 初始rime部署开始还有就绪时会有个notify通知 这也是在panel面板做的实现吗？ 如果是，现有的自建的这个面板是不是也要集成通知的功能？

**答（完整内容）**：

不是 panel 面板实现的。

**通知来源**：apt 动态版的 rime 部署 toast 来自 **ibus-rime** 本身：`rime_main.c:32-56` 的 `show_message()` 调 `libnotify`（`notify_notification_new/show`）注册 Rime 的 deploy 通知：

- `start` → `Rime is under maintenance ...`
- `success` → `Rime is ready.`
- `failure` → `Rime has encountered an error.`

真正的显示由 D-Bus 的 `org.freedesktop.Notifications` 通知守护（rootfs 里的 dunst，`entry.sh:271-273` 已注册 D-Bus 服务激活）负责，跟 panel 无关。

**我们静态版的现状**：
- `compile/src/v-ibus/build.sh:664-703` 给 ibus-rime 用的是 **libnotify 空桩**（只有 `notify_init/new/show/uninit` 四个空函数，不真正发 D-Bus 通知），所以这些 toast 目前被吞掉。
- 我们的 panel 只在托盘图标上体现部署状态：`InputMode` 属性变化 `disabled.png` → `reload.png`（处理中）→ `keyboard.png`，不做通知弹窗。

**panel 要不要集成通知？**
不需要。语义上发送端是 ibus-rime、显示端是 dunst，panel 只是托盘/候选窗。若要对齐 apt 版效果，正确做法是在 ibus-rime 侧把 libnotify 空桩换成真实静态 libnotify（或最小 D-Bus Notify 客户端），发到 `org.freedesktop.Notifications`，由 dunst 弹出；panel 无需改。只有想不依赖 dunst 时，才考虑让 panel 自绘 OSD（如关于框那样）显示这几条文案。

要我把 ibus-rime 的通知恢复做起来吗？（走真实 libnotify / D-Bus 通知 → dunst 显示）

#### 5.2、实现与验证：ibus-rime 放开通知（真实 libnotify → dunst）（2026-12-21 18:45）

**实现**（单文件两提交，已推送 `feat/ai-260925`）：

| 文件 | 提交 | 改动 |
|---|---|---|
| `compile/src/v-pasystray/build.sh` | `f5da1b94` | `case` 新增 `libnotify)` 入口（直接调 `libnotify()`，不走 `oneBuild` 避免覆盖调用方 `.buildinfo`），供 v-ibus 复用真实静态库构建 |
| `compile/src/v-ibus/build.sh` | `757ec604` | `ibus_rime()` 移除 3rd 下 libnotify 空桩（stub pc/header/.a 清理），缺 `$ROOT/usr/lib/libnotify.a` 时调 `bash /src/v-pasystray/build.sh libnotify` 构建真实库；`STATIC_LIBS` 改链 `$ROOT/usr/lib/libnotify.a` 并补 gdk-pixbuf/rsvg 闭包（`-lrsvg-2 -lcroco-0.6 -lcairo -lpng -ljpeg -lpixman-1 -lpango* -lharfbuzz ... -L$ROOT/usr/local/lib -L$ROOT/usr/lib`）；CMakeLists 的 `target_link_libraries` 改为整行精确比对（`grep -qF`）幂等更新；每次 `rm -rf build` 重建 CMake 缓存；`cmake`/`make`/`make install` 补 `|| { log ...; exit 1; }` 守卫 |

**构建验证**（`ibus-dev2`，`TARGETPATH=/usr/local/static/ibus bash /src/v-ibus/build.sh ibus_rime`）：

- 首次失败暴露两个坑：
  - CMake `pkg_check_modules` 缓存旧 stub 的 `LIBNOTIFY_*`（`LIBNOTIFY_INCLUDE_DIRS=/include`、`pkgcfg_lib_LIBNOTIFY_notify=.../3rd/lib/libnotify.a`），即使 pc 已换也不刷新 → 改为 `rm -rf build`。
  - 真实 libnotify 拉入 `libgdk_pixbuf-2.0.a` 的 png/jpeg/svg loader 对象 → 链缺 `png_*`/`jpeg_*`/`rsvg_*`/`cairo_*` 未定义（约 80 个）→ 按 panel/setup 同款静态闭包补齐。
  - 另：`oneBuild` 的 `doExec` 是 `set +e` 子壳，Make 失败仍打印 `done`/`err 0`（旧脚本无守卫会假成功）→ `cmake`/`make`/`make install` 加 `|| exit 1` 显式传播。
- 修复后 RC=0：`/usr/local/static/ibus/libexec/ibus-rime/ibus-engine-rime` 48,023,912 B，`xx-verify --static` RC=0；`strings` 含 `Rime is under maintenance ...` / `Rime is ready.` / `org.freedesktop.Notifications` / `/org/freedesktop/Notifications` / `../libnotify/notify.c` 等真实 libnotify 痕迹。

**运行时验证**（`ibus-repro`，rootfs-dbg 最新；真实部署路径替换 `ibus-engine-rime`）：

- 环境要点：正常容器由 `openbox-session` autostart 的 `ibus-daemon -drx` 继承 `entry.sh` 的 session bus（`DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/dbus-SlEoWerM7u,guid=...`）；此前手工起的 ibus-daemon 没带该 env。本次以 headless 带 `DISPLAY=:10 HOME=/home/headless L=zh_CN LANG=zh_CN.UTF-8 LANGUAGE=zh_CN:en DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/dbus-SlEoWerM7u` 重启 `ibus-daemon -drx`（panel 由其自动拉起）。
- 触发部署：把 `/home/headless/.config/ibus/rime/build` 暂移走，`drive2`（静态 libibus 客户端，设引擎 rime + 建 IC + 输入）拉起 `ibus-engine-rime --ibus` → Rime 进入维护部署。
- 结果：`dunst` 经 `/usr/share/dbus-1/services/org.knopwob.dunst.service`（`Exec=/usr/local/static/dunst/bin/dunst`）被 D-Bus 自动激活（进程出现），Xvnc 出现 dunst 通知窗 `0xe00002 geom=309x104+705+50 override=1`；截图 OCR 两条通知正文：
  - `Rime is under maintenance ...`
  - `Rime is ready.`
- 说明：上游 `rime_main.c` 第 17 行 `#define _(x) (x)`，通知文案固定英文（与 apt 动态版一致）；通知显示端为 dunst，panel 未改动。
- 未做：arm64/armv7 cross 重编（真实 libnotify 交叉构建复用 v-pasystray 既有 `libnotify()` 路径）；CI 镜像构建待跑。回退：提交 `757ec604` 之前为空桩版本，但不再需要回退（需求为放开通知）。


### 6、rime plum 工具适用性与集成方案（问 + 答，2026-12-21 23:12）

#### 6.1、问答：plum 是否适用于当前静态版、如何集成到 static/ibus/bin（2026-12-21 23:12）

**问（用户原文）**：

> rime plume工具，是否可适用于当前静态版本，该怎么用？
>
> 如适用的话，可以考虑把它集成到static/ibus/bin/下，看怎么集成合适？

**答（完整内容）**：

**结论：plum（东风破）在数据层完全适用，但不能直接照搬官方 v2 的 rime-cli 二进制；适合集成的是 legacy shell 版 plum，并且需要先解决 rootfs 缺 `git` 的问题。**

##### 6.1.1、当前静态版适用性核对

| 项 | 现状 | 影响 |
|---|---|---|
| rime 数据 | 内置 `/usr/local/static/ibus/share/rime-data`（minimal + wubi + pinyin-simp），用户目录 `~/.config/ibus/rime/` | plum 默认装用户目录，不污染静态系统数据；schema 是纯 yaml/txt，架构无关 |
| legacy plum | 纯 bash 脚本（`rime-install` + `scripts/*.sh`），只做「拉仓库 → 拷 *.yaml/*.txt/*.gram/opencc 到 rime 用户目录」 | **本身不依赖 librime 动态库**，静态版可用；需要 `bash + git + curl`（及 sed/awk/diff/tar） |
| rootfs-dbg 现有工具 | `bash`/`curl`/`wget`/`tar`/`diff`/`sed`/`awk`/`grep` 有；**`git` 没有**（`which git` 空） | 直接跑官方 plum 会卡在 `git clone`/`git fetch` |
| plum v2 `rime-install` | 默认下载 `lotem/rime-cli` Linux 预编译包：**仅 x86_64、动态链接系统 librime（glibc，README 明说需装 librime1）**，无 arm64/armv7 包 | 不适用于 Alpine/musl 静态多架构，**不建议集成 rime-cli 二进制** |
| 部署触发 | 静态版未装 `rime_deployer`/`rime_dict_manager`（librime CMake 仅在 `BUILD_SHARED_LIBS=ON` 时构建 tools，我们是 `ON`? 否：`BUILD_STATIC=ON/BUILD_SHARED_LIBS=OFF` 跳过 tools） | plum legacy 本身不调用 deployer；装完需重启 `ibus-daemon -drx` 或点托盘「部署」，让 ibus-rime 跑 maintenance 生效 |

##### 6.1.2、推荐集成方式

**布局（`/usr/local/static/ibus/` 下，rootfs 的 clear.sh 会自动把 `bin/` 下文件 symlink 到 `/usr/bin/`）**：

```
/usr/local/static/ibus/bin/rime-install      # 包装脚本（默认 rime_dir=~/.config/ibus/rime）
/usr/local/static/ibus/share/plum/           # 精简 vendor 的 plum legacy（rime-install + scripts/ + *.conf/*.toml，约 220KB）
```

- 包装脚本职责：`export rime_dir="${RIME_DIR:-$HOME/.config/ibus/rime}"`、`export plum_legacy=1`，调用 `share/plum/rime-install "$@"`（避免 v2 去下载 rime-cli，直接走 `scripts/install-packages.sh`）；
- **git 依赖二选一**：
  1. **推荐（不增依赖、保持多架构纯 shell）**：把 plum 的 `scripts/fetch-package.sh`/`update-package.sh` 改成 **curl + GitHub tarball + tar 解包**（`https://github.com/<user>/<repo>/archive/refs/heads/<branch>.tar.gz`，默认分支回退 master/main），解到 `$rime_dir/plum/package/<user>/<repo>/` 后继续走原 `install-packages.sh`/recipe 逻辑；仅需已有 `curl + tar`，x64/arm64/armv7 通用；
  2. 快速路径：rootfs 镜像 `apk add git`，直接用原版 legacy plum（镜像增重、且要求网络包安装）。
- **不建议**打包 rime-cli 预编译二进制（x86_64 glibc + 动态 librime，musl 静态/多架构不兼容）；若要命令行直接部署，可后续单独静态编译 `rime_deployer`（tool 源在 librime `tools/`，需手工链 `librime.a` + 现有静态闭包），非必需，重启 ibus/面板「部署」即可。

##### 6.1.3、集成后的用法

```sh
rime-install wubi pinyin-simp      # 或 luna-pinyin / rime-ice 等配方名（安装到 ~/.config/ibus/rime）
# 然后触发重部署：
ibus-daemon -drx                   # 重启（runit/perp 环境按实际），或托盘菜单点「部署」
```

**注意点**：
- 镜像自带 `~/.config/ibus/rime/default.custom.yaml` 里 `schema_list` 目前只有 `wubi_pinyin`；plum 装的新方案（如 luna-pinyin / rime-ice）要出现在候选/切换列表，需要把新 schema 追加进 `default.custom.yaml`，再部署；
- 系统数据 `/usr/local/static/ibus/share/rime-data` 不动，plum 装用户目录，优先级高于系统数据；
- 网络默认走 GitHub；国内可让包装脚本支持 `RIME_PLUM_MIRROR`（或 gitee/rime 镜像/TAR 地址替换）。

要走哪条 git 方案（**推荐 gitless tarball 改造**）？确认后我按 `bin/rime-install + share/plum` 集成并实跑验证。

#### 6.2、实现与验证：集成 legacy plum 到 static/ibus（git 方案 2，2026-12-21 23:21）

**实现**（git 方案 2：原版 legacy plum（v1 shell）+ 运行期需 git+curl；**不改 Dockerfile**，git 由用户后续手动加；三个提交已推送 `feat/ai-260925`）：

| 文件 | 提交 | 内容 |
|---|---|---|
| `compile/src/v-ibus/plum-legacy.tar.gz` | `6ff98612` | vendor rime/plum master commit `61abe56cfe22dd1735af46be6bb6ef87315bc3db` 的 legacy 工具（`rime-install`、`scripts/{bootstrap,install-packages,fetch-package,update-package,recipe,resolver,selector,frontend,styles,split-packages,minimal-build}.sh`、`preset/extra/all-packages.conf`、`LICENSE`、`catalog.toml`、`community.toml`；21KB；补丁：`rime-install plum` 自更新在非 `.git` 目录下仅提示跳过 `git pull`） |
| `compile/src/v-ibus/rime-install.sh` | `cc9a3bf1` | 包装器装到 `bin/rime-install`：`RIME_DIR` 默认 `~/.config/ibus/rime`、`plum_legacy=1`；检查 `git`/`curl`；在 `$rime_dir/plum/` 建用户可写工作区（`scripts`/`*-packages.conf` symlink 到静态 `share/plum`，`package/` 缓存落用户目录避免写只读静态目录）；`-h/--help` 用法 |
| `compile/src/v-ibus/build.sh` | `55bdc0d5` | 新增 `ibus_plum()`（解压 tarball → `$ROOT/usr/local/static/ibus/share/plum`、chmod、拷 wrapper → `bin/rime-install`），在 `ibus()` 总装末尾调用；可单独 `bash /src/v-ibus/build.sh ibus_plum` |

**布局**：
```
/usr/local/static/ibus/bin/rime-install      # 包装器（rootfs clear.sh 会 symlink 到 /usr/bin/rime-install）
/usr/local/static/ibus/share/plum/           # legacy plum 脚本本体（只读）
~/.config/ibus/rime/plum/                    # 运行期用户工作区（scripts/conf symlink + package/ 缓存）
```

**验证**（`ibus-dev2` 构建 → `ibus-repro` rootfs-dbg 容器；按用户要求验证时手动 `apk add --no-cache git`（Alpine 3.12 装 git 2.26.3），未改 Dockerfile）：

- `ibus-dev2`：`TARGETPATH=/usr/local/static/ibus bash /src/v-ibus/build.sh ibus_plum` RC=0（`share/plum` 11 scripts + `bin/rime-install`）。
- 部署到 `ibus-repro` + 手动装 git 后，以 **headless 用户** 运行：
  - `rime-install --help` 输出用法正常；
  - `RIME_DIR=/home/headless/plum-test2 rime-install wubi` → RC=0，克隆 `rime/rime-wubi` 到 `$RIME_DIR/plum/package/rime/wubi`，装 4 个 yaml/txt（wubi86.dict/schema、wubi_pinyin.schema、wubi_trad.schema）；`/usr/local/static/ibus/share/plum/package` 未被写入（用户工作区隔离生效）；
  - 实际装到 `~/.config/ibus/rime`：`rime-install luna-pinyin` → RC=0，装 7 个文件（luna_pinyin.dict/schema、fluency/simp/tw、luna_quanpin、pinyin.yaml）；
  - 在 `~/.config/ibus/rime/default.custom.yaml` 的 `schema_list` 追加 `luna_pinyin` 后，杀 `ibus-engine-rime` 并启动 `drive2` 触发维护部署 → `~/.config/ibus/rime/build/` 生成 `luna_pinyin.schema.yaml`、`luna_pinyin.prism.bin`、`luna_pinyin.reverse.bin`、`luna_pinyin.table.bin`（部署生效）。
- 备注：rootfs 镜像仍缺 `git`，需用户按计划在 Dockerfile 里手动补（如 `apk add git`）；`rime-install` 已做缺失提示（`missing required command 'git'`）。

#### 6.3、Linux 静态 Git 方案调研与 git-minimal 适用性/改造点（2026-12-21 23:48）

**问（用户原文）**：

> 看linux下有没现成的静态git的方案: 包括静态编译的现成的，gogit等，或rust有实现？之前了解过，那会是都不能完全媲美原生的
>
> （附用户粘贴的 git-minimal 介绍：静态 musl/glibc 版、x86_64/aarch64、mimalloc、禁用 GUI/svn 等）

**答（完整内容）**：

我核对了一下现有方案，结论如下：

### 1、Linux 现成静态 Git 方案盘点

| 方案 | 形态 | 架构 | 真 Git CLI？ | 适合 plum？ | 备注 |
|---|---|---|---|---|---|
| **baulk/git-minimal（musl）** | 官方 Release 提供静态 musl 版，tar.xz（含 `cmd/git` launcher 和完整 prefix 树） | x86_64、aarch64、loongarch64（**无 armv7**） | ✅ 原生 Git（最新 2.56.1，musl 静态 + mimalloc） | ✅ 基本可直接替代（plum 只用 clone/fetch/checkout/config/merge/reset/rev-parse/symbolic-ref） | 构建 `NO_PYTHON/NO_PERL/NO_TCLTK/NO_GETTEXT`：无 GUI、git-svn、perl 脚本、翻译；普通 clone/submodule 不受影响 |
| **supriyo-biswas/static-builds** | Release 提供 `git-2.56.1-linux-{x86_64,aarch64}.tar.gz` | x86_64、aarch64 | ✅ 原生 Git 静态编译 | ✅ | 24.8 MB / 25.8 MB 压缩包；README 明说 HTTPS 需 `/etc/ssl/cert.pem`，否则证书错误 |
| **gitoxide（Rust gix/ein）** | `gitoxide-max-pure-*-linux-musl.tar.gz` | x86_64/aarch64/armv7 等 | ❌ 不是 git 兼容 CLI | ❌ | 官方明确 `ein clone` TODO、缺 push/merge commits/hooks/rebase/reset，README 说 CLI 是开发辅助、**不要写脚本依赖**；`gix` 有 fetch/clone 但不覆盖 plum 的 merge/reset 语义 |
| **go-git** | 纯 Go 库，无官方完整 `git` CLI | 可交叉编译任意架构（含静态） | ❌ 库不是命令 | ❌ | 兼容表有空缺（dumb HTTP 不支持、merge 仅 ff、stash/mergetool 等无、file:// 靠外部 git）；要自己写 fetcher 才能替代 plum，成本高 |
| **apk add git（Alpine 原生）** | 动态 musl 包 | x64/arm64/armv7 都有 | ✅ 原生 | ✅ | 实测 Alpine 3.12 装完 git 2.26.3 约 ~13 MB（/usr/bin/git 2.4M + libexec 10.2M）；最小、最稳，但依赖 apk |

**你贴的那段 git-minimal 描述基本准确**，补充几个实际改造关键点：

### 2、git-minimal 适配 plum 的注意点

1. **不能只拷一个 `git` 二进制**：它带完整 prefix 树（`bin/`、`libexec/git-core/`、`share/`、`cmd/git-minimal` launcher）。直接跑 `bin/git` 可能找不到 `GIT_EXEC_PATH`/模板；必须走 `cmd/git` launcher（它按 `/proc/self/exe` 定位 prefix，并修正 `GIT_EXEC_PATH`/证书路径）或 wrapper 自己设这些环境变量。
2. **证书**：launcher 会找 `share/git-minimal/curl-ca-bundle.crt`；如果不用 launcher，需确保 `/etc/ssl/cert.pem` 或 `CURL_CA_BUNDLE`/`SSL_CERT_FILE` 指向受信任 CA bundle。rootfs Alpine 已有 `/etc/ssl/cert.pem -> certs/ca-certificates.crt`。
3. **架构缺口**：git-minimal-musl 目前只有 x86_64 / aarch64 / loongarch64，**没有 armv7**；项目如果还要产 armv7 rootfs，需 armv7 回退 `apk add git` 或自行用 musl-cross 重编。
4. **CPU 指令集限制**：其 `build.nu` 默认带 `-march=x86-64-v2`（amd64）和 `-march=armv8.2-a`（arm64）；老 x86（无 SSE4.2/POPCNT）或 ARMv8.0 老板（如 Cortex-A53）可能 SIGILL，最坏情况需要去掉 `-march` 自编。
5. **体积**：Release 压缩包 amd64 14.4MB / arm64 11.9MB，解压后比 Alpine `apk git`（~13MB 安装体积）大不少；如果只是 Alpine rootfs 用，apk git 更省。
6. **GPLv2**：分发静态 git 二进制需注意 GPL 合规（附 license/源码来源）。

### 3、若要接入我们的静态版，改造点

- **安装布局**：解到 `/usr/local/static/git-minimal/`（保留完整 `bin/libexec/share/cmd`），在 `/usr/local/static/3rd/bin/git`（或 `static/ibus/bin/`）放 wrapper：
  ```sh
  exec /usr/local/static/git-minimal/cmd/git "$@"
  ```
  rootfs 的 clear.sh 会把 `*/bin/` 自动 symlink 到 `/usr/bin/git`；`rime-install.sh` 里现有 `command -v git` 检查无需改（能找到 wrapper 就行）。
- **构建集成**：加下载步骤按架构取对应 tar.xz（固定版本+sha256；x86_64/aarch64 映射；armv7 缺包则报错或跳过 plum）；解压 + wrapper；需接受镜像增量（约 35~50MB 解压后，具体要实测）。
- **证书**：优先走 `cmd/git` launcher 的 bundle；另确认 rootfs `/etc/ssl/cert.pem` 存在（目前有）。
- **armv7**：无 musl 包，要么 armv7 保留 `apk add git`，要么自己编。
- **验证项**：`git --version`、`git clone --depth 1 --recurse-submodules`、HTTPS（`git-remote-https`）、`git fetch/checkout/merge --ff-only/reset --hard`、headless 用户权限跑 `rime-install wubi/luna-pinyin`。

**建议**：如果走「Alpine rootfs 内可接受 apk add git」，方案 2（apk git）最小最稳、全架构覆盖；如果目标是 **不依赖发行版包管理器/跨发行版携带静态 git**，x86_64/aarch64 下 git-minimal-musl 是可用的，但需做上面布局/launcher/证书/armv7 回退改造，体积也更大。
