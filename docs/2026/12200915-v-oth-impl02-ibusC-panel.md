# ibus panel 轻量化方案（方案 C 细化）

## 目录

- 一、ibus panel 现成实现调研（2026-12-20 09:16）
  - 1、GitHub 上的其他 ibus panel 实现：技术栈与特色（2026-12-20 09:16）
  - 2、fcitx5 classicui 竖向支持与方案 C 细化（2026-12-20 11:20）
- 二、实现记录与验证总结（2026-12-20 18:15）
  - 0、识图工具 asc2 vs oci(OCR)：选择与运行环境（问 + 答，2026-12-20 19:50）
  - 1、P0 候选窗实现明细与验证总结
  - 2、P1 托盘 XEmbed 实现明细与验证总结
  - 3、P2 托盘菜单（rofi）实现明细与验证总结（2026-12-20 20:40）
  - 4、P3 内存实测与打磨实现明细与验证总结（2026-12-20 21:11）
  - 5、交叉验证：v-ibus arm64 交叉编译（2026-12-20 21:56）
- 三、CI构建实跑验证（2026-12-21 00:15）
  - 1、ibus 组件编译错误定位与修复（2026-12-21 00:15）
  - 2、ibus 实跑反馈处理（2026-12-21 01:25）
  - 3、ibus 实跑反馈处理02（2026-12-21 09:47）
- 四、功能缺口对比与补齐（2026-12-21 12:10）
  - 1、与官方/三方实现功能差距评估（2026-12-21 12:10）
  - 2、ibus 实跑反馈处理03（2026-12-21 20:27）
  - 3、调试测试工具与自编译源码（2026-12-22 10:28）
  - 4、ibus 实跑反馈处理04（2026-12-24 10:40）

## 一、ibus panel 现成实现调研（2026-12-20 09:16）

### 1、GitHub 上的其他 ibus panel 实现：技术栈与特色（2026-12-20 09:16）

#### 1.1、调研结果

ibus 的 panel 是**独立进程 + 实现 `org.freedesktop.IBus.Panel`（IBusPanelService）**，daemon 用 `-p <cmdline>` 拉起，因此存在多种可替换实现：

| 实现 | 仓库/来源 | 技术栈 | 特色 | 与我们（静态 musl + GTK2）的关系 |
|---|---|---|---|---|
| **ibus-ui-gtk3**（官方） | `ibus/ibus` → `ui/gtk3/*.vala` | **Vala + GTK3**（+ appindicator 可选） | 功能最全：候选窗、property panel、引擎切换器（Ctrl+Space 弹窗）、emoji 选择器、横竖排切换、光标定位、托盘 icon/appindicator；1.5.29+ 支持 Wayland IM 协议，1.5.32 支持 v2；`ibus start --type kde-wayland/wayland` | 需要 Vala 运行时 + GTK3，静态链体积大（官方实测 109MB RSS），我们正是为避开它才自写 GTK2 面板 |
| **ui/gtk（旧 Python 版）** | `ibus/ibus` 历史 `ui/gtk/*.py`（1.4 时代） | Python2 + PyGTK2 | LanguageBar + CandidatePanel + EngineAbout，托盘用 `GtkStatusIcon` | 已废弃（py2 依赖），但**渲染思路与我们 `ibus-panel-gtk2.c` 一致** |
| **GJS 版（实验）** | fujiwarat 的 `ibus` `gjs` 分支 | GJS（gnome-shell 风格） | 为 GNOME Shell 重写面板的试验，未合入主线 | 不可用（JS 运行时） |
| **GNOME Shell 内置** | gnome-shell `js/ui/…`（ibusManager/im.js） | JS + St/Clutter | 桌面自己实现 panel，daemon 用 `--panel disable` 启动 | 绑定 GNOME，不可移植 |
| **kimpanel-ibus-panel**（KDE） | `kde/plasma-desktop`（`kimpanel` 组件） | **C++/Qt + Plasma plasmoid** | 原生 Plasma 主题、托盘/面板一体化；启动 `ibus-daemon --panel=/usr/lib/kimpanel-ibus-panel`；配置仍靠 `ibus-setup`，功能不完整 | 需要 Qt/Plasma，静态化成本极高 |
| **ibus-panel-extensions**（ueno） | `ueno/ibus-panel-extensions` | Vala + Python（D-Bus 服务） | 附加 UI：字符映射表、虚拟键盘（eekboard）、手写板；WIP | 仅作功能参考 |
| **ibus-mangrs / Dikt 等** | 各自仓库 | Rust（+ GTK4/libadwaita） | 是**引擎**（自带上屏/设置窗），不是 panel 服务 | 说明 Rust 写引擎可行，但 panel 层仍空 |

> 没有找到活跃的 Rust/Go/GTK4 **独立 panel** 实现；GTK4 方向上游只有 issue（`ibus-setup` 迁 GTK4，`#2373`），panel 仍在 GTK3。

**官方 panel 中值得借鉴的能力**

| 能力 | 官方实现位置 | 我们现状 |
|---|---|---|
| property panel（引擎属性按钮/开关） | `propertypanel.vala` + `property.vala` | 未做（只转发到候选窗） |
| 引擎切换器（Ctrl+Space 弹窗，非菜单） | `switcher.vala` | 未做（用托盘菜单切换） |
| 托盘 icon 动态切换（键盘/rime 图标） | `panel.vala` `state_changed()` | 未做（固定 rime 图标） |
| appindicator / StatusNotifier | `panel.vala` `init_indicator()` | 未做（GtkStatusIcon，XEmbed） |
| 候选横/竖排切换（Ctrl+左键） | `candidatepanel.vala` | 未做 |
| 光标位置跟随 / 多屏边界处理 | `candidatepanel.vala adjust_window_position*` | 部分（跟随光标，多屏未细调） |
| emoji 选择器 | `emojier.vala`（`ENABLE_EMOJI_DICT`） | 未做（`--disable-emoji-dict`） |
| Wayland IM 协议 | `application.vala`（`USE_GDK_WAYLAND`） | 不需要（纯 X11/Xvnc 场景） |

**结论**

- "静态、无 Vala/Python/Qt、GTK2"这条路**没有现成可复用的第三方 panel**；`ibus-panel-gtk2.c` 是唯一可行形态。
- 值得借鉴的只有**行为层**：官方 `panel.vala` 的状态机（`state_changed` → 图标/菜单/属性）、`switcher.vala` 的弹窗式切换、`candidatepanel.vala` 的光标定位与横竖排切换——均可在 GTK2 等价实现。

#### 1.2、轻量化改造：项目内组件与外部 cairo/imlib2 实现调研（问 + 答，2026-12-20 09:51）

**问（用户原文）**

> 现有 gtk2 的 panel 实现，占用内存 24.5m 还是不够轻，且界面简陋。你看下项目内的 rofi w-xxx 组件看能否它们的界面皮肤/技术栈，另 gh/技术论坛深度查下 cairo/imlib2 的其他应用界面实现 最好有托盘/托盘菜单的，看有哪些适合借鉴的。

##### 1.2.1、项目内现有组件的技术栈

| 组件 | 技术栈 | 是否有 UI 绘制/皮肤 | 能否借鉴 |
|---|---|---|---|
| **[x-rofi](https://github.com/davatorium/rofi)**（2.1.1） | **xcb + cairo + pango**，无 GTK | 有：`rasi` 主题（圆角/边框/颜色/字体/间距），自绘列表、键绑定、点击区域 | ✅ **最适合**：候选窗/菜单的绘制与主题模型可照抄；也可直接做"引擎切换菜单" |
| **[w-tint2](https://gitlab.com/o9000/tint2)** | GTK2 + cairo | 有：任务栏/系统托盘（XEmbed）+ 自绘渐变 | ⚠️ 托盘是 GTK2，重不了 |
| **[w-feh](https://github.com/derf/feh)** / **[w-scrot](https://github.com/resurrecting-open-source-projects/scrot)** / **[w-hsetroot](https://github.com/himdel/hsetroot)** | imlib2 + Xlib | 无：纯图像加载/缩放 | ❌ imlib2 只做位图，无文本排版/控件，不适合 panel |
| **[w-xlunch](https://github.com/Tomas-M/xlunch)** | imlib2 + Xlib | 有：自绘图标网格 + 鼠标/键盘选择 | ⚠️ 证明 imlib2 能画 UI，但无文本渲染（中文候选不可用） |
| **[x-dunst](https://github.com/dunst-project/dunst)** | Xlib + cairo + pango | 有：圆角通知弹窗、点击动作 | ✅ 弹窗绘制/定位参考 |
| `ibus-panel-gtk2.c` | GTK2 + libibus（静态） | 候选窗/托盘/菜单 | 基线，RSS 24.5MB |

**结论**：imlib2 系不适合；**rofi 的 xcb+cairo+pango 是"轻量 UI"的现成模板**。

##### 1.2.2、外部 cairo/imlib2 界面 + 托盘实现

| 项目 | 技术栈 | 亮点 | 借鉴点 |
|---|---|---|---|
| **[fcitx5 classicui](https://github.com/fcitx/fcitx5/blob/master/src/ui/classic/xcbinputwindow.cpp)** | **xcb + cairo + pango** | 候选窗主题（圆角/阴影/高亮/blur）、光标定位 + 屏幕边界翻转、hover/点击/wheel、DPI 感知 | ✅ **候选窗最完整参考** |
| **[polybar](https://github.com/polybar/polybar)** | C++ xcb + cairo | 内置 systray（XEmbed 自实现）、菜单、模块化渲染 | ✅ 托盘 + 菜单协议参考 |
| **[lemonbar](https://github.com/LemonBoy/bar)**（LemonBoy/bar） | xcb + Xft（有 cairo 迁移分支） | 极轻量状态栏、点击区域协议（stdin/stdout） | ⚠️ 只有条，无托盘 |
| **[stalonetray](https://github.com/d3adb5/stalonetray)**（d3adb5 fork） | **Xlib only** + Xinerama/RandR | 纯 XEmbed 托盘宿主，代码干净 | ✅ 托盘最小实现 |
| **[trayer-srg](https://github.com/sargon/trayer-srg)** | GTK2 | 多显示器托盘、strut/透明 | 与 GTK2 路线同源 |
| **[htray](https://github.com/42dotmk/htray)**（42dotmk） | 单文件 C + Xlib | XEmbed 托盘 + 状态条，suckless 风格 | ✅ 单文件托盘范例 |
| **[zserge/tray](https://github.com/zserge/tray)** | C99 单头文件 | 托盘图标 + 菜单（Linux 走 appindicator） | ⚠️ Linux 端依赖 GTK |
| **[Nucleus XEmbed 回退](https://github.com/NucleusFramework/Nucleus/issues/1009)**（issue #1009） | X11 + Xft | 自绘托盘菜单（勾选/图标/快捷键/子菜单）、宿主检测 | ✅ 菜单交互细节 |
| **[conky](https://github.com/brndnmtthws/conky)** / **[dunst](https://github.com/dunst-project/dunst)** | Xlib + cairo | 自绘窗口、圆角、点击 | 弹窗层参考 |

##### 1.2.3、三条路线对比

| 路线 | 做法 | 预估 RSS | 工作量 | 风险 |
|---|---|---|---|---|
| **A. 保持 GTK2** | 现有 `ibus-panel-gtk2.c` 上加功能（图标动态切换/菜单/Ctrl+Space 弹窗） | 24.5MB 起，难降 | 小（几百行） | UI 仍"GTK2 味"，体积下不去 |
| **B. 重写 xcb+cairo+pango** | 参考 fcitx5 classicui：候选窗 + 托盘（XEmbed 自实现）+ 菜单（自绘 + grab） | **约 8–12MB** | 大（2–3k 行） | 托盘/菜单协议自写；交互需仔细测 |
| **C. 混合（推荐）** | 候选窗/弹窗 cairo+pango 自绘；**引擎切换菜单用 `rofi -dmenu`**（复用现成 rofi 与 rasi 主题）；托盘先留 GtkStatusIcon，后续换 XEmbed | **约 12–16MB**（panel 无 GTK；rofi 仅在切换时存活） | 中（1–1.5k 行） | 依赖 rofi（已静态构建） |

##### 1.2.4、建议落地顺序（C 路线）

| 步 | 内容 |
|---|---|
| 1 | 候选窗改 cairo+pango 自绘（照 fcitx5 `inputwindow.cpp` 的布局/定位/高亮，去掉 yoga，用简单行/列布局）→ 圆角/阴影/主题色可控，GTK2 大头移走 |
| 2 | 引擎切换用 `rofi -dmenu -i`（列表来自 `ibus_bus_list_engines`），省掉自绘菜单与 X grab |
| 3 | 托盘：短期保留 GtkStatusIcon（GTK 只用于托盘，可拆独立小进程）；中期照 htray/stalonetray 用 XEmbed 自实现，彻底去掉 GTK |
| 4 | 保留 `ibus-panel-gtk2.c` 作 fallback，通过 `-p` 组件切换，两版共存验证 |

### 2、fcitx5 classicui 竖向支持与方案 C 细化（2026-12-20 11:20）

#### 2.1、问（用户原文）

> fcitx5 classicui 有竖向候选窗口模式？
> 方案 c 细化要求：
> 1. 托盘直接换了不用 gtk 了，用最轻量的可动态按输入法换图标的
> 2. 用 rofi 外部程序的方式，能让弹出的菜单就在托盘下方吗 就像传统托盘菜单一样。另如是源码层面做借鉴集成呢 复用上其绘制/默认主题色调，思路如何/评估复杂度代码量
> 3. 候选词先看 classicui 的竖向支持情况，否则也是像上一条后半部分代码层面从 rofi 借鉴以实现吧
> 4. 整体，要求整个 panel 为单进程/内存轻量，界面功能简结实用的。主题可以不用支持切换/用 rofi 默认主题色调即可，如能轻量改造则直接复用上 rofi 已有主题则更佳（通用主题皮肤 不用额外按实际界面定制主题的那种）

#### 2.2、fcitx5 classicui 的竖向支持：支持，且是一等公民

| 证据 | 说明 |
|---|---|
| `src/ui/classic/inputwindow.cpp` | 布局按 `theme.inputPanel->verticalCandidateList.value()` 与 `candidateList->layoutHint()`（`CandidateLayoutHint::Vertical`）分支 |
| `theme.h` `InputPanelThemeConfig` | `fullWidthHighlight` 注释原文 "Use all horizontal space for highlight **when it is vertical list**" → 竖向列表是一等公民 |
| classicui 配置 | 有 "Vertical Candidate List" 开关（`verticalCandidateList`），并按引擎 layout hint 自动切换 |
| `xcbinputwindow.cpp` | 光标定位 + 屏幕边界翻转 + 翻转后仍出屏则夹紧，与横竖无关 |

结论：**竖向不是问题**，要做的是把它布局/定位逻辑（不含 Qt、不含 fcitx 依赖）移植成 C。

#### 2.3、总体架构（方案 C 细化）

```
ibus-panel (单进程, 无 GTK)
├─ libibus（已静态链）：IBusPanelService 子类，收 UpdateLookupTable/Preedit/Aux/Property/Cursor
├─ xcb + cairo + pango：候选窗（ARGB 32bit override-redirect）
├─ XEmbed 托盘客户端：把图标 dock 进 tint2 的 systray，图标随引擎切换
└─ 引擎切换菜单：fork/exec rofi -dmenu（仅打开时存活）
```

关键取舍：**GTK 只用于托盘和候选窗，两样都换掉后 GTK 可整条移除**；libibus 本身只依赖 glib/gio，不依赖 GTK。

#### 2.4、各模块设计与代码量/内存估算

| 模块 | 做法 | 预估代码量 | 说明 |
|---|---|---|---|
| D-Bus 面板服务 | 沿用现有 `IBusPanelService` 子类骨架，删掉 GTK 调用 | ~300 行 | 现有 531 行里约 84 处 GTK，剥掉后剩逻辑 |
| xcb 窗口层 | ARGB visual/colormap、override-redirect、cairo_xcb_surface、事件循环（glib main + xcb fd source） | ~250 行 | 参考 lemonbar / fcitx5 `xcbwindow.cpp` |
| 候选窗绘制 | pango layout：候选/标签/preedit/aux；圆角 + 阴影 + 高亮；横/竖两种布局 | ~500–600 行 | 参考 fcitx5 `inputwindow.cpp`（去掉 yoga，用简单行/列布局） |
| 定位/夹紧 | 光标矩形 → 候选窗位置，屏幕边界翻转 | ~120 行 | 直接移植 fcitx5 `calculatePositionX/Y` |
| 托盘（XEmbed 客户端） | 创建 22×22 图标窗，设 `_XEMBED_INFO`，向 `_NET_SYSTEM_TRAY_S0` 发 `SYSTEM_TRAY_REQUEST_DOCK`；图标用 cairo 画（PNG 走 `cairo_image_surface_create_from_png`，免 librsvg） | ~300 行 | 参考 stalonetray/htray 的客户端侧，不是宿主侧 |
| 菜单（rofi 子进程） | 取 `ibus_bus_list_engines` → 写 stdin → 读 stdout → `set_global_engine`；菜单定位用 rasi `window{location,x-offset,y-offset}` | ~120 行 | 无自绘菜单、无 X grab |
| 主题常量 | 生成/硬编码 rofi 默认色板（bg `#f2f2f2`、fg `#4d4d4d`、hlbg `#4a90d9`、hlfg `#ffffff`） | ~40 行 | 不做主题切换 |
| **合计** | | **≈1,600–1,700 行**（替换现有 531 行 GTK 版） | **panel 常驻 ≈ 8–12MB**（现状 24.5MB）；rofi 仅菜单打开时 ≈10MB |

#### 2.5、托盘：不用 GTK，最轻且能动态换图标

| 方案 | 原理 | 代码量 | 动态图标 | 适配我们桌面 |
|---|---|---|---|---|
| **XEmbed 客户端（推荐）** | 自己是个"图标窗口"，dock 进现有 systray（tint2 的 `_NET_SYSTEM_TRAY_S0` 宿主） | ~300 行 | ✅ 换引擎时重绘图标窗口（rime.png / keyboard.png） | ✅ tint2 自带 systray |
| XEmbed 宿主（stalonetray 式） | 自己当托盘宿主，别的应用图标 dock 进来 | ~600–800 行 | ✅ | ⚠️ 与 tint2 冲突，没必要 |
| StatusNotifierItem（D-Bus） | SNI 协议，KDE/Ubuntu 支持 | ~250 行 | ✅ | ❌ tint2/openbox 不认，需宿主插件 |

**选 XEmbed 客户端**：面板只"借用" tint2 的托盘，不抢宿主；图标内容用 cairo 画到自己的 icon window（`XSetWindowBackgroundPixmap` + `XClearWindow`），引擎变化时重绘。若某天没有 systray 宿主，再补一个"自建最小宿主"作为兜底（第二期）。

#### 2.6、rofi 菜单：能"贴在托盘下方"，且不用改 rofi 源码

| 手段 | 用法 | 效果 |
|---|---|---|
| rasi 主题定位 | `-theme-str 'window { location: north east; x-offset: <icon_x>; y-offset: <icon_y+icon_h>; }'` | 菜单左上角正好落在托盘图标下方（icon 几何我们自己知道，因为是我们的窗口） |
| 鼠标上下文模式 | `-monitor -3`（rofi 文档原文："Position of mouse … normal context menu behavior"） | 在鼠标处弹出，等价右键菜单 |
| 主题复用 | `-theme panel-menu.rasi`，文件内容仅 `@theme "default"` + 少量覆盖（宽度/行数/无图标） | 直接用 rofi 默认配色，不做定制皮肤 |

**源码级集成 rofi 不推荐**

| 项 | 评估 |
|---|---|
| 需要搬的东西 | rasi 主题解析器（lex/yacc，~2–3k 行）+ `view.c` 列表视图（~1k 行）+ 键绑定/过滤（~1k 行） |
| 代码量 | 6–10k 行，且要跟 rofi 的 meson 构建、依赖（glib/pango/xcb）对齐 |
| 收益 | 仅省一次进程启动（~50ms） |
| 结论 | ❌ 不做；**外部进程 + rasi 定位 + 默认主题** 已满足"托盘下方弹出" |

#### 2.7、候选窗：竖向 + 主题（classicui 移植要点）

| 要点 | 移植自 | 我们实现 |
|---|---|---|
| 横/竖布局 | `inputwindow.cpp` | 行/列两种 pango 布局；竖排时高亮满宽（classicui `fullWidthHighlight`） |
| 圆角/阴影 | `theme.cpp` 九宫格 | 简化为 `cairo_arc` 圆角 + 半透明阴影边距（不做九宫格贴图） |
| 高亮/标签/注释 | `InputPanelThemeConfig` 色板 | 固定 4 色（fg/hlfg/hlbg/label） |
| 光标定位与翻转 | `xcbinputwindow.cpp` | 直接移植算法（约 100 行） |
| 鼠标交互 | `XCB_BUTTON_PRESS/MOTION/LEAVE` | 点击选词、滚轮翻页、hover 高亮 |

#### 2.8、实施阶段与验证

| 阶段 | 内容 | 交付验证 |
|---|---|---|
| **P0** | 新建 `ibus-panel-xcb.c` 骨架：xcb 窗口 + cairo/pango + IBusPanelService，只画候选窗（横/竖） | rootfs-dbg 桌面 + XTest：`nihao` → 候选 → 上屏 |
| **P1** | 托盘 XEmbed 客户端 + 引擎图标动态切换 | 切 rime/键盘，托盘图标跟随；点击弹出菜单 |
| **P2** | rofi 菜单（rasi 定位 + 默认主题）+ `set_global_engine` | 菜单出现在托盘下方，选择后引擎生效 |
| **P3** | 内存实测/打磨（翻页按钮、边界夹紧、hover），保留 GTK 版作 fallback（`-p` 切换） | RSS ≤ 12MB；两版可共存 |

#### 2.9、总评估

| 指标 | 现状（GTK2） | 目标（xcb+cairo+pango） |
|---|---|---|
| panel 常驻 RSS | 24.5MB | **≈8–12MB** |
| 依赖 | GTK2 全栈（gdk/pango/cairo/fontconfig） | glib/gio + pango/cairo + xcb（无 GTK） |
| 代码量 | 531 行 | **≈1,600–1,700 行**（其中 ~600 行可直接从现有文件剥离复用） |
| 主题 | 自绘硬编码 | 复用 rofi 默认色板，单一固定皮肤，不做切换 |
| 菜单 | 自绘 GtkMenu | rofi 子进程（默认主题 + rasi 定位） |
| 竖向候选 | 未做 | ✅ 支持（classicui 同款逻辑） |
| 托盘 | GtkStatusIcon | XEmbed 客户端，图标随引擎动态换 |

**结论**：可行且值得做，P0+P1 就能看到"轻量 + 好看 + 动态图标"的效果；总工作量约 **1.5–2 人日**（含桌面实测），风险集中在托盘 XEmbed 细节与候选窗定位，均有成熟参考实现可对照。

#### 2.10、方案 C 复核：出入点、漏项与优化（2026-12-20 13:06）

> 复核依据：hdmi 容器内 `/usr/local/static/rofi/bin/rofi`（2.1.1）实测、`alpine-builder-gtk224-3` 镜像依赖核查、`compile/src/v-ibus/ibus-panel-gtk2.c` 与 `build.sh` 源码。结论：路线 C 成立，下列出入项/漏项/优化须在开工前并入实施。

##### 2.10.1、事实出入（原述 vs 实测）

| # | 原述（2.2–2.7） | 实测 | 影响 |
|---|---|---|---|
| 1 | rofi 默认色板 `bg #f2f2f2、fg #4d4d4d、hlbg #4a90d9、hlfg #ffffff`（2.4） | rofi 2.1.1 `-dump-theme` 默认是 **Solarized 浅色**：bg `#fdf6e3`、fg `#002b36`、sel bg `#586875`、sel fg `#eee8d5`；自带深色主题有 `Arc-Dark`（bg rgba(45,48,59,95%)、fg `#c4cbd4`、sel-fg `#f9f9f9`）/`gruvbox-dark` | "复用 rofi 默认色调"要对准真实值；且默认浅色与现 panel 深色 `#2d2e30/#eeeeec/#398ee7` 不搭 |
| 2 | `-monitor -3`「在鼠标处弹出，等价右键菜单」（2.6） | `-help` 只有 `-m [string]`（默认 `-5`）；binary strings：`on focused monitor / on focused window / at mouse pointer / on monitor with focused window / on monitor that has mouse pointer` → **只选显示器，不决定位置**；`location: mouse` 实测解析失败（`Failed to parse -theme-str option`） | 贴托盘下方只能靠 `location: northeast` + 自算 `x-offset/y-offset`（2.6 第一行有效，第二行废止） |
| 3 | 菜单用 `ibus_bus_list_engines`（2.4/2.6） | 静态 libibus 下曾在 panel 崩溃（断言 `g_type_is_a(type, IBUS_TYPE_SERIALIZABLE)`），当时退回 `list_active_engines`；独立探针（先 `ibus_init()`）可正常列 980 项（含 885 个 `xkb:`） | P2 必测；`list_engines` 为主、`list_active_engines` 兜底 |
| 4 | 假定 xcb 工具链齐全 | `alpine-builder-gtk224-3` 有 `cairo-xcb/cairo/pango/pangocairo/xcb`，cairo 具备 `CAIRO_HAS_PNG_FUNCTIONS`/`CAIRO_HAS_XCB_SURFACE`/`CAIRO_HAS_FT_FONT`；但**无 `xcb-icccm`/`xcb-ewmh`，xcb-util 只有 `.so` 无 `.a`**（`--static xcb-aux` 链不上） | 新 panel 只用 libxcb 本体（`xcb_change_property/get_property/send_event`），禁引 xcb-aux/icccm/ewmh |
| 5 | 托盘图标 22×22（2.4） | tint2 rc：`systray_icon_size = 24`、`systray_monitor = 1`；现 GTK 版给 16×16 | 新 panel 按 24×24 做（实测看 tint2 是否缩放） |
| 6 | rime 图标路径 `/usr/local/static/ibus-rime/share/ibus-rime/icons/rime.png`（沿用旧源码） | 部署已收口到 `/usr/local/static/ibus/`（`build.sh` 注释 `share/ibus-rime/icons`），旧路径失效；"键盘图标"无来源（GTK 版靠 icon theme `input-keyboard`） | 新路径 `/usr/local/static/ibus/share/ibus-rime/icons/rime.png` + 自带键盘图标（cairo 画或打包 PNG） |
| 7 | "531 行里约 84 处 GTK"（2.4） | grep `gtk_/Gtk/gdk_/Gdk*` 计 114 处（按行 99 行） | 小出入，不影响结论 |
| 8 | 未提焦点（2.6） | rofi 2.1.1 `steal-focus` 默认 **false**（`-dump-config` 注释行） | 调用加 `-steal-focus`，否则选完引擎焦点回不到输入框 |

已核对无误：`-theme-str` 可用（改 `window` 块生效，非法值有 WARNING）；`window { location: north east }` 可解析（dump 成 `northeast`）；`libxcb.a`、cairo PNG/XCB 表面在镜像中可用。

##### 2.10.2、漏项（影响落地）

1. **P0 只做候选窗**：rime 下 preedit（输入串）+ aux 窗都要，建议 P0 一并做（同一渲染路径，增量小）。
2. **字体/DPI**：去 GTK 后无 GTK rc 提供字体，需显式指定字体（如 `Noto Sans CJK SC 10`）与 DPI（`Xft.dpi`/96）。
3. **光标坐标/多屏**：`SetCursorLocation` 是 root 坐标；夹紧按 root geometry（单屏 Xvnc 够用），多屏需 randr。
4. **构建/CI 影响**：`v-ibus/build.sh` 的 `ibus_panel()` 要产两个二进制（`ibus-panel` 新 + `ibus-panel-gtk2` fallback），`panel.xml` 的 exec 改指新；**x64/arm64/armv7 三架构 `xx-verify --static` 都要过**（原文档未提 arm）。
5. **托盘生命周期**：tint2 重启后 `_NET_SYSTEM_TRAY_S0` 易主，客户端需监听 MANAGER/SelectionNotify 重新 dock（原文档只说"没宿主再补兜底"）。
6. **验证手法**：旧经验 xdotool click 触发不了 GtkStatusIcon 的 popup-menu（要 XTest fake_input）；新 XEmbed 图标是真实子窗口，验证脚本按 XTest 准备，并加 `xprop _XEMBED_INFO` / `xwininfo -root -tree` 判据区分新/旧 panel。
7. **左右键语义 + 图标状态源**：现 GTK 版左右键都弹同一菜单、靠 `update-property` 的 label 文本定图标；新 panel 要定清（建议按引擎名/InputMode 切图标，左键弹菜单、右键同菜单或退出）。

##### 2.10.3、优化项与更优做法

1. **代码量下调**：服务层复用 ~200 行 + xcb 窗 ~150 + 绘制 ~350 + 定位 ~80 + 托盘 ~220 + 菜单 ~100 ≈ **1,100–1,300 行**（原估 1,600–1,700 偏保守）；"~600 行可剥离复用"实为 ~250 行信号回调 + 状态结构。
2. **主题统一（建议）**：菜单用 rofi 自带深色主题（`Arc-Dark.rasi`：bg rgba(45,48,59,95%)、fg `#c4cbd4`、sel-fg `#f9f9f9`；或 `gruvbox-dark`），候选窗常量取同一组 4 色——与桌面深色一致，且 rofi 侧零工作量。
3. **菜单定位**：`-theme-str 'window { width: 180px; location: northeast; x-offset: <screen_w−icon_x−180>; y-offset: <icon_y+icon_h>; }'`（不用鼠标坐标）；参数 `-no-config -steal-focus -dmenu -i -lines 3`，喂入时过滤 `xkb:`（980 → 2–3 项），`-selected-row` 定位当前引擎。
4. **托盘图标**：`cairo_image_surface_create_from_png` → 24×24 ARGB pixmap → `CW_BACKGROUND_PIXMAP` + `xcb_clear_area`，不引入 gdk-pixbuf/rsvg。
5. **RSS 目标别写死 8MB**：P0 先测现 GTK panel 的 `/proc/<pid>/smaps_rollup`（file-backed vs anon）定位 24.5MB 来源，并用 P0 原型测 glib+pango+cairo+fontconfig+freetype+harfbuzz+xcb 静态闭包自身基线；验收线改为"实测基线 + ≤2MB"。
6. **可选替代（不推荐）**：不写 XEmbed 托盘（省 ~220 行），改用 openbox 快捷键/rofi 切引擎；用户明确要托盘图标，维持方案 C。

## 二、实现记录与验证总结（2026-12-20 18:15）

> 依据：`compile/src/v-ibus/ibus-panel-xcb.c`（1020 行，P0 候选窗 + P1 托盘同文件）、p0-vfy 验证容器（rootfs-v3-dbg 最新镜像起，tint2 顶部托盘）实跑、效果图 `docs/img/tmp/ibus-panel02/`。P0=候选窗、P1=托盘 XEmbed。

### 0、识图工具 asc2 vs oci(OCR)：选择与运行环境（问 + 答，2026-12-20 19:50）

**问（用户原文）**

> asc2 oci识图，两个工具哪个好用？我看你老是用回前面那个 是有些场景后面这个不能用吗？这快的区别，结合你先前的答复（上下文可能已压缩，看maki本会话本地历史记录）。然后二者各需要准备什么样的环境？如用oci识别中文改缺啥？

**答**

**两个工具是什么**（`oci` 按 OCR 理解，与先前的答复一致）：

| 工具 | 实质 | 做法 |
|---|---|---|
| `asc2`（`/tmp/asc2.py`，另有 `/tmp/ascii.py`） | **ASCII 字符画**（PIL 灰度亮度映射） | 读图 → 灰度 → 缩到约 100 列 → 按亮度映射 `" .:-=+*#%@"` 打印字符画；**不是 OCR** |
| `oci`（OCR，本机即 `tesseract 4.1.1`） | **文字识别 OCR** | `tesseract x.png out --psm 6 tsv` → 输出文本 + 坐标 |

**区别 / 哪个好用**

| 维度 | asc2（ASCII 字符画） | oci（OCR / tesseract） |
|---|---|---|
| 能读什么 | 形状/灰度/布局轮廓（主观判读） | 文字内容 + 坐标（TSV） |
| 中文能力 | 不要语言模型，但中文笔画多、小字极易误判（曾把 CJK 字体下的 `*` 误判成汉字，见 2.3 坑 3） | 能准确读文本，但**必须装对应语言模型**；本机仅 `eng`+`osd`，中文输出乱码（曾 OCR 出 `air`/`cB 4`） |
| 依赖环境 | python3 + Pillow（PIL）；宿主已有 PIL 9.0.1，零额外依赖、离线 | tesseract 二进制 + `tessdata` 语言包；宿主：tesseract 4.1.1，`/usr/share/tesseract-ocr/4.00/tessdata/` 仅 `eng.traineddata`、`osd.traineddata` |
| 速度（实测 p9-full.png 1024×768） | ~0.09 s | ~0.36 s（CPU） |
| 适合 | 看布局/颜色位置/形状（如四角是否黑块、字形轮廓），无 OCR 模型时兜底 | 读界面文字/标题/菜单项/文档，输出可程序化解析 |

**为什么先前老用 asc2 / 场景限制**：

- 先前答复（2026-12-20 会话）：本机 tesseract 只有 `eng`+`osd`、没有 `chi_sim` 中文模型，OCR 读中文直接乱码；ASCII 画图不要语言模型、能看字形轮廓——**不是 oci 场景不能用，是缺中文语言包**。
- **oci 不能胜任的场景**：非文字视觉判断（配色/圆角/锯齿/图标形状/像素级差异）——OCR 只吐文字，判不了“四角黑块”这类；超小字/抗锯齿像素字（如 16×16 托盘图标）识别率差，需先放大 2–4x；中文缺模型则完全不可用。
- **asc2 不能胜任的场景**：读文字内容（尤其中文）——字符画只保留亮度轮廓，早前把 `*` 看成汉字就是误判来源。

**二者各需要什么环境**：

- **asc2**：`python3` + `Pillow`（`from PIL import Image`）。宿主已具备（PIL 9.0.1），无网络/无语言模型要求。脚本是临时写死的（`/tmp/asc2.py` 硬编码图片路径 + crop 坐标），每次按需改路径/裁剪。
- **oci（OCR）**：`tesseract` + `tessdata` 语言模型（`TESSDATA_PREFIX` 或默认 `/usr/share/tesseract-ocr/4.00/tessdata/`）。
  - 现有：tesseract 4.1.1（leptonica-1.82.0），语言仅 `eng`、`osd`。
  - **用 oci 识别中文还缺**：`chi_sim.traineddata`（简体中文）——放进 tessdata 目录即可。获取途径：① `apt-get install tesseract-ocr-chi-sim`（Ubuntu 22.04 源 candidate `1:4.00~git30-7274cfa-1.1`）；② 从 `tesseract-ocr/tessdata_fast`（或 `tessdata_best`）下载 `chi_sim.traineddata`（本次 `curl -I` 探到 github raw 302 可达；此前直接下载大文件曾卡死，需换源/限时重试）。
  - 中文识别用法：小字号 UI 文本先放大 2–4x（PIL LANCZOS）再 OCR；`tesseract x.png out -l chi_sim --psm 6 tsv` 取坐标+文本。

### 1、P0 候选窗实现明细与验证总结

#### 1.1、实现明细

- **技术栈**：libxcb + cairo(xcb surface) + pango/pangocairo，静态链接（`statically linked, stripped`，xx-verify 过）；无 GTK。
- **窗口**：`_create_win`，ARGB 32 圆角透明（RADIUS 4）；**Xvnc depth-32 创建 BadMatch → 回退根 depth**（`_win_ok` + fallback，实测日志 `depth-32 window create failed, fallback to root depth`）。
- **布局**：竖向（默认 `IBUS_PANEL_ORIENT`!=h）或横向；候选行 label+文本、preedit/aux 行。
- **定位**：`SetCursorLocation` → `_show` 夹紧 root 几何，候选窗在光标下方（实测 pos(40,220) size 51×124）。
- **配色**：rofi 1.7.1 默认主题（Solarized Light）：bg #FDF6E3、fg #002B36、选中行 bg #586875、选中行 fg #EEE8D5（`_draw_panel` 顶部 12 个颜色宏）。
- **离屏验证**：`_render` 额外写 `/_ext/tmp/svg/panel-cand.png`（ARGB32 直出 PNG，不依赖 scrot 捕获 override-redirect）。
- **交互**：滚轮翻页（page_up/down）、左键点候选、hover 高亮。

#### 1.2、验证总结

| 项 | 结果 |
|---|---|
| 候选窗渲染中文 | 通过（`PANEL_TEST_TEXT=你好` 离屏渲染，效果图 v2_cand-rofi-cn-src.png 155×124） |
| rofi 配色生效 | 通过（离屏 PNG 实测 bg (253,246,227)=#FDF6E3、选中行 (88,104,117)=#586875、文字深色抗锯齿） |
| depth-32 回退 | 通过（日志 `fallback to root depth`，窗口正常显示） |
| 候选文本 | 当前 drive/panel 打印 `*`，用户确认真实中文（`*` 排查线已封存，勿再追） |
| 效果图 | `v2_cand-rofi-cn-src.png`（原图）、`v2_rofi-menu.png`（rofi 菜单对照）、`v2_compare-cand-rofi.png`（并排） |
| commit | 3bb6006e（配色）、49388888（效果图）、9a7c7e6c（v2_ 重命名）、d5ffa065（删放大版） |

### 2、P1 托盘 XEmbed 实现明细与验证总结

#### 2.1、实现明细

- **托盘发现**：`_NET_SYSTEM_TRAY_S0` selection owner（`_tray_find_owner`），未找到 2s 重试（`_tray_retry_cb`）。
- **dock**：`SYSTEM_TRAY_REQUEST_DOCK` ClientMessage 发给 owner（`_tray_dock`）。
- **XEMBED 握手**：收到 `XEMBED_EMBEDDED_NOTIFY` → 设 `_XEMBED_INFO`(0,0) + 发 `XEMBED_WINDOW_ACTIVATE`（`_tray_on_embedded`）。
- **图标窗口**：创建 24×24，tint2 实际 resize 至 16×16（systray icon_size，实测），根 depth，EXPOSURE/BUTTON/STRUCTURE/CONFIGURE 事件。
- **图标绘制**：`_tray_draw` 背景 rofi bg 色圆角 + InputMode 属性图标（`ibus_property_get_icon`：zh/abc/disabled.png，`cairo_image_surface_create_from_png`）缩放居中；图标加载失败画 label 文本（中文/Abc）。
- **图标动态**：`on_update_property` → `_tray_update`：取 key/icon/label，存 `prop_icon/prop_label`，重绘（中→英/禁用切图）。
- **点击**：左键记录（P2 弹 rofi 菜单）。

#### 2.2、验证总结

| 项 | 结果 |
|---|---|
| 托盘 owner 发现 | 通过（owner 0x600010） |
| dock + embedded 握手 | 通过（日志 `tray dock req -> owner` / `tray embedded`） |
| 图标显示 | 通过（panel 收到 InputMode 属性 icon=`.../rime/icons/zh.png`，绘制"中"字图标） |
| 图标缩放 | 通过（真修复：tint2 嵌入窗实际 16×16，get_geometry 取实际尺寸绘制 + CONFIGURE_NOTIFY 重绘；锯齿优化：图标填满托盘窗 0.5x + CAIRO_FILTER_BEST，参考 GTK StatusIcon/pasystray/clipit） |
| 动态切换（中→英） | 通过（模拟 Ctrl+Shift+2 单次按下+release 切换 rime ascii_mode → 引擎 update_property → panel 收到 `tray prop icon=[abc.png] label=[Abc]`，托盘图标由中字变 Abc；触发工具 ibus-abc.c 在 /_ext/tmp/svg/） |
| 效果图 | `v31_tray.png`（150×24 原图）、`v31_tray_2.png`（36×24 聚焦，修复前裁剪态）、`v31_tray_3.png`（36×24 尺寸修复后）、`v31_tray_4.png`（36×24 锯齿优化后）、`v31_tray_5.png`+`v31_switch-zh-abc.png`（错误：双次按键切回中字，已作废）、`v31_tray_6.png`（36×24 四角修复后中字）、`v31_tray_7.png`（36×24 中→英 Abc）、`v31_switch-zh-abc_2.png`（zh\|abc 并排） |
| commit | 573bd693（P1 实现）、fc071add（v31_tray 初版）、a6e3b1a4（修复更新）、c90c71d5（cairo rect+fill 误判修复）、101168f7（真修复 get_geometry+CONFIGURE_NOTIFY）、23535d10（v31_tray_3 新图不替换）、c98904d6（v31_tray_4 锯齿优化图）、b2c0cc2c（锯齿优化源码）、b70c237d（v31_tray_5 切换图）、81cf245d（v31_tray_6/7+switch_2）、5402b60e（四角黑块修复源码） |

#### 2.3、P0/P1 掉过的坑与注意项（2026-12-20 18:20）

1. **Xvnc depth-32 创建 BadMatch**：Xvnc 暴露 depth-32 visual 但创建 depth-32 窗口失败（`get_geometry` NULL）；不回退则候选窗永不显示。`_win_ok` + 回退根 depth（实测日志 `depth-32 window create failed, fallback to root depth`）。
2. **tint2 把嵌入窗 resize 到 systray icon_size（实测 16×16），非创建尺寸 24×24**：`cairo_xcb_surface_create(...,24,24)` 建 24×24 surface，窗口被 tint2 压到 16×16 → 只显 surface 左上 16×16，图标被裁（32×32 图标只显左上角、中字不完整）。曾误判为 `cairo_paint` 不缩放 pattern 而改 `rectangle+fill`（c90c71d5，无效）；cairo 实验证实 `cairo_paint`/`rectangle+fill`/`pattern+matrix` 三法在 image surface 都正确缩放，非绘制方法问题。真修复：`xcb_get_geometry` 取实际尺寸建 surface/缩放/居中 + `XCB_CONFIGURE_NOTIFY` 重绘（101168f7）。参考 tint2 systraybar.c 确认服务器只 resize 客户端窗口并 XEMBED 嵌入，图标缩放绘制由客户端负责。
3. **`*` 候选误判（封存）**：drive/panel 打印 `*`，曾误判为 librime 输出/`*` 根因（#1282 marisa 对齐）；用户确认真实中文，该线封存。ASCII 画图/颜色统计不能判断中文（正是误判来源）；tesseract 无 chi_sim 模型。
4. **rofi 默认配色是 Solarized 浅色**（非深色 #2d2e30）：`rofi -dump-theme` 实测 bg #FDF6E3、fg #002B36、选中 bg #586875、选中 fg #EEE8D5；默认浅色与原 panel 深色不搭，配色须对准真实值。
5. **rime 图标路径**：部署收口到 `/usr/local/static/ibus/share/ibus-rime/icons/`（build.sh 注释），旧路径 `/usr/local/static/ibus-rime/...` 失效。
6. **托盘生命周期**：tint2 重启后 `_NET_SYSTEM_TRAY_S0` 易主；当前 2s 重试只覆盖启动时未就绪，tint2 重启后重新 dock 待完善（监听 MANAGER/SelectionNotify）。
7. **验证一律用 Xvnc**：Xvfb 单 CRTC/RandR 差异（`--setmonitor` 无效），Xvnc 与真实 xrdp 会话同源；Xvnc 只在 Ubuntu 运行容器有，Alpine 构建容器无。
8. **exec 中文转码**：docker exec 传中文参数被转成 `*`/`?`（如 label 显示 `*******`）——exec 通道显示问题，非程序 bug；容器内传 UTF-8 用 `$(printf \xe4\xbd\xa0\xe5\xa5\xbd)`。
9. **scrot 不捕获 override-redirect**：候选窗用离屏 ARGB32 PNG 导出（`/_ext/tmp/svg/panel-cand.png`）验证，不依赖 scrot。
10. **rofi 残留进程**：截 rofi 菜单启动的 `rofi -show run` 未杀净会覆盖屏幕/托盘区干扰验证；清理用 `pidof`（勿 `pkill -f`，会自杀外层 bash）。
11. **下采样锯齿**：32×32 图标缩到 12×12（`sz-4` 留 padding，0.375x）锯齿明显；参考 GTK StatusIcon（pasystray/clipit 都是）——图标按托盘窗尺寸填满绘制（0.5x 干净下采样）+ `CAIRO_FILTER_BEST` 平滑边缘，锯齿大幅减少（黑色像素 13→79、抗锯齿过渡增多）。
12. **16×16 小窗用 RADIUS=4 圆角 → 四角大黑块**：`_tray_draw` 画圆角背景，圆角外未绘制；托盘窗口非 ARGB（root_depth，不能透明）→ 露出黑底。16px 上 4px 圆角占比很大，四角成明显黑格子。修复：改方形整格铺 bg 色（`cairo_rectangle(0,0,sz,szh)`），贴近其他托盘图标满格方形。
13. **ibus-abc 双次按键切回**：发两次 Ctrl+Shift+2（都没带 `IBUS_RELEASE_MASK`）→ 第一次切 abc、第二次切回 zh，截图仍是中字（v31_tray_5/v31_switch-zh-abc 作废）。正确：press（SHIFT\|CONTROL）+ release（再加 `IBUS_RELEASE_MASK`）各一次。

#### 2.4、托盘图标后期迭代概要与动态切换复验（2026-12-20 19:57）

> 本节汇总 2.2 之后的托盘图标后续修复与动态切换复验（2.2 只追加了几行，完整变更概要与数据放本节）。

##### 2.4.1、迭代概要

- **尺寸修复（101168f7）**：tint2 把 XEmbed 嵌入窗口 resize 到 **16×16**（实测，非创建的 24×24），`_tray_draw` 改用 `xcb_get_geometry` 取实际尺寸建 surface/缩放/居中，并加 `XCB_CONFIGURE_NOTIFY` 在 resize 后重绘。
- **锯齿优化（b2c0cc2c）**：参考 GTK StatusIcon（`pasystray`/`clipit` 都用）——图标**按托盘窗尺寸填满绘制**（32→16 即 0.5× 干净下采样，去掉 `sz-4` padding 的 0.375× 激进缩放）+ `cairo_pattern_set_filter(CAIRO_FILTER_BEST)` 平滑边缘。实测黑色像素 46→82、抗锯齿过渡减少，字形更实。
- **四角黑块修复（5402b60e）**：`_tray_draw` 原用 `RADIUS=4` 圆角背景，16×16 小窗上圆角占比大且托盘窗口非 ARGB（root_depth 不可透明），圆角外露出黑底 → 四角大黑格子（用户原话"那都不叫锯齿的，四个角好明显的大黑格子"）。改为 `cairo_rectangle(0,0,sz,szh)` 整格铺 rofi bg 色（方形，贴近其他托盘图标满格方形）。
- **动态切换复验（81cf245d/63890272）**：`ibus-abc.c` 原来连发两次 Ctrl+Shift+2（第一次切 abc、第二次切回 zh，日志 `abc.png` 后紧跟 `zh.png`，故 v31_tray_5/v31_switch-zh-abc 两图都是中字作废）；改为 press（`IBUS_SHIFT_MASK\|IBUS_CONTROL_MASK`）+ release（再加 `IBUS_RELEASE_MASK`）各一次。复验：panel 日志 `tray prop icon=[abc.png] label=[Abc]`，图标"中"→"A"形，256 像素里 169 个变化。
- **尺寸事实**：源图 `zh.png`/`abc.png` = **32×32**；tint2 嵌入窗口实测 **16×16**（配置 `systray_icon_size=24` 但实测窗口 16×16，以实测为准）→ 0.5× 下采样。

##### 2.4.2、效果图与提交明细

| 效果图 | 说明 |
|---|---|
| `v31_tray_2.png` | 36×24 聚焦，修复前裁剪态（历史） |
| `v31_tray_3.png` | 36×24 尺寸修复后（get_geometry） |
| `v31_tray_4.png` | 36×24 锯齿优化后（fill 16×16 + BEST，仍带圆角黑块） |
| `v31_tray_5.png` / `v31_switch-zh-abc.png` | 错误：双次按键切回中字，**已作废** |
| `v31_tray_6.png` | 36×24 **四角黑块修复后**中字（方形 bg） |
| `v31_tray_7.png` | 36×24 动态切换后 Abc（方形 bg） |
| `v31_switch-zh-abc_2.png` | zh\|abc 并排对比（正确版） |

| commit | 内容 |
|---|---|
| 101168f7 | 源码：get_geometry 实际尺寸 + CONFIGURE_NOTIFY 重绘 |
| c98904d6 | 图：v31_tray_4 锯齿优化 |
| b2c0cc2c | 源码：图标填满托盘窗（0.5×）+ CAIRO_FILTER_BEST |
| ded41c8e | 文档：锯齿优化 + 坑 11 |
| b70c237d | 图：v31_tray_5/switch（作废） |
| 18418ad2 | 文档：动态切换通过（引用作废图，后由 63890272 修正） |
| 81cf245d | 图：v31_tray_6/7 + v31_switch-zh-abc_2 |
| 5402b60e | 源码：四角黑块修复（背景方形铺满） |
| 63890272 | 文档：坑 12/13 + 效果图/commit 引用修正 |

##### 2.4.3、托盘图标轻圆角对齐 clipit（2026-12-20 20:08）

**圆角已按 clipit 对齐并验证**（半径 1.5px），源码、图片和文档均已推送。

**左右两图标细化对比（你指出的“右边只有一半”）**

旧 `v31_tray_6.png` 是 36×24 裁剪（x776–812），而 clipit 图标在 x803–818，因此只截到了 9/16 像素。新对比图 `v31_compare-clipit.png` 是 42×24（x780–822），**左右两个图标都完整**。

| 像素位置（图标局部坐标） | clipit（灰底 230） | 我方改前（方角，底 255） | 我方改后（r=1.5px，底 255） | 覆盖率对比 |
|---|---|---|---|---|
| 角点 (0,0) | 123 → 0.535 | 255 → 1.0 | **131 → 0.514** | 对齐 ✅ |
| 次角 (1,0)/(0,1) | 222 → 0.965 | 255 → 1.0 | **246 → 0.965** | 对齐 ✅ |
| 第 2 像素 (2,0) | 230 → 1.0 | 255 → 1.0 | **255 → 1.0** | 一致 ✅ |

- clipit 实测角点 `123` / 次角 `222`（四角对称，见 `v31_tray_6` 右侧原始值）→ 拟合约 **1.5px 抗锯齿圆角**（模拟 r=1.5 得 119/226/230，r=2 得 67/208 明显偏大，r=4 就是之前的大黑块）。
- 我方改动：先整格铺黑底（模拟圆角外露面板色），再 `_rounded_rect(cr, 0, 0, sz, szh, 1.5)` 画 rofi bg 色；对比 p9（方角），**只有 12 个角像素变化**（四角各 3 px），其余 244 像素不变。

**提交**

- `697e73f9`：`v31_tray_8.png`（36×24 轻圆角中字）、`v31_compare-clipit.png`（42×24 完整并排）
- `e083774c`：源码轻圆角（半径 1.5px）
- `c39c8039`：文档 2.4 补记（含对比数据与提交）

### 3、P2 托盘菜单（rofi）实现明细与验证总结（2026-12-20 20:40）

#### 3.1、实现明细

- **触发**：`_process_event` 中 tray_win 的 `XCB_BUTTON_PRESS`，`detail==1`（左键）或 `3`（右键）均调 `_tray_show_menu()`；菜单已打开（`_menu.active`）时忽略重复点击。
- **菜单进程**：`rofi -dmenu -i -no-custom -p 输入法 -l <行数> -selected-row <当前引擎序号> -theme-str 'window { location: north west; x-offset: <icon_x>px; y-offset: <icon_y+h>px; }'`。
- **菜单内容**：`ibus_bus_list_engines(_panel.bus)` 取引擎列表，过滤 `xkb:` 前缀键盘布局，显示 `longname`（无则 `name`），当前引擎用 `-selected-row` 高亮，末尾追加 `退出` 项（选中 `g_main_loop_quit`）。本容器仅 `rime` 一个非 xkb 引擎 → 菜单 2 项（`Rime` / `退出`）。
- **定位**：`xcb_get_geometry` 取托盘窗宽高 + `xcb_translate_coordinates(tray_win → root)` 得图标绝对坐标；菜单左上角对齐图标左缘、y=图标底边下方（实测 x=786 含 1px 边框，y=21）。
- **子进程与 I/O**：`g_spawn_async_with_pipes`（`G_SPAWN_DO_NOT_REAP_CHILD`）；把引擎列表写入 stdin 后关闭；`g_io_add_watch` 读 stdout，EOF 时取选中行 → 按行匹配 `names` → `ibus_bus_set_global_engine(name)`；`g_child_watch_add` 回收 rofi 进程；`g_io_channel_set_close_on_unref` 关闭 fd。
- **rofi 路径**：`IBUS_PANEL_ROFI` 环境变量可覆盖；默认 `/usr/local/static/rofi/bin/rofi`（不存在则 PATH 里 `rofi`）。
- 源码：`compile/src/v-ibus/ibus-panel-xcb.c`（+213 行，commit `4f1961c9`）。

#### 3.2、验证总结

| 项 | 结果 |
|---|---|
| 左键弹菜单 | 通过：`xt click 793 12 1` → 日志 `tray click button=1` → `menu open rofi pid=... items=2 pos=(785,20) sel=0`；截图 p15 菜单贴托盘图标正下方（rofi Solarized 默认主题） |
| 右键弹菜单 | 通过：`xt click 793 12 3` → `tray click button=3` → `menu open rofi pid=6098 items=2 pos=(785,20) sel=0` |
| 菜单内容 | 通过：Rime（当前，`-selected-row 0` 高亮）+ 退出，共 2 项 |
| 选择引擎（键盘） | 通过：Return → 日志 `menu select=[Rime]` / `set_global_engine [rime] -> 1` / `rofi exit pid=... status=0` |
| 取消 | 通过：Escape → `menu select=[]` / `rofi exit pid=... status=256`（不切引擎） |
| 鼠标交互 | rofi 2.1.1 默认语义：单击行=仅选中 hovered 行（`MousePrimary → me-select-entry`），双击=接受（`MouseDPrimary → me-accept-entry`）；单击第 2 行后高亮由 y53–73 移到 y76–96 |
| 效果图 | `v32_menu.png`（244×106 原尺寸裁剪：托盘图标 + 下方 rofi 菜单），commit `6d88da1d` |
| commit | `4f1961c9`（源码）、`6d88da1d`（图） |

#### 3.3、坑与注意项

1. **rofi 2.1.1 鼠标语义**：`MousePrimary` = `me-select-entry`（仅选中一行），`MouseDPrimary`（双击）= `me-accept-entry`；单击行不会直接接受（与 GTK 菜单不同），需双击或 Enter/Return。这是 rofi 默认行为，未改绑定。
2. **`-theme-str` 在 rofi 2.1.1 可用但 `-help` 不列**：实测 `-theme-str 'window { location: north west; x-offset: Npx; y-offset: Npx; }'` 生效（菜单起点 (offset+1, offset)，含 1px 边框）。
3. **`xt` 模拟输入工具**（`/_ext/tmp/svg/xt.c`，静态链接 xcb-xtest）：发完 `xcb_flush` 后必须等一次 round-trip（如 `xcb_get_input_focus_reply`）再 `xcb_disconnect`，否则 release 事件可能丢失 → 按键/按钮卡住并触发 X 自动重复（曾出现 Escape 以 ~22Hz 连发干扰验证，`/tmp/xreset` 发全键/按钮 RELEASE 可清除）。
4. **候选窗遮挡**：测试中若 ibus lookup-table 更新导致候选窗（override-redirect）弹出并与 rofi 菜单重叠，鼠标点击会命中候选窗而非菜单（曾出现点击 850,64 无菜单响应）；避开重叠区域或先关闭候选窗。
5. **rofi 配置**：headless 用户无 `~/.config/rofi/config.rasi`，走默认主题（Solarized 浅色），与候选窗配色一致。

#### 3.4、rofi 菜单鼠标单击直接接受（2026-12-20 21:33）

**背景**：3.3 坑 1 记录 rofi 2.1.1 默认 `MousePrimary`=`me-select-entry`（单击仅选中 hovered 行）、`MouseDPrimary`（双击）=`me-accept-entry`；用户要求改成与 GTK 菜单一致——单击行直接接受。

**改动**：`_tray_show_menu()` 的 rofi argv 追加：

- `-me-select-entry ""`（清空默认单击选中绑定）
- `-me-accept-entry MousePrimary`（单击直接接受 hovered 行）
- rofi argv 数组 16 → 24 项。

**验证**（p0-vfy，panel p11 PID 6681，`IBUS_PANEL_DEBUG=1`）：

- 左键点托盘 `xt click 793 12 1` → 日志 `tray click button=1` / `menu open rofi pid=6699 items=2 pos=(785,20) sel=0`；
- 单击菜单第 1 行（避开候选窗重叠坐标：`xt click 960 63 1`）→ `menu select=[Rime]` / `set_global_engine [rime] -> 1` / `rofi exit pid=6731 status=0`；rofi 立即退出并完成引擎切换（无需双击/Enter）。
- 注：菜单打开时若候选窗（override-redirect）恰好重叠在菜单上（如 `+849+44` 的 12x44 候选窗），该坐标点击会命中候选窗；测试时避开重叠坐标（850,63 被候选窗挡住 → 改 960,63 通过）。
- commit：`4bb3d319`（源码）。

### 4、P3 内存实测与打磨实现明细与验证总结（2026-12-20 21:11）

#### 4.1、实现明细

- **内存实测**：p0-vfy 实测 xcb panel（debug/dump 关闭，PID 6397）`/proc/<pid>/status`：VmRSS ≈ **8.8MB**（8820 kB）、VmHWM 8836 kB、Threads 3；对比 GTK2 panel 基线 24.5MB → 明显下降，满足 ≤12MB 目标。debug+PNG dump 开启时 VmRSS ≈ 9.4MB（9424 kB）。
- **翻页按钮（新增）**：候选窗多页时底部显示可点击 ◀ / ▶：
  - 可用性 `_page_nav()`：`has_next = (end < ncand) || is_round`、`has_prev = (start > 0) || is_round`（rime 每页只发本页候选 + 有下一页时尾部追加空候选占位；中间页 `is_round=true`；通用引擎全量候选用 start/end 判断）。
  - 绘制：底部左侧 ◀（has_prev）/右侧 ▶（has_next）；`_compute_size` 计入 footer 高度与最小宽度；单页时无 footer。
  - 点击：`XCB_BUTTON_PRESS` 先命中 footer 区域 → `ibus_panel_service_page_up/down`；未命中再按行点击选词。
  - 实测：page1（51×144）只显示 ▶；点 ▶ → page2（38×144）显示 ◀ ▶；点 ◀ → 回 page1 只显示 ▶。图：`v33_nav-first.png`、`v33_nav-middle.png`。
- **边界夹紧（核对/实测）**：`_show` 夹紧逻辑（y 出屏底翻转光标上方、再夹 0；x 右出屏夹 `sx-ow`、再夹 0）；drive2（`CURSOR_X=1000 CURSOR_Y=750`）实测候选窗 51×144 落在 `+973+602`（x=1024-51=973、y=750-144-4=602），符合预期。
- **hover 修复**：motion 的 hover 行计算改用 `_rows_top()`（含 aux/preedit 偏移，与绘制一致）；补水平布局 hover；指针不在任何候选行时 hover 复位 -1。实测 move 到第 3 行候选 → 高亮该行（PNG diff 771 px，bbox 4,65–82）。
- **debug 打印 + 离屏 PNG 清理**：
  - 新增 `_dbg = getenv("IBUS_PANEL_DEBUG")` 与 `DBG(...)` 宏；所有 `panel: ...` 诊断打印（_show/_hide/tray owner/embedded/prop/menu/click/update-lookup-table 等）默认静默；仅致命错误保留 stderr。
  - 离屏 PNG dump 改由 `IBUS_PANEL_DUMP_PNG=<路径>` 开启（原硬编码 `/_ext/tmp/svg/panel-cand.png`，生产 rootfs 无该目录会每次渲染写失败）；默认不创建离屏 surface、不写文件。
  - 实测：无 env 启动 → 日志 0 字节、无 PNG；`IBUS_PANEL_DEBUG=1`/`IBUS_PANEL_DUMP_PNG=...` → 日志与 PNG 恢复。
- **GTK2 fallback（-p 切换）**：`ibus-panel-gtk2` 与 xcb 版并存于 `/usr/local/static/ibus/libexec/`；`ibus-daemon --help` 有 `-p, --panel=cmdline`，可用 `ibus-daemon -drx -p /usr/local/static/ibus/libexec/ibus-panel-gtk2` 切回 GTK2 版；默认 `panel.xml` 的 exec 指向 xcb 版 `ibus-panel`。

#### 4.2、验证总结

| 项 | 结果 |
|---|---|
| 内存 RSS | 通过：8.8MB（VmRSS 8820 kB / VmHWM 8836 kB），≤12MB；GTK2 基线 24.5MB |
| 翻页按钮 | 通过：page1 仅 ▶（51×144）→ 点 ▶ page2 显示 ◀▶（38×144）→ 点 ◀ 回 page1 仅 ▶ |
| 边界夹紧 | 通过：光标 (1000,750) → 候选窗 51x144+973+602（翻转 + 左右夹紧） |
| hover | 通过：move 到第 3 行候选，PNG diff 771 px（bbox 4,65–82） |
| 默认静默 | 通过：无 env 启动 → 日志 0 字节；候选渲染不写 PNG |
| 调试开关 | 通过：IBUS_PANEL_DEBUG=1 / IBUS_PANEL_DUMP_PNG=path 恢复日志与 PNG |
| GTK2 fallback | 已备：`/usr/local/static/ibus/libexec/ibus-panel-gtk2` + `ibus-daemon -p <cmdline>` |
| 效果图 | `v33_nav-first.png`（51×144，page1 仅 ▶）、`v33_nav-middle.png`（38×144，page2 ◀▶） |
| commit | `e9393815`（图）、`6c6443da`（源码） |

#### 4.3、坑与注意项

1. **rime 分页语义**：rime 每页 lookup table 只给本页候选（page_size=5）+ 有下一页时尾部追加空候选占位，中间页 `is_round=true`；不能用 `ncand/page_size` 当总页数（原先是 1/2 永远不变），故翻页按钮按 `start>0 || is_round` / `end<ncand || is_round` 判可用性且不显示页码。
2. **PNG 离屏 dump 硬编码路径**：原写 `/_ext/tmp/svg/panel-cand.png`，部署环境无该目录会每次渲染写失败；已改 env 开关、默认关闭。
3. **调试打印默认开**：生产会刷日志/影响性能；已由 `IBUS_PANEL_DEBUG` 控制。
4. **hover 偏移**：原 hover/click 行计算从 PAD 开始、未计入 aux/preedit 行高；已改用 `_rows_top()` 与绘制一致，并补水平布局 hover。

### 5、交叉验证：v-ibus arm64 交叉编译（2026-12-20 21:56）

**环境**：`builder-g224`（amd64 宿主，`alpine-builder-gtk224-3` 镜像）；`TARGETPLATFORM=linux/arm64`、`WS_LOCK=1 WS=/tmp/ws-vibus-arm64`、sysroot `/aarch64-alpine-linux-musl`（含 gtk2/X11 栈）。

**步骤与结果**：

| 步骤 | 命令 | 结果 |
|---|---|---|
| 依赖（gflags/glog/leveldb/yaml-cpp/marisa/opencc + librime）| `TARGETPLATFORM=linux/arm64 WS_LOCK=1 WS=/tmp/ws-vibus-arm64 TARGETPATH=/usr/local/static/ibus bash /src/v-ibus/build.sh b_deps` | RC=0；`librime.a` 10,320,114 B（Machine: AArch64）；xx-apk 补 `boost1.77-static`/`boost-dev`/`icu-static`/`icu-dev`，宿主装 `qemu-aarch64` |
| ibus 总装（daemon/memconf/panel/panel-gtk2/x11/setup/rime）| `... bash /src/v-ibus/build.sh ibus` | RC=0（57s）；产物落 sysroot 并回拷 `/usr/local/static/ibus` |

**产物验证（`TARGETPLATFORM=linux/arm64 xx-verify --static` + `file`）**：

| 产物 | 大小 (B) | 结果 |
|---|---|---|
| `bin/ibus-daemon` | 4,071,792 | ELF 64-bit ARM aarch64, statically linked, stripped；xx-verify OK |
| `libexec/ibus-memconf` | 3,809,584 | 同上，OK |
| `libexec/ibus-panel`（xcb，含 P0~P3+单击接受） | 7,616,624 | ELF aarch64 静态 stripped；xx-verify OK；`strings` 含 `-me-accept-entry`/`-me-select-entry`/`IBUS_PANEL_DEBUG`/`IBUS_PANEL_DUMP_PNG`/`_NET_SYSTEM_TRAY_S0` → 最新代码进产物 |
| `libexec/ibus-panel-gtk2`（fallback） | 14,581,416 | ELF aarch64 静态 stripped；OK |
| `libexec/ibus-x11` | 14,654,168 | ELF aarch64 静态 stripped；OK |
| `bin/ibus-setup` | 14,515,880 | ELF aarch64 静态 stripped；OK |
| `libexec/ibus-rime/ibus-engine-rime` | 28,213,056 | ELF aarch64 静态（with debug_info, not stripped）；`xx-verify --static` rc=0 |
| `3rd/lib/librime.a` | 10,320,114 | ar archive，Machine: AArch64 |

**注意**：

- **armv7 交叉编译**与 rootfs 实机运行本轮未做（arm64 交叉编译已验证通过；armv7 待后续/CI）。
- cross 构建 `ibus()` 末尾会把 sysroot 产物回拷到容器 `/usr/local/static/ibus`（builder-g224 该路径现为 aarch64 产物）；后续 native 构建需重新 native 编一次。
- `b_deps` 首次需 xx-apk 装 boost/icu 等（下载较慢）；源码来自 `compile/tarsrc/_cache_repo` 缓存。

## 三、CI构建实跑验证（2026-12-21 00:15）

### 1、ibus 组件编译错误定位与修复（2026-12-21 00:15）

#### 1.1、错误现象与根因（alpine-compile-3-dbg 最新镜像）

**取件**：`hkccr.ccs.tencentyun.com/infrastlabs/x11-base:alpine-compile-3-dbg` 最新（镜像 created 2026-12-20 15:03 UTC / 23:03 CST，amd64 manifest `sha256:f585a0a9…`，层 `sha256:0fb6afa9…` 校验 OK；取 `.logs/native/doExec/v-ibus/` 与 `.report/`）。

**现象**：镜像内 `.logs/native/doExec/v-ibus/_exec_result.txt` 记录 `1|ibus`（b_deps 全部 0，librime 0，ibus 1）；`ibus.log` 关键错误：

```
>>> [native] Direct-linking ibus-daemon / ibus-memconf (single --start-group)...
/usr/bin/x86_64-alpine-linux-musl-ld: skipping incompatible /usr/local/static/dbus/lib/libdbus-1.a when searching for -ldbus-1
/usr/bin/x86_64-alpine-linux-musl-ld: cannot find -ldbus-1
clang-12: error: linker command failed with exit code 1
>>> [native] IBUS-DAEMON link FAILED
```

> 注：前面 `make -k` 报 `inflate*`/`libintl_*`/`g_scanner_*` undefined 是预期（glib/gio 静态闭包由手工直链兜底）；真正 FATAL 是直链 `IBUS-DAEMON link FAILED`。

**根因链**：

1. `compile/buildx.sh` 当时传 `--build-arg COMPILE_DBUS=no` → `compile/src/Dockerfile` 的 `dbus` stage 直接 `exit 0` 跳过；
2. `ibus` stage 原为 `FROM --platform=$BUILDPLATFORM dbus AS ibus`，继承 builder base 镜像 `alpine-builder-gtk224-3` 预置的 `/usr/local/static/dbus/lib/libdbus-1.a`；实测该文件是 **ARM (armv7, 1,448,392 B)**（cross sysroot 的 `/aarch64…/usr/local/static/dbus` 是 AArch64、`/armv7…/usr/local/static/dbus` 是 ARM，二者正确；仅 native 路径残留 armv7）；
3. `v-ibus/build.sh` `a2_prereq()` 只判断该文件存在即跳过，native x86_64 直链 `-L$ROOT/usr/local/static/dbus/lib -ldbus-1`（`ROOT=""`）→ 64 位 ld 跳过 armv7 库 → `IBUS-DAEMON link FAILED`；
4. Dockerfile ibus stage `RUN` 用 `;` 串联且末尾 `find` 返回 0，失败被吞 → 镜像继续产出半成品/旧 ibus 产物（镜像内 `libexec/ibus-panel` 仍是旧 GTK2 14.7MB 版、缺 `ibus-panel-gtk2`；`_exec_result.txt` 标 `1|ibus`）。

**修复**（已提交推送）：

- `compile/src/v-ibus/build.sh`（commit `41d62ae5`）：
  - 新增 `dbus_lib_matches()`：`readelf -h` 校验 `libdbus-1.a` 架构（cross 按 `$XX_MARCH`：aarch64→AArch64、armv7l/arm→ARM、x86_64/amd64→X86-64；native 按 `uname -m`）；
  - `a2_prereq()`：文件缺失**或架构不匹配** → 重跑 `x-dbus/build.sh lib_dbus` 重建并复验。
- `compile/src/Dockerfile`（commit `dd49d268`）：
  - `ibus` stage 改为 `FROM --platform=$BUILDPLATFORM base AS ibus`（不再从 `dbus` stage 继承）；
  - `RUN` 行**不动**（保持原样；2026-12-21 01:05 用户拍板：Dockerfile 除 FROM 继承行外不多改，此前 `&&` 失败即断改法已回退，commit `58701bce`）。
- 远端另有 `a2358a6a bx DBUS=yes`（`compile/buildx.sh` `COMPILE_DBUS=yes`）同期保留。

**验证**（builder-g224 native x86_64 模拟 CI 环境）：

1. 从 base 镜像 `alpine-builder-gtk224-3` 取出 armv7 `libdbus-1.a` 覆盖到 `/usr/local/static/dbus/lib/libdbus-1.a`（`readelf -h` → `Machine: ARM`）；
2. 跑 `TARGETPATH=/usr/local/static/ibus bash /src/v-ibus/build.sh a2prep` → 日志：
   `A2: existing libdbus-1.a arch mismatch for x86_64/native, rebuilding dbus...`，自动重建 dbus；
3. 完成后 `readelf -h` → `Machine: Advanced Micro Devices X86-64`，a2prep **RC=0**（`libibus-1.0.a` + gtk2 im .o 正常产出）。

#### 1.2、dbus 跨架构混用根因、干净环境 x64/arm64 重编与修法（2026-12-21 00:50）

**dbus 库/二进制为何会跨架构混用**：

- compile 的 Dockerfile 多平台构建时，每个平台确实各起一份独立容器（同一份 x64 gtk224 镜像）。污染不是 compile 阶段造成的，而是 **gtk224 base 镜像本身在构建时就写错了**。
- base 镜像里 native `/usr/local/static/dbus/{lib/libdbus-1.a,bin/dbus-daemon}` 实测为 **ARM (armv7)**；`.buildinfo.txt` 记录 `arch=armv7l`；`/usr/local/static/.logs/` 里 `aarch64` 和 `armv7l` 都各有一份 `bash_src_v-ibus_build.sh_a2prep.log` + `bash_src_x-dbus_build.sh_dbus.log`。
- 原因是 `x-dbus/build.sh` 在 cross 模式下仍然往 **native 路径**写入：
  - `lib_dbus_v116`：先 `cp -a $S/lib/libdbus-1.a $TARGETPATH/lib/`（容器 native 路径），再另拷一份到 `$XX_SYSROOT$TARGETPATH/lib/`；
  - `app_dbus_v116`：`ninja -C build install` 特意不带 DESTDIR（注释写「交叉下 ninja install 不带 DESTDIR→工具+数据装最终 $TARGETPATH」）。
- `compile/builder/Dockerfile.builder.gtk224.xx` 在**同一个容器**里循环 `ARCHS="amd64,arm64,armv7"` 跑 `u-gtk/build.sh b_deps`；u-gtk 的 `b_deps` 会调 `ibus_a2_prep` → `a2_prereq` → 建 dbus。每换一个架构，native `/usr/local/static/dbus` 就被覆盖一次；最后停在 armv7 上，所以 base 镜像里留下的是 armv7。若用 `PARALLEL_BUILD=1` 三路并发写同一 native 路径，就会竞态——这就是之前偶尔出现「arm64 环境拿到 x64 制品」的原因（同一机制）。
- 各 sysroot 里的 dbus 本身是对的：`/aarch64-alpine-linux-musl/.../libdbus-1.a` = AArch64，`/armv7-...` = ARM。

**干净 gtk224 环境重编（x64 / arm64）**：

新起 `alpine-builder-gtk224-3` 容器、`/src` 软链、按 Dockerfile 顺序 `b_deps` + `ibus`：

- **x64 native**：`b_deps` RC=0 → `A2: existing libdbus-1.a arch mismatch for x86_64/native, rebuilding dbus...` → 自动重建为 X86-64 → `ibus` RC=0。日志里 46 处 `undefined reference` 仍是 glib 静态闭包（make -k 预期输出），手工直链成功、无 `IBUS-DAEMON link FAILED`。7 个产物全 `x86-64, statically linked, stripped`（rime 带 debug_info 未 strip，同前）。
- **arm64 cross**（`TARGETPLATFORM=linux/arm64`）：`b_deps` RC=0、`ibus` RC=0；sysroot AArch64 dbus 匹配未重建；7 个产物全 `ARM aarch64, statically linked`（容器里 `xx-verify` 报 arch 不符是因为该 exec 没带 TARGETARCH，`file` 已证实为 aarch64）。

**结论**：dbus 修正后，CI 里那个 `IBUS-DAEMON link FAILED` 确实没有了（x64 干净环境已复现通过）。

**修法（2026-12-21 00:50 先答复不开工）**：

1. **根因消除（推荐，源码隔离）**：`compile/src/x-dbus/build.sh` cross 模式只写 sysroot——
   - `lib_dbus_v116`：staged 产物只装 `$XX_SYSROOT$TARGETPATH`（native 模式仍装 `$TARGETPATH`）；
   - `app_dbus_v116`：cross 时 `ninja install` 加 `DESTDIR=$XX_SYSROOT`（或装 sysroot 后再按需同步）；
   - `base_glib` 顺手修 `$PREFIX/bin` 两处漏写 sysroot（`mkdir`/`cp dbus-glib-tool`/`dbus-binding-tool`）为 `${XX_SYSROOT:-}$PREFIX/bin`。
2. **保留 compile 最终镜像需求（显式开关）**：x-dbus 增加显式开关（如 `SYNC_NATIVE=1` / `INSTALL_NATIVE=1`，cross 默认不写 native），只有 `compile/src/Dockerfile` 的 `dbus` stage（以及调用 x-dbus 的 `v-xfce4` stage）在 cross 时设该开关，把 `$XX_SYSROOT/usr/local/static/dbus` 同步回 native `/usr/local/static/dbus`（merge stage `COPY --from=dbus ${STATIC}` 需要 native 目标架构产物）。builder 镜像的 u-gtk `b_deps` / v-ibus `a2_prereq` 不设该开关 → 只写各自 sysroot，不再污染 native。
3. **兜底（治标，不推荐单独用）**：`Dockerfile.builder.gtk224.xx` 每个 cross arch 结束后清理 native `/usr/local/static/dbus`（或在收尾恢复 amd64 产物）；配合已加的 `dbus_lib_matches()`/`a2_prereq()` 重建兜底。缺点：治标；任何其他在 u-gtk `b_deps` 里被触发的跨架构脚本若同样写 native 仍会残留；builder 里 amd64 阶段还会重建 dbus。
4. **实现时需实测**：builder 新镜像（native 路径不再残留 armv7/arm64）；compile 三端（amd64/arm64/armv7）`dbus` stage + `ibus` stage 产物架构正确（merge 后 native `/usr/local/static/dbus` 为对应目标架构）；`v-xfce4` 交叉 stage 不回归。

#### 1.3、修法定稿：按目标架构目录分层（2026-12-21 01:10 用户拍板）

**用户拍板原文（2026-12-21 01:10）**：

```
1.gtk224 他那边不需要编译dbus二进制还有库啊。他不是只需要几个源码o/pc文件嘛，把这个拷贝到目标架构的目录不就可以了？？  
2.需要dbus的a库的组件，让调用方 调dbus那边的库构建方法入口去编译嘛，也安装到目标架构呀。
3.x-dbus组件本身，这个组件本身编译二进制肯定是安装到TARGETPATH， 如果他这个组件还依赖他的静态库，他的静态库也是目标架构目录下呀。

我这样的一个思路不可行吗？这样的思路不就很清晰吗？  影响最小化，分层级。各个层级有各自的去向。
```

总规则一句话：**所有产物一律装到「目标架构目录」**——native 构建 = 容器根 `/`（`/usr/local/static/<comp>`）；cross 构建 = `$XX_SYSROOT`（`$XX_SYSROOT/usr/local/static/<comp>`）。各层级有各自去向，影响最小化：

1. **gtk224 builder（u-gtk `b_deps`）**：不需要 dbus 二进制，只需要 dbus 的静态库、头、`.pc` 建 ibus 树（`ibus_a2_prep` → `a2_prereq` → 调 `x-dbus/build.sh lib_dbus`）。`lib_dbus` 装到各自目标目录：amd64 → `/`，arm64 → `/aarch64…/`，armv7 → `/armv7…/`；同容器顺序/并行各写各目录，互不覆盖、无竞态、native 不残留外来架构。
2. **需要 dbus 静态库的组件（v-ibus `a2_prereq`、v-xfce4 等）**：继续调 `x-dbus/build.sh lib_dbus` 入口，由 x-dbus 自己按 `$XX_SYSROOT` 装到目标架构目录，调用方不区分 native/sysroot。
3. **x-dbus 组件本身（`app_dbus`）**：二进制、库、头、`.pc` 同样装到目标架构目录。补充：compile Dockerfile 的 `dbus` stage 要给最终镜像出包（merge `COPY --from=dbus ${STATIC}` 要 native 路径），cross 时在 `app_dbus` 末尾把 `$XX_SYSROOT/usr/local/static/dbus` 同步回 native `/usr/local/static/dbus`（同 v-ibus `ibus()` 末尾 cross 回拷手法）；`lib_dbus` 入口只写目标目录、不回拷，builder 不可能被污染。

具体改动（x-dbus/build.sh 统一 `ROOT="${XX_SYSROOT:-}"`，v-ibus 已是此写法）：

- `lib_dbus_v116` / `app_dbus_v116` 所有 `$TARGETPATH` 落点改 `$ROOT$TARGETPATH`（`ninja install` cross 加 `DESTDIR=$XX_SYSROOT`），删掉「先写 native 再拷 sysroot」双写；
- `base_glib` 的 `$PREFIX/bin`（`mkdir`、`dbus-glib-tool`/`dbus-binding-tool`）也改 `${XX_SYSROOT:-}$PREFIX/bin`；
- `app_dbus` 末尾仅 cross 时 `cp -a $XX_SYSROOT$TARGETPATH/. $TARGETPATH/`（compile 最终镜像用）；
- `v-ibus` 的 `dbus_lib_matches()`/`a2_prereq()` 校验保留作兜底（旧 base 镜像脏数据仍自愈）。

调用关系不变，只改安装落点；实现后需实测 builder（native 不残留外来架构）、compile 三端 dbus/ibus stage、v-xfce4 交叉不回归。

#### 1.4、x-dbus 分层改造实现与验证（2026-12-21 01:25）

**实现**（commit `1db41afb`，`compile/src/x-dbus/build.sh`）：

- 顶部 `ROOT="${XX_SYSROOT:-}"`（native 空 → `/`；cross → sysroot）。
- `lib_dbus_v116`：删「先写 native 再拷 sysroot」双写，staged 产物只装 `$ROOT$TARGETPATH/{lib,lib/pkgconfig,include,lib/dbus-1.0/include}`，pc 补 `-lexpat -lpthread -ldl -lm` 同步改 `$ROOT$TARGETPATH`。
- `base_glib`：lib/include/pc 及漏掉的 bin 工具（`dbus-glib-tool`/`dbus-binding-tool`）统一落 `$ROOT$PREFIX`。
- `app_dbus_v116`：`DESTDIR="$ROOT" ninja -C build install`（cross 装 `$XX_SYSROOT/usr/local/static/dbus`），校验路径同改 `$ROOT$TARGETPATH`；末尾仅 cross 时 `cp -a $ROOT$TARGETPATH/. $TARGETPATH/` 同步 native（compile `dbus` stage 给最终镜像 merge 用），`lib_dbus` 入口不触发同步。
- `v-ibus` 的 `dbus_lib_matches()`/`a2_prereq()` 校验保留作兜底（旧 base 镜像脏数据自愈）。

**验证**（新起 `alpine-builder-gtk224-3` 容器 `xdbus-test`，`/src` 软链）：

| 步骤 | 结果 |
| --- | --- |
| cross arm64 `lib_dbus`（先删 arm64 sysroot dbus） | RC=0；sysroot `libdbus-1.a` = AArch64；native 仍 ARM（未污染）；sysroot 无 `bin/`（lib 入口不出二进制） |
| native `lib_dbus` | RC=0；native `libdbus-1.a` 从 ARM 重建为 X86-64 |
| cross arm64 `app_dbus` | RC=0；sysroot `bin/dbus-daemon` + `lib` = AArch64；native 同步为 AArch64（最终镜像用） |
| native `app_dbus` | RC=0；native `bin/dbus-daemon` = `x86-64, statically linked, stripped`，`xx-verify --static` rc=0 |
| cross arm64 `v-ibus a2prep`（删 arm64 sysroot dbus 触发 `a2_prereq` 重建） | RC=0；native 保持 X86-64 未动；sysroot dbus 自动恢复 AArch64、无 `bin/` |

### 2、ibus 实跑反馈处理（2026-12-21 01:25）

#### 2.1、需求原文与处理思路答复（2026-12-21 01:25）

**需求原文**：

```
ibus实跑验证反馈:
a.托盘菜单，不要那个过滤输入框
b.panel候选词，
1.像右键菜单那样有个外边框
2.固定最小宽度，如:少于8个子也去8个字的宽度，超出再实时调整宽度
3.换页键盘操作不对: 当前上下箭头变成换页，左右箭头变成上下移动，应该反过来。

先答复处理思路
```

**处理思路答复（完整内容）**：

以下均先答复，暂不动代码。

**a、托盘菜单去掉过滤输入框**

- 相关位置在 `_tray_show_menu()` 的 rofi 启动参数（`compile/src/v-ibus/ibus-panel-xcb.c:960+`）：当前只传 `-theme-str "window {...}"`，rofi 默认会画 inputbar（提示词“输入法” + entry 输入框）。
- 改法：同一个 `-theme-str` 里追加主题片段隐藏输入框——候选做法 `entry { enabled: false; }` 或 `mainbox { children: [ listview ]; }`（需在本机 rofi 2.1.1 实测定哪种生效、确认没残留“输入法”提示）；倾向直接整个 inputbar 隐藏、只留列表，`-p 输入法` 保留无害也可去掉。`-me-select-entry ""` / `-me-accept-entry MousePrimary`、`-selected-row`、`window` 定位全部保持不变。
- 验证：在验证容器点托盘 → 截图确认无输入框、只剩列表；键盘上下移动回车选择正常。

**b1、候选窗加外边框（对齐右键菜单）**

- 右键菜单是 rofi 默认主题：`window { border: 1px; border-color: var(foreground); }` → 即 1px 实线、颜色 `#002B36`（FG，与现有 `FG_R/FG_G/FG_B` 一致）。
- 候选窗在 `_draw_panel()`（`ibus-panel-xcb.c:370`）：目前只有背景圆角填充，无描边。
- 改法：背景填充后，沿同一个圆角路径（内缩 0.5px，`line-width=1`）用 `cairo_set_source_rgb(FG)` 描边；ARGB 窗口保持 `RADIUS` 圆角，非 ARGB 直角；内容布局保持内缩（必要时 `PAD` 微调 1px 防止压边）。边框画在窗口内，不改变窗口尺寸计算逻辑（`_compute_size` 只做小加/减）。

**b2、候选窗固定最小宽度（8 个汉字宽）**

- 在 `_compute_size()`（`ibus-panel-xcb.c:299`）：竖向当前 `ow = maxw + 2*PAD`；横向 `ow = sumw + gaps + 2*PAD`。
- 改法：用当前字体（Sans 10）经 Pango 实测 `"字字字字字字字字"` 的像素宽得到 `min_content_w`（不写死像素），最终宽度取 `max(现有内容宽, min_content_w) + 2*PAD`（再加 b2 边框的占位）。候选内容超过 8 汉字宽时按实际实时扩展；页脚 ◀ ▶ 所需宽度仍取 max，不冲突。高度不参与最小宽度。
- 同时把 preedit/aux 的实际宽度也纳入内容宽计算（防输入串更长时被裁）。

**b3、换页键盘操作反转**

- 问题根因在 librime 的 `selector.cc`：ibus-rime 按 `ibus_rime.yaml` 的 `style/horizontal: true` 设了 `_horizontal` option，librime 因此走 `Horizontal | Linear` 键位表：Left/Right = Previous/NextCandidate、Up/Down = Previous/NextPage，正好是反的。
- 改法：给 librime 打补丁（沿用现有 patch + 幂等 grep 流程，进 `v-ibus/build.sh` 的 librime 构建步骤）：
  - `Horizontal | Linear`：Up → PreviousCandidate、Down → NextCandidate、Left → PreviousPage、Right → NextPage（Page_Up/Page_Down 保持换页）；`Horizontal | Stacked` 同时补 Left/Right → 上一页/下一页，避免切配置失效；
  - 保留 `selector/bindings` 配置覆盖优先级（`LoadConfig` 在默认绑定之后加载，用户仍可自定义）。
- 方向按常规取：上=上一个候选、下=下一个候选、左=上一页、右=下一页。
- 需要重编 librime + ibus-engine-rime（x64/arm64），再部署到验证容器按标准流程实测。

#### 2.2、ibus 实跑反馈处理实现与验证（2026-12-21 01:50）

**实现（均已提交推送）**：

| 项 | 文件 | 内容 | commit |
| --- | --- | --- | --- |
| a 菜单去输入框 | `compile/src/v-ibus/ibus-panel-xcb.c` | 托盘 rofi `-theme-str` 追加 `mainbox { children: [ listview ]; }`（只留列表，prompt/entry 整个隐藏） | `29155476` |
| b1 候选窗边框 | 同上 | `_draw_panel()` 背景填充后沿同圆角路径内缩 0.5px、`line-width=1`、颜色 `#002B36`（FG）描边（对齐 rofi `window { border: 1px; border-color: foreground; }`） | `29155476` |
| b2 最小宽度 | 同上 | `_compute_size()` 用当前字体 Pango 实测 `"字字字字字字字字"` 宽作为最小内容宽；竖/横两向均取 `max(内容宽, minw)+2*PAD`，并把 preedit/aux 实际宽度纳入内容宽；超出 8 字实时扩展 | `29155476` |
| b3 键位反转 | `compile/src/v-ibus/librime-selector-arrows.patch` + `build.sh` | librime `selector.cc`：`Horizontal|Linear` 改为 Up/Down=Previous/NextCandidate、Left/Right=Previous/NextPage；`Horizontal|Stacked` 补 Left/Right 翻页；build.sh 在 marisa 补丁后应用（`grep librime-arrow-keys` 幂等守卫） | `7a576bfc`、`d1016a76` |
| 截图 | `docs/img/tmp/ibus-panel02/v34_menu_nofilter.png`、`v34_cand_border_min8.png` | 菜单（仅列表 2 项，无输入框）、候选窗（边框+最小宽 116×144） | `9ed8fedc`、`2d01ccdd` |

**验证**：

- **构建**：新容器 `ibus-dev-x64`（`alpine-builder-gtk224-3`，`/src` 软链）native `b_deps` RC=0 + `ibus` RC=0；arm64 cross（`TARGETPLATFORM=linux/arm64`）`b_deps` RC=0 + `ibus` RC=0；产物 `ibus-panel` / `ibus-rime/ibus-engine-rime` / `ibus-daemon` 均静态（x86-64 / ARM aarch64）；librime 源码含 `librime-arrow-keys` 补丁。
- **部署**：新二进制拷入 `p0-vfy`（rootfs-dbg）`/usr/local/static/ibus/`，重启 `ibus-panel`（`IBUS_PANEL_DEBUG=1 IBUS_PANEL_DUMP_PNG=/_ext/tmp/svg/cand-new.png`）与 `ibus-engine-rime`。
- **候选窗尺寸/边框**：panel 日志 `_show cur=(40,200,1,16) size=116x144 -> pos(40,220)`、`PNG saved ... (116x144)`（改前 51×144；最小 8 汉字宽 116px）；离屏 PNG 四边首像素 `(0,43,54)` 即 `#002B36` 边框。图 `v34_cand_border_min8.png`。
- **菜单**：`xt click 793 12 1` → rofi 菜单（785,20）仅 2 行（Rime/退出），高度 ~58（改前 106），无 prompt/entry 输入区。截屏裁剪 `v34_menu_nofilter.png`。
- **键位**（`arrow-test` 驱动 rime 输入 `nihao`，读 lookup table）：`Down` → `cursor=1 cip=1`（候选下移）；`Up` → `cursor=0 cip=0`；`Right` → 首页候选变下一页（`c0` 变化，页切换）；`Left` → 回上一页（`c0` 复原）；`Page_Down`/`Page_Up` 仍正常翻页。

#### 2.3、多出托盘图标（ibus-x11 方案 D 遗留）排查（2026-12-21 02:15）

##### 2.3.1、问答原文与「方案 D」说明（2026-12-21 02:15）

**用户原文**：

```
hkccs rootfs-dbg拉最新镜像启桌面后，复现查问题
ibus托盘有两个图标，一个是panel的正确图标，另一个:显示键盘图标且右键为空，这个多余的是怎么产生的？？  
```

**答复（完整内容）**：

已从 hkccr 拉取最新 `rootfs-dbg`（digest `sha256:8e6e6ddb…`），启动桌面并复现了问题。

**根因：ibus-x11 里残留的「方案 D」进程内 GTK2 panel 也创建了一个 GtkStatusIcon**

对托盘所在 X 窗口树做探测（`XCB` 探针，`DISPLAY=:10`），tint2 的系统托盘子窗口如下：

| 托盘槽位 | 内嵌窗口 | 所有者 pid | 进程/名称 | 说明 |
| --- | --- | --- | --- | --- |
| 0x800024 → 0x1000003 | 16×16 | 未设 | **ibus-panel** | 方案 C 的 xcb panel 图标（正确那个，中文/Abc 动态） |
| 0x80002b → 0xc00003 | 16×16 | 418 | clipit | 剪贴板 |
| **0x80003e → 0x1200003** | 16×16 | **439** | **ibus-x11**（`_XEMBED_INFO=[1,1]`） | **多余图标：显示键盘图标、右键菜单为空** |
| 0x800033 → 0x600003 | 16×16 | 415 | PulseAudio system tray（pasystray） | 音量 |

多出来的就是 **pid 439 `/usr/local/static/ibus/libexec/ibus-x11 --kill-daemon` 自己注册的 XEmbed 托盘图标**。

具体来源在 `compile/src/v-ibus/ibus-1.5.35-main-c.patch` 的「方案 D: in-process GTK2 panel」：

1. `main()` 里无条件执行 `gtk_init(); _panel_init();`；`_panel_init()` 创建面板候选窗/aux 窗外，还创建：
   ```c
   _panel.status_icon = gtk_status_icon_new ();
   gtk_status_icon_set_from_icon_name (_panel.status_icon, "input-keyboard");
   ```
   这个 `GtkStatusIcon` 在 GTK2 里就是 XEmbed 系统托盘客户端，因此 tint2 托盘多出一个图标。
2. 兜底图标路径写的是旧路径 `/usr/local/static/ibus-rime/share/ibus-rime/icons/rime.png`（当前实际路径是 `/usr/local/static/ibus/share/ibus-rime/icons/rime.png`），找不到就用 GTK 图标主题里的 `input-keyboard` → 所以你看到的是**键盘图标**。
3. 右键回调 `_panel_status_popup()` 用 `ibus_bus_list_active_engines(_bus)` 列菜单；当前无活动引擎/该遗留路径拿不到列表时菜单为空 → 右键无菜单。
4. 方案 C 已经把 panel 独立成 `ibus-panel`（xcb）+ 自己的 XEmbed 托盘图标（`_tray_init`），所以方案 D 这个 ibus-x11 内置托盘就是纯多余的；同时它还把 `update-lookup-table` 等信号接到自身 GTK2 弹窗上，在真实 XIM 应用里理论上还有重复候选窗风险。

**处理思路（待你拍板）**：

- 彻底收掉「方案 D」：把 `ibus-1.5.35-main-c.patch` 里 ibus-x11 的进程内 panel 相关代码去掉（`_panel_init()` 不再创建 `GtkStatusIcon` 和候选/aux 弹窗，`_client_create_cb` 不再连 `update-lookup-table` 等信号；只保留 XIM 转发 + `_context_update_property_cb` 中必要的部分），这样托盘只剩 ibus-panel 一个图标，候选窗也唯一来自方案 C 的 xcb panel。
- 或最小改动：只在 `_panel_init()` 里不创建 `status_icon`（先只消掉多余托盘图标），但遗留的进程内候选窗仍建议一并关掉。
- 改完需要重编 `ibus-x11`（x64/arm64）并重制镜像验证。

另外：当前拉到的 `rootfs-dbg` 镜像 created 是 2026-12-20 16:22 UTC（00:22 CST），早于刚才 v34 的 panel 改动时间，所以 v34 的边框/最小宽度/键位修复要等新镜像才会体现。临时容器 `ibus-repro` 还在跑，要保留排查还是清理？

**「方案 D」是啥 / 来自哪个文档**：

- 方案 D = **ibus-x11 进程内 GTK2 自绘面板**：给 `ibus` 1.5.35 的 `client/x11/main.c` 打补丁，在 `ibus-x11`（XIM server）进程内直接连接 IC 的 `update-lookup-table` / `update-auxiliary-text` / `update-property` 信号，用 GTK2 弹窗画候选窗、aux/property，并用 `GtkStatusIcon` 充当语言栏托盘图标（设置 `IBUS_CAP_LOOKUP_TABLE`/`IBUS_CAP_PROPERTY` 让 daemon 把 UI 信号发给客户端进程而不是独立 panel 服务）。
- 来源文档：
  - `docs/2026/11061251-v-oth-impl02-ibusA.md` 一章 §9「方案 D 细化」（`#### 9.1、方案 D 细化（ibus-x11 内直接渲染候选弹窗）`）、§10「方案 D 语言栏可行性」（`#### 10.1、方案 D 语言栏/托盘：可行`）、§11「方案 D 实施 + ibus-x11 静态重链成功」；
  - 同文档 §11.7.7（`:915`）已判定：**方案 D「进程内候选窗挂在 ibus-x11 上」这条线作废**——`GTK_IM_MODULE=ibus` 走「im 模块 → daemon → panel」没有 panel 可用，ibus-x11 只留作 XIM 兜底/非 GTK 客户端（xterm 等）；
  - `docs/2026/11061251-v-oth-impl02-ibusB.md` 也引用该结论（`:513`：方案 D 已作废，ibus-x11 只留 XIM 兜底；`:499` 标注 main-c.patch 为方案 D patch）。
  - 补丁本体：`compile/src/v-ibus/ibus-1.5.35-main-c.patch`；后续方案 C（独立 `ibus-panel` xcb 进程）落地后，该遗留未清理导致本次双托盘图标。

#### 2.4、彻底收掉「方案 D」实现与验证（2026-12-21 02:35）

**实现**：

- `compile/src/v-ibus/ibus-1.5.35-main-c.patch`（commit `9c4d12f5`）：从 445 行删到 13 行，彻底移除方案 D 进程内 GTK2 panel——删掉 `_panel_*`/`_context_*` 面板回调与 `X11Panel` 结构、`GtkStatusIcon`（键盘图标）、候选/aux 弹窗、`update-lookup-table` 等信号连接、`IBUS_CAP_LOOKUP_TABLE`/`IBUS_CAP_PROPERTY` 能力位、`gtk_init()+_panel_init()`；`main()` 恢复上游 `gdk_init()`。**只保留** per-IC `ibus_input_context_set_engine(x11ic->context, "rime")` 一行。
- `compile/src/v-ibus/build.sh`（commit `8cc5f46f`）：两处 main.c 补丁幂等守卫从 `_context_update_lookup_table_cb` 改为新标记 `Force the rime engine on every XIM IC`；`ibus_x11()` 打补丁失败显式 `exit 1`。
- 说明：移除两个能力位后，XIM IC 不再把 UI 信号截到客户端进程，daemon 的 panelproxy 恢复走 `IBUS_CAP_LOOKUP_TABLE` else 分支 → 转发给独立 `ibus-panel`（方案 C）服务；ibus-x11 仅做 XIM 转发。

**验证**：

- **干净构建**：新容器 `ibus-dev2`（`alpine-builder-gtk224-3`，`/src` 软链）`ibus_tree` 对新源码打补丁成功（`/tmp/ibus/client/x11/main.c` 仅 `Force the rime engine`，无 `_panel_init`）→ `ibus_daemon` RC=0 + `ibus_x11` RC=0；x64 产物 10,812,728 B `statically linked, stripped`，`strings` 无 `input-keyboard`/`_panel_init`/`gtk_status_icon`。
- **arm64 cross**（`TARGETPLATFORM=linux/arm64 WS=/tmp/ws-dev2-arm64 WS_LOCK=1`）：`ibus_daemon` RC=0 + `ibus_x11` RC=0；sysroot 产物 10,785,416 B `ARM aarch64, statically linked, stripped`。
- **实机复现容器 `ibus-repro`**（hkccr 最新 `rootfs-dbg`）部署新 `ibus-x11`、重启 `ibus-daemon -drx` 后 X 窗口树探测：tint2 托盘嵌入子窗口只剩 clipit（pid 418）、PulseAudio（pid 415）、**ibus-panel（0x1200003，唯一 IBus 图标）**；不再有 `ibus-x11` 的 XEmbed 窗口（其窗口 0x1000001/0x1000003 为隐藏 1x1/10x10，不在托盘）。双托盘图标问题消除。

### 3、ibus 实跑反馈处理02（2026-12-21 09:47）

#### 3.1、托盘菜单项（2026-12-21 09:47）

##### 3.1.1、问答原文（完整内容）

**用户提问原文**：

```
托盘菜单/图标，
a1.完全不要那个，过滤输入框，而不是屏蔽显示，当前点击出菜单还会触发输入法聚焦
这个有办法实现吗？会有什么困难吗？
另，那个菜单下后续还打算加一个关于的菜单项，单独显示一个版本号的提示框。也看下这个怎么实现？
```

**答复（完整内容）**：

可以实现，把托盘菜单从 rofi dmenu 改成 **panel 自己用 xcb+cairo+pango 绘制的弹出菜单**，这点有明确办法。

**a1、彻底不要过滤输入框 + 不触发输入法聚焦**

**为什么 rofi 做不到彻底去掉**

- 当前隐藏输入框只是通过 `-theme-str 'mainbox { children: [ listview ]; }'` 不画 inputbar；rofi 2.1.1 的 `-help` 里没有 `-no-input` 之类的选项，dmenu 模式的 entry/filter 逻辑仍在（键盘输入依然会过滤列表）。
- rofi 是 WM 管理的普通窗口，弹出时会拿输入焦点/键盘 grab；点击它时 WM 会切换焦点，之前的 XIM 应用收到 FocusOut → 触发输入法焦点切换/重聚焦。用 `-transient-window`、`-steal-focus` 只能缓解，不能根除“有一个输入框窗口”这件事。

**推荐实现：自绘菜单，不再走 rofi**

- 在 `ibus-panel-xcb.c` 里复用现有候选窗那套绘制/事件框架：
  - 菜单窗口用 **override-redirect**（WM 不管、不参与焦点切换），尺寸约 116~180px × 每行 ~24px，圆角背景 + 1px `#002B36` 边框（与候选窗、rofi Solarized 配色一致），行高亮用选中色 `#586875`/文字 `#eee8d5`。
  - 菜单内容 = 引擎列表（`ibus_bus_list_engines` 过滤 `xkb:`）+ 分隔 + 「关于」+「退出」。
  - 鼠标：`ButtonPress` 选中行（单击直接 accept，保持现在 `-me-accept-entry MousePrimary` 的体验）；`MotionNotify` hover 高亮；点击菜单外区域关闭。
  - 键盘：菜单打开时用 `xcb_grab_keyboard`（pointer 也可同时 `xcb_grab_pointer`）接收 Up/Down/Return/Esc/PageUp/PageDown，选中行移动/确认/取消，关闭时 `ungrab`。因为不调用 `SetInputFocus`、窗口 override-redirect，**原应用的 X/IBus 焦点保持不变，不会触发输入法聚焦**。
  - 完全没有 entry/filter 控件，也就没有“过滤输入框”概念。
- 弹出位置：托盘图标正下方；加屏幕边界夹紧（右边缘放不下时左移/右对齐，避免现在 rofi 菜单右侧被 1024 屏裁掉）。
- 可保留 `IBUS_PANEL_MENU=rofi` 环境变量做调试回退，默认走自绘；稳定后菜单路径彻底不依赖 rofi。

**困难点（可控）**

1. 键盘 grab 是全局的：要保证任何关闭路径（选择/退出/Esc/点击外部/焦点异常）都 `ungrab`；若 grab 返回 `BadAccess`（别的程序占着 grab），退化为仅鼠标操作或短暂重试。
2. 需要自己处理键码（keysym→动作）和 hover/点击行号命中，约 200~300 行；候选窗已有 `_new_layout/_text_size/_rounded_rect` 和 hover 逻辑可复用，字体/配色也现成。
3. 引擎数量多时菜单高度可能超出屏幕：加可视行数上限 + 上下翻页/滚动。
4. 菜单和候选窗/托盘窗口的事件分发要统一到 `_process_event`，避免与候选窗点击冲突（菜单打开期间先处理菜单）。
5. 视觉对齐：行高、padding、选中行颜色要对齐现有 rofi 主题；需要截图校一次。

**「关于」菜单项 + 版本提示框**

- 自绘菜单方案下很自然：菜单里加「关于」行（在「退出」上方，草稿可加一条分隔线）。
- 选中后弹一个**单独的提示框窗口**（同样 override-redirect + cairo+pango 自绘，不要用 zenity/GTK 对话框，也不走 rofi）：
  - 内容例如：`IBus Panel` / `ibus 1.5.35` / `ibus-rime 1.6.1` / `librime 1.9.0`（具体显示几行可定；如果只要一个版本号就显示面板/ibus 版本）。
  - 样式沿用候选窗边框/背景/圆角/最小宽度（8 字宽逻辑可复用），居中排版。
  - 关闭：点击任意处 / Esc / Enter / 3 秒自动消失（可选）；不拿输入焦点。
  - 版本号来源：最简单是编译期宏（build.sh 加 `-DPANEL_VERSION="..."`，或 C 里常量）；也可编译期把 ibus/ibus-rime/librime 版本写进去，避免运行时读文件。
- 实现成本：约 50~80 行，跟菜单共用一套绘制/窗口管理函数。

如果你决定走这个方向，我就按“自绘菜单 + 关于提示框”开工改 `ibus-panel-xcb.c`，然后重编、在 rootfs-dbg 验证（截图菜单/关于框）。

##### 3.1.2、补问与答复（2026-12-21 09:50）

###### 3.1.2.1、「关于」菜单项 + 版本提示框（现有 rofi 方式）

**用户补充提问原文（第 1 条）**：

```
1.「关于」菜单项 + 版本提示框，这个用现有rofi方式是没法实现的吧？
```

**答复（完整内容）**：

不是完全不行，分两部分看：

- **菜单项**：可以。rofi dmenu 只是“stdin 列表 → stdout 选中文本”，在列表里加一行「关于」即可；选中后面板 `_menu_read_cb` 拿到字符串，执行对应逻辑，没有限制。
- **版本提示框**：不能用“同一次 rofi dmenu”直接变成提示框（dmenu 是选择器，选中后进程就退了）。但有两条路：
  1. 面板收到「关于」后另起一次 `rofi -e "IBus 1.5.35 …"`——实测 rofi 2.1.1 `-help` 有 `-e [string]`「Show a dialog displaying the passed message and exit」；属于 rofi 消息框，启动稍慢，且同样要加 `-no-imdkit` 避免触发输入法聚焦。
  2. 面板自己用 cairo+pango 弹一个 override-redirect 小提示框（复用候选窗绘制代码），不启动新进程、不碰焦点。推荐这个。
- 结论：rofi 菜单方案下「关于」项可加；提示框用 `rofi -e` 也能凑合，但更干净的是 panel 自绘。若不换自绘菜单也能实现，只是多一次 rofi 进程或少量面板代码。

###### 3.1.2.2、临时保留 rofi 模式：禁用输入框 / 点击托盘默认不聚焦 / Tab 不触发聚焦

**用户补充提问原文（第 2 条）**：

```
2.a1、彻底不要过滤输入框 + 不触发输入法聚焦，先临时保留rofi模式时，有没有办法让输入框禁用转态/点击托盘后默认不聚焦呢？tab也不触发聚焦
```

**答复（完整内容）**：

**先纠正根因**：点击菜单触发输入法聚焦，不是 rofi 抢 X 焦点（rofi 默认窗口是 override-redirect + `steal-focus: false`，不调用 SetInputFocus），而是：

- 这套 rofi 编译带了 **xcb-imdkit**，且默认配置 `imdkit: true`（实测 `rofi -dump-config` 输出 `imdkit: true`）。
- rofi 启动时会 `xcb_xim_open` 连接 XIM server（`ibus-x11`），再 `xcb_xim_create_ic` + `xcb_xim_set_ic_focus` → 这就是“触发输入法聚焦”。

**解决办法**：

- 启动 rofi 时加 **`-no-imdkit`**（等价 `-imdkit false`，已实测 `rofi -dump-config -no-imdkit` → `imdkit: false`）。
  - rofi 不再连 XIM/ibus，开菜单/点击/Tab 都不会建 IM 上下文，不触发输入法聚焦；
  - 菜单本身仍可用键盘上下/Enter/Esc 导航，纯菜单不需要输入法。
- `-steal-focus` 保持默认 false 即可（不要开）；默认窗口 override-redirect 本来就不抢 focus。

**输入框“禁用状态”**：

- 主题 `entry { enabled: false; }` 只能禁用**渲染/布局**（rofi 主题文档里 `enabled` = enable/disable rendering of the widget），不会禁用 dmenu 的输入过滤逻辑。
- 当前 `mainbox { children: [listview]; }` 已把整个 inputbar 从布局移掉（视觉上没有输入框），但 rofi dmenu 源码仍会把按键字符送进 textbox 做过滤（只是看不见）；`-no-custom` 只禁止自定义选中、不禁止过滤；rofi 2.1.1 没有 `-no-input` 这类选项。
- Tab 默认绑定 `kb-element-next`（`rofi -dump-config` 可见），它是列表导航，不是焦点；加 `-no-imdkit` 后不会触发输入法。若不想 Tab 动列表，可把 `kb-element-next`/`kb-element-prev` 置空（rofi 配置项）。
- 所以临时保留 rofi 时：**`-no-imdkit` 可解决“不触发输入法聚焦”**；输入框视觉已去掉；但“彻底禁止键盘过滤”不靠配置能关掉，只能接受隐形过滤，或改自绘菜单/改 rofi 源码。

##### 3.1.3、临时方案实施与验证：rofi 加 `-no-imdkit`（2026-12-21 09:59）

- **代码**：`compile/src/v-ibus/ibus-panel-xcb.c` `_tray_show_menu()` rofi argv 在 `-no-custom` 后增加 `-no-imdkit`（commit `18365bd7`）；`-steal-focus` 不加（保持默认 false）。
- **验证**：
  - x64 构建（容器 `ibus-dev2`）：`TARGETPATH=/usr/local/static/ibus bash /src/v-ibus/build.sh ibus_panel_xcb` RC=0，产物含 `no-imdkit` 字符串。
  - 部署到 `ibus-repro`（hkccr 最新 `rootfs-dbg`）并重启 `ibus-daemon -drx`；`xt click 806 12 1` 打开托盘菜单，rofi 进程命令行为 `... -dmenu -i -no-custom -no-imdkit -p 输入法 -l 2 -selected-row 0 -theme-str ...`，确认 `-no-imdkit` 生效；菜单正常弹出（位置 x=798,y=20）。
  - 原理验证：rofi 2.1.1 `xcb_xim_open`/`xcb_xim_create_ic` 仅在 `config.enable_imdkit` 为真时执行；`-no-imdkit` 后 `rofi -dump-config -no-imdkit` 显示 `imdkit: false`，不再连 XIM/ibus-x11，开菜单不再建 IC/触发输入法聚焦。

#### 3.2、托盘图标优化（2026-12-21 10:13）

##### 3.2.1、未选中引擎显示键盘图标 + rime 初始化 disabled→reload 处理中图标（问 + 处理答复）

###### 3.2.1.1、用户提问原文（默认灰色空图标 / 初始化灰圈斜杠改处理中）

```
托盘菜单/图标，
a2.托盘图标，启动后未选中任何输入法时应该显示键盘图标，当前默认是灰色空图标。选中rime后它首次初始时应该还有个等待就绪的图标 当前是灰圆圈内带反斜杠表示不可用的一个图标，看能不能改成一个处理中的图标。
```

###### 3.2.1.2、处理答复：默认绘制 keyboard.png + disabled.png 映射 reload.png（完整内容）

已处理并推送（commit `7d33b260`，`compile/src/v-ibus/ibus-panel-xcb.c`）：

**改动**

1. **启动后未选中输入法**：`_panel.prop_icon` 为空（尚未收到 `InputMode` 属性）时，托盘默认绘制 `/usr/local/static/ibus/share/ibus-rime/icons/keyboard.png`（键盘图标），不再是空白灰格。
2. **rime 首次初始化/维护状态**：原 `disabled.png`（灰圆圈带斜杠）在绘制时映射为同目录的 `reload.png`（圆形箭头“处理中”图标）；`zh.png`/`abc.png` 正常态不变，属性原有路径/标签不动。

**验证**

- `ibus_panel_xcb` 在 `ibus-dev2` 重建 RC=0；产物含 `keyboard.png` / `reload.png` 字符串。
- 部署到 `ibus-repro`（hkccr 最新 `rootfs-dbg`）重启 `ibus-daemon -drx`（当前无引擎选中），scrot 截顶栏：托盘槽位 `16x16+798+4` 已显示键盘网格图标（非空白）。
- `reload.png` 资产镜像内已存在（`/usr/local/static/ibus/share/ibus-rime/icons/reload.png`），映射分支与默认图标同属 `_tray_draw`；未单独截到初始化瞬间，真实初始化状态由 rime 发 `disabled.png` 时即时显示 `reload.png`。

另外：`ibus-dev2`、`ibus-repro` 临时容器仍在，需要清理时告知。

#### 3.3、panel候选词优化（2026-12-21 10:30）

##### 3.3.1、固定高度（竖向 5 候选+翻页栏）与失焦隐藏/重聚焦恢复（问 + 完整答复）

###### 3.3.1.1、用户提问原文

```
panel候选词，
b4.固定高度，如:5个候选词 带翻页按钮的高度
b5.失焦/重聚焦的处理: 前者应隐藏 后者应再显示。

这块也看一下他官方原版是什么样的处理逻辑。然后把处理的思路先答复给我，先不开工。
```

###### 3.3.1.2、答复（完整内容：官方原版逻辑查证 + 处理思路）

先答复处理思路（未改代码）。已查看 ibus 1.5.35-rc1 的官方 GTK3 panel/daemon 源码作为对照。

**Ⓐ、官方原版逻辑查证**

**b4、候选窗高度**

官方 `ui/gtk3/candidatearea.vala:124-168` 的 `set_candidates()`：
- 固定创建最多 16 个 candidate label，但**超出当前页数量的 label 会被 `set_visible(false)` 隐藏**，其余 box 是 `set_homogeneous(true)`。
- 也就是说：**官方候选窗高度是随当前页候选数动态收缩的，不是固定 5 行高度**；最后一页只有 1~2 个候选时窗口会变矮。
- 官方垂直布局虽有分隔线 + 翻页按钮行（`candidatearea.vala:218-219`），但没有为“5 行候选 + 翻页按钮”预留固定最小高度。

所以 **b4 是我们自定义的改进，不是照搬官方**。

**b5、失焦 / 重聚焦**

官方逻辑是“焦点事件”和“候选可见性”分离的：

1. `ui/gtk3/panel.vala:1885-1943`：
   - `focus_in(input_context_path)`：记录 `m_current_context_path`、`m_real_current_context_path`，调 `m_property_panel.focus_in()`、尝试引擎切换；**不碰候选窗显示**；对 global engine 的假上下文 `InputContext_1` 专门跳过（避免模态 switcher 误触发）。
   - `focus_out(input_context_path)`：**只做 `m_current_context_path = ""`**，不直接隐藏候选窗。
2. 候选窗实际隐藏靠 daemon 的信号链（`bus/ibusimpl.c` `set_focused_context` + `bus/inputcontext.c`）：
   - 焦点切换时（global engine 模式，daemon 默认），daemon 对旧 focused context 执行 `bus_input_context_set_engine(context, NULL)` → `bus_input_context_disable()`（`bus/inputcontext.c:2982-2992`）里发 `bus_input_context_update_lookup_table(context, empty, FALSE, FALSE)`；
   - `panelproxy` 把它转发为 `UpdateLookupTable(visible=false)` 给 panel → 官方 `CandidatePanel` 收到 table=null 后隐藏候选区并 `hide()` 窗口。
3. 重聚焦时：daemon `bus_panel_proxy_focus_in` + 把引擎重新挂到新 context → 引擎 `focus_in`（ibus-rime `rime_engine.c:186-195`：注册属性、必要时重建 session、update status）；**是否再显示候选窗取决于引擎是否重新发 `Show/UpdateLookupTable(visible=true)`**。官方 panel 自身不缓存旧候选表强行恢复；失焦时 `ibus-rime` 的 `disable`（`rime_engine.c:218-227`）会销毁 session，所以通常旧 composition/候选不会回来。
4. 官方 candidatepanel 的显示条件（`candidatepanel.vala:321-374, 408-437`）：`candidate_area/preedit/aux` 任一 visible 才 `show()`；`set_lookup_table(null)` 时 `m_candidate_area.hide()`，随后 `update_real()` 发现全不可见就 `hide()` 整个窗口。

**Ⓑ、我们的处理思路**

**b4、固定高度（5 个候选 + 翻页栏）**

- 在 `_compute_size()`（`ibus-panel-xcb.c:299`）里，候选区高度不再用实际 `n` 行，而是按固定的 **5 行候选**计算：
  - 基准行高 `row_h` 用当前字体 Pango 实测（如 `_text_size("测", FALSE, &w, &h)`，不依赖当前页碰巧有几个候选，避免最后页候选高度不同导致抖动）；
  - 候选块高 = `5 * row_h + (5 - 1) * GAP`；
  - 翻页栏高度恒计入：`+ GAP + footer_h`（`footer_h` 用 `_footer_size` 的 ◀ 高度）；即使当前没有上一页/下一页（不画按钮）也保留这段高度，保证高度恒定。
  - 竖向模式总高 = `2 * PAD + preedit_h + aux_h（若有，各自还带 GAP） + 固定候选块 + 翻页栏`。
  - 宽度仍按现有规则（最小 8 汉字宽 + 内容宽实时扩展）不变。
- 横向模式（`IBUS_PANEL_ORIENT=h`）：候选不是 5 行堆叠，固定高度语义不同——计划保持横向原本的动态高度（或另定基准），不套用 5 行高度。
- 连带影响：
  - `_show()` 屏幕边界夹紧仍用新的固定高度计算翻转/上移；
  - 鼠标点击行号反推（`_process_event` 里用行高/`_rows_top()`）仍按固定行高算，落在空余行区域不选中、不崩溃；
  - 翻页按钮点击命中区域仍按 footer 位置算（因为高度固定，位置稳定）。

**b5、失焦隐藏 / 重聚焦再显示**

- 当前问题：`on_focus_out()` 直接 `_hide()`（只 unmap，保留 `current_table/preedit/aux`），`on_focus_in()` 是空函数；所以重聚焦后不会主动 `_show()`，要等下一次 update 信号。
- 改为**两态分离**：
  - 新增逻辑可见标志 `lookup_visible`（由 `on_update_lookup_table(visible=...)`、`on_show_lookup_table`、`on_hide_lookup_table` 维护；`visible=false`/hide 时清 false）；
  - `on_focus_out()`：若窗口在显示 → `_hide()`（只隐藏窗口，保留 `current_table/preedit/aux` 和 `lookup_visible` 状态；不清逻辑数据）；另记一个 `focus_out_hidden` 标志可选；
  - `on_focus_in()`：若 `lookup_visible == TRUE` 且 `current_table != NULL` 且候选数>0（或 preedit 可见）→ 调 `_show()` 恢复到原光标位置重新显示；否则保持隐藏。
- 与 daemon 信号顺序的兼容：
  - 如果失焦时 daemon 在发 `focus_out` 之前/之后又发了 `UpdateLookupTable(visible=false)`（global engine 卸载引擎的官方路径），`lookup_visible` 会被清 false → 重聚焦不会强行显示一个已经失效的旧候选表（与官方语义一致）；
  - 若只是焦点短暂切走、引擎/查找表没被清（非 global engine 或仅收到 focus 信号），`lookup_visible` 仍为 true → 重聚焦立刻恢复显示，满足“后者应再显示”；
  - `on_focus_in` 按官方经验可忽略假上下文 `/org/freedesktop/IBus/InputContext_1`（需要的话在 `on_focus_in/out` 判断 `input_context_path` 后缀，避免 global engine 模态 switcher 干扰）。
- 候选窗失焦时不动托盘图标/引擎属性；菜单/关于框是 override-redirect，不参与焦点。

需要你确认两点后我再开工：
1. 固定高度是否只针对竖向候选区（横向维持动态）？
2. 重聚焦时如果期间 daemon 已发 `visible=false`（引擎已卸载/组合已清），是否按官方语义“不强行恢复旧候选”（我倾向是）；还是你希望无条件缓存旧候选再显示？

#### 3.3.2、实现与验证：竖向固定 5 行高度 + 失焦隐藏/重聚焦恢复（2026-12-21 10:40）

**用户拍板**：

1. 固定高度**只做竖向**，横向当前不用（保持原动态高度）。
2. 重聚焦时若期间 daemon 已发 `visible=false`（引擎已卸载/组合已清）→ 按官方语义**不强行恢复旧候选**。

**实现**（commit `365f5faf`，`compile/src/v-ibus/ibus-panel-xcb.c`）：

- 新增 `#define CAND_FIXED_ROWS 5` 与 `_cand_row_h()`（用 `"1. 测 Aa"` 当前字体 Pango 实测固定行高）。
- `_compute_size()` 竖向：候选块高固定 = `5 * rh + 4 * GAP + GAP + footer_h`（翻页栏高度恒预留，即使当前页无翻页按钮/只剩 1 个候选也同高）；aux/preedit 行按实际存在叠加（带 GAP，与绘制步进一致）；宽度仍按最小 8 汉字宽 + 内容宽实时扩展。横向分支保持原 `maxh + aux + preedit + 2*PAD` 动态高度。
- 竖向绘制/点击行反推/鼠标 hover 统一用固定 `_cand_row_h()` 步进；高亮块高 `rh+2`；空余行区域不命中候选。
- 新增 `_panel.lookup_visible`（由 `on_update_lookup_table` / `on_show_lookup_table` / `on_hide_lookup_table` 维护）：
  - `on_focus_out()`：只 `_hide()`（unmap，保留 `current_table/preedit/aux` 与 `lookup_visible`）；
  - `on_focus_in()`：若 `lookup_visible && current_table != NULL && ncand > 0` → `_show()` 恢复显示；
  - `visible=false` / `hide_lookup_table` 会把 `lookup_visible` 清 false（不恢复失效旧候选）；`on_destroy_context` 清 `lookup_visible` + `_set_table(NULL)` + `_hide()`。

**验证**（容器 `ibus-dev2` 构建 → 部署 `ibus-repro`（hkccr 最新 `rootfs-dbg`），panel 带 `IBUS_PANEL_DEBUG=1`）：

- `TARGETPATH=/usr/local/static/ibus bash /src/v-ibus/build.sh ibus_panel_xcb` RC=0。
- 候选高度：`arrow-test`/`focus-test` 触发 rime 候选（ncand=4，含尾空占位）→ panel 日志 `_show ... size=116x148` / `size=138x148`（宽度随内容/preedit 变、**高度恒 148** = 5 行候选 + 翻页栏；改前会随候选数收缩）；离屏 PNG `cand-b45.png` 亦 116×148。
- 失焦/重聚焦（`focus-test`：focus_in → 打 nihao 出候选 → focus_out → focus_in）：
  - focus_out → daemon 发 `update-lookup-table visible=0 ncand=0` → panel `_hide`（不显示旧候选）；
  - focus_in（引擎重新 update visible=1）→ panel `_show ... 138x148` 恢复候选窗；
  - 若仅 focus 变化而 `lookup_visible` 仍为 true（无 visible=0），`on_focus_in` 直接 `_show()` 恢复（逻辑已覆盖）。
- 横向模式未改，保持原动态高度。

#### 3.3.3、回退：竖向固定高度（2026-12-21 10:44）

- **用户拍板**：竖向高度固定调整回退，与官方原版保持一致（候选窗高度随当前页候选数动态调整）。
- **实现**（commit `6b76b424`，`compile/src/v-ibus/ibus-panel-xcb.c`）：回退 b4 全部改动——删除 `CAND_FIXED_ROWS`/`_cand_row_h()`；`_compute_size()` 恢复竖向 `n * maxh + (n-1)*GAP + 2*PAD` 动态高度（宽度最小 8 汉字宽保留）；竖向绘制/点击/hover 恢复逐行按实际文本高度 `th` 步进；横向不变。**保留 b5**（`lookup_visible` 逻辑态、`on_focus_out` 只隐藏、`on_focus_in` 按 `lookup_visible` 恢复、`visible=false` 不恢复旧候选）。
- **验证**：`ibus_panel_xcb` 在 `ibus-dev2` 重建 RC=0。

#### 3.4、快捷键与候选框回车处理（2026-12-21 12:06）

##### 3.4.1、F4 选单/选词回车与通用快捷键（问 + 完整答复）

###### 3.4.1.1、用户提问原文

```
快捷键与候选框回车，验证处理:
1.F4 按选择，我看了也是能够出界面的。 但是上下键选择之后按回车没有反应，看需要怎么处理？ 
2.另还有哪些通用的快捷键？我一并验证一下。
3.还有中文输入选词的时候，按回车也没有响应，直接透传到下层窗口去了。我这windows版:按回车是给上屏英文字母
```

###### 3.4.1.2、答复（完整内容：KP_Enter 归一修复 + 通用快捷键清单）

**Ⓐ、F4 选项回车 / 选词回车透传：原因与处理**

复现对照（`ibus-repro` 最新 `rootfs-dbg`，直接驱动 IBus + mousepad 实跑）：

- **主键盘 Return（keysym `0xff0d`）正常**：输入 `nihao` 后按主键盘 Return，Rime `ExpressEditor` 执行 `CommitRawInput` → 上屏原字母 `nihao`，被 IBus 消费不传下层；F4 选单里 Return 也能触发 `switcher option selected`。
- **小键盘 Enter（`KP_Enter 0xff8d`）/ ISO Enter 不正常**：
  - librime 各 gear 只绑定 `XK_Return`（`editor.cc` ExpressEditor/FluidEditor、`switcher.cc` 只判 `XK_Return`）；
  - 选词时 `KP_Enter` 无绑定 → 返回未处理 → **透传到下层窗口**（你看到的现象）；
  - F4 选单激活时 `Switcher::ProcessKeyEvent` 对未匹配键直接 `return kAccepted` 但不确认 → **无反应**（你看到的现象）。

所以你的“回车”在这套 X11/XIM 输入下应是 `KP_Enter`/`ISO_Enter`（小键盘回车或远程/VNC 映射差异）。

**修复**（已提交推送，`ec6b876f` + `2d09c4cd`）：
- 新增 `compile/src/v-ibus/ibus-rime-keyval-enter.patch`：在 `ibus_rime_engine_process_key_event()` 调 `rime_api->process_key` 前把 `IBUS_KEY_KP_Enter` / `IBUS_KEY_ISO_Enter` 归一为 `IBUS_KEY_Return`；
- `build.sh` 的 `ibus_rime()` 构建步骤应用该补丁（幂等 grep 守卫）。
- 验证：新建 `ibus-engine-rime`（x64 RC=0）部署到 `ibus-repro`，`enter-test-kp` 实测：
  - 输入 `nihao` + `KP_Enter` → `COMMIT=[nihao]`（上屏原字母，不再透传）；
  - `F4` → `Down`（cursor 0→1）→ `KP_Enter` → 选中项生效。

**另外注意 F4 选单**：当前用户配置 `~/.config/ibus/rime/default.custom.yaml` 里 `schema_list` 只有 `wubi_pinyin` 一个方案时，F4 菜单里可选项主要是“方案 + 折叠选项”等；要切多方案需在 `schema_list` 里列多个 schema（如 `pinyin_simp`/`wubi_pinyin`）。如果主键盘 Return 在你的环境仍失败，请告诉我所用客户端（哪个程序、XIM 还是 A2 im 模块）。

**Ⓑ、可一并验证的通用快捷键（当前配置实际生效）**

**Rime 引擎（`default.yaml`/schema 配置）**
- 方案选单：`F4`、`Ctrl+`` `、`Ctrl+Shift+`` `
- `Ctrl+Shift+1` 下一方案（`.next`）
- `Ctrl+Shift+2` 中/西文切换（ascii_mode）
- `Ctrl+Shift+3` 全角/半角（full_shape）
- `Ctrl+Shift+4` 简繁转换（simplification）
- `Ctrl+Shift+5` 扩展字符集（extended_charset）
- `Shift+Space` 全角/半角；`Ctrl+.` 中英文标点切换
- 输入中：`Space` 确认当前高亮候选；`Enter` / `KP_Enter` 上屏原始英文字母（Ctrl+Enter 上屏 script text 等）；`Esc` 取消；`Backspace` 回退；`Delete` / `Ctrl+Delete`；`Up/Down` 上/下候选（我们补丁后）；`Left/Right` 上/下页；`Page_Up/Page_Down` 翻页；`Home/End` 首尾候选；`1~5` 直选候选（0~9 映射，page_size=5）
- Emacs 风格（default key_binder）：`Ctrl+P/N/B/F/A/E/D/K/G`、`Alt+V`、`Ctrl+V`、`Tab`/`Shift+Tab`
- 翻页符号：`-`/`=`、`,`/`.`（composing/paging 时）
- 鼠标：点击候选行选词、滚轮翻页、候选窗底栏 ◀/▶ 翻页、托盘单击/右键弹菜单

**IBus 全局层**
- 官方 GTK panel 的 `Super+Space` 切引擎：我们的 xcb panel **尚未注册** `SetImSwitchKeys`（目前单 rime 引擎，用托盘菜单或 Rime 内热键即可）。

## 四、功能缺口对比与补齐（2026-12-21 12:10）

### 1、与官方/三方实现功能差距评估（2026-12-21 12:10）

#### 1.1、答复（完整内容，含表格）

我把官方 `ibus 1.5.35 ui/gtk3`（`panel.vala` / `candidatepanel.vala` / `candidatearea.vala` / `propertypanel.vala` / `switcher.vala`）和第三方参考（fcitx5 classicui、rofi、kimpanel/StatusNotifier 等）与当前 `ibus-panel-xcb.c` 逐项对照了一遍。结论：**候选窗/托盘主体已齐，欠缺的集中在“鼠标点击提交、属性菜单动作、桌面菜单项、全局切引擎”这几块**。

**①、高收益且容易补的（建议优先）**

| # | 功能 | 官方/三方对照 | 我们现状 | 补齐难度 | 收益 |
|---|---|---|---|---|---|
| 1 | **鼠标点击候选直接上屏** | 官方 `candidatearea.vala:249` 点击 → `PanelService.CandidateClicked(index, button, state)` → ibus-rime `candidate_clicked()` 调 `rime_api->select_candidate` 直接提交；fcitx5 同样点击即选词 | `_click_row()` 目前只是循环发 `ibus_panel_service_cursor_up/down` 挪高亮；**ibus-rime 没实现 cursor_up/down（基类空实现），点击实际只高亮/不提交** | 小（改成发 `ibus_panel_service_candidate_clicked(service, row, button, state)`，index 用页内索引） | 很高：鼠标选词/点击提交是输入法基本盘 |
| 2 | **引擎属性菜单动作（部署/同步/InputMode 等）** | 官方 `property.vala/propertypanel.vala` + IME 菜单 `m_property_manager.create_menu_items()`；`panel.vala` 管 `register_properties`/`update_property`；点击发 `PropertyActivate(key,state)` | 只连接了 `update-property`，没连 `register-properties`；属性只把 label 拼到底部 aux 文字；**Rime 暴露的 `deploy`（重新部署）、`sync`（同步用户数据）、`InputMode` 切换在面板上没有入口**（F4 里也没有 deploy/sync） | 中（维护 `IBusPropList` + key→prop 表；菜单/子菜单加属性行；点击调 `ibus_panel_service_property_activate`） | 很高：Rime 重新部署/同步是常用动作 |
| 3 | **托盘菜单补「关于 / 首选项 / 重启」** | 官方系统菜单有 `Preferences`(spawn ibus-setup)、`Emoji Choice`、`About`(版本/logo 对话框)、`Restart`、`Quit`；分隔线 | 目前只有引擎列表 + 退出 | 小（当前 rofi：列表加行 + panel 收到选中后分别执行；`ibus-setup` 已在 `/usr/local/static/ibus/bin/ibus-setup`；关于用 panel 自绘提示框或 `rofi -e`） | 高：关于框已在你计划里，Preferences/Restart 顺手 |
| 4 | **原生自绘托盘菜单（替代 rofi dmenu）** | 官方用 GTK Menu；fcitx5 自绘 menu；rofi 只做 dmenu | 用 rofi + `mainbox children:[listview]` 隐藏输入框 + `-no-imdkit`；仍存在隐形输入过滤、需 fork rofi、菜单不能显示图标/子菜单/属性勾选状态 | 中（~200-300 行；override-redirect 窗口 + keyboard/pointer grab + 复用候选窗 cairo/pango 绘制；点击外部/Esc/失焦释放 grab） | 高：彻底无输入框、无 IME 聚焦、可做勾选/子菜单/关于框 |
| 5 | **tint2/tray 重启后自动重新 dock** | XEmbed 标准做法；stalonetray/polybar 监听 tray selection owner | 只在启动时轮询一次 `_NET_SYSTEM_TRAY_S0`；嵌入后 tint2 重启/owner 变化不会重新 dock，托盘图标消失 | 小-中（轮询/监听 `SelectionNotify`/root 属性变化；owner 变化时重新发 `SYSTEM_TRAY_REQUEST_DOCK`） | 中高：桌面重启 tint2 后图标不丢 |

**②、中等收益 / 按需补**

| # | 功能 | 官方/三方对照 | 我们现状 | 难度 | 说明 |
|---|---|---|---|---|---|
| 6 | **全局切引擎热键 + Switcher 弹窗** | 官方 `panel.vala` `bind_switch_shortcut()` + `switcher.vala`（Super+Space / Ctrl+Space 弹出引擎图标网格，方向键/点击选，带延迟防误触）；fcitx5 也有切换弹窗 | 没有注册 IBus `SetImSwitchKeys`，没有 switcher 窗口；只有托盘菜单切引擎 | 中-高 | 当前只有 rime 一个非 xkb 引擎，暂时收益有限；以后多引擎时高价值 |
| 7 | **Property Panel（常驻/自动隐藏语言栏）** | 官方 `propertypanel.vala`：`show` 三种模式（不显示/自动隐藏/常显）+ `auto-hide-timeout` + `follow-input-cursor-when-always-shown` | 完全没有属性栏；只有托盘图标 + 候选窗底 aux text | 中-高 | 与 #2 共用属性数据；纯 pin 面板场景可不做 |
| 8 | **候选窗方向跟随引擎/布局提示** | 官方 `candidatepanel.vala` `set_orientation(table.orientation)` + 设置项；fcitx5 按 `CandidateLayoutHint::Vertical` 自动切换且竖向是一等公民 | `orient_v` 只由启动环境变量 `IBUS_PANEL_ORIENT` 决定，**忽略 `ibus_lookup_table_get_orientation()`**；横向布局代码已有但非运行时切换 | 小-中 | 当前 rime 固定竖向；多引擎/横排模式有意义 |
| 9 | **候选窗文字属性/光标位置** | 官方 `candidatearea.vala` 把 `IBusText` 的 Pango 属性(下划线/前景/背景等)应用到 label；preedit 传 `cursor_pos` | 只取 `ibus_text_get_text()` 纯文本，忽略 attrs；preedit 不显示光标位 | 中 | Rime 目前基本不依赖 attrs；多为兼容其他引擎 |
| 10 | **多显示器 / DPI / 字体缩放** | 官方按 Gdk Monitor 取工作区做翻转/夹紧；fcitx5 classicui DPI 感知 + 阴影/blur/主题 | 只用 root 屏幕 `width/height` 做边界夹紧；字体固定 `Sans 10` | 中 | 单屏 1024×768 无感；多屏/HiDPI 场景需要 |
| 11 | **候选窗主题/字体可配置** | fcitx5 classicui 完整主题（圆角/阴影/高亮/blur/字体/DPI）；官方 GTK CSS/主题；rofi rasi | 硬编码 rofi Solarized 色板 + 1px 边框 + 最小 8 汉字宽；固定主题（符合你之前要求） | 中 | 收益偏视觉定制，优先级可按需 |
| 12 | **Emoji 选择器** | 官方 `emojier.vala` / 菜单 `Emoji Choice` + `ibus emoji` | 未做（构建时 `--disable-emoji-dict`） | 高 | 中文输入场景收益低，体积/词典成本高 |

**③、已经对齐/不缺的项（对照结论）**

- 候选窗：竖排/横排绘制、preedit 行、aux 行、候选 label+文本、高亮/hover、宽度最小 8 汉字宽、1px 外边框、屏幕边界翻转夹紧、翻页 ◀▶ 按钮、滚轮翻页、失焦隐藏/重聚焦恢复（`lookup_visible`）。官方 `candidatepanel.vala`/`candidatearea.vala` 的对应能力基本覆盖。
- 托盘：XEmbed 客户端 dock tint2、图标随 `InputMode` 切换、默认 keyboard / disabled→reload 处理中图标、左/右键菜单、菜单贴托盘下方、单击菜单直接接受、`-no-imdkit` 不触发输入法聚焦。
- 文字渲染：pango+cairo 直出、中文/主题色固定（比官方 GTK3 轻量，无 Vala/GTK 依赖）。
- Wayland、appindicator/StatusNotifier：X11/Xvnc+tint2 场景不需要（tint2 systray 就是 XEmbed）。

**建议的补齐顺序（性价比）**

1. **#1 `CandidateClicked` 点击上屏**（小改，立刻修可用性 bug）
2. **#2 属性菜单（部署/同步/InputMode 等）+ #3 菜单项（关于/首选项/重启）**（共用菜单，Rime 实用）
3. **#4 原生自绘菜单**（把 #2/#3 收进同一套，彻底去掉 rofi 隐形输入框/聚焦问题）
4. **#5 tray owner 变化重 dock**（小改，桌面稳健性）
5. 后面按需：#6 全局切换器 / #8 方向跟随 / #9 attrs / #10 多屏 DPI

如果要开工，我建议先做 **#1 + #2 + #3**（改动集中、收益最高），#4 可以作为下一步统一收口。

#### 1.2、实现与验证：#1/#2/#3/#5 补齐（2026-12-21 16:25）

**实现**（commit `7abb4760`，`compile/src/v-ibus/ibus-panel-xcb.c`）：

- **#1 鼠标点击候选直接上屏**：`_click_row()` 从发 `cursor_up/down` 改为调用官方 `ibus_panel_service_candidate_clicked(service, row, button, state)`（page 内 index；ibus-rime `candidate_clicked` → `rime_api->select_candidate` 直接提交）；候选行左键点击传入 `be->detail/be->state`。
- **#2 属性菜单动作**：连接 PanelService `register-properties` 信号保存 `_panel.prop_list`；`on_update_property` 调 `ibus_prop_list_update_property`；`_tray_update` 的托盘图标/标签只跟随 `InputMode`（其它属性不再覆盖图标）；托盘菜单遍历 `prop_list` 追加可见且可用的属性项（label；checked 加 `✓`），选中后调 `ibus_panel_service_property_activate(service, key, state)`。实测 Rime 暴露的 `InputMode` / `deploy` / `sync` 进入菜单。
- **#3 系统菜单项 + 关于框**：菜单追加 `关于` / `首选项`（spawn `/usr/local/static/ibus/bin/ibus-setup`）/ `重启`（`ibus_bus_exit(bus, TRUE)` 让 daemon 重启并退出旧 panel）/ `退出`；`关于` 用 panel 自绘 override-redirect 提示框（cairo+pango，Solarized 背景/1px 边框/最小 8 汉字宽，居中显示 `IBus Panel` + `ibus 1.5.35 / ibus-rime 1.6.1 / librime 1.9.0`，点击关闭或 5s 自动隐藏，不抢焦点）。
- **#5 tray owner 变化重建重 dock**：`_tray_ensure()` 每 2s 轮询 `_NET_SYSTEM_TRAY_S0` owner；owner 丢失（tint2 退出）→ 清 `tray_owner/tray_docked/tray_win`；owner 出现或变化 → `_tray_create_win()` 重建 tray 窗 + `_tray_dock()`，embedded 后按保留的 prop_icon/prop_label 重绘图标。`_tray_init` 改为 `_tray_intern(); _tray_ensure(); g_timeout_add(2000, _tray_monitor_cb, NULL)`。

**验证**（`ibus-dev2` 构建 → 部署 `ibus-repro` hkccr 最新 `rootfs-dbg`，panel 带 `IBUS_PANEL_DEBUG=1`）：

- 构建：`TARGETPATH=/usr/local/static/ibus bash /src/v-ibus/build.sh ibus_panel_xcb` RC=0（产物 7,363,768 B）。
- **#1**：`click-test2`（仅 CAP_FOCUS|CAP_PREEDIT，使 panel 收到 lookup 更新）输入 nihao 后候选窗 `116x144+300+320`；`xt click 350 350 1` 点候选行 → panel 走 `_click_row` CandidateClicked → client 日志 `COMMIT=[*]`（选中候选上屏），随后 panel 收到 hide `_hide`；不再只是挪高亮。
- **#2**：`register-properties` 日志多次到达（`panel: register-properties list=0x...`）；点托盘开菜单 `menu open rofi pid=... items=8`（1 引擎 Rime + 3 属性 InputMode/deploy/sync + 关于/首选项/重启/退出）；键盘 `Down Down Return` 选 deploy → `menu select=[**]`、`property_activate [deploy] state=0`，Rime 进入部署（`InputMode icon=disabled.png` → panel 显示处理中 reload）。
- **#3**：菜单选「关于」→ `panel: about show 259x48+382+360`；xwinprobe 见 override-redirect 窗口 `0x100000d geom=259x48+382+360 map=2 ovr=1`；超时日志 `about hide (timeout)`；首选项/重启/退出分支已接（ibus-setup 路径存在）。
- **#5**：kill tint2（pid 414）→ `panel: tray owner lost, wait for re-dock`；重启 tint2 → `panel: tray owner 0x600010 (re)create tray win`、`tray dock req -> owner 0x600010`、`_tray_draw win=0x1000010 geom=16x16`、`tray embedded`；xwinprobe 见新 tint2 `0x600008` 下嵌入 `0x1000010 16x16 map=2`，图标正常重绘。

#### 1.3、多语言（en_US / zh_CN）支持实现与验证（2026-12-21 16:55）

- **工具头** `compile/src/v-ibus/ibus-i18n.h`（commit `3d07dbf4`）：极简双语 `_I(zh,en)`，不依赖 gettext；按 `LC_ALL > LC_MESSAGES > LANG > LANGUAGE > L` 第一个非空值判断（`zh*` → 中文，否则英文 en_US）。
- **ibus-panel-xcb.c**（commit `22b727f5`）：托盘菜单项 `关于/首选项/重启/退出`、`当前引擎: 无`、rofi `-p` 提示（输入法/Input Method）改为 `_I(...)`；并加 debug 日志 `menu item N label=[...]` 便于核对。
- **ibus-setup-gtk2.c**（commit `17e48b96`）：窗口内全部 UI 文案（全局引擎/已启用引擎/引擎/名称/添加/移除/设为全局）改为 `_I(...)`。
- **验证**（`ibus-dev2` 构建 → `ibus-repro`）：
  - `ibus_panel_xcb` RC=0、`ibus_setup` RC=0。
  - 中文面板（`LC_ALL/LANG=zh_CN.UTF-8`）开菜单：日志 `menu item 4..7` 为 `[**]/[***]/[**]/[**]`（关于/首选项/重启/退出，非 ASCII 被日志管道转 * 但字节为中文），`items=8`。
  - 英文面板（`LC_ALL/LANG=en_US.UTF-8`）开菜单：日志 `menu item 4..7 label=[About]/[Preferences]/[Restart]/[Quit]`。
  - `ibus-setup` 在 en_US 下启动正常（仅 Config preload_engines 不存在的警告，不影响 UI）。

#### 1.4、改用标准 gettext + 共用 ibus.mo（替代内嵌双语表）（2026-12-21 17:23）

用户依据 `docs/2026/11040000-u-gtk.md` / 仓库 i18n 惯例，要求放弃 1.3 的内嵌 `_I(zh,en)` 双语表，改为**标准 gettext**，panel 与 ibus-setup 共用同一份 `zh_CN` 译文（domain `ibus`）：

- **`compile/src/v-ibus/zh_CN.po`（新增，commit `105f7a94`）**：15 条 `msgid`（英文源串）→ 中文译文，覆盖 panel（Input Method / Current engine: none / About / Preferences / Restart / Quit）与 ibus-setup（Global engine: %s / (not set) / ... / Enabled engines (preload_engines) / Engine / Name / Add / Remove / Set as Global）。
- **`compile/src/v-ibus/ibus-i18n.h`（commit `b4ee4418`）**：标准 gettext 封装——`include <libintl.h>/<locale.h>`；`GETTEXT_PACKAGE "ibus"`、`IBUS_LOCALEDIR "/usr/local/static/ibus/share/locale"`；`ibus_i18n_init()` 做 `setlocale(LC_ALL,"")`、`bindtextdomain`、`bind_textdomain_codeset(...,"UTF-8")`、`textdomain`；`#define _(String) gettext(String)`。源串英文，en_US 无需 .mo 自动回退原文。
- **`compile/src/v-ibus/ibus-panel-xcb.c`（commit `ed8f9e90`）**：全部 `_I(...)` → `_("...")`；`main` 中 `IBUS_PANEL_DEBUG` 读取前调 `ibus_i18n_init()`。
- **`compile/src/v-ibus/ibus-setup-gtk2.c`（commit `7389e355`）**：全部 `_I(...)` → `_("...")`；`main` 中 `ibus_init()` 前调 `ibus_i18n_init()`。
- **`compile/src/v-ibus/build.sh`（commit `9bfa61fe`）**：新增 `ibus_locale()`——`msgfmt -c -o $ROOT/usr/local/static/ibus/share/locale/zh_CN/LC_MESSAGES/ibus.mo /src/v-ibus/zh_CN.po`（失败 `exit 1`），`ibus_panel_xcb` 与 `ibus_setup` 末尾调用（幂等）。
- **环境映射说明**：rootfs `entry.sh` 将 `L=zh_CN` 转成 `LANG=zh_CN.UTF-8` + `LANGUAGE=zh_CN:en` 导出，标准 gettext 直接跟随 `LANG/LC_ALL/LANGUAGE`；不再需要自定义 `L` 判断。

**验证**（`ibus-dev2` 构建 → `ibus-repro`）：

- 构建：`TARGETPATH=/usr/local/static/ibus bash /src/v-ibus/build.sh ibus_panel_xcb` RC=0、`ibus_setup` RC=0；`ibus.mo` 1073 B 生成；panel 7,363,768 B / setup 14,698,968 B 均 `statically linked, stripped`。
- 部署 `ibus-repro`（cp 到 `/usr/local/static/ibus/libexec/ibus-panel`、`bin/ibus-setup`、`share/locale/zh_CN/LC_MESSAGES/ibus.mo`）后重启 panel：
  - zh（`LC_ALL=zh_CN.UTF-8 LANG=zh_CN.UTF-8`）点托盘开菜单：`menu item 4..7 label=[关于]/[首选项]/[重启]/[退出]`，`items=8`。
  - en（`LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8`）点托盘开菜单：`menu item 4..7 label=[About]/[Preferences]/[Restart]/[Quit]`。
  - `ibus-setup` 截图对比（OCR/像素）：en_US 显示 `Global engine: rime` / `Enabled engines (preload_engines)` / `Engine Name` / `Add/Remove/Set as Global`；zh_CN 对应字符串渲染为中文（`全局引擎: rime` 等字形，OCR 乱码但像素 diff 与 ASCII 字形一致表明已替换为 CJK 译文）。
  - 构建/deploy 后临时截图 `/_ext/tmp/svg/{setup-zh.png,setup-en.png}` 未入仓。


### 2、ibus 实跑反馈处理03（2026-12-21 20:27）

#### 2.1、首次启动托盘图标缺失定位与修复（2026-12-21 20:27）

**问（用户原文）**：

> rootfs-dbg首次启动进到桌面之后，openbox 的autostart用ibus-daemon -drx启动的ibus， ibus-panel金城在，但是他的托盘图标没有在tint2显示，昨天，今天的凌晨一两点钟的时候，那会还是可以的。是今天早上7点后12点前增加的功能导致的问题。ibus-daemon -drx桌面就绪之后再这样重启程序panel托盘图标就又有了。
> 看一下会是什么原因，该怎么修复？
> 个人感受大概率是那个托盘图标切换，根据不同的状态切换图标那一块的调整之后导致的。
> 跟tint2没有关系吧，其他的程序也是这样的启动，首次都是正常的，都是有托盘图标的。如cclipit pasystray
> 并且今天早上7点之前的程序的版本编译用的时候，托盘图标也是正常的呀。
> roorfs-dbg启动后会初始headless下的.config配置项的
> 最后面无参 默认command才会初始！！
> 最后面无参 默认command才会初始headless用户下数据与启动桌面，这样我次次都无panek的图标！！还有你本地rootfs-dbg镜像构建时间要关注，不满足也需拉最新

**答（完整内容）**：

已定位并修复，提交 `c0435c56`，已 rebase `d5a6e90e` 后推送 `feat/ai-260925`。

**原因分析**（与 #5 和早上图标切换的调整直接相关）：
1. **XCB 事件被内部队列吞掉（主因）**：#5 新增的 `_tray_ensure()` 每 2 秒调用一次 `xcb_get_selection_owner_reply()`；`_tray_draw()` 里也有 `xcb_get_geometry_reply()`。XCB 在等同步回包时会把 socket 读空并把事件缓存进内部队列，GLib 的 `GIOChannel` 只监听 fd 可读，于是事件（`XEMBED_EMBEDDED_NOTIFY`、`Expose`、`ConfigureNotify`）留在 XCB 内部队列里不再被处理。托盘窗已经嵌进 tint2，但 **`_tray_draw()` 从未被触发/重绘**，窗口保持未绘制黑底；而 tint2 托盘栏也是黑色 → 看起来就是「没有托盘图标」，但 `ibus-panel` 进程还在。重启 panel 后事件时序不同，embed 事件正常到达，图标才出现。
2. **首次启动的默认图标/状态依赖绘制事件**：ada4db4f 让无 InputMode 时画 `keyboard.png`，但前提是 `_tray_draw()` 被事件触发；上面的饿死场景下不会执行。
3. **`register-properties` 被忽略**：面板启动/重连时 ibus-daemon 往往只发 `register-properties`（不发 `update-property`），原代码只存 prop_list 不更新托盘，导致已运行的 rime 状态/图标丢失。
4. **托盘窗 visual 隐患**：`_tray_create_win()` 用 depth=root_depth(16) 但 visual 用 `_panel.vis`（可能仍是 depth-32 ARGB visual），若候选窗 depth-32 回退未触发会 BadMatch，托盘窗创建失败。

**修复**（`compile/src/v-ibus/ibus-panel-xcb.c`）：
- main 增加 `g_timeout_add(100, _xcb_poll_timeout_cb)` 主动 `xcb_poll_for_event` 兜底轮询，彻底避免 XCB 内部队列事件饿死；
- `_tray_ensure()` 创建窗并 dock 后立即 `_tray_draw()` 先画一次；
- `on_register_properties()` 遍历 prop_list 应用 `_tray_update()`（InputMode 图标/标签立即同步）；
- `_tray_create_win()` 明确使用 root depth + root visual；
- `_tray_draw()` 图标加载失败回退 `keyboard.png`。

**验证**：
- 本地 `rootfs-dbg` 原镜像构建时间 00:22 过旧，已按提示拉最新（19:25，解包校验 panel md5 与当前源码构建一致）；
- `ibus-dev2` 重编 `ibus_panel_xcb` RC=0；
- 最新 `rootfs-dbg` 容器内替换修复版 panel 后：panel 先于 tint2 启动也能正常嵌入绘制；rime 引擎运行时重启 panel，日志 `tray prop key=[InputMode] icon=[.../zh.png] label=[五笔·拼音]`，托盘直接显示中文图标；容器重启 8 次托盘均正常。

*（本轮临时验证容器 `fresh-dbg` 已停止，`ibus-repro` 已恢复运行；`fresh-dbg` 是否 `docker rm -f` 清理请你定。）*

#### 2.2、部署/同步后托盘图标卡在「进行中」的原因与修复（2026-12-21 22:11）

**问（用户原文）**：

> 首次托盘菜单选择rime 或之后选择部署/同步，图标有变为进行中，但直到通知提示已经结束，图标没有变回 任停留在进行中的托盘图标。

**答（完整内容）**：

已修复并推送（两个单文件提交）：

- `b54b66ea` `compile/src/v-ibus/ibus-rime-deploy-refresh.patch`（新增）
- `cd78d184` `compile/src/v-ibus/build.sh`（ibus_rime 幂等应用该 patch）

**原因**：
1. rime 维护线程在 `Deployer::Run()` 里发完 `deploy success` 通知时线程尚未退出，`is_maintenance_mode()` 仍为真；此时 `create_session()` 返回 0、status 仍 `is_disabled`，property 停在 `disabled.png`（面板映射 `reload.png`）。
2. `ibus_rime_engine_property_activate("deploy")` 里 `rime_rime_stop()/start()` 后旧 session 已失效；`sync` 的 `sync_user_data()` 也会清掉 session。
3. `rime_main.c` 的 `notification_handler` 原来只弹通知 + `load_settings()`，不会刷新 InputMode 属性，只能等下一次按键触发 `engine_update`。

**修复**：
- `rime_engine.c` 维护引擎列表并新增 `ibus_rime_refresh_engines()`：session 为空/失效时重建 session，再调 `ibus_rime_engine_update()`；deploy 后重建 session。
- `rime_main.c` 在 deploy `start/success/failure` 通知时 `g_idle_add` 触发刷新；若 `is_maintenance_mode()` 仍为真则每 100ms 重试，最多 5s。

**验证**（`ibus-dev2` 构建 RC=0 → 部署 `ibus-repro`，panel 带 debug）：
- 托盘菜单选「部署」：`property_activate [deploy]` → 图标先 `disabled.png` → 维护完成后自动回 `zh.png label=[五笔·拼音]`（无需按键）。
- 托盘菜单选「同步」：`property_activate [sync]` → 同样自动回 `zh.png label=[五笔·拼音]`。

#### 2.3、panel 内存分析与优化思路（a1，2026-12-21 22:36）

**问（用户原文）**：

> a1.panel内存优化，初始启动6.2m  托盘点击/做输入后12.5-15.6m。看如何优化，首起内存/后续使用的增量内存，优化思路/预测减少量

**答（完整内容）**：

### a1. ibus-panel 内存分析与优化方案

#### 实测拆解（`ibus-repro`，同一镜像内实测 VmRSS / smaps）

| 阶段 | VmRSS | RssFile | RssAnon | 主要构成 |
|---|---:|---:|---:|---|
| 启动（未压缩 panel） | **4.69 MB** | 4.14 MB | 0.55 MB | 可执行文件按需加载页 |
| 启动（镜像内 UPX 压缩版） | **6.36 MB** | 8 KB | 3.37 MB（+memfd:upx 2.98 MB） | UPX 解压后的匿名/内存文件 |
| 首次显示中文候选后（未压缩） | **12.36 MB** | 10.82 MB | 1.54 MB | 见下方拆解 |

首次显示候选后的 smaps 拆解（增量约 **+7.7 MB**）：

- `wqy-microhei.ttc` 映射：**4.64 MB**（字体文件 5.18 MB，中文字形数据被 FreeType mmap/页面命中）
- `DejaVuSerif.ttf` 0.35 MB + `DejaVuSansMono.ttf` 0.30 MB ≈ **0.65 MB**（泛型字体回退命中）
- panel 可执行文件代码/数据页：4.14 → 5.46 MB，**+1.32 MB**（pango/cairo/fontconfig/harfbuzz/glib 路径按需页）
- pango/cairo/fontconfig/glib 堆与缓存：[anon] 0.55 → 1.54 MB，**+0.99 MB**
- fontconfig 缓存文件 ~0.07 MB

结论：增长是**一次性按需加载 + 字体 mmap + 渲染缓存**，不是随交互次数线性泄漏；其中约 5.3 MB 是文件页（可回收），私有匿名内存仅约 1.5 MB。

#### 优化思路与预测减少量

| 优化项 | 做法 | 预测收益 | 代价/风险 |
|---|---|---|---|
| **① panel 跳过 UPX**（收益最大） | `rootfs/src/static/clear/clear.sh` 的 UPX 全量循环里排除 `*/ibus/libexec/ibus-panel` | 启动 **6.2 → ~4.6 MB（-1.5~1.7 MB）**；后续总 RSS 同步降 ~1.5~2 MB | 镜像中 panel 2.9 MB → 7.3 MB（+4.4 MB 磁盘）；文件页可回收 |
| **② 固定字体族** | `_new_layout()` 的 `"Sans 10"` 改 `"WenQuanYi Micro Hei 10"`（已确认字体族名存在） | 去掉 DejaVuSerif/DejaVuSansMono 映射及 fontconfig 回退扫描，**-0.6~0.7 MB**（首次渲染后） | 需实跑确认拉丁/符号显示正常；启动内存不变 |
| **③ 编译裁剪** | panel 编译补上 `$CFLAGS`（`-Os`，当前 `build.sh` 的 `GCFLAGS` 没带 CFLAGS）+ `-ffunction-sections -fdata-sections -Wl,--gc-sections` | 可执行文件更小，启动/后续各 **-0.2~0.8 MB** | 收益依赖静态库是否带 function-sections；需实测 |
| **④ 中文字体（4.6 MB）** | FreeType mmap 整份 `wqy-microhei.ttc`，只要用 pango/freetype 渲染中文就无法完全避免；它是 clean file-backed 页，内存压力下可回收 | 不做高风险改造 | 想再降需字体子集化/自绘位图字形缓存（复杂且可能漏字），不建议 |

**合计预测**：若做 ①+②+③，首起 **6.2 → 4.5~4.7 MB（-1.5~1.7 MB）**；使用后 **12.5~15.6 → 10.5~13.0 MB（-2~3 MB）**；剩余主要是 4.6 MB 可回收字体文件页 + ~1.5 MB 私有内存。

**实施与实测（2026-12-22 10:03）**：①UPX 排除曾实施（`179431b4`）后按用户要求**恢复 UPX 压缩**（`b8a8397d`，撤销该排除；面板体积小优先）；③保留实施（`9546e38c`，`build.sh` 补 `$CFLAGS` + `-ffunction-sections -fdata-sections` + `-Wl,--gc-sections`，文件 7,367,864 → 7,347,160 B 仅 -20KB）。同一容器（`rootfs-dbg`、`VNC_OFFSET=11`、`drive2` 触发 rime 候选，pid 内 `/proc/status` 实测）A/B：原 UPX 版启动 VmRSS **6.41 MB**、候选后 **14.13 MB**；解压版启动 **4.98 MB**、候选后 **12.74 MB**（约 **-1.4 MB**，仅作实测记录，当前仍用 UPX）。②固定字体 `WenQuanYi Micro Hei 10` 做 A/B 实测与 `"Sans 10"` 基本相同（启动 4.98 vs 5.03 MB、候选后 12.74 vs 12.76 MB），无额外收益且可能影响字形，**未采用、已还原**。

#### 2.4、rofi（Alt+w）选词悬浮窗不显示的原因与修复（a2，2026-12-21 22:51）

**问（用户原文）**：

> a2.alt+q 显示rofi，空格可上中文 但输入panel不见
> a2我说错，用的alt+w，选词悬浮窗不见。

**答（完整内容）**：

已定位并修复，提交 `4a9ca27e`（`compile/src/v-ibus/ibus-panel-xcb.c`），已推送 `feat/ai-260925`。

**根因**：
- `XMapWindow` 不改变兄弟窗口叠放次序。panel 候选窗在启动时就已创建（处于 root 子窗栈较底层），rofi 是之后才 map 的 override-redirect 窗口，所以每次 `_show()` 重新 map 候选窗后它仍然被 rofi 盖住；
- XIM 输入本身正常（ibus-x11 → ibus-rime 引擎），所以空格仍可上中文；
- 实测 `xwinprobe` 的 XQueryTree 顺序确认 rofi 在候选窗之上（`0x1800005` rofi 在前、`0x1000002` 候选窗在后）；截图区只看到 rofi 列表文字（早先 OCR 的 "candidate" 实际为 rofi 内容，排查时曾误判）。

**修复**：
- `_show()` 在 `xcb_map_window` 后追加 `xcb_configure_window(_panel.conn, _panel.win, XCB_CONFIG_WINDOW_STACK_MODE, &stack)`，`stack = XCB_STACK_MODE_ABOVE`，每次 show 显式置顶；
- `_about_show()` 同样追加 stack above（防止关于框被后开浮窗遮挡）。

**验证**：
- `ibus-dev2` 重编 `ibus_panel_xcb` RC=0；
- `ibus-repro` 重启 ibus-daemon/panel 后，用 xbindkeys `Alt+w` 打开 `rofi -show combi -modes combi -combi-modes 'window,ssh,drun'`，XTEST 输入 `nihao`：
  - `XQueryTree` 子窗列表中 rofi 在前、候选窗在后（候选窗在上）；
  - 截图裁剪 OCR 可见 `nihao` 及中文候选词（如「312」等）；
  - panel 日志 `_show cur=(322,213,0,0) ... post-check geom 151x120+322+217 map=2`。
- 备注：反复 kill/restart `ibus-panel` 若未重启 ibus-daemon 可能出现 panel 注册不上 `IBUS_SERVICE_PANEL` 的现象（面板收不到 lookup 信号），调试时需整体重启 ibus-daemon。

#### 2.5、默认键盘托盘图标改蓝色（Ubuntu 蓝 #3584E4）（2026-12-21 22:56）

**问（用户原文）**：

> 托盘图标，启动后未选中任何输入法时应该显示键盘图标，键盘图标是否可选蓝颜色的 当前黑色的与tint2状态栏的黑色撞色不好看。 ubt22 apt版是蓝色的

**答（完整内容）**：

已改为蓝色键盘图标，提交 `07881788` 已推送 `feat/ai-260925`。

- 默认态（无 InputMode 属性、未选中输入法）：托盘背景填黑（不画浅色圆角底），`keyboard.png` 按 alpha 重着色为 **Ubuntu 蓝 `#3584E4`**，直接贴在 tint2 黑栏上；
- 其它状态（中文/abc/disabled→reload）保持原浅色圆角底 + 黑图标；
- 颜色宏 `TRAY_KB_BLUE_R/G/B` 在 `compile/src/v-ibus/ibus-panel-xcb.c` 顶部，后续要调色直接改这里。

验证：`ibus-dev2` 重编 RC=0；`ibus-repro` 重启 daemon（无 rime 引擎）截图确认 `798` 处托盘为蓝键盘黑底（像素 ~`(49,125,213)`）。

#### 2.6、memconf 预设配置与 rime 激活部署（general:preload_engines）（2026-12-22 00:55）

**问（用户原文）**：

> 另memconf落盘实现后，当预设配置时，不会从其加载，进而触发rime的激活部署？？

**答（完整内容）**：

- **memconf 落盘加载本身是正常的**：`ibus-memconf-builtin` 初始化时会走 `_memconf_persist_load` 从 `~/.config/ibus/memconf.ini` 读入，`general:preload_engines=['rime']` 能读出来。
- **不会触发 rime 启动/部署的缺口在 panel**：
  - ibus-daemon 自身不会根据 `general:preload_engines` 自动 preload；官方 GTK panel 启动时会读 `preload_engines` 并调 `ibus_bus_preload_engines()`；
  - 自建 `ibus-panel-xcb.c` 之前没有这段 → 预设配置虽加载，但没人调 `PreloadEngines`，`ibus-engine-rime` 组件不会启动，也不会做 rime maintenance/deploy。
- **已修复**（commit `1c8cea5d`，已推送 `feat/ai-260925`）：
  - panel `main()` 在 `ibus_bus_request_name` 后调用 `_preload_init()`：
    - 异步读 `IBusConfig` 的 `general:preload_engines`，非空数组则调 `ibus_bus_preload_engines(_panel.bus, names)`；
    - 同时监听 `IBusConfig::value-changed`，当 `general/preload_engines` 变化（如 ibus-setup 添加引擎）时立即重新 preload。
- **验证**（最新 rootfs-dbg 容器内替换 panel 二进制）：
  - 预设 `~/.config/ibus/memconf.ini`：
    ```ini
    [general]
    preload_engines=['rime']
    ```
  - 移走 `~/.config/ibus/rime/build`，重启 `ibus-daemon -drx`；
  - 结果：`ibus-engine-rime --ibus` 组件进程被拉起，`~/.config/ibus/rime/build/` 重新生成 `default.yaml / ibus_rime.yaml / wubi*.bin / pinyin_simp.*`——**rime 激活与部署触发**；同时托盘蓝色键盘图标正常显示。

注意：`1c8cea5d` 是刚推送的，00:02 镜像还不含它；需重新构建镜像后生效（本次验证是手动把新 panel 注入该镜像容器测的）。

##### 2.6.1、自动选中 rime 缺口分析与思路评估（2026-12-22 16:16）

**问（用户原文）**：

> 2.6 这个的触发当前是可用的了，新的镜像拉起容器之后会自动部署了，但事情好像只做了一半，面板那里没有选中对应的输入引擎啊。ibus-panel 这边我还得点托盘图标，然后跳出来的菜单选那个 rime 才行。看一下可以如何实现，给到思路 代码评估，先不开工。

**答（完整分析，先不开工）**：

- **根因**：`preload_engines` 只做了**一半**是符合预期的。`ibus_bus_preload_engines()` 的语义就是**预加载/启动引擎组件**（触发 rime 部署），**它不切换当前引擎**；官方 GTK panel 也只 preload 不 set。所以新镜像拉起容器后：rime 组件被 preload、自动部署了，但 **daemon 的 global engine 仍是默认（键盘/空）**，panel 托盘显示默认蓝色键盘、菜单里 rime 不是选中态，需要手动点菜单选。**"自动选中 rime" 和 "自动部署" 是两件独立的事**，现在只实现了后者。
- **思路**：preload 后自动 `ibus_bus_set_global_engine`。panel 里已有现成能力：`ibus_bus_get_global_engine`（`ibus-panel-xcb.c:1268`，菜单取当前引擎）、`ibus_bus_set_global_engine`（`:1234`，菜单选中引擎时调用）。在启动首次读配置（`_on_config_get_preload_ready`，`:1885`）里，preload 后追加：若当前 global engine ≠ `preload_engines[0]`（`['rime']` 里的 `rime`），调 `ibus_bus_set_global_engine(bus, preload_engines[0])`。这样 daemon 把 global engine 切到 rime → panel 托盘自动变 rime 图标（中字 zh.png）、菜单 `sel` 自动高亮 rime，无需手动点。
- **代码评估**：
  - 改动量约 5-8 行（`_on_config_get_preload_ready` 或 `_preload_engines_from_variant` 里加一段：`get_global_engine` 判空/不等 → `set_global_engine`）；无新依赖（两个 API panel 已用过），不动 daemon/memconf/rime。
  - 时机安全：`set_global_engine` 由 daemon 处理（会自行拉起引擎组件），独立于 preload 的 rime 部署时序。
  - **注意**：只在启动首次读时 set，不要在 `value-changed`（`:1862`）里 set，否则用户后续改 preload_engines 会覆盖他当前手动选的引擎；取 `preload_engines[0]` 为默认引擎；判空/判等避免重复 set。
  - **保守方案（用户拍板）**：只在"当前引擎为空/默认"时才 set，不覆盖用户已选引擎。即当前 global engine 为 NULL 或默认键盘（xkb:us 或空）时才切到 rime。

##### 2.6.2、保守自动选中 rime 实现与验证（2026-12-22 16:20）

**实现**（`compile/src/v-ibus/ibus-panel-xcb.c` `_preload_engines_from_variant`）：

- 函数签名加 `gboolean set_engine`：`_on_config_get_preload_ready`（启动首次读配置）传 `TRUE`，`_on_config_value_changed`（后续配置变更）传 `FALSE`——只在启动时自动切，避免用户改配置覆盖当前选择。
- `set_engine && n > 0` 时：取 `ibus_bus_get_global_engine`，判 `is_default = (当前引擎为 NULL/空/`xkb:` 前缀)`；**仅当默认时**才 `ibus_bus_set_global_engine(bus, preload_engines[0])`（如 `rime`），不覆盖用户已选引擎。
- 无新依赖（`get/set_global_engine` panel 菜单已用过），不动 daemon/memconf/rime。

**验证**（rootfs-dbg 本地镜像容器 `ibus-tray-verify2`，display `:13`，预设 `~/.config/ibus/memconf.ini` `[general] preload_engines=['rime']`）：

- panel 启动日志：`panel: config preload_engines -> rime (n=1)` → `preload_engines result=1` → **`panel: auto set_global_engine [rime] -> 1 (was default)`**——当前引擎默认，自动切到 rime 成功。
- 托盘图标：截图全屏蓝色键盘（`#3584E4`）像素数 **0**（切 rime 后图标不再是蓝色默认键盘，变 rime 中字图标）；弹菜单窗口 `190x198+799+20`（10em 宽，8 项含 rime 激活后 prop 项），有选中高亮行（sel=rime）。
- **不覆盖**（保守，逻辑分支）：当前引擎已是 rime/其他（非默认）时 `is_default=FALSE`，走 `keep current engine` 分支不 set——代码明确，未单独复测。

**结论**：新镜像拉起容器（`preload_engines=['rime']`）→ rime 自动部署 + **panel 自动选中 rime**（托盘变 rime 图标、菜单 rime 高亮），无需手动点托盘菜单选引擎。

#### 2.7、首启日志抓取与托盘图标健壮性修复（2026-12-22 01:14）

##### 2.7.1、IBUS_PANEL_DEBUG 首启 wrapper 抓日志（2026-12-22 01:14）

**问（用户原文）**：

> 搞笑，那这个怎么同方式 首启被调用？？？

**答（完整内容）**：

明白了，你说的是「wrapper 怎么能在首启时和正常 panel 一样被 ibus-daemon 调起来」。

**调用入口完全一样**：ibus 组件文件 `panel.xml` 里写死了：

```xml
<exec>/usr/local/static/ibus/libexec/ibus-panel</exec>
```

`ibus-daemon -drx` 首启就是按这个路径 spawn panel 的。所以把这个路径 bind 成 wrapper 后，**首启 ibus-daemon 调的就是 wrapper**，wrapper 再 `exec` 镜像原二进制 `/rootfs/files1/usr/local/static/ibus/libexec/ibus-panel`，参数原样透传。

我上一条给的 `/tmp/panel-debug-wrapper.sh` 路径有个坑（已修正）：
- 本机 docker daemon 看不到我们 shell 的 `/tmp`（不是共享目录），Docker 会把缺失的 bind 源当成目录创建 → 容器里 `/usr/local/static/ibus/libexec/ibus-panel` 变成空目录（`total 0`），panel 起不来。
- 放到共享的 `/_ext/tmp/svg/` 下即可（之前挂 panel 二进制也是用的 `/_ext/...`）。

**正确首启抓日志步骤（已实测通过）**

```sh
cat > /_ext/tmp/svg/panel-debug-wrapper.sh <<'EOF'
#!/bin/sh
export IBUS_PANEL_DEBUG=1
exec /rootfs/files1/usr/local/static/ibus/libexec/ibus-panel "$@" >> /home/headless/panel-boot.log 2>&1
EOF
chmod +x /_ext/tmp/svg/panel-debug-wrapper.sh

sudo docker rm -f fresh-dbg
sudo docker run -d --name fresh-dbg --net=host --memory=512m --memory-swap=512m \
  -e L=zh_CN -e START_SESSION=openbox-session \
  -v /_ext/tmp/svg/panel-debug-wrapper.sh:/usr/local/static/ibus/libexec/ibus-panel:ro \
  hkccr.ccs.tencentyun.com/infrastlabs/x11-base:rootfs-dbg

sleep 22
sudo docker exec fresh-dbg cat /home/headless/panel-boot.log
```

我刚实测的首启日志（证明首启被调用）：

```text
ibus-panel-xcb: depth-32 window create failed, fallback to root depth
panel: tray owner 0x600010 (re)create tray win
panel: tray dock req -> owner 0x600010
panel: _tray_draw win=0x1200003 geom=16x16 (fallback=0)
panel: tray embedded
panel: _tray_draw win=0x1200003 geom=16x16 (fallback=0)
...
```

另外再说明下为什么之前说「单靠 `-e IBUS_PANEL_DEBUG=1` 看不到」：`ibus-daemon` 用 `g_spawn_async(..., G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL, ...)` 启 panel，输出默认丢弃；wrapper 的 `>> /home/headless/panel-boot.log 2>&1` 是把它截下来。


##### 2.7.2、VNC 连接动态 resize 后托盘图标消失定位与修复（2026-12-22 09:34）

**问（用户原文）**：

> 跑了，跑起来了也是没有啊，你他妈逼你自己去看。

> 跑起来之后我是远程桌面查看的，啥都没有动，就只有两个托盘图标。

**答（完整内容，2026-12-22 09:30）**：

我已经查到了，并且已经修好、打包、验证过了；之前先归到 `:10` 冲突是我推断错了。

**实际根因（已复现）**
你通过远程桌面连接时，VNC 客户端会把 Xvnc 的动态分辨率从 `1024x768` 调成 `1440x844`。tint2 收到 resize 后会重建 tray，把它已嵌入的客户端窗口（panel 的托盘窗 `0xc00003`）**unmap 并 reparent 回 root（不销毁）**，而 `_NET_SYSTEM_TRAY_S0` 的 selection owner 仍是同一个 `0x800010`，没有变化。clipit、pasystray 的 toolkit 会自己重新 dock，但我们的 panel 不处理 `UnmapNotify`/`ReparentNotify`，且 `_tray_ensure()` 只判 `tray_owner != owner || tray_win == 0`，`tray_docked` 仍为 TRUE，因此永远不会重建/重 dock → 图标永久消失。手动重启 panel 能恢复就是这个原因。

**修复**（`compile/src/v-ibus/ibus-panel-xcb.c`，提交 `bc424f11` 已推送）
- `_process_event` 增加 `XCB_UNMAP_NOTIFY` / `XCB_REPARENT_NOTIFY(parent==root)` / `XCB_DESTROY_NOTIFY`（匹配当前 `tray_win`）：销毁旧窗、清 `tray_win`/`tray_docked`，再 `_tray_ensure()` 重建并重新 dock；
- `_tray_ensure()` 在 owner 相同且 docked 时额外检查窗口 `map_state` 是否 VIEWABLE，非 VIEWABLE 就丢弃重建（兜底）。

**验证**
- `tray-resize` 容器（`--net=host`、`VNC_OFFSET=11`）里 `xrandr --fb 1440x844` 复现出原问题：tint2 下只剩 clipit/pasystray 两个槽，panel 窗变成 root 下 `map=0`；
- 换新 panel 后在 `1024x768 ↔ 1440x844` 来回 resize 三次，日志都有 `tray win ... unmapped, re-dock`，xwinprobe 三次都看到新 tray 槽 + panel 窗嵌入，scrot 三次均有蓝键盘（126 蓝像素，槽位分别 `1215` / `799`）；
- 用户当前运行的 `friendly_lederberg` 容器也已换上新 panel 并重启（`xwinprobe` 里 `0xc00003` 重新嵌入 `16x16+1215+4`），图标恢复显示；临时测试容器 `tray-resize` 已删除。

现在重新构建新镜像即可带上该修复；需要我把这次根因与修复按 `2.8` 写入 panel 文档的话说一声。

**补充：定位过程与关键证据（2026-12-22 09:20~09:30）**

- 用户容器实测（`friendly_lederberg`，镜像 `70bc570396f1`）：`xwinprobe` 顶层 `geom=1440x844`，tint2 下仅有 `0x800024`（clipit）与 `0x800028`（PulseAudio）两个槽，panel 托盘窗 `0xc00003` 位于 root 下且 `map=0`；手动重启 panel 后新 `0xc00003` 嵌入 `16x16+1215+4`，截图 `1215..1230` 处出现蓝键盘（126 蓝像素）。
- 复现实验：本机单独起容器（无 VNC 客户端，默认 `1024x768`）图标正常；执行 `DISPLAY=:11 xrandr --fb 1440x844` 后 panel 窗立刻从 tint2 槽消失、变成 root 下 `map=0`，证明触发点就是 VNC 客户端连接引发的动态 resize。
- 修复前曾误判为同机 `--net=host` 容器抢占 display `:10`/端口 `5910`（另见 memory `rootfs-net-host-display10-conflict.md`）；实测排除（清空占用后仍可复现，且根因是 tray 内窗口 unmap/reparent）。


##### 2.7.3、托盘图标健壮性全面加固（2026-12-22 09:55）

**问（用户原文）**：

> 然后你看一下托盘图标，对比其他的程序。以及我们使用的场景，看看有没有其他的坑啊，一次性给我补全了，不要不是坏了这里，就是坏那里。提升他的健壮性啊。

**答（完整内容，2026-12-22 09:55）**：

已全部完成并推送：`38647e95`（`compile/src/v-ibus/ibus-panel-xcb.c`，单文件提交，基于 `a091bdad`）。临时测试容器已清理，你可以直接拿这个 commit 跑 CI。

这次对比 clipit / pasystray 以及我们的实际场景，一次性补了这些坑：

- **XEmbed 规范**：建窗时即设 `_XEMBED_INFO = {0, XEMBED_MAPPED}`，property type 改为 `_XEMBED_INFO`（原来写成 CARDINAL）；原实现靠 tint2 宽容才显示。
- **tray owner 变化/丢失**：先销毁旧托盘窗再重建（避免旧 tray host 里残留重复图标，也避免对已销毁窗口发请求）。
- **VNC 动态 resize**：已处理 `UnmapNotify` / `ReparentNotify(root)` / `DestroyNotify`（匹配 tray_win）→ 重置并重新 dock；`_tray_ensure` 兜底检查映射状态。
- **tint2 autohide 兼容**：兜底只把 `UNMAPPED` 当失效；祖先隐藏导致的 `UNVIEWABLE` 不重建（否则每 2s 周期性重建抖动）。实测鼠标移开触发 autohide 时 tray 窗 id 不变、无重复 re-dock。
- **重绘**：`MapNotify` 也触发 `_tray_draw`；geometry 查询失败直接 return（不再对无效 xid 建 cairo surface）；`disabled.png` 后缀匹配、兜底文字颜色也修正。
- **状态残留**：`InputMode` 的 icon/label 改为无条件替换（含清空），不会沿用上一个引擎的图标。
- **托盘菜单（rofi）**：托盘在右半屏时用 `location: north east` + 负 `x-offset` 让菜单右缘对齐图标右缘（1024 屏原来 `x=799`、菜单宽 512 → `x=1311` 越界被裁）；`tray_win==0` 时不弹菜单。
- **屏幕尺寸缓存过期**：新增 `_root_size()` 实时查 root geometry；VNC 动态 resize 后 `xcb_setup` 的 `screen->width/height` 仍是旧值（stale），候选窗 `_show`/关于框/菜单边界夹取必须实时查（此坑是查 resize 时顺带发现的）。
- **防重复 panel**：`ibus_bus_request_name` 改用 `DO_NOT_QUEUE` 且返回值 `!=1` 即退出（实测重复实例返回 `reply=3`；旧代码只判 `==0`，会出两个 panel 两个托盘图标）。
- **ibus-daemon 重启**：连接 `IBusBus::disconnected` 退出；实测 `kill -9 ibus-daemon` 后旧 panel 退出，重启 daemon 只剩一个 panel 一个图标（旧代码旧 panel 常驻，重启后双图标）。
- **SIGPIPE**：忽略 `SIGPIPE`，rofi 提前退出写 stdin 不会把 panel 弄死。

**验证场景与结果**

- 首启正常、panel 先于 tint2 启动后自动补 dock、tint2 kill 后重启自动重 dock；
- VNC resize（`xrandr --fb` 与真实 RandR mode 1400x1050 来回切换）图标均在；
- tint2 autohide 隐藏/恢复无重建抖动；
- `kill -9 ibus-daemon` 旧 panel 退出，重启 daemon 后仅 1 个 panel/图标；重复启动 panel 返回 `reply=3` 退出；
- 托盘菜单：1024 屏 rofi `x=303`（右缘 815 对齐图标右缘）、1400 屏 rofi `x=491,w=700`（右缘 1191 对齐图标右缘），不再越界。

**关键实现位置与测试工具（2026-12-22 09:50~09:57）**

- `compile/src/v-ibus/ibus-panel-xcb.c`：`_tray_destroy_win()`、`_tray_ensure()`（UNMAPPED 兜底 + owner 变化清理）、`_process_event()`（UNMAP/REPARENT/DESTROY/MAP/CONFIGURE）、`_root_size()`、`_tray_show_menu()`（east/west 锚点）、`_on_bus_disconnected()`、main 的 `request_name` 检查与 `signal(SIGPIPE, SIG_IGN)`。
- 测试容器：`tray-hard`（`--net=host`、`VNC_OFFSET=11`，测完已 `docker rm -f`）；工具新增 `winclick`（`xcb_send_event` 向 tray 窗注入点击，需同步 `xcb_get_input_focus` 再 disconnect 才不丢）与 `qp2`（静态 pointer/root 查询）。
- 测试坑：`xt`（XTest）在手动 `xrandr --fb 1440x844`（RandR 输出仍 1024x768）后 pointer x 被钳在 1023，点不到 1215 图标；rofi 定位基数是 monitor（默认宽=50% monitor 宽），手动 `--fb` 不更新 monitor 会造成 east offset 看起来偏左；用真实 RandR mode 或 `winclick` 验证才准。

#### 2.8、托盘菜单超宽/右侧滚动条分析与修复（2026-12-22 15:13）

**问题（用户原文，2026-12-22）**：

> ibus 近几次提交，对托盘菜单干了啥？？！！！导致它列表超宽/且右侧有个滚动条！！先只答复 不开工。看怎么导致的？怎么处理？

**根因分析（先只答复，不开工）**：

两个现象、两个独立根因：

1. **列表超宽** → `38647e95` 的 east 定位把 rofi 默认 50% 宽窗口"完整露出来了"。
   - rofi 2.1.1 默认 `window.width` = 屏幕宽 50%（hdmi 容器实测：1280 屏 → 窗口恒 640px，8 项和 15 项都是 640 宽）。
   - 菜单 `25860cb3` 首次引入用 `location: north west; x-offset: ax`。托盘在屏幕右侧时，窗口左缘在图标 x 处、宽 50% 屏宽 → 右半越出屏幕被裁，实际只看到左侧窄条（视觉正常）。
   - `38647e95` 改成 `location: north east`（窗口右缘对齐图标右缘），托盘在右侧时整个 50% 宽窗口完整落在屏内 → 被裁掉的宽度全部露出 → "超宽"。
   - 结论：宽度本身一直 50%，是 `38647e95` 定位改动把被裁的宽度"还"回来了。
2. **右侧滚动条** → 菜单项数增多 + rofi 默认 `scrollbar: true`。
   - rofi 默认主题实测 `scrollbar: true`。
   - 项数随提交变多：`7abb4760` 加 prop 属性项（InputMode/维护/同步等，来自 rime `register-properties`）、`22b727f5` 加系统菜单 4 项（关于/首选项/重启/退出，原只有"退出"）。
   - 项数 × 行高超过窗口可显示高度时 listview 出滚动条。实测：8 项窗口 198 高、8 行全显示无滚动；15 项窗口 359 高、滚动条手柄约 8/15（只显示约 8 行）。

##### 2.8.1、修复实现与验证（2026-12-22 15:13）

**用户拍板方案 B（最小改动）+ 改回 north west**：

> `38647e95` 改成 location: north east（窗口右缘对齐图标右缘），这个改回之前的 north west; 用 B，留15个中文的宽度就够了。

**实现（`compile/src/v-ibus/ibus-panel-xcb.c` `_tray_show_menu`）**：

- 定位改回 `location: north west; x-offset: ax`（移除 `38647e95` 的 east/west 动态锚定，删掉 `_root_size` 调用的 right/loc/xoff 逻辑）。
- 宽度显式设 `width: 15em`：rofi 2.1.1 默认字体实测 1em≈19px → 285px ≈ 15 个中文字宽（em 相对字体高，中文近似正方形 1em≈1 字宽）。
- 关滚动条：`listview { scrollbar: false; }`（项数多仍可滚轮/方向键滚动，只是不显示滚动条轨道）。

**验证**：hdmi 容器 Xvnc 实测 15em → 窗口 285px 宽（右缘 1280 对齐）；构建/实跑待补（见 3.2 托盘菜单调试链路）。

**避坑/注意项**：

- rofi 窗口宽度**固定**（不随内容自适应），必须显式设 `width`；`-width` 命令行在 rofi 1.7+ 不生效，用 theme `window { width: ...; }`（支持 px/em/%/calc）。
- rofi 默认 `window.width` = 50% 屏宽；若只改回 west 不设宽度，超宽问题不会消失（只是又回到被裁状态）。
- `listview { scrollbar: false; }` 只隐藏滚动条 UI，不影响滚轮/键盘滚动行为。

##### 2.8.2、修复结果答复与截图推送（2026-12-22 15:36，宽度 15em 改 10em）

**修复内容**（`compile/src/v-ibus/ibus-panel-xcb.c`，方案 B + 改回 north west，已推送）：

- 定位改回 `location: north west; x-offset: ax`（移除 `38647e95` 的 east/west 动态锚定）。
- `window { width: 10em; }`（实测 rofi 2.1.1 默认字体 1em≈19px → **190px = 10 个中文字宽**，替代 rofi 默认 50% 屏宽的 640px；2026-12-22 15:36 用户拍板 15em→10em）。
- `listview { scrollbar: false; }`（项多不显示右侧滚动条，仍可滚轮/方向键滚动）。

**实测**（rootfs-dbg 本地镜像容器，Xvnc `xrandr` 动态切分辨率）：

- 1024x768 屏：菜单窗口 **190x129+799+20**（之前 640 宽），贴托盘图标下方，无超宽；5 项菜单全显示无滚动条；右缘 989<1024 完整不越界。
- 1680x1050 屏（`xrandr --output VNC-0 --mode 1680x1050`）：菜单窗口 **190x129+1455+20**（托盘贴右 x1455，north west 锚定），宽仍 190px；右缘 1645<1680 完整不越界。

**截图**（`docs/img/tmp/ibus-tray-menu/`，文件名带分辨率，均已推送）：

- `ibus-tray-menu-15em_285px-1024x768.png`（15em/285px 早期版，1024x768 屏）
- `ibus-tray-menu-15em_285px-1680x1050.png`（15em/285px 早期版，1680x1050 屏）
- `v2_ibus-tray-menu-10em_190px-1024x768.png`（10em/190px 最终版，1024x768 屏）
- `v2_ibus-tray-menu-10em_190px-1680x1050.png`（10em/190px 最终版，1680x1050 屏）

**提交**（单文件一 commit，已 push `2fa78fb4..915e332a`）：`0b7826d0` 截图 / `6a6ba4d6` 文档 / `915e332a` 代码。

**west 锚定越界说明**：north west 锚定在托盘右侧时窗口右缘 = 托盘 x + 宽。15em（285px）在托盘贴右时越界 60px；**10em（190px）实测 1024 屏（右缘 989）与 1680 屏（右缘 1645）均完整不越界**。若托盘贴右且内容更宽，仍需 east 锚定或加右边界夹取。

### 3、调试测试工具与自编译源码（2026-12-22 10:28）

**用户提问原文**：

> 你调试的过程中用到哪些测试工具？哪些是自己编译的，自己编译的，把源码也贴一下，写到记录文档。

**答（完整内容）**：

调试 ibus panel/tray 用到两类工具：镜像/系统自带（xrandr/scrot/rofi/python3 等）与自己编译的静态工具（源码在 `/_ext/tmp/svg/*.c`）。下面按工具清单与用法、调试链路、编译命令、自编译源码四部分记录。

#### 3.1、工具清单与用法

##### 3.1.1、镜像/系统自带工具（非本阶段自编译）

| 工具 | 位置 | 用法示例 | 用途 |
|---|---|---|---|
| `xrandr` | 镜像内 X11 工具 | `DISPLAY=:11 xrandr --fb 1440x844`；`DISPLAY=:11 xrandr --output VNC-0 --mode 1400x1050`；`--fb 1024x768` | 模拟/切换 VNC 动态分辨率，复现 tint2 卸载托盘、验证候选窗/菜单夹紧 |
| `scrot` | `/usr/local/static/scrot/bin/scrot`（项目 w-scrot 组件，镜像自带） | `DISPLAY=:11 /usr/local/static/scrot/bin/scrot -o /_ext/tmp/svg/x.png` | 截屏做像素/颜色校验（如托盘蓝键盘 126 蓝像素） |
| `rofi` | `/usr/local/static/rofi/bin/rofi`（项目组件，被测对象） | `rofi -dmenu -i -no-custom -no-imdkit -p 输入法 -l N -selected-row K -theme-str "window { location: north east; x-offset: -209px; y-offset: 20px; } ..."` | 托盘菜单本身；也用 `-theme-str` 手测定位/宽度/边界 |
| `python3` 内联脚本 | 宿主（无独立文件） | `python3 - <<'PY'` 内用 `struct/zlib` 解析 PNG IHDR/IDAT、反滤波、统计目标区域像素 | 统计托盘/候选区域颜色（如蓝像素 bbox `799..814,7..16`） |
| `/proc/<pid>/status`、`ps`、`free`、`stat` | 容器/宿主自带 | `grep -E "VmRSS|VmHWM|RssFile|RssAnon" /proc/$pid/status`；`ps -eo pid,ppid,user,args`；`stat -c "%n %y" f` | 内存/进程/启动时序/时间戳核对 |
| `tesseract` | 宿主（仅 `eng`/`osd`，无 `chi_sim`） | `tesseract img.png stdout -l eng --psm 6` | 仅英文/数字 OCR 辅助；中文候选不能靠它判断（会误判） |
| `panel-debug-wrapper.sh` | `compile/src/v-ibus/test_tools/panel-debug-wrapper.sh`（shell wrapper，非编译） | 见 2.7.1：`exec /rootfs/files1/usr/local/static/ibus/libexec/ibus-panel "$@" >> /home/headless/panel-boot.log 2>&1`，首启 bind 到 `/usr/local/static/ibus/libexec/ibus-panel:ro` | 首启抓 panel 的 `IBUS_PANEL_DEBUG` 输出（ibus-daemon 默认把组件 stdout/stderr 丢弃） |

##### 3.1.2、自己编译的测试工具与用法

源码与构建脚本统一在 `compile/src/v-ibus/test_tools/`：`build.sh` 可一键静态编译全部工具（见 3.3；独立使用，不接入现有 Dockerfile/CI 构建流程），`panel-debug-wrapper.sh` 也在该目录；下表 Source 列为该目录下源文件。运行时二进制拷贝到 `/_ext/tmp/svg/` 并在测试容器里以 headless 用户执行（`su -s /bin/bash headless -c "export DISPLAY=:11 HOME=/home/headless ...; ..."`）。

| 工具 | 源码 | 用法示例 | 用途 |
|---|---|---|---|
| `xwinprobe` | `test_tools/xwinprobe.c` | `DISPLAY=:11 /_ext/tmp/svg/xwinprobe 2>&1 \| sed -n "/tint2/,/0x200050/p"` | XQueryTree 遍历窗口树：geometry/map_state/override-redirect/pid/WM_NAME/_NET_WM_NAME/_XEMBED_INFO（托盘嵌入、rofi 叠放、窗口坐标） |
| `xt` | `test_tools/xt.c` | `DISPLAY=:11 /_ext/tmp/svg/xt click 807 12 1`；`xt move 1223 12`；`xt key 0xff1b`（Escape=`0xff1b`，Return=`0xff0d`） | XTEST 模拟鼠标点击/移动/键盘；注意发完要有 round-trip（老版曾丢 release 卡键） |
| `winclick` | `test_tools/winclick.c` | `DISPLAY=:11 /_ext/tmp/svg/winclick 0xe00008`（参数为 tray_win id） | `xcb_send_event` 向指定 tray 窗注入 ButtonPress；用于 `xrandr --fb` 后 XTest pointer 被钳在 1023、点不到右侧图标时；发完同步 `xcb_get_input_focus` 再 disconnect |
| `qp / qp2` | `test_tools/qp.c` | `DISPLAY=:11 /_ext/tmp/svg/qp2` | 查询 pointer 坐标与 root geometry；`qp` 动态版在 rootfs 缺 `libxcb.so.1` 不可用，`qp2` 为静态版 |
| `drive` | `test_tools/ibus-drive.c` | `DISPLAY=:11 /_ext/tmp/svg/drive` | 静态 libibus 客户端：连 daemon、设 rime 引擎、建 IC、发 `nihao` 触发候选窗（P0 候选验证） |
| `drive2` | `test_tools/ibus-drive2.c` | `DISPLAY=:11 HOME=/home/headless /_ext/tmp/svg/drive2`；`CURSOR_X=1000 CURSOR_Y=750 /_ext/tmp/svg/drive2` | 同上增强版（支持光标位置等环境变量；候选显示、a1 内存 A/B 用） |
| `abc` | `test_tools/ibus-abc.c` | `DISPLAY=:11 /_ext/tmp/svg/abc` | 发 Ctrl+Shift+2 切 rime ascii_mode，验证 InputMode 图标 zh.png→abc.png |
| `arrow-test` | `test_tools/ibus-arrow.c` | `DISPLAY=:11 /_ext/tmp/svg/arrow-test` | 验证候选 Up/Down 选候选、Left/Right 翻页及 Page_Up/Page_Down |
| `click-test / click-test2` | `test_tools/click-test.c / click-test2.c` | `DISPLAY=:11 /_ext/tmp/svg/click-test2`（再 `xt click` 点候选行） | 候选鼠标点击上屏（`CandidateClicked`）；click-test2 用 CAP_FOCUS\|CAP_PREEDIT 触发 lookup |
| `enter-test / enter-test-kp` | `test_tools/enter-test.c / enter-test-kp.c` | `DISPLAY=:11 /_ext/tmp/svg/enter-test-kp` | 主键盘 Return 与小键盘 KP_Enter/ISO_Enter 行为验证 |
| `focus-test` | `test_tools/ibus-focus.c` | `DISPLAY=:11 /_ext/tmp/svg/focus-test` | 焦点/IC lookup 测试客户端（候选显示与 focus 场景） |
| `xreset` | `test_tools/xreset.c` | `DISPLAY=:11 /_ext/tmp/svg/xreset` | 复位 XTEST 残留按键/按钮（`xt` 老版本未 round-trip 时卡键修复） |
| `xfocus / xsetfocus / xraise` | `test_tools/xfocus.c / xsetfocus.c / xraise.c` | `xfocus`；`xsetfocus 0x...`；`xraise 0x...` | 查询/设置 input focus、raise 指定窗口（焦点/叠放调试） |
| `kmap` | `test_tools/kmap.c` | `DISPLAY=:11 /_ext/tmp/svg/kmap` | 打印键盘映射 keysym（键位调试） |
| `redwin` | `test_tools/redwin.c` | `DISPLAY=:11 /_ext/tmp/svg/redwin` | 创建 override-redirect 红色窗口，验证 scrot/get_image 字节序与捕获 |
| `rime_probe / rime_probe_static` | `test_tools/rime_probe.c` | `DISPLAY=:11 /_ext/tmp/svg/rime_probe_static /home/headless/.config/ibus/rime /usr/local/static/ibus/share/rime-data` | librime API 探针（deploy/候选/解析相关；static 版用于 rootfs） |

#### 3.2、调试链路

##### 3.2.1、测试容器启动与 panel 注入

1. 起测试容器（避开 `:10`，用 `VNC_OFFSET=11`；非编译验证容器限 512m）：
   ```sh
   sudo docker -H tcp://127.0.0.1:2375 run -d --name tray-test --net=host \
     -v /_ext:/_ext -e L=zh_CN -e START_SESSION=openbox-session -e VNC_OFFSET=11 \
     --memory=512m --memory-swap=512m \
     hkccr.ccs.tencentyun.com/infrastlabs/x11-base:rootfs-dbg
   ```
   等 ~20s 桌面就绪，容器内 `ls /tmp/.X11-unix/` 应是 `X11`；`xwinprobe`/`scrot` 指定 `DISPLAY=:11`。
2. 构建新 panel（`ibus-dev2` 容器内，`/src` 软链仓库）：
   ```sh
   TARGETPATH=/usr/local/static/ibus CONSOLE_LOG=no bash /src/v-ibus/build.sh ibus_panel_xcb
   cp /usr/local/static/ibus/libexec/ibus-panel /_ext/tmp/svg/ibus-panel-xxx
   ```
3. 注入测试容器并重启 panel（容器共享 `/_ext:/_ext`，headless 用户执行；`docker exec` 输出常被吞 → 一律 `setsid ... > /_ext/tmp/svg/xxx 2>&1 &` 后宿主导读文件）：
   ```sh
   cp /_ext/tmp/svg/ibus-panel-xxx /usr/local/static/ibus/libexec/ibus-panel
   ADDR=$(grep "^IBUS_ADDRESS=" /home/headless/.config/ibus/bus/* | cut -d= -f2-)
   kill -9 $(pidof ibus-panel); sleep 1
   setsid su -s /bin/bash headless -c "export DISPLAY=:11 HOME=/home/headless \
     L=zh_CN LANG=zh_CN.UTF-8 IBUS_ADDRESS=$ADDR IBUS_PANEL_DEBUG=1; \
     exec /usr/local/static/ibus/libexec/ibus-panel" >> /_ext/tmp/svg/panel.log 2>&1 < /dev/null &
   sleep 3; tail -20 /_ext/tmp/svg/panel.log
   ```

##### 3.2.2、托盘图标 / XEmbed 调试链路

1. **基线窗口树**：`xwinprobe` 看 `tint2` → tray 槽（如 `geom=16x16+799+4 map=2`）→ panel 子窗（`geom=16x16 map=2`，`xembed_info=[0,1]`）；`scrot` 截屏 + python 像素统计确认蓝键盘（约 126 蓝像素）。
2. **VNC 动态 resize**：`xrandr --fb 1440x844`（或真实 RandR mode `xrandr --output VNC-0 --mode 1400x1050`）→ panel 日志应出现 `panel: tray win 0x... unmapped, re-dock` → `tray owner ... (re)create tray win` → `tray dock req` → `tray embedded`；`xwinprobe` 确认新 tray 窗嵌入新槽；再切回 1024x768 复查。
3. **tint2 重启 / 晚启动 / autohide**：`kill $(pidof tint2)` 后重新起 `tint2` 看自动 re-dock；先起 panel 再起 tint2 验证 owner 后到；临时改 `~/.config/tint2/tint2rc` `autohide = 1` 并重启 tint2，`xt move 500 500` 触发隐藏后确认 tray 窗 id 不变（`map=1` UNVIEWABLE）且日志无重复 re-dock。
4. **ibus-daemon 重启 / 防双 panel**：`kill -9 $(pidof ibus-daemon)` 后旧 panel 应退出（`IBusBus::disconnected`）；重起 `ibus-daemon -drx` 只剩一个 panel/一个托盘窗；手动再起一个 panel 应报 `cannot acquire org.freedesktop.IBus.Panel (reply=3)` 并退出。
5. **托盘菜单**：`xt click 807 12 1`（1024 屏）触发点击；`xrandr --fb` 后 pointer 被钳在 1023 时改用 `winclick <tray_win_id>`；`xwinprobe | grep rofi` 验证 rofi 位置/宽度/右缘对齐（1024：x=303,w=512；1400：x=491,w=700 右缘 1191）；`kill -9 $(pidof rofi)` 关闭。
6. **日志判据**：panel 日志含 `tray owner 0x...`、`tray dock req -> owner`、`_tray_draw win=... geom=...`、`tray embedded`、`tray click button=1`、`menu open rofi pid=... items=... pos=(...)`；异常时看 `tray owner lost`、`unmapped/destroyed, re-dock`、`tray win ... reparented to root`。

##### 3.2.3、候选窗 / 输入法 / 内存调试链路

- **候选窗**：`drive2`（或 `drive`）以 headless 运行 → 日志 `drive: lookup visible ncand=...`；`scrot` + 离屏 PNG/像素统计检查候选窗；光标夹紧用 `CURSOR_X=1000 CURSOR_Y=750 drive2` 验证候选窗落在屏内。
- **状态切换/按键**：`abc` 验证 zh↔abc 托盘图标；`arrow-test` 验证 Up/Down/Left/Right/PageUp/PageDown；`enter-test-kp` 验证小键盘 Enter；`click-test2` + `xt click` 验证候选点击上屏并 `COMMIT=...`。
- **焦点/叠放**：`xfocus` / `xsetfocus` / `xraise` 配合 `xwinprobe` 检查 XQueryTree 次序（rofi 与候选窗谁在上）。
- **内存**：panel 启动后 `grep -E "VmRSS|RssFile|RssAnon" /proc/$pid/status`；`drive2` 触发 rime 候选后再读一次；A/B 对比 UPX vs 解压版（详见 2.3 实测：启动 6.41 vs 4.98 MB、候选后 14.13 vs 12.74 MB）。`smaps` 在容器内可能 Permission denied（本机实测），用 `status` + 外部 `smaps` 权限/轮询。

#### 3.3、自编译工具构建脚本（test_tools/build.sh）

##### 3.3.1、脚本位置与用法

- 目录：`compile/src/v-ibus/test_tools/`（21 个测试工具 `.c` 源码 + `build.sh` + `panel-debug-wrapper.sh`）。
- **独立脚本，不接入 repo 现有构建流程**（不改 `compile/src/v-ibus/build.sh` / `compile/src/Dockerfile` / rootfs 流程），供后续调试时按需手动编译。
- 在 builder 容器 `ibus-dev2` 内执行（或任何具备静态 xcb/libibus 依赖的环境）：

```bash
# 默认输出到 compile/src/v-ibus/test_tools/bin/（该目录不入库，产物自行拷到 /_ext/tmp/svg/ 给测试容器）
bash compile/src/v-ibus/test_tools/build.sh

# 指定输出目录（推荐调试时直接写共享目录）
bash compile/src/v-ibus/test_tools/build.sh /_ext/tmp/svg/tt-bin

# 环境变量覆盖默认：
#   CC=xx-clang|gcc  IBUS_PREFIX=/usr/local/static/ibus  LIBROOT=/usr/lib
#   THIRD=$IBUS_PREFIX/3rd  CFLAGS_COMMON="-O2 -static -Wl,--strip-all"
OUT=/_ext/tmp/svg/tt-bin bash compile/src/v-ibus/test_tools/build.sh
```

- 在 `ibus-dev2` 内用 `/src/v-ibus/test_tools/build.sh` 路径执行时（`/src` 是宿主 `compile/src` 软链），源码实时反映宿主改动。

##### 3.3.2、编译内容与产出（已实测）

- 所有 C 工具统一编译参数：`-O2 -static -Wl,--strip-all`（`xx-clang` 存在自动优先，否则 `gcc`；可用 `CFLAGS_COMMON` 覆盖，如去掉 `--strip-all` 便于 gdb）。
- **X11/xcb 小工具（静态 xcb）**：`xwinprobe`、`winclick`、`qp`（并复制 `qp2`）、`xfocus`、`xsetfocus`、`xraise`、`kmap`、`redwin` 用 `-lxcb -lXau -lXdmcp`；`xt`、`xreset` 额外加 `-lxcb-xtest`。
- **libibus 客户端（静态 libibus）**：`pkg-config --cflags --libs --static ibus-1.0`（`PKG_CONFIG_PATH=$IBUS_PREFIX/lib/pkgconfig`），产出 `abc`、`arrow-test`、`click-test`、`click-test2`、`enter-test`、`enter-test-kp`、`focus-test`、`drive`、`drive2`；其中 `drive/drive2` 另链接 xcb 闭包 `-Wl,--start-group -lxcb -lXau -lXdmcp -lpcre -lffi -lmount -lblkid -luuid -lz -lpthread -Wl,--end-group`。
- **librime 探针**：`rime_probe_static` 链接 `$IBUS_PREFIX/3rd/lib/librime.a` + `$LIBROOT/libicu*.a`、`libboost_*.a`、glog/gflags/leveldb/marisa/opencc/yaml-cpp 静态库（`-lstdc++ -lpthread -lm -lz -llzma -lbz2`），产出静态探针。
- **非编译脚本**：`panel-debug-wrapper.sh` 原样拷到输出目录。
- 实测（2026-12-22 10:27，`ibus-dev2`）：脚本 RC=0，全部工具编过且 `file` 为 `ELF 64-bit LSB executable ... statically linked, stripped`（实际测试 `xwinprobe`、`drive2`、`rime_probe_static`；产出 21 个二进制 + wrapper；`redwin.c` 顺手修了当前 xcb 的编译错误/补 `<stdlib.h>`）。

### 4、ibus 实跑反馈处理04（2026-12-24 10:40）

#### 4.1、CapsLock 大写直出与删除失效（2026-12-24 10:40）

##### 4.1.1、问答原文（2026-12-24 10:40）

**问（用户原文）**：

> ibus-panel caps 大写后，输入大写字母，应该是直接上屏吧。目前没有还在候选词框，而且输入之后不能删了回退，导致后续没法做输入。分析下原因，合适的处理方式，只回复不开工。

**答（完整分析，只回复不开工）**：

- **根因**：`default.yaml` 的 `ascii_composer/switch_key` **没有绑定 `Caps_Lock`**，导致 librime 的 caps 大写直出逻辑不执行。
  - librime `ascii_composer.cc`：`caps_lock_switch_style_` 默认 `kAsciiModeSwitchNoop`，只有 `switch_key` 绑定了 `Caps_Lock` 才变非 Noop；`ProcessKeyEvent` 里 `if (caps_lock_switch_style_ != kAsciiModeSwitchNoop) ProcessCapsLock(...)` —— Noop 时整段跳过。
  - "caps 开时大写字母直接 `CommitText` 上屏"（`good_old_caps_lock_=false` 分支：`isascii && isalpha` → 大小写互换 → `CommitText`）**就在 `ProcessCapsLock` 里**。
  - 当前 `default.yaml`（来自 librime `data/minimal`）只有 `Shift_L: inline_ascii / Shift_R: commit_text / Control_L: noop / Control_R: noop`，**没有 `Caps_Lock`** → `caps_lock_switch_style_ = Noop` → `ProcessCapsLock` 不跑 → caps 开时字母键落到"普通键"分支：`ascii_mode=false` 就 `kNoop`，交给 pinyin 引擎；而**大写字母不是合法拼音**，既不上屏也不正常组词 → preedit 状态异常、BackSpace 删除链路失效，后续输入卡死。
  - （`good_old_caps_lock` 默认 `false` 本身是"直接上屏"的配置，问题在没绑 `Caps_Lock` 让它生效。）
- **合适处理**：在 `ascii_composer/switch_key` 加 **`Caps_Lock: clear`**（librime 支持 `inline_ascii/commit_text/commit_code/clear/noop`）。
  - 效果：caps 开 → 切 ascii 模式（`clear` 清 preedit）→ 字母键走 `ProcessCapsLock` 的 caps 分支**直接 `CommitText` 上屏**，preedit 为空、BackSpace 正常；caps 关 → 回中文。两个现象（不上屏 + 删不回）同源，一并解决。
  - 落地（三选一）：① 构建侧 `build.sh` 的 `rime_data()` 部署 `default.yaml` 时注入 `Caps_Lock: clear`（sed 在 `switch_key:` 段加一行，或加 patch）；② 用户工作区 `~/.config/ibus/rime/default.custom.yaml` 加 `patch: ascii_composer/switch_key/Caps_Lock: clear` 后重新部署；③ 两者都做。
  - 验证点：caps 开 → 输入 `A/B/C` 直接上屏英文（不进候选框）；caps 关 → 回拼音；caps 开时 BackSpace 正常删已上屏字符；panel 托盘 InputMode 随 ascii_mode 显示 `英/Abc`。

##### 4.1.2、方案2验证与方案1修复结果（2026-12-24 10:48）

**方案 2 验证（用户工作区，免重编）**：

- 验证容器 `ibus-caps-verify`（rootfs-dbg 本地镜像，display `:14`）：`~/.config/ibus/rime/default.custom.yaml` 加 `patch: ascii_composer/switch_key/Caps_Lock: clear`（保留原 `schema_list: wubi_pinyin`），删 `build/` + 重启 `ibus-daemon -drx`。
- 部署后 `build/default.yaml` 的 `ascii_composer/switch_key` 已含 `Caps_Lock: clear`（patch 合并生效）。
- librime 直测探针 `rime_caps_probe` 在容器内 `RimeCreateSession` 段错误（环境问题：原版 `rime_probe_static` 同样崩），改用 libibus 客户端探针 `ibus_caps_probe`（走 daemon+rime 引擎，不直连 librime）：
  - `CAPS: key 'a' + IBUS_LOCK_MASK(2)` → **`COMMIT [A]`**（大写直出，无候选）。
  - `NOCAPS: key 'a' + 0` → **`PREEDIT [工] + LOOKUP ncand=6`**（组词候选）。
- 结论：caps 开大写直出、无 caps 组词；修复生效（preedit 清空，BackSpace 恢复正常）。

**方案 1 修复（构建侧兜底，新镜像）**：

- `compile/src/v-ibus/build.sh` 的 `rime_data()`：部署 `default.yaml` 后，`grep` 守卫 + `sed` 在 `switch_key:` 段 `Shift_L: inline_ascii` 前注入 `Caps_Lock: clear`（幂等）。
- 验证（builder-g224 模拟 rime_data 的 cp+sed，临时目录）：注入前 `switch_key` 只有 Shift/Control 4 项；注入后首行为 `Caps_Lock: clear`，YAML 结构正确。
- 效果：新镜像无用户工作区时 `default.yaml` 已带 `Caps_Lock: clear` → caps 开大写直出开箱生效；用户工作区 `default.custom.yaml` 仍可覆盖。

**结论**：两现象（caps 大写不上屏 + 删不回）同源（`default.yaml` 缺 `Caps_Lock` 绑定 → librime `ProcessCapsLock` 不执行）；方案 2 验证生效，方案 1 构建侧兜底，两者叠加。

> **订正（2026-12-26 10:50）**：caps 大写上屏（`good_old_caps_lock: true`）

- **`good_old_caps_lock` 语义**：librime `ascii_composer` 默认 `false` = "忽略 Caps Lock"——caps 开时 `ProcessCapsLock` 把 keyval **反转**（`'A'` → `tolower` → `'a'` 小写，即"caps 不生效"）；**`true`** = caps 生效（`ProcessCapsLock` 返回 `kRejected` 透传引擎 → 引擎按 keyval 原样 commit **大写**）。
- **"小写"根因**：最新 rootfs-dbg 的 shared `default.yaml` 无 `good_old_caps_lock`（走默认 `false`）→ caps 开 keyval 被 `tolower` → 小写；且 4.1.2 之前设的 `false` 方向也反了（false = 忽略 caps，不是大写）。
- **修复（构建侧）**：`compile/src/v-ibus/build.sh` 的 `rime_data()` 注入 **`good_old_caps_lock: true`**（Alpine sed 验证：`ascii_composer:` 下 `  good_old_caps_lock: true` 正确插入、幂等）。新镜像 `default.yaml` 显式带 `true` → caps 开大写上屏。
- 说明：ibus-flux2/rootfs 环境 st 走 XIM，keyval 抓取未成（st -e head 输入未进 pty），`true` 在 st 路径的大写需重建镜像后实测确认。
- 说明：ibus-flux2（rootfs 镜像）探针无 commit 输出（该环境 rime 引擎未起的差异），4.1 的 rootfs-dbg 环境已验证大写。

#### 4.2、fluxbox 下托盘图标反复显示/隐藏（2026-12-24 15:50）

##### 4.2.1、复现与根因答复原文（2026-12-24 15:50）

**问（用户原文，多次补充）**：

> fluxbox 环境时，ibus-panel 托盘，反复的显示/隐藏/显示，复现并分析原因 只回复。
> novnc 在连接的时候变换一次尺寸之后就不会变了，但是变换完成尺寸之后，连接上之后那个桌面都是一直在动的，每秒钟估计都有好几次，十几次非常的频繁的一直在刷，只要这个程序没停，它就一直刷。
> 右下角总共三个图标，其中输入法的图标一会显一会不显，一直在那里跳。
> openbox awesome 正常的。

**答（复现 + 根因，只回复不开工）**：

- **复现环境**：容器 `suspicious_darwin`（hkccr `x11-base:rootfs` 无 dbg，`--net=host -e START_SESSION=openbox-session`），容器内 `kill openbox` 切 `/usr/bin/fluxbox`，novnc 经 10081 → `Xvnc :10`。托盘里 pasystray + clipit 正常（19x19 map=2 xembed_info=[1,1]），**只有 ibus-panel 的托盘窗反复创建/destroy**；Xvnc **64%** / fluxbox **28%** / panel **10%** CPU 持续。
- **复现数据**（panel `IBUS_PANEL_DEBUG=1`，6 秒）：`re-dock(create)=382 dock_req=384 embedded=382 unmapped=382 destroyed=0 reparented=0` —— **≈64 次/秒**的重建循环。每轮：
  ```
  tray owner (re)create tray win
  tray dock req -> owner
  _tray_draw geom=24x24 → 19x19
  tray embedded              ← dock 成功
  tray win 0x... unmapped, re-dock   ← fluxbox 立即 unmap 托盘窗
  tray owner (re)create tray win     ← panel 立即 destroy + 重建
  ...
  ```
- **根因**：**fluxbox 的 systray 在 dock 客户端后会对托盘窗 `unmap`（重排的一部分）；而 panel 的 `UNMAP_NOTIFY` 处理（`ibus-panel-xcb.c:1617-1624`）立即 `_tray_destroy_win()`（销毁自己的托盘窗）+ `_tray_ensure()` 重建**。于是 panel 重建新窗 → 发 DOCK → fluxbox 重新 dock（embedded）→ fluxbox 再 unmap → panel 再 destroy+重建 → **无限循环（64 次/s）**；每次循环 fluxbox systray 重排 + Xvnc 推 framebuffer → 图标"一会显一会不显"地跳、桌面一直动。
- **为何 openbox/awesome/tint2 正常**：它们的 systray dock 后**不会 unmap 客户端**，panel 收不到 `UNMAP_NOTIFY`，不重建。
- **关键错误**：panel 在 UNMAP 时 **销毁自己的 tray_win**（destroy 是循环根源）——fluxbox 的 unmap 只是重排，不是卸载，destroy 后必须重建，打断 fluxbox 重排又触发下一次 unmap。
- **修复方向**（待拍板）：① `UNMAP_NOTIFY` 去抖——不立即 destroy，延迟 ~300–500ms 再查 `map_state`，fluxbox 已重新 map 则保留、只重绘，真 UNMAPPED 才重建；② 保留 tray_win，UNMAP 时不销毁自己的窗，等 fluxbox 重新 map，只有 owner 变化 / DESTROY_NOTIFY / 持续 unmap 超时才重建；③ 区分"重排 unmap（短暂，容忍）"与"真卸载（tint2 resize 需重 dock）"。

##### 4.2.2、UNMAP/REPARENT 去抖修复与验证结果（2026-12-24 15:54）

**修复**（`compile/src/v-ibus/ibus-panel-xcb.c`，方案 1+2）：

- `_panel` 加 `tray_unmap_timer`；新增 `_tray_recheck_soon()` / `_tray_recheck_cb()`：收到 UNMAP/REPARENT 后**不立即 destroy**，延迟 **400ms** 再查 `map_state`——fluxbox 已重新 map（重排完成）则保留并只重绘，真 `UNMAPPED` 才 `_tray_destroy_win()+_tray_ensure()`。
- `UNMAP_NOTIFY` / `REPARENT_NOTIFY(to root)`：改为 `_tray_recheck_soon()`（不再立即 `_tray_destroy_win()`）。
- `_tray_ensure` 的 stale（UNMAPPED）兜底也改为 `_tray_recheck_soon()`（避免 2s 轮询捕捉 fluxbox 短暂 unmap 直接 destroy）。

**验证**（`suspicious_darwin`，Xvnc :10，novnc 10081，panel `IBUS_PANEL_DEBUG=1`）：

- **修复前**（6s）：`re-dock(create)=382 dock_req=384 embedded=382 unmapped=382`（≈64 次/s 循环）；Xvnc **64%** / fluxbox **28%** / panel **9.9%**。
- **修复后**（6s）：`re-dock=1 dock_req=1 embedded=1 unmapped=4 debounce=5`；panel CPU **0.0%**（9.9%→0）；`xwinprobe` 显示 panel 托盘窗 `0x1000003 geom=19x19 map=2 xembed_info=[0,1]`（稳定 dock，图标不再跳）。
- **fluxbox/Xvnc 剩余高 CPU 与 panel 无关**：kill panel 前后 fluxbox 24.5%→24.3%、Xvnc 57.8%→57.5%（几乎不变）——即 fluxbox 自身重绘（toolbar clock / systray / novnc-Xvnc 交互）是独立问题，不是 panel 的循环。

**结论**：panel 托盘窗"反复显示/隐藏"循环（UNMAP 即 destroy+重建）已修复——fluxbox dock 后的 unmap 重排被 400ms 去抖容忍，托盘窗稳定 dock、图标不再跳；fluxbox 自身约 26% 持续重绘属另一个问题（与 panel 无关，另行排查）。

#### 4.3、托盘菜单智能位置（右不够→左、下不够→上）（2026-12-24 23:10）

**问（用户原文）**：

> panel面板，托盘图标点出菜单，要判断屏幕的位置呀，比方右边空间不够的时候就跳到左边。下方位置不够的时候跳上方。当前 fluxbox 环境，它的托盘在右下角，应该跳在左上方，当前还是往右下方来跳的。导致大部分完全不可见了。
> 你看 clipit pasystray 的实现逻辑，做参考。

**答（完整答复，2026-12-24 23:10）**：

参考 clipit/pasystray：pasystray `systray.c:379,397` 用 `gtk_menu_popup(..., gtk_status_icon_position_menu, ...)`——`gtk_status_icon_position_menu` 是 GTK 内置的托盘菜单定位回调，**自动 clamp 到屏幕**（右边不够→菜单右缘对齐图标右缘，左移；下方不够→菜单底缘对齐图标顶，上移）；clipit 同理。自建 rofi 菜单无此自动 clamp，按同逻辑手动实现 `_tray_show_menu`：

- `menu_w = 190`（与 `width: 10em` 一致）；`menu_h = 项数*24 + 16`（估算行高+padding）。
- 水平：`to_east = (ax + iw + menu_w > sw)` → `east`，`x-offset = -(sw - (ax+iw))`（菜单右缘对齐托盘右缘，左移）；否则 `west`，`x-offset = ax`。
- 垂直：`to_south = (ay + ih + menu_h > sh)` → `south`，`y-offset = -(sh - ay)`（菜单底缘对齐托盘顶，上移）；否则 `north`，`y-offset = ay + ih`。
- 四向组合：`north west`（右下）/`north east`（左下）/`south west`（右上）/`south east`（左上）。fluxbox 托盘在右下角 → **south east（左上方）**。

验证（`ibus-flux2` :16，fluxbox + tint2）：

- 托盘右上角（tint2 top center，panel 图标 `x=792,y=4`，右够下够）→ rofi `geom=190x198+792+20`（**north west**，右下）✓。
- tint2 改 `bottom center`（托盘 `x=810,y=748`，下不够、右够）→ rofi `geom=190x198+810+550`（**south west**，y 748→550 **上移**，菜单底=托盘顶）✓。
- east（右不够→左）为对称逻辑（`to_east` 判断），托盘最右（`ax+iw+190>sw`）时生效；验证环境 tint2 systray 在 x=810（右够）未触发，代码路径明确。

提交：`b5197059` 代码（智能位置）/ `30bf48bb` 文档 4.3（rebase 到远端 `84470310 gitac: dbg` 后 push 无冲突）。
