# selected-app-modifyB：pcmanfm OpenWith 从 menu-cache 换 GAppInfo（5.3.6 细化评估）

> 承接 `docs/2026/11170850-selected-app-use.md` 5.3.5/5.3.6——pcmanfm 的 menu-cached（menu-cache daemon）依赖能否去除。
> 本文档（2026-12-08）：**1.1 = 历史回顾**（5.3.5/5.3.6 既有提法回顾：合并进主程序 / 换 GAppInfo，均未实施）；**1.2 = 5.3.6 细化**（现状源码实查 + 收益 + 影响/缺陷 + 改动量评析）。
> 来源：`docs/2026/11170850-selected-app-use.md` 5.3.5/5.3.6。

## 目录

- 一、pcmanfm 功能优化/借鉴增强（2026-12-08）
  - 1、pcmanfm OpenWith 换 GAppInfo——评估 / 实施 / CI 收口（2026-12-08）
  - 2、thunar 功能借鉴评估——可借鉴到 pcmanfm 的特性清单 + 架构启示（2026-12-11 14:44）
  - 3、bulk-rename 剥离独立程序——复杂度分析与实现方案（2026-12-11 18:30）
  - 4、thunar 图标尺寸 A/B 验证——镜像旧 vs 新（2026-12-12 13:10）

- 二、engrampa-server 去除评估与实施（2026-12-09）
  - 1、engrampa-server 作用 / 交互 / 去除影响评估
  - 2、实施结果——build.sh 不编译不部署 + 编译验证

- 三、arm64 批次构建问题：xfce4/xlunch 静态链接错误 + geany 部署缺数据文件（2026-12-10）
  - 1、arm64 alpine-compile-3-dbg 最新批次报告实查（2026-12-10 19:46）
  - 2、geany 部署缺数据文件——只有二进制 share 全缺（2026-12-10 19:50）
  - 3、fluxbox amd64 静态链接 `jpeg_*` undefined——`-ljpeg` 仅靠 RSVG_LIBS 传递（2026-12-11 14:26）

## 一、pcmanfm 功能优化/借鉴增强（2026-12-08）

### 1、pcmanfm OpenWith 换 GAppInfo——评估 / 实施 / CI 收口（2026-12-08）

#### 1.1、历史回顾——"去除 menu-cached 依赖"的既有提法（承接 11170850 5.3.5/5.3.6，均未实施）

**提法出现在 `docs/2026/11170850-selected-app-use.md`，共两处**（都是 2026-11-23 分析结论，**未实施**）：

**① 5.3.5 问题 3「能否合并进主程序」（L417-429）**：

- **合并思路**：loader 去掉 `fork_server/connect_server`，改进程内先确保缓存存在（过期/缺失时调 menu-cache-gen 或进程内直接生成）→ 读缓存文件。
- **好处**：少一个可执行依赖（`menu-cached`）、无 daemon 部署/静态链负担、单客户端无共享损失。
- **代价**：失去 `.desktop` 新装软件的实时通知（需重启/手动刷新）+ 多进程各自持缓存副本。
- **结论（L429）**："若要根治静态环境背 daemon 包袱，合并是正解，工作量约半天到一天。暂维持现状（daemon 已能正常拉起），待用户拍板是否实施。"

**② 5.3.6 落地建议 ②（L476，thunar 对比节）**：

- thunar 走 **GIO GAppInfo，完全不用 menu-cache**（无 daemon、无二进制缓存、无 lxmenu-data）——表 L455 明确列"外部依赖：**无**（GIO 内置，仅需 `.desktop` 存在）"。
- **落地建议 ②**："若想根治体系负担，可评估把 pcmanfm 的 OpenWith 从 menu-cache 换成 GAppInfo（借鉴 thunar Recommended/Other UI + 弃 daemon，工作量约一天，呼应 5.3.5 的合并分析）。"

**关键区分**：

- **`menu-cached`**（daemon 二进制，`$libexecdir/menu-cached`）= 要"去除"的依赖；**`menu-cache`**（库 `libmenu-cache.a`）仍被 pcmanfm/libfm 链入，去不去看方案（5.3.5 合并 = 仍用库读缓存；5.3.6 换 GAppInfo = 连库都弃）。
- 其余 grep 命中（`11241320` 构建顺序、`11050341`/`11120827` 依赖未就位、`11241240` 手动静态链）都是**构建/依赖**记录，**不是**"去除 menu-cached 依赖"。

**当前状态**：两处都是**待拍板的分析**，从未实施——现有 pcmanfm 仍是 `libfm→menu-cache→静态 menu-cached daemon + lxmenu-data` 方案（5.3.3 已落地并验证不崩）。

#### 1.2、细化——现状源码实查（menu-cache 真实消费点）+ 收益 + 缺陷 + 改动量评析

**① 现状——menu-cache 在 pcmanfm 1.4.0 / libfm 1.4.1 的实际消费点**（builder-g224 源码实查，`/tmp/libfm`）：

| 点 | 位置 | 用途 | 说明 |
|---|---|---|---|
| **A 对话框应用列表** | `fm-app-chooser-dlg.c:335` `data->apps_view = fm_app_menu_view_new()` | OpenWith 对话框"选择应用"**可见列表** = `fm_app_menu_view`（menu-cache 分类树 widget） | **主消费点**；`fm-app-menu-view.c` 412 行，构建分类树（`menu_cache_dir_list_children`/`menu_cache_item_*`） |
| **B 自定义命令去重回退** | `fm-app-chooser-dlg.c:445-484` | 用户输入命令时查是否已知应用——先 `g_app_info_get_all_for_type`（Recommended，已 GAppInfo），**再 `menu_cache_lookup_sync("applications.menu")` + `menu_cache_list_all_apps` 兜底** | 次消费点；`menu_cache_lookup_sync` 即**拉起 menu-cached daemon 的调用** |
| C vfs-menu 模块 | `modules/vfs-menu.c:1094` | 虚拟文件系统菜单 | `-module -shared` 共享模块，**不编进静态 pcmanfm**（不影响） |

**已 GAppInfo、无需改的**（同源码实查）：

- 文件右键 **OpenWith 子菜单** `fm-file-menu.c:340-420`——纯 `g_app_info_get_all_for_type`/`g_app_info_get_name/icon/id` + `gtk_action`，**0 menu-cache**。
- OpenWith 对话框 Recommended 去重 `fm-app-chooser-dlg.c:421-423`——已 `g_app_info_get_all_for_type`。

**最终二进制印证**（`/usr/local/static/pcmanfm/bin/pcmanfm` 14.3M strings）：含 `applications.menu`、`unable to connect to menu-cached.`、`%s/menu-cached-%s`（socket 路径）、`/usr/local/static/pcmanfm/libexec/menu-cache/menu-cached`（静态 daemon 路径）、`failed to find menu-cached`——**menu-cache + daemon fork 代码确在二进制里**，全部来自 A+B 两点。

**② 收益**：

1. **去 menu-cached daemon 依赖**：删 5.3.3 的静态 `menu-cached`（`$TARGETPATH/libexec/menu-cache/`）+ `menu-cache-gen` 静态链 + `failed to find menu-cached` 崩溃风险 + fork/socket 机制（`menu-cache.c:1560` `fork_server`）。
2. **去 lxmenu-data 数据包**：删 5.3.3 的 `data/lxmenu-data.tar.gz`（81KB/37 文件）+ `menu-cache-menudir.patch` + `/etc/xdg/menus` 需求（不再"缺菜单定义→启动崩"类问题，5.3.1 一类根除）。
3. **去 `-lmenu-cache` 链接**（libfm→pcmanfm）：二进制更小、静态依赖闭包更少（menu-cache.a + 其传递库）。
4. **标准 GIO mimeapps.list 默认应用管理**（与 thunar 一致），替代 libfm 自实现；OpenWith 对话框 UI 变 **Recommended/Other 平铺两组**（thunar 式，比分类树更直观——5.3.6 L461 已列为优势）。
5. 单机静态场景下，menu-cache 的"多进程共享缓存 + GFileMonitor 实时通知"价值**用不上**（本镜像唯一客户端 pcmanfm、文件几乎不变）——甩掉的是纯负担。

**③ 影响/缺陷**：

| 缺陷 | 程度 | 说明 |
|---|---|---|
| UI 变化 | 中 | OpenWith 对话框应用列表：menu-cache **分类树** → GAppInfo **Recommended/Other 平铺**（thunar 式）。树形分类丢失；对 OpenWith 场景平铺更直观（可视为改进）。 |
| 实时性 | 低 | menu-cached GFileMonitor 实时通知 `.desktop` 变化；GAppInfo 每次 `g_app_info_get_all` 重扫（对话框重开即新，无跨进程共享）。单机静态场景损失可忽略。 |
| Other 需过滤 | 低 | `g_app_info_get_all()` 返回全部应用（含不支持该 mime），需 `g_app_info_supports_type()` 过滤（thunar 同法）。 |
| 行为差异 | 低 | Other 列表顺序/内容随 GAppInfo（非 menu-cache 顺序）；自定义命令去重从"menu-cache 全量"变"GAppInfo 全量"（行为等价，来源不同）。 |
| 多进程成本 | 忽略 | 各进程各自扫 `.desktop`（无共享缓存），单次成本低。 |

**④ 改动量评析**：

| 改动 | 位置 | 量 |
|---|---|---|
| **核心 A** 对话框应用列表 | `fm-app-chooser-dlg.c:335` 把 `fm_app_menu_view_new()` 换成 GAppInfo 列表；或重写 `fm-app-menu-view.c`（GAppInfo 后端、保留 API） | **~200-300 行**（最大头，widget 重建） |
| **核心 B** 自定义命令去重 | `fm-app-chooser-dlg.c:445-484` menu-cache 块 → `g_app_info_get_all()` + `supports_type` 过滤 | ~40 行替换为 ~15-20 行 |
| 构建拆除 | `v-pcmanfm/build.sh`：去 `menu_cache()` 静态链 `menu-cached`/`menu-cache-gen`、去 lxmenu-data tar 解压、去 `-lmenu-cache`（若 libfm 不再需）；删 `menu-cache-menudir.patch` + `data/lxmenu-data.tar.gz` | ~20-30 行脚本 + 删 2 文件 |
| 可选清理 | `fm-app-menu-view.c` 若已改 GAppInfo 则无 menu-cache；或整体删除 | — |

**⑤ 结论**：核心改动**集中在两个源文件（`fm-app-chooser-dlg.c` + `fm-app-menu-view.c`，约 200-300 行）+ build.sh 依赖拆除**，实际工作量约**半天到一天**（5.3.6 估"约一天"略保守）。风险可控：文件 OpenWith 子菜单/Recommended 已 GAppInfo，只改"Other/全部列表"与"自定义命令去重"两处；收益是彻底甩掉 **menu-cached daemon + menu-cache-gen + lxmenu-data + -lmenu-cache** 四件套。最大头在 A（对话框列表 widget 从 menu-cache 树换 GAppInfo），改前需确认 OpenWith 对话框 UI 变平铺是否可接受（用户拍板）。

#### 1.3、开工前检查——pcmanfm/libfm 的其他二进制依赖（2026-12-08，用户指示开工前先查）

除 menu-cached 外，libfm 运行时还会调以下外部程序/守护（**全部与 OpenWith/menu-cache 正交**，本次改造不碰）：

| 依赖 | 源码位置 | 用途 | 形态 |
|---|---|---|---|
| **dbus-daemon** | `fm-action.c`/`condition.c`/`udisks/*`（GDBus） | 会话总线（启动/动作/卷） | 守护，**必用** |
| **终端程序**（terminals.list：st/xterm/lxterminal…） | `fm-terminal.c`（读 `PACKAGE_DATA_DIR/terminals.list`） | "Open in Terminal" | 外部程序（按需） |
| **归档器**（archivers.list：file-roller/xarchiver/squeeze/**engrampa**/ark） | `fm-archiver.c`（读 `archivers.list`） | 压缩/解压 | 外部程序（按需） |
| **pgrep**（procps） | `condition.c:461` `g_find_program_in_path("pgrep")` | libfm 自定义动作条件 | 外部程序 |
| **gvfs/udisks 守护**（gvfsd / udisksd） | `udisks/g-udisks-*.c`、`fm-file-info.c` 等 | 卷/挂载监视（U盘/驱动） | 守护，**可选** |
| **缩略图器**（thumbnailers） | `fm-thumbnailer.c:275` | 文件缩略图 | 外部程序（可选） |

**要点**：

- **OpenWith 路径（`fm-file-menu.c`）本身不用 dbus/终端/归档器**——它只走 GAppInfo，无需任何 daemon。
- 本次 menu-cache→GAppInfo 改造**只移除 menu-cached 依赖**，上面这些（dbus/终端/归档器/pgrep/gvfs）**一个都不动**。
- 结论：**除了 menu-cached，没有与 OpenWith 直接相关的其他二进制依赖**；其他依赖属"文件管理/打开/压缩"功能，与 OpenWith 菜单改造无关。

#### 1.4、实施结果——干净环境编译验证通过（2026-12-08 05:20）

**2026-12-08 已在干净环境（`alpine-builder-gtk224-3` 新起容器 `builder-pcmanfm-verify`）编译验证通过**，流程 = 实际 build.sh（`fk-libfm` 1.4.1 + `fk-pcmanfm` 1.4.0），非手工步骤。

**编译流程（build.sh `libfm` + `pcmanfm` 全跑通）**：

```sh
# 容器内 /src 软链 → 宿主 compile/src（实时）
# 1. libfm：克隆 fk-libfm 1.4.1 → 4 patch（quickexec/hide-cdrom/gappinfo/stub）→ bash autogen.sh
#    → ./configure --disable-shared --enable-static --prefix=$TARGETPATH
#    → sed 删 config.h ENABLE_MENU_CACHE + 清 Makefile MENU_CACHE_CFLAGS
#    → make -k bin_PROGRAMS=（容忍 libfm-pref-apps 工具失败）
# 2. pcmanfm：克隆 fk-pcmanfm 1.4.0 → 2 patch（staticfix/localedir）→ ./autogen.sh
#    → ./configure --prefix=$TARGETPATH --localedir=$TARGETPATH/share/locale + LIBS
#    → make LDFLAGS="-static -Wl,--strip-all" LIBS="--start-group ... --end-group"
```

**验证结果**：

| 项 | 结果 |
|---|---|
| `build.sh libfm` 完整跑通 | ✅ LIBFM_RC=0，`libfm.a`+`libfm-gtk.a` 均产出 |
| `build.sh pcmanfm` 完整跑通 | ✅ PCMANFM_RC=0，locale 54 语 |
| `xx-verify --static pcmanfm` | ✅ rc=0（真静态，statically linked） |
| 二进制大小 | 14.3 MB（stripped） |
| `nm pcmanfm \| grep -ci menu_cache` | **0**（menu-cache 符号完全消失） |
| `nm libfm.a \| grep -c " U menu_cache_"` | **0**（无未定义 menu_cache 引用） |

**验证结论**：**menu-cache→GAppInfo 改造在干净环境编译通过，产物真静态，menu_cache 全部符号（含 fm-file-info.c 的 `fm_file_info_*_from_menu_cache_item`、`fm_file_action_menu_cache_children`）从最终二进制消失**。

**调试中踩的关键坑（记录备查）**：

1. **`#ifdef ENABLE_MENU_CACHE` 检查"是否定义"而非值**：config.h 里 `#define ENABLE_MENU_CACHE 0` 仍使 `#ifdef` 为真（宏已定义）→ menu_cache 代码仍编入。**正确做法：config.h 里不定义该宏**（`sed -i '/^#define.*ENABLE_MENU_CACHE/d' config.h`），`#ifdef` 为假走 stub。
2. **stub 函数签名不能用 `MenuCacheItem*`**：`#else` 分支 stub 用 `void* item` 参数（menu-cache.h 未 include，类型未定义）。
3. **`g_app_info_supports_type()` 在 glib-2.70 不存在**：Alpine 3.15 glib 2.70 头文件无此函数（编译报 implicit declaration + `-Werror`）→ 用 `_fm_app_info_supports_type()` helper（`g_app_info_get_supported_types()` 遍历比对）。
4. **gappinfo patch 的 fm-app-chooser-dlg.c 多一个 `}`**：Python 替换 menu_cache 块时遗留多余右括号（`extraneous closing brace`）→ 需删掉。
5. **`libfm-gtk.a` 由 `make libfm-gtk.la` 产出**（`EXTRA_LTLIBRARIES`，不在默认 bin_PROGRAMS），`make -k bin_PROGRAMS=` 时不自动产；需完整跑 `make`（不带 bin_PROGRAMS=）或显式 `make libfm-gtk.la`。
6. **pcmanfm 找不到 `libfm/fm-gtk.h`**：libfm 头平铺拷 `libfm-1.0/`，但 pcmanfm `#include <libfm/fm-gtk.h>` 需 `libfm/` 子目录——需把全部 `.h` 拷到 `/usr/local/include/libfm/`。

**提交记录（feat/ai-260925）**：

- `eac2f0a9` build.sh——应用 stub patch + sed 删 ENABLE_MENU_CACHE + 清 Makefile CFLAGS
- `4eaabed8` gappinfo patch（补 helper + 括号修正）+ stub patch 新建

#### 1.5、CI 镜像排查——menu-cached 仍在二进制的根因与修复（2026-12-08 12:30）

改造代码已推送（`9112b1a4`），但 **CI 构建的 rootfs-v3 镜像内 pcmanfm 二进制仍含 menu-cached**。用 UPX 4.0.1 解压后 `strings` 实证：4 处 menu-cached 字符串 + 硬编码 `/usr/local/static/pcmanfm/libexec/menu-cache/menu-cached` 路径。

**① 铁证——镜像内 `.logs/native/` 构建日志**：

| 日志 | 日期 | 内容 |
|---|---|---|
| `oneBuild-pcmanfm.log` | **Dec 7 13:31** | 旧成功构建（含 menu-cached） |
| `oneBuild-menu_cache.log` | **Dec 7 13:30** | 旧 menu_cache 构建（已删的函数） |
| `oneBuild-libfm.log` | **Dec 8 05:29** | 新构建 ✓ |
| `oneBuild-libfm_tools.log` | **Dec 8 05:29** | 新构建 ✓ |
| `doExec/v-pcmanfm/pcmanfm.log` | **Dec 8 05:29** | **PCMANFM build FAILED** |

Dec 8 CI 跑 libfm + libfm_tools 成功，**但 pcmanfm 编译失败**：

```
pcmanfm.c:40:10: fatal error: 'libfm/fm-gtk.h' file not found
>>> [native] PCMANFM build FAILED
```

Dockerfile line 423 `# test -x ... || exit 1` **被注释掉** → 失败被静默吞掉，旧 Dec 7 二进制留在镜像里。`.buildinfo.txt` 只有 `component=libfm_tools`，无 `component=pcmanfm`。

**② 根因**：`libfm()` 函数把头文件平铺拷到 `/usr/local/include/libfm-1.0/`（无 `libfm/` 子目录），但 pcmanfm.c 用 `#include <libfm/fm-gtk.h>`（带 `libfm/` 前缀）。

- `make install` 的 `install-data-local` 只在 `$TARGETPATH/include/` 建 `libfm→libfm-1.0` 软链
- build.sh line 145 的 `sed` 把 `.pc` prefix 从 `$TARGETPATH` 改成 `/usr/local` → Cflags 指向 `/usr/local/include`
- `/usr/local/include/` 下只有 `libfm-1.0/`，**没有 `libfm/`** → `#include <libfm/fm-gtk.h>` 找不到

**③ 踩过的坑**：

| 坑 | 说明 |
|---|---|
| **UPX 压缩导致 strings/nm 全部失效** | 镜像内 pcmanfm 是 UPX 4.0.1 压缩（6.2M），必须先 `upx -d` 解压（Alpine repo 的 upx 3.96 解不了 4.0.1 格式，需用 builder 容器的 upx 4.0.1）才能查 strings/符号 |
| **Docker 层缓存假设** | 最初怀疑"层缓存"导致没重编，实际是编译失败 + 静默吞错 |
| **Dockerfile `test -x` 被注释** | line 423 `# test -x ... || exit 1`——构建失败不中断，旧产物冒充新产物。这是所有"改了代码但镜像里没变"类问题的通用隐患 |

**④ 修复**（`ffb6a2dc`）：

`build.sh` `libfm()` 函数——在头文件平铺拷贝后补建软链：

```bash
# 2026-12-08 补: pcmanfm.c 用 #include <libfm/fm-gtk.h>(带 libfm/ 前缀), 但头文件平铺在 libfm-1.0/。
ln -sf libfm-1.0 ${XX_SYSROOT:-}/usr/local/include/libfm
```

CI x64 + arm64 双架构验证通过。

### 2、thunar 功能借鉴评估——可借鉴到 pcmanfm 的特性清单 + 架构启示（2026-12-11 14:44）

#### 2.1、thunar 可借鉴到 pcmanfm 的功能特性（含表格）

**历史依据**：`docs/2026/11170850-selected-app-use.md` §5.3.6（2026-11-23 已做 thunar/pcmanfm 对比 + "thunar 值得借鉴的功能特性"表）；最近 thunar 部署/数据文件补齐（本章 1.5-1.7）补充了架构启示。

**① 高价值（pcmanfm/libfm 无对应，差异化亮点）**

| 特性 | thunar 实现 | 借鉴价值 |
|---|---|---|
| **自定义动作（uca.xml）** | `~/.config/Thunar/uca.xml` 右键自定义命令，按 mime/文件名条件显示；源码 `plugins/thunar-uca`（本仓已 patch 内链） | ⭐高：pcmanfm/libfm **无**，可定制性最强的核心特性 |
| **批量重命名（ThunarBulkRename）** | 独立工具：正则、替换、编号递推、多文件；desktop `Exec=...ThunarBulkRename %F` | ⭐高：pcmanfm **无**对应（需单独集成，可作独立 helper 工具） |

**② 已借鉴 / 落地（非"待借鉴"，是已完成）**

- **OpenWith 换 GAppInfo**（本章 一、1，2026-12-08，commit `9112b1a4`）：pcmanfm 的 OpenWith 已从 **menu-cache（daemon+cache-gen+lxmenu-data 三层）换成 GIO GAppInfo**——正是借鉴 thunar 的机制（thunar 用 GAppInfo、`menu-cache` 引用 0 处）。由此 **Recommended/Other 分组**、**mimeapps.list 标准化** 两项也随 GAppInfo 天然获得。
- 结论：当初 §5.3.6 落地建议 ②「OpenWith 换 GAppInfo 弃 daemon」**已实施**——这是 thunar 对 pcmanfm 最大、最实际的一次借鉴。

**③ 中价值（pcmanfm 已有部分或对应）**

- **模板（templates-action）**：右键"创建文档"读 `~/Templates`——pcmanfm 已有对应（`~/Templates` 警告即它），属能力对齐非新增。
- **标签页 / 三窗格 / 侧栏快捷 / 网络浏览(gvfs)**：pcmanfm 已部分具备，借鉴价值低-中。

**④ 架构启示（来自最近 thunar 补齐，非"借功能"但可参考）——待检查**

thunar 的**数据/脚本部署模式**值得 pcmanfm 对齐检查（本章 1.6/1.7 踩坑点）：
- **thunar-settings 是 shell 脚本**（`bin_SCRIPTS`，调 `dbus-send org.xfce.FileManager.DisplayPreferencesDialog`）——靠 **D-Bus service 文件**（`org.xfce.FileManager/org.xfce.Thunar`）激活，非二进制。
- 3 个主入口 desktop 由**根 Makefile 的 `install-desktopDATA`** 装，build.sh 只跑子目录 `install-data` 会漏；`@HELPERDIR@` 占位需 sed + intltool-merge。
- 启示：pcmanfm/libfm 的 desktop/脚本/helper 部署是否也有类似"漏装/占位"风险，值得自查（尤其 libfm 的 `quick_exec`、`.desktop` 入口、D-Bus 激活名）。

**结论**：真正**值得新做**的是 ⭐ 两项——**自定义动作（uca.xml）+ 批量重命名**（thunar 有、pcmanfm 无，差异化亮点，可单独立项）。**OpenWith 换 GAppInfo** 已借鉴完成（Recommended/Other + mimeapps 随附获得）。模板/标签页等 pcmanfm 基本已有，无需借鉴。

#### 2.2、架构启示检查 + 两项高价值特性实现思路与改动量（2026-12-11 16:15）

**④ 架构启示检查结果（pcmanfm/libfm 同类部署风险）——已检查**

**结论：同类风险存在，且本仓已在人工补偿；thunar-settings 那类不适用。**

**1、pcmanfm/libfm 的"漏装"风险已实存并被大量手动补**（`v-pcmanfm/build.sh` 满是 `|| log "...warn"` 手动 cp）：

| 组件 | 漏装风险 | 位置 |
|---|---|---|
| libfm | UI `.ui`（漏装→属性框/OpenWith 崩）| `:158-162` |
| libfm | `archivers.list`/`terminals.list`（漏装→右键无压缩项）| `:164-167` |
| libfm | 头文件平铺→`libfm/` 软链 | `:140-144` |
| libfm | `.pc` prefix 需 sed 回 `/usr/local` | `:152-154` |
| libfm/pcmanfm | locale `.mo`（make 只产 `.o`）| `:169-178`、`:328-337` |

→ thunar 1.6/1.7 的教训（`install-data` 不装 SCRIPTS、子目录漏顶层 desktop、`@HELPERDIR@` 占位）**已在 libfm 侧被等价踩过并补偿**。

**2、thunar-settings 类不适用**：pcmanfm 偏好是**内建对话框**（非 `dbus-send` 脚本），**无** `org.*.service` 激活依赖 → 该类风险不存在。

**3、残留待核验（低风险）**：pcmanfm 是否也有 thunar 1.7 那种"只跑子目录 `make -C pcmanfm install`、漏根 `Makefile` 的 `install-desktopDATA`"。历史 doc 记"desktop/man/ui 齐全"，但**建议照 thunar 1.7 教训做一次性核验**（对照根 Makefile 的 `install-desktopDATA` 是否真跑）。

**两项高价值特性的实现思路 + 代码改动量评估**

**关键前提（实查 `v-xfce4/build.sh`）**：thunar 侧的 uca + bulk-rename **均已静态内链并可用**：

- `THUNARX_STATIC_UCA`（patch `thunar-static-uca.patch`，`:275-321`）——自定义动作插件已静态注册
- `THUNARX_STATIC_SBR`（`:280-282`、`:324-326`）——bulk-rename 的 renamer provider 已静态注册

**批量重命名在 thunar 不是独立二进制，是主程序模式**：`ThunarBulkRename`（shell）→ `exec thunar --bulk-rename "$@"`，对话框由 **sbr 插件**提供。

**① 自定义动作（uca.xml）→ pcmanfm/libfm**

- **现状**：pcmanfm/libfm **无** uca.xml 等价物；右键菜单在 libfm-gtk 的 `fm-actions.c` 构建
- **思路**：移植 thunar 的 `thunar-uca-common.c`（parse `uca.xml` + mime/pattern 过滤）+ `thunar-uca-plugin.c` 的菜单构建，插入 libfm-gtk 右键菜单为"自定义动作"子菜单；`%f/%F/%d` 占位替换后 `g_spawn_command_line_async` 执行
- **代码改动量**：**新增 ~400-600 行 C**（uca 解析 ~200 + 匹配/菜单 ~150 + 占位替换/执行 ~50 + build.sh 接入 ~30）
- **工期 ~0.5-1 天**（含默认 uca.xml 示例 + 静态构建接入 + 中文/图标/主题/输入法四项验证）

**② 批量重命名 → pcmanfm**

- **现状**：pcmanfm/libfm **无**
- **思路**：移植 thunar sbr 的对话框（文件列表 + 正则/替换/编号递推）为 `pcmanfm --bulk-rename` 模式，或独立 helper 工具
- **代码改动量**：**新增 ~500-800 行 C**（对话框 UI ~300 + 重命名逻辑/正则+编号 ~250 + 主程序模式接入 ~50 + build.sh ~30）
- **工期 ~1-1.5 天**
- **最小改动替代路径**（不推荐主用）：直接复用 thunar 已建的 `thunar --bulk-rename`（本仓已静态可用）——pcmanfm 右键批量重命名 → 调 thunar。改动量近 0，但**引入 pcmanfm→thunar 跨组件依赖**，语义割裂

**合计**：**~1.5-2.5 天**，两项各自可单独立项（呼应 `§5.3.6` 落地建议 ③）。

#### 2.3、实施记录——uca.xml 自定义动作 + `pcmanfm --bulk-rename` 批量重命名（2026-12-11 18:55）

**两项均已实现并编译/链接/逻辑验证通过。** 实现方式与 2.2 思路一致（① 移植 thunar uca 到 libfm-gtk 右键菜单；② 做 `pcmanfm --bulk-rename` 主程序模式，未走"复用 thunar"替代路径）。

**① 自定义动作（uca.xml）→ libfm-gtk 右键菜单**

- 新增 `libfm/src/gtk/fm-uca.h` + `fm-uca.c`（GMarkup 解析 `uca.xml`；`uca_types_from_mime` 镜像 thunar；`fm_uca_match`（类型位 + glob pattern 过滤）；`fm_uca_run`（`%f %F %u %U %d %D %n %N %` 替换 + `/bin/sh -c` 执行））
- `fm-file-menu.c` 注入：`base_menu_xml` 加 `<placeholder name='UcaCategory'/>`（`ph3` 与末 `<separator/>` 之间）；`on_uca_activate` 回调 + `uca_qdata_id` GQuark；注入块在 `gtk_ui_manager_add_ui_from_string` 前逐 `fm_uca_match` 命中建 `<menuitem action='UcaN'/>`
- 配置搜索优先级：`XDG_CONFIG_HOME/pcmanfm` → `XDG_CONFIG_HOME/Thunar` → `/etc/xdg/pcmanfm` → `/etc/xdg/Thunar` → `/usr/local/static/pcmanfm/share/pcmanfm/uca.xml`（装默认入口，最低优先级）
- 默认入口 `data/uca-bulk-rename.xml`：`Bulk Rename`（`pcmanfm --bulk-rename %F`，`multiple_selection="true"`）
- 接入：`v-pcmanfm/build.sh` libfm 段 `git apply libfm-uca.patch`（`menu-cache-stub` 后）

**② 批量重命名 → `pcmanfm --bulk-rename`**

- 新增 `pcmanfm/src/bulk-rename.h` + `bulk-rename.c`：自含对话框（文件表 Original/Renamed 两列实时预览；操作 Replace/Insert/Number/Case/Remove；Add/Remove Last/Apply）；`fm_rename_apply_ops`（操作串应用到文件名，Number 按文件序递推）；`do_apply` **temp 两遍重命名**（防 swap a↔b 与目标冲突）
- `pcmanfm.c` 加 `--bulk-rename` 选项 + 入口（`files_to_open` 分支拦截）；`Makefile.am` 收 `bulk-rename.c/h`
- 暴露：`data/pcmanfm-bulk-rename.desktop`（`Exec=pcmanfm --bulk-rename %F`）+ 默认 uca.xml 入口（上）
- 接入：`v-pcmanfm/build.sh` pcmanfm 段 `git apply pcmanfm-bulk-rename.patch` + 装 desktop/默认 uca.xml

**编译验证（`fb-fresh`，alpine-builder-gtk224-3，原生 x86_64）**：`build.sh libfm` + `build.sh pcmanfm` 均 `err 0, pass`；产物 `bin/pcmanfm` 13.7M `statically linked, stripped`，`xx-verify --static` rc=0；`libfm-gtk.a` 含 `libfm_gtk_la-fm-uca.o`。

**逻辑验证（独立测试程序链 libfm-gtk.a + bulk-rename.c）**：
- uca 解析 mint 参考 `uca.xml`（`/etc/xdg/Thunar/uca.xml`，含 `<!DOCTYPE actions [...]>`）→ **5 个动作**全部解析：Open in Terminal（`exo-open ... %f`）、Open as Root（`pkexec thunar %F`）、Create a Link（`ln -s %f 'Link to %n'`，`&apos;`→`'` 正确）、Check SHA256（`mint-sha256sum %f`）、Search（`catfish %f`）；类型位/多选正确
- `fm_rename_apply_ops`：`noop`→原样；Replace `IMG_→photo_`→`photo_1.JPG`（全量替换 `IMG_IMG_`→`photo_photo_`）；Number(1,3) 序0→`file001`/序4→`file005`；Case upper→`README.TXT`；Remove(0,5)→`_world.txt` 全部正确

**功能验证（`rootfs-v3-dbg` 最新镜像起的 `pcmanfm-uca-verify` 容器，AGENTS.md 3.4 流程）**：cp 新二进制进最终部署路径 `/usr/local/static/pcmanfm/bin/`（程序更新）；`DISPLAY=:10` headless 跑 `pcmanfm --bulk-rename /var/tmp/brtest/IMG_*.JPG` → 进程在 `gtk_dialog_run` 阻塞 8s（`timeout -KILL` 杀，rc=137）＝**对话框成功打开未崩溃**。

**② 右键菜单 uca 注入验证（同容器 `:10`，菜单构造测试程序 PASS）**：测试程序直调 `fm_file_menu_new_for_files()` + `fm_file_menu_get_menu()` 遍历顶层菜单项——选**目录**场景命中 `Open in Terminal`/`Open as Root`/`Create a Link`/`Search` 四项（mint uca.xml 的 dir 类动作）；选 `FILE.iso` 场景命中 `Check SHA256`/`Create a Link`（`*.iso` 匹配）＝**uca.xml 解析→类型匹配→菜单注入全链路通过**。踩坑：`fm_init(NULL)` **必须在任何 libfm 函数前调用**（否则 `fm_path_new_for_path` 段错误——FmPath GType 未注册）；`fm_uca_match` 要求**所有选中文件匹配**（混合选中即无动作——测试须按类型分组选）。

**③ arm64 交叉构建验证（`fb-fresh`，TARGETARCH=arm64）**：`build.sh libfm` + `build.sh pcmanfm` 均 `err 0, pass`；产物 `file` = `ELF 64-bit LSB executable, ARM aarch64, statically linked, stripped`，`strings` 确认 `fm-uca-action`/`uca.xml`/`Bulk Rename`/`Replace text`/`pcmanfm-rename-tmp-%d` 全在（`xx-verify` 原生 amd64 版对交叉二进制报 arch 不符＝预期，以 `file` 为准）；`libfm-gtk.a` 内 `libfm_gtk_la-fm-uca.o` 为 aarch64 relocatable。

**踩坑记录（已根治，供后续 gtk2 应用借鉴）**
- **DOCTYPE**：GLib `GMarkupParser` **不支持 `<!DOCTYPE>`**——参考 mint uca.xml 带完整 DTD，须先剥离；`uca_strip_doctype` 找 `<!DOCTYPE`+子集闭 `]>`（无 `[` 则 `>`），且**剥离后必须重算长度**（曾忘→读尾部陈旧字节报"Document must begin with an element"）
- **`g_markup_parse_file` 在 glib 2.70.5 不存在** → `g_file_get_contents` + `g_markup_parse_context_new/parse/end_parse`
- **GMarkup 回调首参是 `GMarkupParseContext*`**（非 `GMarkupParser*`）；`GMarkupParser` 5 字段
- **`fm-file-info-list.h` 不存在**——`FmFileInfoList` 声明在 `fm-path.h`（`fm-file-info.h` 已含）
- **GTK2 专用 API**：pcmanfm/libfm 是 GTK2——`GtkGrid`/`gtk_box_new(GTK_ORIENTATION_*)`/`gtk_combo_box_text_new`/`gtk_scrolled_window_set_min_content_height` **均 GTK3 不可用**；用 `GtkTable`+`gtk_table_attach`、`gtk_vbox_new`/`gtk_hbox_new`、`gtk_combo_box_new_text`+`gtk_combo_box_append_text`、`gtk_widget_set_size_request`
- `-Werror-implicit-function-declaration` 开启——缺 `glib/gi18n.h`（`_`）即硬错

**④ 裸 `pcmanfm --bulk-rename` 修复（2026-12-11 21:10）**：用户实测"拿最新构件裸跑 `pcmanfm --bulk-rename` 打开的是文件管理器不是重命名窗口"——根因：`pcmanfm.c` 的 `if(bulk_rename)` 分支嵌套在 `if(files_to_open)` 内，**无文件参数时该分支根本不进入**，掉到下方 `fm_launch_paths_simple` 文件管理器逻辑。修复：外层条件改 `if(files_to_open || bulk_rename)`，`for(filename=files_to_open;...)` 前加 `if(files_to_open)` 守卫（无文件时 `paths` 保持 NULL，`fm_bulk_rename_dialog(NULL,NULL)` 对空列表安全——for 零迭代）。补丁重新生成后 `fb-fresh` 原生重编 `err 0, pass`，部署到 `rootfs-v3-dbg` 最新镜像容器 `:10`，`xdotool getactivewindow getwindowname` 返回 `Bulk Rename`（不再打开文件管理器）＝**修复验证通过**。

**⑤ 用户最新构件核查 + 截图（2026-12-11 21:10）**：用户实际用的是 **`hkccr.ccs.tencentyun.com/infrastlabs/x11-base:rootfs-v3-dbg`**（比 aliyun 新：hkccr 27h vs aliyun 10d）。该镜像内 pcmanfm 部署在 `/rootfs/files1/usr/local/static/pcmanfm/...`（容器启动拷到 `/`），二进制 **UPX 压缩**（6.27M→解压 14.98M），`upx -d` 解压后 `strings` 确认 `Bulk Rename`/`pcmanfm-rename-tmp-%d`/`fm-uca-action`/`uca.xml` **全在**＝**补丁已进用户最新构件**（"没效果"是误判）。默认 uca.xml 已落 `/usr/local/static/pcmanfm/share/pcmanfm/uca.xml`（367B，仅 Bulk Rename 项，`multiple_selection`，`pcmanfm --bulk-rename %F`）＝**无需额外配置**即可在右键菜单看到 `Bulk Rename...`（搜索优先级：`~/.config/pcmanfm` → `~/.config/Thunar` → `/etc/xdg/...` → 装默认，用户/系统配置永远覆盖装默认）。

**⑥ 截图落仓（2026-12-11 21:10）**：`docs/img/tmp/pcmanfm-thunar/` 三张图单独 commit 推送（`4d6f13d1`）——`bulk-rename-dialog.png`（带 `/var/tmp/brtest/IMG_*.JPG` 4 文件实跑对话框）、`uca-menu-mint.png`（mint 参考 uca.xml 驱动，菜单含 Search/Create Link/Open as Root/Open in Terminal）、`uca-menu-default.png`（出厂默认 uca.xml 驱动，菜单含 **Bulk Rename...**）。截图用 `uca-menu-popup.c` 直调 `fm_file_menu_new_for_files` + `gtk_menu_popup` 在 `:10` 弹真实菜单后 `scrot`。**踩坑**：先前截图有 bulk 重命名对话框残留 UI 元素重叠（先前 `pcmanfm --bulk-rename` 实跑后对话框窗口仍映射、无标题/xdotool 搜不到但仍渲染），须先 `pkill` 干净 + 每次截前 `scrot`/OCR 核对屏上无残留再截；`~/.config/Thunar/uca.xml`（mint 72K）会覆盖装默认——截"default"场景须 `XDG_CONFIG_HOME` 指向空目录强制落到装默认。

**⑦ 订正（2026-12-11 21:32）：uca 菜单截图改在 pcmanfm 真实右键菜单（用户拍板）**：⑥ 的 `uca-menu-mint.png`/`uca-menu-default.png` 是 `uca-menu-popup.c` **独立测试程序**直调 `fm_file_menu_new_for_files` + `gtk_menu_popup` 弹的菜单——**不算真实右键菜单**，用户指出"要在 pcmanfm 程序实际的右键菜单做截图，而不是搞个示例"。**旧图保留不动**，新图用 **`v2_` 前缀**单独 commit 推送（`a3b3580c`）：

- **真实截图法**：`pcmanfm-uca-verify` 容器 `:10`（rootfs-v3-dbg 桌面 openbox+tint2）里起**真实 pcmanfm**（`su -s /bin/bash headless -c "DISPLAY=:10 TMPDIR=/var/tmp /usr/local/static/pcmanfm/bin/pcmanfm /var/tmp/ucademo"`），宿主 `xdotool`（容器 `--net=host`，Xvnc `:10` TCP 5910 宿主可达）`mousemove + click 3` **右键点文件图标**触发 pcmanfm 原生上下文菜单，`scrot` 截图。测试目录 `/var/tmp/ucademo`（`FILE.iso`/`README.txt`/`pic.jpg`/`subdir`）。
- **`v2_uca-menu-mint.png`**（右键**目录** `subdir`，headless 默认 `~/.config/Thunar/uca.xml` = mint 72K 参考）：菜单含 uca 注入 **`Open in Terminal`/`Search`/`Create Link`/`Open as Root`** 四项（夹在 `Copy Path(s)`/`Rename` 与 `Properties` 之间）
- **`v2_uca-menu-mint-file.png`**（右键**文件** `README.txt`）：菜单含 uca 注入 **`Check SHA256`**（`Rename` 与 `Properties` 之间）
- **`v2_uca-menu-default.png`**（右键文件，`XDG_CONFIG_HOME=/var/tmp/emptycfg` 空目录强制落到出厂装默认）：菜单含装默认注入的 **`Bulk Rename...`**（`Rename` 与 `Properties` 之间）
- **`v2_uca-menu-default-dir.png`**（右键目录，同上装默认）：菜单含装默认注入的 **`Bulk Rename.`**
- **关键确认**：出厂装默认 uca.xml 在 pcmanfm **真实右键菜单**里自动出现 `Bulk Rename...`，**无需用户任何额外配置**（uca 搜索优先级：`~/.config/pcmanfm` → `~/.config/Thunar` → `/etc/xdg/...` → 装默认，用户/系统配置永远覆盖装默认）。
- **native vs uca 辨析**：`Open in New Tab`/`Open in New Window`/`Open in Terminal` 是 **pcmanfm 原生**（注入 libfm `ph1`/`ph2` placeholder，非 uca）——**default 配置下菜单里唯一的 uca 项就是 `Bulk Rename...`**，证明注入不重复、不串扰。

##### 2.3.1、订正（2026-12-17 22:57）：两项改造已整体 revert

> **订正（2026-12-17 22:57）**：2.3 记载的 uca.xml 自定义动作 + `pcmanfm --bulk-rename` 两项改造**已全部撤销**，pcmanfm/libfm 回到 261211 之前的干净状态。

**用户裁定（2026-12-17 22:5x）**：① bulk-rename 已改由独立程序承担（`compile/src/v-bulkrename/`，见 `docs/2026/12111830-bulk-rename-standalone.md`），pcmanfm 侧重复实现不再需要；② uca 那版**实现过于简单、不合要求**，之后再重做。

**撤销范围（5 个提交，按文件单独提交）**：

| 提交 | 文件 | 动作 | 内容 |
|---|---|---|---|
| `8537cdaf` | `compile/src/v-pcmanfm/build.sh` | 改（-13 行） | 去 libfm 段 `git apply libfm-uca.patch`、pcmanfm 段 `git apply pcmanfm-bulk-rename.patch`、装 desktop/默认 uca.xml 的 9 行块 |
| `6beb7ec6` | `compile/src/v-pcmanfm/libfm-uca.patch` | 删（-753 行） | `fm-uca.c/h` + `fm-file-menu.c` UcaCategory 注入 |
| `575da138` | `compile/src/v-pcmanfm/pcmanfm-bulk-rename.patch` | 删（-698 行） | `bulk-rename.c/h` + `pcmanfm.c` `--bulk-rename` 入口 |
| `c3dfc5df` | `compile/src/v-pcmanfm/data/pcmanfm-bulk-rename.desktop` | 删（-14 行） | `Exec=pcmanfm --bulk-rename %F` 桌面入口 |
| `b0284cdb` | `compile/src/v-pcmanfm/data/uca-bulk-rename.xml` | 删（-15 行） | 默认 uca.xml（`Bulk Rename...`，`multiple_selection`） |

`data/` 目录随两个文件删空一并移除。`v-pcmanfm/` 现只剩 6 个原有补丁：`libfm-quickexec`、`libfm-hide-cdrom-usb`、`libfm-app-menu-gappinfo`、`libfm-menu-cache-stub`、`pcmanfm-staticfix`、`pcmanfm-localedir`。

**验证**（构建容器 `builder-thunar2`，干净 clone 实跑 `git apply --check`）：

- libfm（`fk-libfm` 1.4.1）：`libfm-quickexec` / `libfm-hide-cdrom-usb` / `libfm-app-menu-gappinfo` / `libfm-menu-cache-stub` 全部 `rc=0`
- pcmanfm（`fk-pcmanfm` 1.4.0）：`pcmanfm-staticfix` / `pcmanfm-localedir` 全部 `rc=0`
- `bash -n compile/src/v-pcmanfm/build.sh` 语法通过；全仓 grep `libfm-uca` / `pcmanfm-bulk-rename` / `uca-bulk-rename` 在 `compile/src/v-pcmanfm/` 下已 0 命中

**注**：本节 ④⑤⑥⑦ 的修复/核查/截图记录（`Bulk Rename` 裸跑修复、hkccr 镜像核查、`v2_uca-menu-*.png` 真实右键菜单截图）作为历史结论保留不动；uca 重做时其踩坑清单（GMarkup 不支持 `<!DOCTYPE>` 需剥离、`GMarkupParser` 5 字段与首参是 `GMarkupParseContext*`、`fm_init(NULL)` 必须最先调用、GTK2-only API）仍可复用。

---

### 3、bulk-rename 剥离独立程序——复杂度分析与实现方案（2026-12-11 18:30）

#### 3.1、完整答复（用户拍板：从 thunar 剥离成独立程序，界面完全一致 + 处理逻辑保持 + 轻量化剔 xfce 依赖）

##### 3.1.1、依赖画像（实测，thunar 1.6.18 源码）

###### 3.1.1.1、剥离对象清单（~8100 行）

| 文件 | 行数 | 作用 |
|---|---|---|
| `thunar-renamer-dialog.c` | 1932 | 对话框外壳（列表+toolbar+notebook+progress+apply） |
| `thunar-renamer-model.c` | 1523 | 文件列表模型（排序/增删/拖放/预览） |
| `thunar-renamer-pair.c` | 161 | 原/新名配对 |
| `thunar-renamer-progress.c` | 394 | 应用进度条 + 实际 rename 驱动 |
| `thunar-renamer-dialog-ui.h` | 26 | **GtkUIManager XML**（toolbar/menubar/popup） |
| sbr 6 renamer（case/date/insert/number/remove/replace） | 319/781/574/724/614/878 | 各 = `ThunarxRenamer` GObject 子类 |
| `thunar-sbr-provider.c` + `thunar-sbr-plugin.c` | 95+99 | provider/插件入口 |

###### 3.1.1.2、关键好消息：界面是代码搭的，非 Glade

- `thunar-renamer-dialog-ui.h` 是内嵌 **GtkUIManager XML**（`<ui><toolbar><menubar><popup>`），`gtk_ui_manager_add_ui_from_string` 加载。
- 主界面全在 `.c`：`gtk_dialog_get_content_area` + `gtk_vbox_new` + `GtkTreeView` + `gtk_notebook_new`（隐藏 tab，`append_page` 放各 renamer 控件）+ `gtk_combo_box`（Name/Suffix/All）。
- **无 `.glade`/`.ui` 数据文件依赖**——剥离不需要任何界面数据文件。

###### 3.1.1.3、xfce/exo 依赖（要剔除，实测去重）

**6 个 sbr renamer 只用 2 个 exo 符号**：`exo_mutual_binding_new`（21 次）+ `exo_str_is_equal`（6 次）。**控件全是标准 GTK2**（`gtk_hbox_new`/`gtk_entry_new`/`gtk_table_new`），**零 `exo_gtk_` 控件**。

| 符号 | 次数 | 替代 |
|---|---|---|
| `exo_binding_new`/`exo_mutual_binding_new` | dialog 10 + sbr 21 = **31** | 手写绑定助手（~40 行，`g_signal_connect` + `g_object_get/set`） |
| `exo_str_is_equal` | 数处 | `g_str_equal` |
| `xfce_rc_config_open`/`xfce_rc_*`（write/read/set_group/…） | dialog 数处 | GKeyFile（`~/.config/`） |
| `xfce_dialog_show_help` | dialog 1 | 丢/简单 Gtk 帮助 |
| `libexif`（仅 date renamer） | 若干 | 可去（或保留 libexif 静态小库） |

→ **exo/xfce 剥离工作量小**：31 处绑定替换 + 一个 GKeyFile 助手。

###### 3.1.1.4、真正的坑：27 个 thunar 主程序内部符号（不在 `thunarx` 库）

| 类别 | 符号 | 处理 |
|---|---|---|
| **ThunarFile → GIO GFile** | `thunar_file_get_for_uri`/`get`/`rename`/`get_display_name`/`get_date`/`get_file`/`compare_by_name`/`g_file_list_new_from_string` | **核心改动**（`thunar_file_rename` 实为 `g_file_set_display_name` + desktop 特殊处理，可简化） |
| 文件监控 | `thunar_file_monitor_get_default` | GFileMonitor 或丢（预览刷新可手动） |
| 图标 | `thunar_icon_factory_get_for_icon_theme` | `gtk_icon_theme` + `GtkCellRendererPixbuf` |
| launcher/Open With | `thunar_launcher_new`/`set_widget` | **可去**（standalone 无文件管理器上下文） |
| 属性对话框 | `thunar_properties_dialog_new`/`_set_files` | 可去或换 GAppInfo |
| 应用/窗口注册 | `thunar_application_*`/`thunar_component_set_ui_manager` | **可去**（无单实例/D-Bus） |
| 菜单/对话框/断言/工具 | `thunar_gtk_menu_run`/`gtk_ui_manager_get_action_by_name`/`dialogs_show_*`/`thunar_assert*`/`thunar_util_str_get_extension` | 换标准 gtk / `g_assert` / `g_path_get_extension` |
| **入口** | `thunar_show_renamer_dialog` | **剥离目标**——独立 main 直接 `g_object_new(DIALOG)` |

##### 3.1.2、复杂度评估

| 项 | 复杂度 | 说明 |
|---|---|---|
| 界面一致 | **易** | 对话框外壳代码全保留，只改符号名；UIManager XML 内嵌，无数据文件 |
| 逻辑保持 | **易** | 6 renamer `process()` 纯逻辑不动；apply/progress 不动 |
| 剔 exo 绑定 | **中** | `exo_binding_new` 系列 ~31 处 → 手写绑定助手（~40 行），每 renamer 4 处 |
| 剔 xfce_rc | **中** | `xfce_rc_*` → GKeyFile（配置持久化：记住上次 renamer/窗口大小） |
| **ThunarFile→GFile** | **难（核心）** | model/dialog/progress 全用 `ThunarFile*`，需换 `GFile*`/自定 struct；涉 ~1500 行跨 3 文件 |
| 剔 launcher/properties/application | **中** | 删调用分支（standalone 场景这些功能无意义） |
| 图标渲染 | **中** | 文件列表图标：`ThunarIconRenderer` → `GtkCellRendererPixbuf` + `gtk_icon_theme` |
| 构建接入 | **中** | 新组件目录 + build.sh 静态链（照 thunar 先例，`static_gtk_libs` + `--start-group`） |

**总体：中等偏上**。主要工作量在 **ThunarFile→GFile 重写**（~1500 行跨 3 文件）+ **exo 绑定替换**（~31 处）。sbr 6 renamer 纯逻辑部分几乎零改。**预估 2-3 个完整构建-验证周期**。

##### 3.1.3、历史版本与替代品（用户追加问题）

###### 3.1.3.1、thunar 历史：**本来就有 standalone 模式，但从未编成独立二进制**

- Bug **#1597**（2006-03-24，rev 20526）："Add a **standalone mode** in which the bulk rename dialog appears as standalone application and which can be invoked through the D-BUS service"——**2006 年就实现了**。
- `thunar -B` / `--bulk-rename` 直接开对话框，**不显示文件管理器**；`Thunar-bulk-rename.desktop` 作独立应用菜单入口（本仓库 build.sh:355-359 已补装）。
- 源码有 `standalone` GObject 属性：`main.c:225-269` `opt_bulk_rename` → `thunar_application_bulk_rename(..., standalone=TRUE)`；`thunar-renamer-dialog.c:179-180,281` `standalone` 属性。

→ **thunar 从未把 bulk-rename 编成独立二进制**，但对话框原生支持 standalone 运行。剥离工作 = **把 standalone 模式的对话框抽成独立 main**，不是重写。

###### 3.1.3.2、开源同类替代品（gh 搜索）

| 项目 | 语言/GTK | 结论 |
|---|---|---|
| `cat-in-136/gtk3-basic-bulk-renamer` | Rust/**GTK3**（已归档） | "GUI design almost same as Thunar Bulk Rename utility"，但 GTK3+Rust ✗ |
| `karwler/sfbrename` | C/**GTK3** | 简单批量重命名，GTK3 ✗ |
| `qarmin/szyszka` | Rust/**GTK4**（988★） | "bases a lot of its features on Thunar Bulk Rename"，GTK4+Rust ✗ |
| `hb/gnome-bulk-rename` | Python/**GNOME** | 老旧 ✗ |
| GPRename | GTK2/**Perl** | 界面不同 ✗ |

→ **无 GTK2 C 语言的 thunar-bulk-rename 同源替代品**。剥离 thunar 源码是唯一能同时满足"界面完全一致 + 逻辑保持 + GTK2 静态轻量"的路径。

##### 3.1.4、结论

1. **可行**，且比想象容易：界面是代码搭的（非 Glade）、6 renamer 控件全标准 GTK2、`thunarx` 静态链已有先例（`thunar-static-sbr.patch`）。
2. **主要工作量**：ThunarFile→GFile（~1500 行跨 3 文件）+ exo 绑定替换（31 处）。sbr 纯逻辑几乎零改。
3. **复杂度中等偏上**，2-3 个构建-验证周期。
4. thunar **历史已有 standalone 模式**（bug #1597，2006）——剥离 = 抽出 standalone 对话框为独立 main。
5. **无 GTK2 C 同类替代品**，剥离是唯一满足三要求的路径。

##### 3.1.5、待用户拍板（开工前需定）

- **date renamer 的 `libexif` 依赖**（照片拍摄时间）：**保留**（静态链 libexif，小）还是**去掉**（只留文件 mtime）？
- **`thunar_file_rename` 的 desktop 文件特殊处理**（改名时同步改 `.desktop` 内 `Name`/多语言名）：standalone 批量重命名 `.desktop` 场景少，**简化掉**（省 GKeyFile 解析复杂度）还是保留？

#### 3.2、thunar 图标偏大根因定位（2026-12-12 00:57）

##### 3.2.1、用户问题 + 结论

**用户问题**：「1.6.18 在 gtk2.24 环境部分图标显示偏大，是哪次提交导致的问题，之前好的版本是哪个？」

**结论**：不是 1.6.x 内部回归。图标尺寸代码在 1.6.3→1.6.18 之间几乎零改动，1.6.x 全系（1.6.3~1.6.18）都带同一缺陷。上游修复提交 `0382d8ee`（"Fix icon sizing issues"，2017-08-01）**只落在 master/GTK3 分支，从未 backport 到任何 1.6.x 版本**。

##### 3.2.2、证据表——1.6.3→1.6.18 图标代码逐文件改动

证据来源：`github.com/xfce-mirror/thunar` 完整 git 历史（`git diff thunar-1.6.3 thunar-1.6.18 -- thunar/`），163 文件共 +3163/-1380。

| 文件 | 1.6.3 → 1.6.18 改动 | 影响图标尺寸？ |
|---|---|---|
| `thunar-icon-factory.c` | 仅 1 行：fallback 图标名 `GTK_STOCK_FILE`→`text-x-generic`（bug #11608，`eaeb66a5`） | 否 |
| `thunar-icon-renderer.c` | 仅 vim modeline 头注释 | 否 |
| `thunar-icon-view.c` / `thunar-abstract-icon-view.c` | 仅中键单击/鼠标逻辑重排（bug #10587 一类） | 否 |
| `thunar-renamer-dialog.c` | 图标 renderer `"size", 16` 两版一致（:426） | 否 |

##### 3.2.3、问题行与机制（1.6.18 实读源码）

`thunar-icon-factory.c:498`：

```c
icon_info = gtk_icon_theme_lookup_icon (factory->icon_theme, name, size, 0);  /* flags = 0 */
pixbuf = gtk_icon_info_load_icon (icon_info, NULL);   /* 返回主题解析尺寸，从不缩放到 size */
```

主题缺精确尺寸时，GTK2 返回**最近（可能更大）**的图标，thunar 又**不缩放**。`load_from_file`（:442，缩略图/文件图标路径）会缩到 `size`，但**主题图标路径不缩** → 那些图标渲染偏大。这精确解释「**部分**图标偏大」——只有主题解析到更大尺寸的图标才偏。

##### 3.2.4、上游修复提交 `0382d8ee` + 分支分叉证据

```
commit 0382d8ee  2017-08-01  Andre Miranda  "Fix icon sizing issues"
  thunar-icon-factory.c:            size, 0              → size, GTK_ICON_LOOKUP_FORCE_SIZE
  thunar-shortcuts-icon-renderer.c: USE_BUILTIN         → USE_BUILTIN | GTK_ICON_LOOKUP_FORCE_SIZE
```

`git merge-base --is-ancestor 0382d8ee <tag>` 对 `thunar-1.6.3`~`thunar-1.6.18` **全为 no**：1.6 分支于 `8827c233`（2017-07-03，"I18n: Update translation nl"）与 master 分叉，`0382d8ee` 在分叉**之后**落 master（GTK3 线），故 1.6.x 全系未收。而 1.6.18 是 GTK2 最后版（2019-11-09）→ **1.6.x 带此 bug 至系列终点**。

本仓 1.6.18 源码现况（两处均缺该 flag）：

- `thunar-icon-factory.c:498`：`... size, 0);`
- `thunar-shortcuts-icon-renderer.c:240-241`：`gtk_icon_theme_lookup_by_gicon (icon_theme, gicon, cell_area->width, GTK_ICON_LOOKUP_USE_BUILTIN);`

##### 3.2.5、结论 + 修法

1. **哪次提交导致**：无「导致」的提交——这是**原始设计缺陷**（`flags 0` + 主题图标不缩放），1.6.3 起就在。
2. **之前好的版本是哪个**：**没有**。1.6.3~1.6.18 图标代码全同。之前「看着好」是因为旧图标主题恰好有精确尺寸匹配（`lookup_icon` 直接命中请求尺寸，缺陷被掩盖）。
3. **修法**：backport `0382d8ee` 两处各 1 行——`GTK_ICON_LOOKUP_FORCE_SIZE` 是 GTK 2.6+ 标准 flag，与 gtk2.24 兼容，静态构建零障碍。落点 `compile/src/v-xfce4/`（新 patch 文件 + `build.sh` thunar() 应用）。
4. 短期规避：改图标主题补齐缺失尺寸（Papirus 补齐请求尺寸的档位）也可掩盖，但 backport 那一行才是正解。

#### 3.3、thunar 图标尺寸统一（根因二）——三类 24px→16px（2026-12-12 12:30）

**订正（2026-12-12 12:30）**：3.2 的 `0382d8ee` backport（FORCE_SIZE）只治「主题解析到更大 PNG/SVG」这一类（解析尺寸 > 请求尺寸且不缩放），**治不了「请求尺寸本身偏大」**——那是另一独立根因（根因二）。用户实际反馈偏大的位置（侧边栏 / 工具栏前四按钮 / bulk-rename 顶部）经逐点代码精确定位，属根因二。

##### 3.3.1、用户指明位置 → 代码精确尺寸表（改程序不动主题）

| 位置 | 代码路径 | 修复前尺寸 | 修复后尺寸 |
|---|---|---|---|
| 地址栏左边图标（基准） | `thunar-path-entry.c:676` GtkEntry "icon-size" 风格 = `GTK_ICON_SIZE_SMALL_TOOLBAR` | **16px** | 16px（不变） |
| 工具栏 前/后/上/家 | `thunar-window.c:1885` `misc-small-toolbar-icons` 默认 FALSE → LARGE_TOOLBAR | **24px** | 16px |
| bulk-rename 顶部 | `thunar-renamer-dialog.c:386` 取 `/toolbar` 未 `set_icon_size` → GtkToolbar 默认 LARGE_TOOLBAR | **24px** | 16px |
| 侧边栏 | `shortcuts-icon-size` 默认 `THUNAR_ICON_SIZE_SMALLER`（`thunar-enum-types.h:134` = 24） | **24px** | 16px |

`ThunarIconSize` enum（`thunar-enum-types.h:131-140`）：SMALLEST=16, SMALLER=24, SMALL=32, NORMAL=48, LARGE=64, LARGER=96, LARGEST=128。

三处均 24px vs 地址栏 16px → 偏大 1.5×。

##### 3.3.2、侧边栏潜在真 bug（绑定静默失效）

`thunar-shortcuts-view.c:336` 把 `shortcuts-icon-size` 偏好绑到 renderer 的 `"size"` 属性，但 `thunar-shortcuts-icon-renderer.c` **无 size 属性**（只有 DEVICE/GICON）→ 绑定静默失效，render 恒用 `cell_area->width`（列宽，大 SVG 再缩到行高 ~24px）→ 恒 24px，偏好项调不动。

##### 3.3.3、修法：thunar-icon-size-small.patch（三处 24px→16px 对齐地址栏）

1. `thunar-window.c:1886`：`small_icons ? GTK_ICON_SIZE_SMALL_TOOLBAR : GTK_ICON_SIZE_LARGE_TOOLBAR` → 恒 `GTK_ICON_SIZE_SMALL_TOOLBAR`
2. `thunar-renamer-dialog.c:389` 后加：`gtk_toolbar_set_icon_size (GTK_TOOLBAR (toolbar), GTK_ICON_SIZE_SMALL_TOOLBAR);`
3. `thunar-shortcuts-icon-renderer.c:240`：`cell_area->width` → `16`（hunk 上下文含 FORCE_SIZE 行 → **必须在 `thunar-icon-force-size.patch` 之后应用**，对 pristine 源码打会因上下文缺失失败）

落仓：`compile/src/v-xfce4/thunar-icon-size-small.patch` + `build.sh` thunar() 应用钩子（幂等守卫锚定 `GTK_TOOLBAR (toolbar), GTK_ICON_SIZE_SMALL_TOOLBAR`——pristine 源码 0 次出现，守卫安全）。

##### 3.3.4、构建验证

- 初跑 configure 报 `-R /usr/lib`（AC_PATH_X 的 `X_LIBS`，出现在 conftest 链接行末）→ 生成的 config.h 中 `PACKAGE` / `ENABLE_NLS` / `GETTEXT_PACKAGE` 全部 `/* #undef */` → `thunarx-property-page.c` 因 `GETTEXT_PACKAGE` 未定义编译失败（它 include `glib/gi18n-lib.h` 的 `_()` 需要 `GETTEXT_PACKAGE`；thunar/ 主程序用 `gi18n.h`，`_()` 无需 `GETTEXT_PACKAGE`，不受影响）。
- 重跑 `build.sh thunar`（正确 `PKG_CONFIG_PATH` + `CC=xx-clang`）→ config.h 正常（`PACKAGE_NAME` / `GETTEXT_PACKAGE` 定义）→ thunarx + thunar + UCA + SBR + 静态链接全部成功，`xx-verify --static` OK，产物 15035496B。
- **`-R /usr/lib` 重跑非致命**（仅一次 conftest 里出现，configure 最终 `exit 0`）——初跑失败疑为前次 `-R` 失败的 conftest 污染了 config.status/config.h，重跑自然修复。

##### 3.3.5、GUI 验证（本环境局限 + 用户终验）

> **订正（2026-12-12 13:10）**：本节"本主题下本就不偏大 / 侧边栏不可量"结论基于**误测区域**（旧 A/B 量的是文件列表区而非导航按钮区）。镜像旧 vs 新真实 A/B 结论见 `### 4、`。

- 本容器（rootfs-v3-dbg）headless 用户 `.gtkrc-2.0:11` 已设 `gtk-toolbar-icon-size=GTK_ICON_SIZE_SMALL_TOOLBAR`（16px）→ 工具栏 / bulk-rename 图标**本就 16px**，A/B 截图（old-full vs new-full）渲染**无差异**（符合预期——本主题下这些位置本就不偏大）。
- 侧边栏像素测量**不可靠**（Greybird / Papirus-Bunsen-bluegrey 下侧边栏图标灰度、且旧截图有 bulk-rename 弹窗叠盖），未能像素级量化 24→16。**量化验收由用户在真实主题 / CI 镜像做**（AGENTS 3.4 ⑨）。
- 二进制已更新进验证容器 `/usr/local/static/thunar/bin/thunar`（md5 `c677af...`，旧 `092986...`），thunar 启动正常不崩溃。

**bulk-rename 工具栏图标实测确认（2026-12-12 17:15，生产版 md5 `5aec89f4`）**：`thunar --bulk-rename` 在 rootfs-v3-dbg + Xvnc :10 实跑，工具栏（y160-191，背景 `(200,204,200)`）像素量化——**加号本体 16px**（竖线 y169-184=16px、横线 x264-279=16px）、**减号 16px**（横线 x294-309=16px）、**清空圆形 ~14px**（16px 内切）、**搜索框右端圆形图标 ~16px**。即 3.3.3 修法（`thunar-renamer-dialog.c:389` 加 `gtk_toolbar_set_icon_size(GTK_ICON_SIZE_SMALL_TOOLBAR)`）**已生效**；当前二进制源码 line 389 已 `SMALL_TOOLBAR`（补丁在）。**注**：工具栏 action 仅 3 个（`add-files`/`remove-files`/`clear`）+ 右侧搜索框；**无独立"关于"按钮**——用户所见第 4 个圆形图标 = 搜索框右端图标（同 ~16px）。
截图：`docs/img/tmp/thunar-icon-size/v4_thunar-bulkrename-full.png`（全界面）+ `v4_thunar-bulkrename-toolbar16.png`（工具栏条 x2 放大）。

### 4、thunar 图标尺寸 A/B 验证——镜像旧 vs 新（2026-12-12 13:10）

#### 4.1、结论：patch 生效，导航按钮确实改小（用户质疑已核实）

**用户质疑**："那个配置文件不应该是产生影响的诱因，肉眼去看图标都要大一圈"——正确。`gtk_toolbar_set_icon_size()` 会**显式覆盖** gtkrc 的 `gtk-toolbar-icon-size` 默认值，故旧二进制导航按钮即使有 gtkrc=16 仍被 thunar 显式设为 24px。**根因不是配置文件**。

**验证方式 = 用户实际验证模式**：从 rootfs-v3-dbg 镜像取**旧二进制**（UPX 解压后 15683720B，md5 `97721d10`，即用户看到"大一圈"的原版），与**新二进制**（md5 `c677af`，含 force-size + icon-size-small 两 patch）同容器跑起来对比。

**测量结果（非背景像素垂直范围）：**

| 位置 | 旧（镜像原版） | 新（patch 版） | 变化 |
|---|---|---|---|
| 地址栏文件夹图标（基准） | w18 × h12 | w18 × h12 | 不变 ✓ |
| 导航按钮 前/后/上/家 | h≈26px（y195-220） | h≈21px（y194-214） | 变小 ✓ |

**隔离佐证**：地址栏图标两版**完全一致**（那部分代码没动），**只有导航按钮变小**——因为只有导航按钮代码被 patch。工具栏行整体缩短（按钮下沿 y220→y214）、地址栏内容左移 24px 上移 8px——都是导航按钮变小的直接结果。

**图**：`docs/img/tmp/thunar-icon-size/thunar-icon-size-old-from-image.png`（旧）、`thunar-icon-size-new-patched.png`（新）。

**侧边栏限制**：本容器 headless 会话中侧边栏 shortcuts pane（x0-186）**未渲染任何条目**（`/home/headless/.config/gtk-3.0/bookmarks` 存在且含 `/usr/share/applications`、`/usr/local/static`，但 pane 显示为空），故侧边栏图标未能在本容器量化。侧边栏 patch（`thunar-shortcuts-icon-renderer.c:240` 强制 16px）在代码中实打实，**需在用户真实桌面（有 设备/位置/网络 项）确认**。⚠️ 非"侧边栏不存在"——pane 存在，仅本会话无条目。

#### 4.2、侧边栏图标 A/B——订正"侧边栏未渲染"误判 + 不一致根因（2026-12-12 13:50）

> **订正（2026-12-12 13:50）**：4.1 末句"侧边栏 shortcuts pane（x0-186）未渲染任何条目"**是误判**——侧边栏**实际可见**（DEVICES/PLACES/NETWORK 三类 + 条目图标均在）。误判根因：测量区域取 `x0-186` 是**桌面**（灰 130），而窗口实际起点在 **x≈192**，侧边栏在 **`x194-362`**（底色 `222,226,230` 浅灰蓝），主区白 `255`。侧边栏从未缺失，是量错了区域。

**实测（图标本体像素高度，旧镜像 UPX 解压版 vs 新 patch 版，同容器同窗口）：**

| 条目 | 镜像旧版 | 新 patch 版 | 变化 |
|---|---|---|---|
| DEVICES 硬盘图标 | 22px（y260-281） | 14px（y258-271） | 变小 |
| NETWORK 网络图标 | 22px（y538-559） | 14px（y536-549） | 变小 |
| PLACES 文件夹图标 | 19px（y416-434） | 19px（y410-428） | **不变** |

**根因**：`thunar-icon-size-small.patch` 第 3 hunk 把 `thunar-shortcuts-icon-renderer.c:237` 图标查找尺寸从 `cell_area->width` 强制改成 `16`。但该 renderer 的 `render()` 有**两条路径**：
- `gicon`/`device` 非空（DEVICES/NETWORK 行）→ 走被改的 16px 路径 → 缩到 14px（再被单元格高度压到 14）。
- 否则（PLACES 文件夹行，Desktop/Documents/Trash 等未设 gicon/device）→ **回退父类 `thunar-icon-renderer.c` 默认渲染**（`GTK_ICON_SIZE_SMALL_TOOLBAR`，主题渲染 ~19px）→ **未变**。

故侧边栏现在 **14px（设备/网络） vs 19px（位置文件夹）**——比修前（22 vs 19）**更不一致**。这就是"PLACES 没变小、另两个变小但太小"的根源。

**决策（用户 2026-12-12 13:50 拍板）**：选 **A. 全部统一 16px**——把 PLACES 文件夹行也纳入 16px 路径（给它们设 gicon 或改 fallback），所有侧边栏图标一致且与工具栏/地址栏(16px)对齐；同时放宽行高避免 16px 图标被压到 14。

**A 方案实施（2026-12-12 14:15）**：`thunar-shortcuts-icon-renderer.c` 的 `render()` 按 `gicon`/`device` 是否为空分两条路径——**空则回退父类默认渲染（~19px）**。故让所有行都带 gicon/device 即全部走 16px 路径。`thunar-shortcuts-model.c` 四处补 gicon：
- Desktop → `user-desktop`（原只设 file）
- Trash → `user-trash`（原只设 file）
- 本地文件 bookmark → `folder-remote`（原只在非本地分支设）
- 加 bookmark 的本地分支 → `folder-remote`（同上）

Home/设备/网络/非本地 bookmark 原本就有 gicon/device，无需改。

**v2 实测（`v2_thunar-sidebar-all16.png`，二进制 md5 `ec77fe7`）**：

| 条目 | 旧版(镜像) | v1(patch 3hunk) | **v2(A 方案)** |
|---|---|---|---|
| DEVICES 条目 | 22px | 14px | 14px |
| NETWORK 条目 | 22px | 14px | 14px |
| PLACES Home | 20px | 13px | 13px |
| PLACES Desktop | 19px | 14px | 14px |
| PLACES bookmark | 19px | **18px** | **14px** |

**结论**：v2 全部侧边栏条目图标统一 **~14px（16px 查找值，深色核实测）**，bookmark 从 18px 降到 14px，与 DEVICES/NETWORK/Home 完全一致。侧边栏不再"设备网络变小、位置不动"的不一致。

> **测量说明（2026-12-12 14:30）**：表内 Home 曾误标 12px——Home 是 `go-home` **房子图标**，顶部屋顶浅色且仅 1-2px 宽，被像素计数阈值（`sat>18||lum<150` 且 `cnt>2`）漏掉；改用 `sat>18||lum<140`（`cnt≥1`）重测 Home 实为 **13px**（v1/v2），旧版 20px（24px 查找）。故三版 Home 均与文件夹图标同一次查找（16px/24px），**非实际尺寸差异**，仅房子形状核略窄。所有条目图标 v2 一致（16px 查找，核 13-14px）。

#### 4.3、新需求：NETWORK 整个去掉 + USB/CDROM 屏蔽（2026-12-12 15:10）

> **订正（2026-12-12 15:10）**：本节首稿（未落档）曾把用户意图误读为"USB/CDROM **不**屏蔽（要显示）"并已据此改 `has_drive` 逻辑。用户澄清：**最初说的就是"不要、给屏蔽"**，是我会错意，非用户改主意。已回退 `has_drive`，改为**屏蔽**逻辑。落档以本节为准。

**用户拍板（2026-12-12）**：① NETWORK 整个不要（侧边栏 header + Browse Network + 网络挂载）；② USB/CDROM 不要，给屏蔽（不显示）。合并为**一个 patch** `thunar-network-hide.patch`（NETWORK 是独立逻辑单元，故**不并入** `thunar-icon-size-small.patch`，保持后者纯图标尺寸语义）：

**NETWORK 去掉（`thunar-shortcuts-model.c`，2 hunk）**：
- `init`（原 :293）：删 `thunar_shortcuts_model_shortcut_network (model);` 调用——去掉 "NETWORK" header + "Browse Network" 条目。
- `device_added()` MOUNT_REMOTE 分支（原 :1551）：原设 `shortcut->group = THUNAR_SHORTCUT_GROUP_NETWORK_MOUNTS` 继续插入；改为 `g_object_unref + g_slice_free + return`——网络挂载 device 不加入侧边栏。

**USB/CDROM 屏蔽（`thunar-device-monitor.c`，1 hunk）**：
- `volume_is_visible()` 原判据 `return (can_eject || can_unmount || is_removable || can_mount);`。USB 移动盘/CD 光驱的 drive 满足 `g_drive_is_media_removable()=TRUE`（固定盘为 FALSE），故加：
  ```c
  if (is_removable)
    return FALSE;
  return (can_eject || can_unmount || can_mount);
  ```
  → 可移动介质（光驱/移动盘）一律**不显示**；固定盘（rootfs 等）走原判据不变。**不再需要 `has_drive`**（首稿误读产物，已删除）。

> **订正（2026-12-12 16:58）**：上述 `is_removable` 单独判据在**容器环境是 no-op**——容器无 GDrive（无 udisks2），`g_volume_get_drive()` 返回 NULL → `is_removable` 恒 FALSE → 光驱/USB 仍显示（v3 版缺陷，用户指出）。已加 **id_dev 路径兜底**（见下）。

**USB/CDROM 屏蔽——id_dev 兜底（订正后完整逻辑）**：
- **① 有 GDrive（真实环境 udisks）**：`is_media_removable()=TRUE`（USB 移动盘/CD 光驱）→ 屏蔽。
- **② 无 GDrive（容器/无 udisks）**：`is_removable` 恒 FALSE 失效 → 用 `g_volume_get_identifier(volume, G_VOLUME_IDENTIFIER_KIND_UNIX_DEVICE)` 取 id_dev，匹配 `/dev/cdrom`|`/dev/sr`|`/dev/usb`|`/dev/fd` 前缀 → 屏蔽。**不用 `/dev/sd*`**（真实机器 SATA 固定盘也是 /dev/sda，会误伤）。

**根因（2026-12-12 16:58 插桩定位）**：容器 `/etc/fstab` 有两行 `noauto` 项——`/dev/cdrom → /media/cdrom`（iso9660）、`/dev/usbdisk → /media/usb`（vfat）。GLib **GUnixVolumeMonitor**（编译进 libgio-2.0.a，静态链入 thunar，**不依赖 D-Bus/udisks**）据此为每个 fstab 项生成一个 `GVolume`（id_dev=/dev/cdrom、/dev/usbdisk，drive=NULL，can_eject=1/0）。这就是容器里"USB/CDROM"行的来源。

**诊断证明（插桩 `g_printerr`，md5 `1e81067a`）**：`thunar_device_monitor_init` 枚举 → `THUNAR_DBG init vol_count=2`（cdrom id_dev=/dev/cdrom、usb id_dev=/dev/usbdisk，mount_count=0）；`thunar_device_monitor_volume_is_visible` 的 id_dev 块**提前 `return FALSE`**（故函数末尾调试打印不可达）；`thunar_shortcuts_model_device_added` **从未触发** → 设备快捷方式 = 0。**过滤逻辑运行时确凿生效**。

**"File System" 恒在（非设备）**：`thunar_shortcuts_model_shortcut_devices()` 无条件先加 **"DEVICES" header + "File System"** 项（`drive-harddisk` gicon，group=`DEVICES_FILESYSTEM`），再叠设备。故 USB/CDROM 屏蔽后侧边栏仍显示 "File System"——**这是预期**（用户只要求藏 USB/CDROM，非 File System）。

**最终侧边栏（插桩 SHORTCUT_LIST 证实）**：DEVICES 头 → File System → PLACES 头 → Home/Desktop/Downloads/Trash（place 项 name 异步解析，init 时显示 2 个 `group=32` name=NULL，其余异步加载）。**无 cdrom、无 usb、无 NETWORK**。

**build.sh 钩子**：`thunar()` 里 `thunar-icon-size-small.patch` 之后加 `thunar-network-hide.patch` 应用（幂等守卫锚定 `grep -q "USB/CDROM 屏蔽"` device-monitor.c——该串仅补丁后存在，源码本身无）。

**构建验证**：增量编译通过（`CONSOLE_LOG=no`，rc=0，82-84s）；二进制 `file` = statically linked stripped，`xx-verify --static` OK，md5 **`5aec89f4`**（id_dev 版，可复现——恢复 pristine 重打补丁重编得同一 md5）。

**GUI 验证（`v3_thunar-network-removed.png`，md5 `46b25be2`，rootfs-v3-dbg + Xvnc :10）**：与 v2（`v2_thunar-sidebar-all16.png`，md5 `ec77fe7`，未含本需求）像素 diff——侧边栏条带（x196-368）**仅在 y508-548 有差异**，其余（Home/Desktop/Trash/bookmarks 区域 y160-504）**逐像素一致**。v2 该区有 2 条内容行（y508-512、y536-548 = "NETWORK" header + "Browse Network" 条目），v3 该区**全空**（仅余右缘滚动条伪影常量 n=5）。即：**NETWORK 组已消失，上方条目未受影响**。

> **订正（2026-12-12 16:58）**：上述"无真实 USB/CDROM 卷可渲染"**不确**——容器虽无 udisks/gvfs，但 **GUnixVolumeMonitor 按 `/etc/fstab` 生成 cdrom/usb 卷**（见根因段），USB/CDROM 屏蔽**可在本容器 GUI 复现**。v3 版（`46b25be2`，仅 `is_removable`）因无 GDrive 而 **no-op，USB/CDROM 仍显示**；v4 版（`5aec89f4`，加 id_dev 兜底）侧边栏**无 cdrom/usb**。最终验证截图 `v4_thunar-no-usb-cdrom.png`：侧边栏仅 DEVICES 头 + File System + PLACES 头 + Home/Desktop/Downloads/Trash（无 cdrom/usb/NETWORK）。

#### 4.4、侧边栏/图标尺寸验证方法与坑（用户要求记录，2026-12-12 15:15）

本节是 4.1-4.3 全部分析的**方法学沉淀**——用户明确要求"图标位置/大小验证方法 + 掉过的坑"记进文档，供后续复用。

**① 侧边栏位置（曾误判"未渲染"）**：窗口实际起点 **x≈192**（非 0）；侧边栏在 **`x194-362`**，底色 `(222,226,230)` 浅灰蓝；主区白 `(255,255,255)`；**x0-186 是桌面**（灰 130）。测量侧边栏必须取 `x194-362`，取 `x0-186` 会量到桌面误判为空。

**② 图标本体像素测量**：内容像素判定 `abs(r-222)+abs(g-226)+abs(b-230) > 15`（偏离侧边栏底色）。图标**核心**（非浅色边缘）判定 `sat>18 || lum<140`（`cnt≥1`），按行分组（允许 ≤3 行间隙合并）。图标本体高度 = 分组的 y 范围。

**③ Home 房子图标坑**：`go-home` 顶部屋顶浅色且仅 1-2px 宽，被 `sat>18||lum<150` 且 `cnt>2` 漏掉 → 误标 12px。改用 `sat>18||lum<140`（`cnt≥1`）重测实为 13px。**形状窄核（房子）要放宽阈值/降 cnt 下限**。

**④ A/B 前必须 `upx -d` 旧二进制**：镜像里 thunar 是 **UPX 压缩**（6.4MB→解压 15.7MB），不先解压对比的是压缩壳无意义。`file`/`md5sum` 前先 `upx -d`。

**⑤ 验证容器工具**：rootfs-v3-dbg 内**无 xprop/xwininfo/xwd**（xprop 探测连通性不可用），**有 scrot**（`scrot -z -o <png>` 截全屏）。DISPLAY=:10、DBUS `unix:path=/tmp/dbus-GuNEPHL9ZI`、用户 headless、`TMPDIR=/var/tmp`。

**⑥ pkill 自匹配坑**：`pkill -f "thunar/bin/thunar"` 会匹配**外层 bash -c**（自匹配 SIGTERM，exit 143，命令链断）→ 用 `for p in $(pgrep -x thunar); do kill $p; done`（`pgrep -x` 精确进程名）。

**⑦ 侧边栏两条渲染路径（4.2 根因）**：`thunar-shortcuts-icon-renderer.c` `render()` 按 `gicon`/`device` 是否为空分两路径——非空走 16px 查找（~14px），空回退父类 `thunar-icon-renderer.c` 默认（~19px）。**只改 renderer 查找尺寸不够**，必须让所有行走 gicon/device 才全 16px（A 方案 model 四处补 gicon）。

**⑧ 判成功别信 `oneBuild`**：`err 0, pass` 不可靠，用 `xx-verify --static <bin>` + `file`（应为 `statically linked, stripped`）+ `md5sum` 兜底。

#### 4.5、thunar bulk-rename 工具栏按钮尺寸调整（2026-12-13 08:12）

##### 4.5.1、背景与目标

thunar bulk-rename（`thunar --bulk-rename`）对话框顶部工具栏有 4 个按钮（add-files / remove-files / clear / about）。用户实际截图（rootfs-v3-dbg + Xvnc :10）反馈：按钮高度 **28px**，而下方的重命名模式下拉框 **24px**，4px 差距显得突兀。按钮 28px = 图标 14px + 主题 padding 14px（Greybird / murrine engine 给 GtkToolButton 的按钮 padding）。

目标：把 4 个按钮本身也调小，对齐下拉框（先按 24px，后用户追加要求试 20px）。前置：图标尺寸已在前序工作（`thunar-icon-size-small.patch`）从 16px 改到 14px（`gtk_icon_size_register("thunar-renamer-toolbar", 14, 14)`）。

##### 4.5.2、GTK2 工具栏按钮高度压不下去——5 种方案实测

###### 4.5.2.1、方案表与结果

原工具栏是 `GtkToolbar`（来自 `GtkUIManager` 的 `/toolbar`，4 个 `GtkToolButton`）。逐一尝试，全部无效：

| 方案 | 做法 | 结果 |
|---|---|---|
| A | `gtk_widget_set_size_request(btn, -1, 24)` | 无效——它是**最小值**，GTK 取 `max(最小, 自然高)`，自然高 28px 不变 |
| B | `gtk_style_copy` + `ythickness=0` | 无效——`GtkToolbar` realize 时缓存 `priv->style`，之后 `set_style` 不更新；且 theme engine 从 gtkrc 读 padding |
| C | gtkrc `ythickness=0` / `focus-padding=0` | 工具栏区有变化（14px vs 14d 在 y280-360 diff 8283 像素），但按钮高度无法可靠确认缩小 |
| D | murrine engine `border = {0,0,0,0}` | 无可见按钮变化 |
| E | `gtk_button_set_relief(NONE)` | 无效果——`gtk_bin_get_child(GtkToolButton)` 返回的是图标（非 GtkButton），`GTK_IS_BUTTON` 判定失败，代码未触发 |

###### 4.5.2.2、根因：GtkToolButton 高度由主题引擎控制

GTK2 的 `GtkToolButton` 高度 = 图标 + 主题（Greybird 的 murrine engine）给的按钮 padding，**代码层 API（set_size_request / style / relief）和 gtkrc 都压不过**；`GtkToolButton` 本身不是普通 `GtkButton`，没有可设 relief 的内部按钮。

**测量坑**：早期 A/B 用高阈值（40）像素扫描，把对话框标题栏/树表头误当按钮测，得出"按钮 24px 没变"的错误结论。后改用低阈值 + 精确列（ASCII 渲染辅助）才定位到真实按钮框。

##### 4.5.3、结构性改造：GtkToolbar → GtkHBox + 普通按钮

###### 4.5.3.1、改造思路

既然 `GtkToolButton` 高度受主题控制，就**不用 GtkToolbar**，改用 `GtkHBox` 装 4 个普通 `GtkButton`：每个按钮 `gtk_image_new_from_stock(stock, 14px)`（图标尺寸可控）+ `gtk_button_set_relief(GTK_RELIEF_NONE)`（去边框）+ `gtk_widget_set_size_request(btn, -1, 20)`；点击回调 `gtk_action_activate(action)`，复用原有 GtkAction（add-files / remove-files / clear / about），快捷键 / sensitive 绑定不变；`toolbar` 变量改为指向 HBox，保留后续 `exo_binding`（standalone→visible）与 sensitive 绑定（原 468/596 行的 `toolbar` 引用）。

###### 4.5.3.2、代码落点（`thunar-renamer-dialog.c`）

1. 新增两个 static helper：`thunar_renamer_tool_button_label`（去 `_` 快捷键下划线）、`thunar_renamer_tool_button_clicked`（`gtk_action_activate` 包装）。
2. 原"add the toolbar to the dialog"块（取 `/toolbar` + pack + `set_icon_size`）整体替换为 HBox + 按钮构建块。
3. `gtk_widget_show_all (toolbar)` 在 pack 后调用（见 4.5.3.3）。

###### 4.5.3.3、show_all 修复（按钮不可见）

**首次改造（14g）按钮整排不可见**。根因：该对话框全文 21 处都是**定向** `gtk_widget_show(widget)`，**没有 `gtk_widget_show_all`**；原 UIManager 工具栏自带显示，手动建的 `GtkButton` 从未被 show → 不可见。修法：pack 后加 `gtk_widget_show_all (toolbar)`，修复后（14h）按钮出现。

###### 4.5.3.4、标签未渲染 → 改图标式 + tooltip

原计划按钮显示图标 + 标签。实测 `gtk_button_set_label` 后标签**未渲染**（14h 带标签版与 14i 纯图标版按钮区像素**完全一致**）。改为**图标式按钮**：去掉 `gtk_button_set_label`，改用 `gtk_widget_set_tooltip_text(btn, label)` 挂提示。图标（add/remove/clear/about）自解释，符合紧凑工具栏惯例。

##### 4.5.4、20px 请求无效——自然高 24px

###### 4.5.4.1、实测：24px 与 20px 请求像素相同

用户要求再试 20px。把 `set_size_request(btn, -1, 20)` 重编（14j）后：14i（24px 请求）与 14j（20px 请求）按钮区**像素完全一致**（diff 仅在下方树表头 y188-196）；按钮边界实测（x=235 列）：y141 深色边框 → y142-163 浅色 → y164 深色边框，即 **≈24px**。结论：按钮**自然高 24px**（图标 14 + 主题 padding ~10），`set_size_request` 是**最小值**，压不到 20px；`relief=NONE` 也没去掉 murrine 画的 1px 边框。

###### 4.5.4.2、根因与可选路

要真正到 20px，三条路（待用户拍板，当前"先这样"停在 24px）：a 图标 14→10px（按钮自然 20px，但图标变小）；b `GtkButton`→`GtkEventBox`（无主题 padding）+ `set_size_request(20)`（精确 20px，但无按钮背景/悬停）；c 接受 24px（正好对齐下拉框 24px）。

##### 4.5.5、最终落仓与验证

###### 4.5.5.1、提交明细

- `compile/src/v-xfce4/thunar-icon-size-small.patch`（commit `a3e4e91f`）：renamer-dialog 段整体替换为结构改造（原 `gtk_toolbar_set_icon_size(..., GTK_ICON_SIZE_SMALL_TOOLBAR)` 单行删除，换 HBox + 普通按钮）。
- `compile/src/v-xfce4/build.sh`（commit `240f0d8a`）：幂等守卫从锚 `GTK_TOOLBAR (toolbar), GTK_ICON_SIZE_SMALL_TOOLBAR` 改为锚 `thunar_renamer_tool_button_label`（原串随结构改造消失，否则守卫恒假、补丁反复重打）。
- 补丁验证：在 pristine tarball 上先打 `thunar-icon-force-size.patch` 再打本补丁 → 干净应用，产物与改造源码 `diff -q` **完全一致**。

###### 4.5.5.2、截图（`docs/img/tmp/thunar-icon-size/`）

- `v5_thunar-bulkrename-12px-both.png` / `v5_thunar-bulkrename-8px-both.png`（commit `00258d93`）：12/8px 图标双窗口。
- `v5_thunar-bulkrename-14px-both.png`（commit `a3741de7`）：14px 图标（原 GtkToolbar 28px 按钮）。
- `v5_thunar-bulkrename-14px-structural-both.png`（commit `2f2fb727`）：结构改造首版——**按钮不可见**（show_all 前，14g）。
- `v5_thunar-bulkrename-14px-buttons24-both.png`（commit `bd5e4c21`）：show_all 修复 + 图标式 24px 按钮（14i）。
- `v61_thunar-bulkrename-14px-buttons20-both.png`（commit `20b08b58`）：20px 请求截图（实测仍 24px，14j）。

###### 4.5.5.3、遗留项

20px 真值未达（自然高 24px），需按 4.5.4.2 的 a/b 二选一或接受 24px；结构改造版尚未在**用户真实桌面 / CI 新镜像**做最终验收（AGENTS 3.4 ⑨ 协同演进）；bulk-rename 剥离独立程序仍待用户拍板（见 一.3）。

##### 4.5.6、关键 gotcha（给后续智能体）

- **该对话框用定向 `gtk_widget_show`，无 `show_all`**——手动新建的子控件必须自己 `gtk_widget_show_all`，否则整排不可见。
- **GTK2 `GtkToolButton` 不是普通 `GtkButton`**：`gtk_bin_get_child` 返回图标而非按钮，`relief` 等 API 对内部按钮无效；高度由主题 engine 控制，`set_size_request` 是"最小"非"精确"。
- **`gtk_button_set_label` 在本环境未渲染**（14h 与 14i 按钮区像素一致）——要标签就用 tooltip。
- **像素测量**：高阈值（40）会漏掉浅色按钮边框、且易误量标题栏/树表头；用低阈值 + ASCII 渲染定位真实控件边界更可靠。
- 本记录所有验证均在本地 `thunar-iconfix-verify` 容器（Xvnc :10），最终以 CI 新镜像用户实测为准。

---


## 二、engrampa-server 去除评估与实施（2026-12-09）

### 1、engrampa-server 作用 / 交互 / 去除影响评估（2026-12-09 20:15）

#### 1.1、它是什么

`engrampa-server` = `engrampa` 全部对象（`COMMON_SOURCES`）+ `server.c` 独立编译的**静态二进制**（14M，与 engrampa 本体同体积）。源码 `src/Makefile.am:4` 无条件 `libexec_PROGRAMS = engrampa-server`，**无 configure 开关**（无 `--enable-server`）。

它是一个 **D-Bus 服务端**：

- 注册总线名 `org.mate.Engrampa`（server.c:31）、对象路径 `/org/mate/Engrampa`（server.c:32）、接口 `org.mate.ArchiveManager`（server.c:37）
- 提供远程归档操作：`create` / `create_single_file` / `extract`（server.c:236-247）
- 与 engrampa 共享同一套窗口/归档逻辑（`COMMON_SOURCES`），只是入口不同（`main.c` vs `server.c`）——`engrampa_SOURCES = COMMON_SOURCES + main.c`，`engrampa_server_SOURCES = COMMON_SOURCES + server.c`（Makefile.am:192-203）

#### 1.2、与 engrampa 的交互

**engrampa 本体完全不引用它**：

- `main.c`/`COMMON_SOURCES` 无任何 `g_dbus_connection`/`g_bus`/`org.mate.Engrampa` 客户端代码（grep 实证：仅 server.c/test-server.c 有 D-Bus；dlg-package-installer.c 是 PackageKit 已 `--disable-packagekit` 禁用；fr-archive.c 的 "remote" 是远程文件传输变量名，非 D-Bus）
- `strings` 二进制无 `engrampa-server`

交互**仅通过 dbus-daemon 激活**：

```
org.mate.Engrampa.service  (Exec=/usr/local/static/engrampa/libexec/engrampa-server)
   └─ 软链到 /usr/share/dbus-1/services/ (clear.sh:57-59)
       └─ 有客户端请求 org.mate.Engrampa 名 → dbus-daemon 启动 engrampa-server
```

用于**单实例/远程转发**——MATE 文件管理器（caja）"打开方式"二次调用时并入已有窗口，而非新起进程。

#### 1.3、本镜像实际会不会用到？

**基本不会**。本镜像文件管理器是 **pcmanfm（libfm）**，非 MATE caja。pcmanfm 打开方式走 GAppInfo → `.desktop` 的 `Exec=engrampa` → **直接启动 engrampa 二进制**，不经过 D-Bus。本镜像**没有任何 MATE/caja 客户端**会请求 `org.mate.Engrampa` 名 → **engrampa-server 永远不被激活**，是 14M 静态纯负担。

#### 1.4、去除改造方案

- **build.sh `engrampa()` 函数**——删两段 cp（`libexec/engrampa-server` + `share/dbus-1/services/org.mate.Engrampa.service`）
- **无需 configure 开关**（无 `--enable-server`）；make 仍会编 server，可加 `make libexec_PROGRAMS=` 覆盖省编译
- **clear.sh 的 dbus-1/services 规则保留**——通用规则（`find ... | grep "\.service$"`），dunst 等也可能用，删了无益
- **`libexec/engrampa/{isoinfo.sh,rpm2cpio}` 保留**——ISO/RPM 处理必需，与 server 无关

#### 1.5、去除影响

| 项 | 说明 |
|---|---|
| **engrampa 本体功能** | **完全不受影响**（build.sh 注释明确：降级为每启动一个独立进程，本体功能不受影响） |
| **失去** | 单实例/远程转发——未来若接入 MATE 环境或有 D-Bus 客户端请求 `org.mate.Engrampa`，无法并入已有窗口 |
| **收益** | 省 **14M** 静态体积（server 与 engrampa 同体积） |
| **本镜像下实际损失** | **无**（无 MATE 客户端激活它，纯负担） |

**结论**：engrampa-server 在本镜像（pcmanfm/libfm 环境）下是**纯 14M 负担**，去除零功能损失、本体不受影响。唯一的理论损失是未来接入 MATE/caja 时的单实例能力。

### 2、实施结果——build.sh 不编译不部署 + 编译验证（2026-12-09 20:25）

#### 2.1、build.sh 改动

`compile/src/v-engrampa/build.sh` `engrampa()` 函数两处：

- **make 段加 `libexec_PROGRAMS=`**：覆盖 automake 默认，make 期不编 `engrampa-server`（源码 `Makefile.am:4` 是无条件 `libexec_PROGRAMS = engrampa-server`，无 configure 开关，只能 make 变量覆盖）
- **cp engrampa-server + service 段注释**：原 `2026-12-05` 补装的 `libexec/engrampa-server`（14M）+ `share/dbus-1/services/org.mate.Engrampa.service` 两段 cp 全注释（保留注释备查，未来接 MATE/caja 可反注释恢复）

#### 2.2、编译验证（干净环境 `builder-pcmanfm-verify`，88 秒）

`TARGETPATH=/usr/local/static/engrampa sh /src/v-engrampa/build.sh engrampa` → `err 0, pass`（`BUILD_EXIT=0`，88 秒）。

| 验证项 | 结果 |
|---|---|
| `bin/engrampa` 编译产出 | ✅ 13.4M，`xx-verify --static` rc=0 PASS |
| `libexec/engrampa-server` | ✅ **不存在**（已去除，cp 注释 + make 不编） |
| 源码树 `src/engrampa-server` | ✅ **未编译**（`libexec_PROGRAMS=` 生效，make 期无 server 产物） |
| `libexec/engrampa/{isoinfo.sh,rpm2cpio}` | ✅ 保留（565B + 863K，ISO/RPM 处理必需，与 server 无关） |
| `share/dbus-1/services/org.mate.Engrampa.service` | ✅ **不存在**（已去除） |
| locale | 106 langs 正常 |

#### 2.3、结论

build.sh 不编译 + 不部署 engrampa-server 后，**engrampa 本体编译通过、真静态（xx-verify PASS）、13.4M**；`engrampa-server` 二进制与 `org.mate.Engrampa.service` 均不再产出；`libexec/engrampa/{isoinfo.sh,rpm2cpio}` 等必需文件保留。省 14M 静态体积，本镜像（pcmanfm/libfm 环境）零功能损失。

## 三、arm64 批次构建问题：xfce4/xlunch 静态链接错误 + geany 部署缺数据文件（2026-12-10）

### 1、arm64 alpine-compile-3-dbg 最新批次报告实查（2026-12-10 19:46）

#### 1.1、报告结论 + 两个真实失败根因（2026-12-10 19:46）

`undock --platform linux/arm64` 取 `hkccr...alpine-compile-3-dbg` 最新（digest `ae1d7815`，2026-12-10 09:14 批次），读 `rootfs/usr/local/static/.report/`。

**① 检测修复已在真实构建生效**：`app-new.txt` / `app-old.txt` 头部均为 `(arm64)` / `want: e_machine=183`，全部二进制 `em=183 static`、`BAD 0`——**之前全 FORMATBAD 的误判消失**（Dockerfile TARGETPLATFORM + report-app.sh em32 case 生效，见 12031550-cross-check02 一章 2节）。

**② app-new（当前批：geany/pcmanfm/tigervnc/tint2）**：`APPS 4 BIN 9 BAD 0`，`CONCLUSION: SUCCESS`。

**③ app-old：`APPS 30 BIN 96 BAD 0`，`CONCLUSION: FAILED`，`FAILED_LIST: xfce4, xlunch`**——两个都是 **`FAIL-NOBIN`**（产物目录无 bin），**真实构建失败**（非误判）；其余 28 组件全 `em=183 static` 无异常。

##### 1.1.1、xfce4：`-lgarcon-gtk2-1` 缺失（2026-12-10 19:46）

```
/usr/bin/linux-arm64-ld: cannot find -lgarcon-gtk2-1: Invalid argument
/usr/bin/linux-arm64-ld: have you installed the static version of the garcon-gtk2-1 library ?
clang-12: error: linker command failed with exit code 1
>>> [aarch64] STATIC LINK FAILED: xfce4-display-settings
```

- `FAIL-NOBIN xfce4`（`/rootfs/usr/local/static/xfce4` 无 bin）；错误链 `LOGDIR .logs/aarch64/doExec/v-xfce4`、`FAIL_MODULE xfce4settings (rc=1)`、`FAIL_LOG xfce4settings.log`。
- 根因：`v-xfce4/build.sh:155` 链 `-lgarcon-gtk2-1`，但 **`libgarcon-gtk2-1.a` 在 aarch64 sysroot 缺失**（garcon 附属 GTK2 库未装/未兜底）。`build.sh:549-552` 已有 2026-12-07 递归 `.a` 兜底，本批仍缺 → **待查 garcon 的 gtk 子库 `.a` 是否产出/为何未兜底**。

##### 1.1.2、xlunch：`jpeg_*` undefined reference（缺 `-ljpeg`）（2026-12-10 19:46）

```
libImlib2.a(jpeg.o): undefined reference to `jpeg_std_error' / `jpeg_CreateDecompress' / `jpeg_read_header' / ... （17 个 jpeg_*）
clang-12: error: linker command failed with exit code 1
```

- `FAIL-NOBIN xlunch`；错误链 `LOGDIR .logs/aarch64/doExec/w-xlunch`、`FAIL_MODULE xlunch (rc=1)`、`FAIL_LOG xlunch.log`。
- 根因：`w-xlunch/build.sh:176` 把 builtin `jpeg.o` 注入 `libImlib2.a`（`build.sh:228` 链 `-lImlib2`），但 **链接行无 `-ljpeg`** → `jpeg_*` 未解析（png 有 `-lpng` 在 OB_LIBS，jpeg 没有）。

**待修**：xlunch 链接行加 `-ljpeg`；xfce4 查 `libgarcon-gtk2-1.a` aarch64 缺失链路。

#### 1.2、修复实施与验证（2026-12-10 20:45）

> **订正（2026-12-10 20:45）**：1.1 两处根因已定位并修复（见下），"待修"（1.1 末行）作废。

##### 1.2.1、xlunch：链接行加 `-ljpeg`（✅ 已修已验证）

- 修复：`w-xlunch/build.sh` `OB_LIBS` 加 `-ljpeg`（png 已带 `-lpng`，jpeg 漏；`libImlib2.a` 的 `jpeg.o` 带 JPEG 支持需 `jpeg_*` 符号）。
- 验证：builder-g224（gtk224-3 基准，`TARGETARCH=arm64` 交叉）`sh /src/w-xlunch/build.sh xlunch` → `BUILD_RC=0`，产物 `/usr/local/static/xlunch/bin/xlunch`（9.7M）`xx-verify --static` rc=0、`file` = `ELF 64-bit ARM aarch64 statically linked stripped`。

##### 1.2.2、xfce4：garcon 伴生库跳过坑（✅ 已修已验证）

- **根因（1.1.1 的"待查"已解）**：`xfce_lib` 只判主库 `libgarcon-1.a`——伴生库 `libgarcon-gtk2-1.a` 缺失时**整组件 skip 不重建**（实测：删伴生库、留主库 → `xfce_lib` 报 "present, skip"、伴生库不回）。
  - base 镜像 `alpine-builder-gtk224-3` sysroot **无 garcon**（fresh CI 本应重建）；实跑 garcon 交叉构建**能产出**伴生库（源码树 `garcon-gtk/.libs/libgarcon-gtk2-1.a` 30.6K、兜底 `find` 也拷到 sysroot）→ **1.1.1 的缺库 = skip 造成**（sysroot 已有主库的增量态），非 garcon-gtk 构建失败。
- 修复：`v-xfce4/build.sh` `xfce_lib` 加 `XFCE_LIB_EXTRAS`（空格分隔伴生 .a 名）——skip 判据改为**主库+伴生库全在才 skip**；构建后置校验也判伴生库（仍缺 → `exit 1` 显式 fail，不再静默装主库继续）。`b_deps` garcon 调用前 `export XFCE_LIB_EXTRAS="libgarcon-gtk2-1.a"`、调用后 unset。
- 验证：
  - 复现 skip 态（主库在、伴生缺）+ 修复后 `xfce_lib garcon` → **不再 skip、重建**，伴生库落 sysroot（30.6K）。
  - 双库全在 → 仍正常 skip（"present, skip"，无回归）。
  - `sh /src/v-xfce4/build.sh xfce4settings`（arm64 交叉）→ `OK: xfce4-display-settings`、`All 1 binary static verified`，产物 13.9M（此前 1.1.1 的 `cannot find -lgarcon-gtk2-1` 不再出现）。

> **订正（2026-12-10 21:10）**：1.2.2 的"跳过坑"是**表象/次因**——实跑 fresh（干净 sysroot）`b_deps` 复现 `XFCE EXTRA CHECK FAILED: garcon-0.4.0 (libgarcon-gtk2-1.a)`，**真因是 `.la` libdir 未改 sysroot**（`xx_la_fix` 未在 `xfce_lib` 调用）→ garcon-gtk 的 libtool 链失败（见 1.3）。1.2.2 的 `XFCE_LIB_EXTRAS` 修复**仍保留**（防御性：skip/后置校验判伴生库，防止只判主库漏伴生缺）。

#### 1.3、真因复核：`.la` libdir 未改 sysroot（`xx_la_fix` 缺）——fresh b_deps 实查（2026-12-10 21:10）

> **订正（2026-12-10 21:10）**：1.1.1 的"garcon-gtk 未产出"根因 = **libtool 链依赖库 `.la` 的 `libdir` 还是 native 路径**（装 sysroot 但 `.la` 写 `/usr/local/lib`）→ garcon-gtk 的 `libtool: link: \`/usr/local/lib/libxfce4util.la' is not a valid libtool archive`（warning: `.../libxfce4util.la' seems to be moved`）→ `garcon-gtk/.libs/libgarcon-gtk2-1.a` 不产出。**与"skip 坑"无关**（1.2.2 的表象）。

- **实查（fresh `alpine-builder-gtk224-3` 容器 + `TARGETARCH=arm64` 交叉 `b_deps`）**：
  - `make` 全量跑到 `garcon-gtk`：`libtool: link: warning: \`/aarch64-.../usr/local/lib/libxfce4util.la' seems to be moved` + `\`/usr/local/lib/libxfce4util.la' is not a valid libtool archive` → `Makefile:556: libgarcon-gtk2-1.la Error 1` → `.libs/` 空。
  - `libxfce4util.la` 的 `libdir='/usr/local/lib'`（native），应 `libdir='/aarch64-.../usr/local/lib'`（sysroot）。
  - **`w-xlunch/build.sh:90` 有调 `xx_la_fix`（imlib2 交叉），但 `v-xfce4/build.sh` 的 `xfce_lib` 从未调**——缺这一步。
- **修复（commit `bba4467b`）**：`xfce_lib` 在 `.pc` 兜底后、`test -f $CHK` 前加 `xx_la_fix`（仿 w-xlunch；本次库+前面已装库的 `.la` 一并改 sysroot 相对）。
- **验证（fresh 容器 arm64 交叉）**：`xx_la_fix` 改 `libdir='/aarch64-.../usr/local/lib'`（11→13 个 .la）→ garcon `make` 产出 `garcon-gtk/.libs/libgarcon-gtk2-1.a`（30.6K；剩余 make 失败只在 `tests/test-menu-parser` 交叉链 `Relocations in generic ELF (EM:183)`——预期 daemon/test 子目标，`make WARN` 吞）→ 重跑 `b_deps` RC=0、`libgarcon-gtk2-1.a` 落 sysroot（30.6K）→ `xfce4settings` RC=0、`OK: xfce4-display-settings`、`All 1 binary static verified`、产物 `ELF aarch64 statically linked stripped` 13.9M。

#### 1.4、tint2 交叉未 strip（文件过大）——cmake toolchain 补 `-Wl,--strip-all`（2026-12-10 21:12）

- **症状（新报告 2026-12-10）**：`tint2 33.9M`、`tint2conf 40.8M`（`em=183 static` 但文件巨大）。
- **根因**：`w-tint2/build.sh` 交叉 cmake toolchain `set(CMAKE_EXE_LINKER_FLAGS "-static")` **无 `-Wl,--strip-all`**；cmake 不读 `LDFLAGS` env（autotools 惯例），故 tint2/tint2conf 带调试符号链接（未 strip）。
- **修复（commit `d7a9b588`）**：toolchain `CMAKE_EXE_LINKER_FLAGS "-static -Wl,--strip-all"`（仅交叉生成 toolchain，native 零影响）。
- **验证（arm64 交叉）**：`tint2 10.0M`、`tint2conf 14.1M`；`file` = `ELF aarch64 statically linked stripped`、`nm` 符号数 0、`xx-verify --static` rc=0。

#### 1.5、xfce4settings（disp-manager）装后无 applications/ desktop——补 intltool-merge 装入口（2026-12-11 11:05）

- **现象**：`xfce4-display-settings`（显示设置，即 disp-manager）装到 `$TARGETPATH` 后，`share/applications/` 下**无 desktop 文件**——桌面"显示设置"入口缺失。
- **根因**：`v-xfce4/build.sh` 的 `xfce4settings()` **只装 bin（`link_bin`）+ locale（msgfmt）**，从未装 desktop——既无 `make install-data`，也无手动 cp。而 automake 权威清单里有 `install-desktopDATA`：源 `dialogs/display-settings/xfce-display-settings.desktop.in`（**无 "4"、`.in` 单后缀**，非 `.in.in`），经 `intltool-merge -d po/` 合并翻译生成 `xfce-display-settings.desktop`，装 `$(datadir)/applications`。同文件 mousepad 早就是 `intltool-merge`+cp 搞法，xfce4settings 漏了这一步。
- **修复（commit `191f30cb`）**：`xfce4settings()` 在 xx-verify 前插入 desktop 安装（照 mousepad）：`intltool-merge -d $SRC/po $SRC/.../xfce-display-settings.desktop.in → .desktop`，再 `cp` 到 `$TARGETPATH/share/applications/`。
- **验证（隔离实跑 intltool-merge + cp 段）**：产出完整翻译的 `xfce-display-settings.desktop`（52 语言，`Name[zh_CN]=显示`、`Comment[zh_CN]=配置屏幕设置和布局`、`Exec=xfce4-display-settings`、`Icon=video-display`），正确落 `share/applications/`。
- **注**：本次静态链在 builder-g224 因 `/usr/lib/` arm64 污染失败（环境问题，非本次 desktop 改动），未能跑通"静态链→desktop"全链，仅隔离验证 desktop 生成+安装段；CI 干净环境不受污染影响，全链应通。

#### 1.6、thunar：desktop 本就有、thunar-settings 脚本被漏——bin_SCRIPTS 非 install-data 数据（2026-12-11 11:15）

- **现象**：用户报"thunar 没 desktop 文件、thunar-settings 没二进制"。实证（builder-g224 `/usr/local/static/thunar/`）后澄清与 xfce4settings 情况**不同**：
  - **desktop 本就有**：`share/applications/thunar-settings.desktop`（5475 字节，60 语言翻译 `Name[zh_CN]=文件管理器`、`Exec=thunar-settings`、`Icon=system-file-manager`），`make install-data` 已装齐——**不是 desktop 缺失**。
  - **thunar-settings 确实缺**：`bin/` 下只有 `thunar`（14.9M），无 `thunar-settings`。
- **根因**：`thunar/Makefile.am` 里 `thunar-settings` 是 **`bin_SCRIPTS`**（configure 从 `thunar-settings.in` 生成的 333 字节 shell 脚本，调 `dbus-send org.xfce.FileManager.DisplayPreferencesDialog`），**非 `bin_PROGRAMS` 二进制**。`make install-data` 只装数据（desktop/pixmaps）、**不装 SCRIPTS**（SCRIPTS 走 `install-exec`，而 `install-exec` 会触发二进制重链/失败，故 build.sh 只跑 `install-data`）→ 脚本被漏。**它天生就是脚本，不是"静态链漏了二进制"**。
- **修复（commit `7757be86`）**：`thunar()` 的 `make install-data` 后补 cp——`[ -f $SRC/thunar/thunar-settings ] && cp -f $SRC/thunar/thunar-settings $DEST/bin/thunar-settings`（脚本已由 configure 生成在源码树，直接拷进 bin）。
- **验证（隔离实跑 cp 段）**：`thunar-settings`（333 字节，`#!/bin/sh`、dbus-send DisplayPreferencesDialog，可执行）正确落 `bin/`；desktop 仍在。
- **注**：desktop 由 `install-data` 装齐无需另补；本次仅补脚本。脚本非静态产物，`xx-verify --static` 不适用（只验 `thunar` 主二进制）。

> **订正（2026-12-11 11:28）**：1.6 的"desktop 本就有"结论**片面/错**——当时只查到 `thunar-settings.desktop`（子目录 `make -C thunar install-data` 装的）就误以为齐了。用户复核"thunar.desktop 没有"才暴露**3 个主入口 desktop 全缺**（`Thunar.desktop`/`Thunar-folder-handler.desktop`/`Thunar-bulk-rename.desktop`），根因见 1.7。1.6 的"thunar-settings 脚本被漏"结论仍成立，仅"desktop 本就有"须按本订正收窄为"仅 thunar-settings.desktop 有、主入口 desktop 缺"。

#### 1.7、thunar 3 个主入口 desktop 全缺——顶层 install-data 从未跑 + @HELPERDIR@ 占位（2026-12-11 11:28）

- **现象**：`share/applications/` 只有 `thunar-settings.desktop`，**文件管理器主入口 `Thunar.desktop` 缺失**（用户报"thunar.desktop 没有"）。
- **根因**：Thunar 的 3 个主 desktop 由**根目录 `Makefile` 的 `install-desktopDATA`** 装（`Makefile.am:62-70`：`desktop_in_in_files = Thunar.desktop.in.in / Thunar-bulk-rename.desktop.in.in / Thunar-folder-handler.desktop.in.in`，两步生成：① `sed s/@HELPERDIR@/$(HELPER_PATH_PREFIX)/` 把 `.in.in`→`.in`；② `intltool-merge` 合 po 翻译 `.in`→`.desktop`）。而 `build.sh` 只跑 `make -C thunar install-data`（**子目录**，仅装 `thunar-settings.desktop`），**顶层 install-data 从未跑** → 3 个主 desktop 全缺。
- **附带坑**：`Thunar-bulk-rename.desktop.in.in` 的 `Exec=@HELPERDIR@/Thunar/ThunarBulkRename %F`，`@HELPERDIR@`=`HELPER_PATH_PREFIX`=`libdir`=`$DEST/lib`。若跳过 sed 直吃 intltool-merge，占位符原样进 `.desktop`（隔离实测踩到）。且其指向的 `ThunarBulkRename` 也是 `thunar_scripts_SCRIPTS`（`ThunarBulkRename.in` 生成的脚本，`exec @bindir@/Thunar --bulk-rename`），`install-data` 同样不装 → 需一并补。
- **修复（commit `aeff075c`）**：`thunar()` 的 install-data 段后加：
  - 3 个主 desktop：`sed s/@HELPERDIR@/$DEST/lib/` 得 `.desktop.in` → `intltool-merge -d po` → `$DEST/share/applications/`。
  - `ThunarBulkRename` 脚本：`sed s/@bindir@/$DEST/bin/` 得脚本 → `$DEST/lib/Thunar/ThunarBulkRename`（chmod +x）。
- **验证（隔离实跑 sed+intltool-merge+cp 段）**：3 个 desktop 全产出——`Thunar.desktop`（9426B，`Name[zh_CN]=Thunar 文件管理器`、`Exec=thunar %F`）、`Thunar-folder-handler.desktop`（8723B，`Name[zh_CN]=用 Thunar 打开文件夹`）、`Thunar-bulk-rename.desktop`（7837B，`Name[zh_CN]=批量重命名`、`Exec=$DEST/lib/Thunar/ThunarBulkRename %F` 占位已替换）；`ThunarBulkRename` 脚本 `@bindir@` 已替换（`exec $DEST/bin/Thunar --bulk-rename "$@"`）落 `lib/Thunar/`。
- **注**：desktop/脚本均非静态产物，`xx-verify --static` 不适用；只验主二进制 `thunar`。

#### 1.8、thunar 四个运行时功能不可用——脚本大小写/D-Bus service/exo-open/sbr renamer provider（2026-12-11 14:55）

用户实测镜像里 thunar 装上了，但 4 个功能点不了：① `ThunarBulkRename` 脚本找不到程序；② `thunar-settings` 报 `ServiceUnknown`；③ 右键"在终端打开"不行；④ `thunar --bulk-rename` 界面提示"没有模块"。四者根因独立，逐个查实修复。干净基准容器 `builder-thunar2`（`alpine-builder-gtk224-2` digest `06988151`，`b_deps`→`thunar` 全链）实测 `THUNAR_RC=0`、`thunar 1.6.18 static verified`。

##### 1.8.1、ThunarBulkRename 脚本大写 `Thunar` 找不到程序（2026-12-11 14:25）

- **根因**：`ThunarBulkRename.in` 内容 `exec @bindir@/Thunar --bulk-rename "$@"`——二进制名是大写 `Thunar`，但产物 `bin_PROGRAMS=thunar`（**小写**）→ `exec .../bin/Thunar` 找不到程序。1.7 的 sed 只替换了 `@bindir@`，没改大小写。
- **修复（commit `86d515c7`）**：`ThunarBulkRename` 的 sed 加 `-e "s,/Thunar ,/thunar ,g"`（`exec` 行 `.../bin/Thunar --bulk-rename`→`.../bin/thunar --bulk-rename`）。
- **验证**：容器实测脚本 exec 行 `exec /usr/local/static/thunar/bin/thunar --bulk-rename "$@"`（小写）。

##### 1.8.2、`thunar-settings` 报 `org.xfce.FileManager ... ServiceUnknown`（2026-12-11 14:25）

- **现象**：`thunar-settings` 报 `Error org.freedesktop.DBus.Error.ServiceUnknown: The name org.xfce.FileManager was not provided by any .service files`。
- **根因**：`thunar-settings` 脚本 `dbus-send --dest=org.xfce.FileManager ... DisplayPreferencesDialog`，靠 D-Bus **service 文件**激活 thunar。源码有 `org.xfce.FileManager.service.in`/`org.xfce.Thunar.service.in`（`Exec=@bindir@/Thunar --daemon`），但 `install-data` 不装（走 `install-dbusDATA`）→ 无 service 文件 → D-Bus 不知 `org.xfce.FileManager` 由谁提供。
- **修复（commit `86d515c7`）**：`thunar()` 补装两 service：`sed s,@bindir@,$DEST/bin,` + `s,/Thunar ,/thunar ,g`（同为小写坑）→ `$DEST/share/dbus-1/services/`。`clear.sh` 末尾动态 `find .../dbus-1/services/*.service` 软链到 `/usr/share/dbus-1/services/`，产物有就自动链。
- **验证**：两 service 的 `Exec` 均为 `/usr/local/static/thunar/bin/thunar --daemon`（占位+小写已替换）。

##### 1.8.3、右键"在终端打开"不行——缺 `exo-open` 二进制（2026-12-11 14:42）

- **根因**：`thunar/thunar-exec.c:140` 硬编码 `exo-open --launch TerminalEmulator`——调**外部 `exo-open` 可执行**（PATH 查找）。而静态构建只编了 `libexo-1.a`（xfce_lib exo stage），**从没编 `exo-open` 二进制**（`exo-open/` 是 `bin_PROGRAMS`）→ 运行时 PATH 无 `exo-open` → 终端打开失败。
- **修复（commit `fa8afcea`）**：`thunar()` 补编 `exo-open`：源码树 `$SRCROOT/xfce-build/exo-0.10.6`（b_deps 编 exo 时下载，同 stage 保留），`libexo-1.a` 已含 `exo_execute_preferred_application` 等符号（nm 实证）。cflags `-DHAVE_CONFIG_H -I$EXOSRC -I$EXOSRC/exo -DPACKAGE_LOCALE_DIR -DGETTEXT_PACKAGE` + `pkg-config --cflags gtk+-2.0 libxfce4util-1.0 gio-2.0 gio-unix-2.0`（`gdesktopappinfo.h` 属 gio-unix，漏加报 not found），`xx-clang -static` 链 `static_gtk_libs`。另装 4 个 preferred-application desktop（`exo-file-manager/mail-reader/terminal-emulator/web-browser.desktop`，intltool-merge 合 po）。
- **验证**：`exo-open` 13.4M `statically linked, stripped`、`xx-verify --static` 通过；4 个 desktop 全产出。
- **踩坑**：cflags 漏 `gio-unix-2.0` → `gio/gdesktopappinfo.h` not found；漏 `-DPACKAGE_LOCALE_DIR` → `undeclared identifier`。逐层暴露、逐个补。

##### 1.8.4、`thunar --bulk-rename` 界面提示"没有模块"——缺 sbr renamer provider（2026-12-11 14:52）

- **根因**：bulk-rename 是**内置**功能（`main.c` 的 `opt_bulk_rename` → `thunar_application_bulk_rename`），但其重命名对话框靠 `thunarx_provider_factory_list_providers(..., THUNARX_TYPE_RENAMER_PROVIDER)` 取可用 renamer，而这些 provider 由 **GModule 从 `plugins/*.so` 加载**（`thunarx-provider-factory.c:141 load_modules` 扫 `THUNARX_DIRECTORY` 下 `.so`）。提供 renamer 的是 **thunar-sbr 插件**，configure 用 `--disable-sbr-plugin` 屏蔽、静态链也没编它 → provider 列表空 → 界面"没有模块"。
- **修复（commit `69a6c13f`）**：照 `THUNARX_STATIC_UCA` 先例静态内置注册 sbr。新建 `thunar-static-sbr.patch`：
  - `plugins/thunar-sbr/thunar-sbr-plugin.c`：三入口 `thunar_extension_initialize/shutdown/list_types` **重命名为 `sbr_thunar_extension_*`**——避开与 UCA 插件的**同名符号冲突**（两者都定义 `thunar_extension_*`，静态内置两者必 duplicate symbol）。
  - `thunarx/thunarx-provider-module.c`：`#ifdef THUNARX_STATIC_SBR` 加 `static-sbr` load 分支（`extern` 声明 `sbr_thunar_extension_*`，免 g_module_open）。
  - `thunarx/thunarx-provider-factory.c`：`#ifdef THUNARX_STATIC_SBR` 注册 `static-sbr` 模块（仿 static-uca 块）。
  - `build.sh`：configure CFLAGS 加 `-DTHUNARX_STATIC_SBR`（让 libthunarx 编进 static-sbr 分支）+ 编 sbr 全部 `.c` 成对象 + 链接行 `--start-group $UCA_OBJS $SBR_OBJS ...`。
- **验证**：全链 `THUNAR_RC=0`、`static verified`；`strings thunar` 查到 6 个 sbr renamer 源路径（case/date/insert/number/remove/replace-renamer.c）已编入 → renamer provider 非空，"没有模块"消除。
- **注**：sbr renamer provider 静态注册后，bulk-rename 的具体重命名功能（大小写/插入/编号/删除/替换/日期）应可用；进一步 GUI 行为需 Xvnc 实测（本次只验到 provider 编入 + 静态链通过）。

### 2、geany 部署缺数据文件——只有二进制 share 全缺（2026-12-10 19:50）

#### 2.1、根因：`make install-data` 在 src 子目录跑，漏装顶层 po/data/icons（2026-12-10 19:50）

**现状**（pull hkccs 最新 `rootfs-v3-dbg` `8842a9c35aa7`，2h ago，起临时容器 `--entrypoint sh` 查）：

```
/usr/local/static/geany/   （镜像实际 /rootfs/files1/usr/local/static/geany/）
├── bin/geany          6.5M（二进制）
├── .buildinfo.txt
└── include/geany/     （空目录）
```

**share 下 0 个文件**——对比 engrampa（bin + share/locale + share/ui + share/applications + libexec 全套），geany 缺：

| 缺失文件 | 影响 |
|---|---|
| `share/locale/*/geany.mo`（105+ 语言）| **中文界面失效**（全英文）|
| `share/geany/filedefs/filetypes.*`（文件类型定义）| 语法高亮/文件类型识别异常 |
| `share/geany/colorschemes`、`geany.css`、`geany.glade`、`snippets.conf` | 主题/模板/部分 UI 异常 |
| `share/applications/geany.desktop` | 应用菜单无入口 |

**根因**——`v-geany/build.sh`:

```sh
:136  cd $SRCROOT/geany/src          # ← 进了 src 子目录
...
:141  make install-data ...          # ← 在 src/ 跑 install-data！
```

`make install-data` 在 `src/` 子目录执行，**只装 src 的数据（libgeany.a）**，**不递归顶层 SUBDIRS**——geany 顶层 `Makefile.am:3`：

```
SUBDIRS = ctags scintilla src plugins icons po doc data tests
```

`po`（locale）、`data`（filedefs/colorschemes/css/glade）、`icons` 这些数据目录**只有从顶层跑 install-data 才会递归安装**。

**这就是「只有二进制缺数据文件」的根因**——不是 `make install-data` 没用，而是**在 src 子目录跑了，漏装顶层 po/data/icons**。

**为何当初在 src 跑**：`:139-140` 注释——`make install` 默认依赖 `all`（含 geany 二进制），libtool `geany_LINK` 链 bin 踩 loader undefined，故改 `install-data` 只装数据/库（不装 bin_PROGRAMS），geany 二进制由 `xx-clang++ -static` 手动链（`:155`）。**但 install-data 跑在了 src 子目录，只装了 src 的 libgeany.a，漏了顶层 po/data/icons 数据文件。**

**修复方向**：src 的 install-data（装 libgeany.a 供静态链）保留，**补一次顶层 install-data**（装 po/data/icons 数据文件）。`install-data` 目标在 automake 里只装数据（`-data` 后缀），**不依赖 `all`、不触发 libtool 链二进制**（正是当初避开 make install 的原因），顶层跑安全。见 2.2 实施。

#### 2.2、实施 + 验证：share 数据文件全装齐（2026-12-10 20:05）

**实施**（`v-geany/build.sh` `geany()` install 段）：src 的 install-data（装 libgeany.a/include 供静态链）保留，其后**补顶层 install-data**：

```sh
make install-data ...          # src/（装 libgeany.a/include）
cd $SRCROOT/geany
make install-data ...          # 顶层（递归 po/data/icons/src）
cd $SRCROOT/geany/src          # 回 src（后续静态链）
```

**验证**（builder-g224 跑 geany，install 段执行后查 `$TARGETPATH/share`）：

| 数据文件 | 结果 |
|---|---|
| `share/geany/filedefs/filetypes.*` | ✅ **76 个**（语法高亮定义全装）|
| `share/geany/`（colorschemes/geany.glade/geany.gtkrc/snippets.conf/templates/ui_toolbar.xml）| ✅ 全装 |
| `share/locale/zh_CN/LC_MESSAGES/geany.mo` | ✅ 中文 |
| `share/locale/` | ✅ **47 种语言** |
| `share/applications/geany.desktop` | ✅ 应用菜单入口 |
| `share/icons/`（Tango/hicolor + gtk-update-icon-cache）| ✅ 图标 |

**结论**：install-data 补顶层跑后，**geany share 数据文件全装齐**（对比修复前只有 bin/geany + 空 share），「只有二进制缺数据文件」问题根治。

**注（静态链）**：本次 builder-g224 跑 geany，install-data 段执行成功（share 全装），但后续静态链报 `libgdk-x11-2.0.a: EM:183 (aarch64) file in wrong format`——系 **builder-g224 环境 `/usr/lib/` 被 arm64 库污染**（跑 10 天期间 arm64 交叉覆盖 x86_64 .a），**与本次 install-data 改动无关**（静态链逻辑 `:155` 未动；geany 静态链此前 CI 产出 6.5M 二进制正常）。CI 干净环境静态链不受影响。

### 3、fluxbox amd64 静态链接 `jpeg_*` undefined——`-ljpeg` 仅靠 RSVG_LIBS 传递（2026-12-11 14:26）

#### 3.1、现象 + 关键辨析：CI 实调的是 `build.sh.xft.sh`（2026-12-11 14:26）

**现象（新报告 2026-12-11）**：`FAIL-NOBIN fluxbox`，日志 `loader_jpeg.c` 下 62 个 undefined，含
`jpeg_std_error` / `jpeg_CreateDecompress` / `jpeg_mem_src` / `jpeg_save_markers` / `jpeg_read_header` /
`jpeg_start_decompress` / `jpeg_read_scanlines`（`/usr/bin/x86_64-alpine-linux-musl-ld`）。

**关键辨析（否则会看错脚本）**：`compile/src/Dockerfile` fluxbox stage（`:165`）实调的是
**`bash /src/fluxbox/build.sh.xft.sh fluxbox`**（configure 带 `--enable-imlib2`），**不是** `build.sh`
（`--disable-imlib2`，无 imlib2 不触发本错）。`build.sh.xft.sh` 的 `FB_LIBS_NATIVE`/`FB_LIBS` 链接 `-lImlib2`
（imlib2 静态 `.a` 内置 `loader_jpeg.o`）但**未显式 `-ljpeg`**——`jpeg_*` 符号只能靠 `RSVG_LIBS`
（`pkg-config --static --libs librsvg-2.0 cairo pangocairo`，经 librsvg→gdk-pixbuf→tiff 链）**传递**提供。

#### 3.2、根因：`-ljpeg` 仅靠 RSVG_LIBS 传递，基线变化缺则断（2026-12-11 14:26）

- **根因**：`loader_jpeg.c`（imlib2 内置 JPEG loader）引用 `jpeg_*`，但 `FB_LIBS_NATIVE`（`:139-141`）与
  `FB_LIBS`（cross，`:128-130`）**只有 `-lpng` 没有 `-ljpeg`**。唯一 `-ljpeg` 来自 `RSVG_LIBS`（`$RSVG_LIBS`）。
  该 `-ljpeg` 是 **gdk-pixbuf→tiff→jpeg 链的传递产物**——基座镜像（浮动 tag，每次 CI 构建替换内容）的
  pkg-config 链一变化（如 gdk-pixbuf 不再带 tiff/webp loader），`-ljpeg` 即消失 → 链接断。
- **与 w-xlunch 同因**（`w-xlunch/build.sh` 此前已修 `OB_LIBS` 加 `-ljpeg`，imlib2 内置 loader_jpeg 同源），
  但 fluxbox 的 `-ljpeg` 藏得更深（只在 RSVG_LIBS 传递里，肉眼不易发现）。
- **`cmp: ./src/defaults.cc: No such file or directory`**（日志 :447）为**非致命**警告——`fk-fluxbox` fork 源树
  本就无 `src/defaults.cc`，构建照常继续（两次实测均通过），不处理。

#### 3.3、A/B 实证：fresh 容器 `fb-fresh`（2026-12-11 14:26）

**复现环境**：`alpine-builder-gtk224-3` 新起容器 `fb-fresh`（`--memory=768m`，`-v /_ext:/_ext`，复刻
Dockerfile `base` stage：`apk update; apk add gawk git; xx-apk add musl-dev gcc`），`/src` 软链宿主。

| 组 | RSVG_LIBS | `FB_LIBS_NATIVE` | 结果 |
|---|---|---|---|
| A | 带 `-ljpeg`（基座现状） | 无 `-ljpeg`（未修） | ✅ PASS（fbsetbg/fbsetroot 装齐）|
| B | **去 `-ljpeg`**（模拟 CI 基线缺） | 无 `-ljpeg`（未修） | ❌ **FAIL**——`loader_jpeg.c` 下 `jpeg_*` undefined（62 个），与用户日志逐行一致 |
| C | **去 `-ljpeg`**（模拟 CI 基线缺） | **加 `-ljpeg`**（已修） | ✅ PASS |

B 组**完整复现**用户日志（`jpeg_std_error`/`jpeg_CreateDecompress`/`jpeg_read_scanlines`…），C 组证明修复有效。

#### 3.4、修复 + 验证（2026-12-11 14:26）

**修复**（`compile/src/fluxbox/build.sh.xft.sh`，`fluxbox()` 两处，`:130`/`:141`）：`-lpng` 后**显式加
`-ljpeg`**（`-lpng -ljpeg`），`FB_LIBS`（cross）与 `FB_LIBS_NATIVE`（native）**均加**。`libjpeg.a` 基座已有
（`/usr/lib/libjpeg.a`），无需额外安装；显式加后不依赖 RSVG_LIBS 传递，健壮。

**验证**：A/B 表 C 组通过（修复 + 去 `-ljpeg` 模拟 CI 基线缺 → PASS），A 组（现状基座）不受影响。
**提交**：`d857acfb`（`compile/src/fluxbox/build.sh.xft.sh`，2026-12-11 14:09）。
