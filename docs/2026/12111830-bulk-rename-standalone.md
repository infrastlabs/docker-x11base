# thunar bulk-rename 剥离独立程序——复杂度分析与实现方案（2026-12-11 18:30）

## 目录

- 一、thunar bulk-rename 剥离独立程序（复杂度分析与实现方案）
  - 1、需求与前提
  - 2、依赖画像（实测，thunar 1.6.18 源码）
  - 3、复杂度评估
  - 4、实现方案
  - 5、历史与替代品（用户追加问题）
  - 6、结论
- 二、实现过程（v-bulkrename 组件，2026-12-17）
  - 1、实现步骤概要与踩过的坑/注意项
  - 2、体积与代码混入审计（问答原文）
  - 3、CI 修复与多架构验证明细
  - 4、关闭告警与不退出修复
  - 5、程序窗口图标读取机制分析
- 三、pcmanfm 内置 uca（自定义动作）整套搬迁方案（2026-12-17 研究 / 2026-12-18 拍板）
  - 1、需求原文与方案全文（问答原文）
  - 2、实现步骤概要、验证总结与掉坑注意项
  - 3、pcmanfm 体积对比与 uca 增量分析
  - 4、uca 二次改造问答明细+实现（问答原文）
  - 5、exo 图标选择框整套移植方案问答（问答原文）

---

## 一、thunar bulk-rename 剥离独立程序（复杂度分析与实现方案）

### 1、需求与前提

用户拍板（2026-12-11）：**把 thunar 的 bulk-rename 从 thunar 剥离成独立程序**，要求：

1. **界面完全一致**（thunar 原版 renamer dialog）
2. **处理逻辑保持**（sbr 6 个 renamer + apply 逻辑）
3. **轻量化，剔除 xfce 相关库依赖**（exo/libxfce4ui/libxfce4util/xfconf）

前提事实（已核实）：

- 本项目 thunar 是 **1.6.18 = GTK2 最后版**（`compile/src/v-xfce4/build.sh:256`，`archive.xfce.org/.../thunar/1.6/`；build.sh:18、:291 明写"GTK2 最后版"）。
- **thunar-sbr 插件已静态内置**（`compile/src/v-xfce4/thunar-static-sbr.patch` + build.sh `-DTHUNARX_STATIC_SBR` + `$SBR_OBJS` 链入；commit `69a6c13f`）。文档 `12080935-selected-app-modifyB.md:554-563`（1.8.4）有据。
- 因此 **GTK2/插件框架两个"障碍"不存在**——之前答复有误，已纠正。

---

### 2、依赖画像（实测，thunar 1.6.18 源码）

#### 2.1、剥离对象清单（renamer 套件 + sbr 插件）

| 文件 | 行数 | 作用 |
|---|---|---|
| `thunar-renamer-dialog.c` | 1932 | 对话框外壳（列表 + toolbar + notebook + progress + apply） |
| `thunar-renamer-model.c` | 1523 | 文件列表模型（排序/增删/拖放/预览） |
| `thunar-renamer-pair.c` | 161 | 原/新名配对 |
| `thunar-renamer-progress.c` | 394 | 应用进度条 + 实际 rename 驱动 |
| `thunar-renamer-dialog-ui.h` | 26 | **GtkUIManager XML**（toolbar/menubar/popup，非 Glade） |
| `thunar-sbr-{case,date,insert,number,remove,replace}-renamer.c` | 319/781/574/724/614/878 | 6 个 renamer（各 = `ThunarxRenamer` GObject 子类） |
| `thunar-sbr-provider.c` + `thunar-sbr-plugin.c` | 95+99 | provider/插件入口 |

合计 **~8100 行**（对话框套件 4036 + sbr 4084）。

#### 2.2、关键：界面是代码搭的，非 Glade

- `thunar-renamer-dialog-ui.h` 是 **GtkUIManager XML**（`<ui><toolbar><menubar><popup>`），`gtk_ui_manager_add_ui_from_string` 内嵌加载。
- 主界面全在 `.c`：`gtk_dialog_get_content_area` + `gtk_vbox_new` + `GtkTreeView`（文件列表）+ `gtk_notebook_new`（隐藏 tab，`append_page` 放各 renamer 的控件）+ `gtk_combo_box`（Name/Suffix/All）。
- **无 `.glade`/`.ui` 数据文件依赖**——剥离无需数据文件。

#### 2.3、xfce/exo 依赖（要剔除的，实测去重）

**对话框套件**（dialog+model+pair+progress）：

| 符号 | 次数 | 替代 |
|---|---|---|
| `exo_binding_new` / `exo_mutual_binding_new` | dialog 10 处 | 手写绑定（`g_signal_connect` + `g_object_get/set`） |
| `exo_str_is_equal` | 若干 | `g_str_equal` |
| `xfce_rc_config_open`/`xfce_rc_*`（write/read/set_group/…） | dialog 若干 | GKeyFile（`~/.config/`） |
| `xfce_dialog_show_help` | dialog 1 | 丢/简单 Gtk 帮助 |

**6 个 sbr renamer**（去重后）：

| 符号 | 次数 | 替代 |
|---|---|---|
| `exo_mutual_binding_new` | 21 | 手写绑定 |
| `exo_str_is_equal` | 6 | `g_str_equal` |
| `libexif`（仅 date renamer） | 若干 | **可去**（文件日期重命名不依赖 EXIF；或保留 libexif 静态小库） |

**renewal 结论：6 个 renamer 的控件全是标准 GTK2**（`gtk_hbox_new`/`gtk_entry_new`/`gtk_table_new`），**零 `exo_gtk_` 控件**。xfce 依赖仅剩 `exo_binding` 系列 + `exo_str_is_equal`，都可替换，**工作量小**。

#### 2.4、thunar 主程序内部符号依赖（真正的坑）

对话框套件依赖 **27 个 thunar 主程序内部符号**（不在 `thunarx` 库）：

```
thunar_application_get / thunar_application_take_window
thunar_component_set_ui_manager
thunar_dialogs_show_about / thunar_dialogs_show_error
thunar_file_get / thunar_file_get_for_uri
thunar_file_compare_by_name / thunar_file_get_date / thunar_file_get_display_name
thunar_file_get_file / thunar_file_monitor_get_default / thunar_file_rename
thunar_g_file_list_new_from_string
thunar_gtk_menu_run / thunar_gtk_ui_manager_get_action_by_name
thunar_icon_factory_get_for_icon_theme
thunar_launcher_new / thunar_launcher_set_widget
thunar_properties_dialog_new / thunar_properties_dialog_set_files
thunar_assert / thunar_assert_not_reached
thunar_return_if_fail / thunar_return_val_if_fail
thunar_show_renamer_dialog
thunar_util_str_get_extension
```

**分类**：

| 类别 | 符号 | 处理 |
|---|---|---|
| **ThunarFile 对象 → GIO GFile** | `thunar_file_get_for_uri`/`thunar_file_get`/`thunar_file_rename`/`thunar_file_get_display_name`/`thunar_file_get_date`/`thunar_file_get_file`/`thunar_file_compare_by_name`/`thunar_g_file_list_new_from_string` | **核心替换**——`thunar_file_rename` 实为 `g_file_set_display_name` + desktop 特殊处理（可简化）；`thunar_file_get_display_name` = `g_file_get_display_name` |
| **文件监控** | `thunar_file_monitor_get_default` | 替换 GFileMonitor 或丢（预览刷新可手动） |
| **图标** | `thunar_icon_factory_get_for_icon_theme` | 替换 `gtk_icon_theme_get_icon_name`/`GtkCellRendererPixbuf` |
| **启动/Open With** | `thunar_launcher_new`/`thunar_launcher_set_widget` | **可去**（standalone 无 launcher） |
| **属性对话框** | `thunar_properties_dialog_new`/`_set_files` | 可去或替换 GAppInfo |
| **应用/窗口注册** | `thunar_application_get`/`take_window`/`thunar_component_set_ui_manager` | **可去**（standalone 无单实例/D-Bus） |
| **菜单辅助** | `thunar_gtk_menu_run`/`thunar_gtk_ui_manager_get_action_by_name` | 替换标准 gtk |
| **对话框** | `thunar_dialogs_show_about`/`show_error` | 替换 GtkMessageDialog |
| **断言/宏** | `thunar_assert*`/`thunar_return_*_if_fail` | `g_assert`/`g_return_if_fail` |
| **工具** | `thunar_util_str_get_extension` | `g_path_get_extension` |
| **入口** | `thunar_show_renamer_dialog` | **剥离目标**——独立程序直接 `g_object_new(THUNAR_TYPE_RENAMER_DIALOG)` |

#### 2.5、sbr renamer 接口（ThunarxRenamer）

6 个 renamer 是 `ThunarxRenamer` GObject 子类，接口：

- `thunarx_renamer_process(file, text, index)` → 新名（核心逻辑，保持）
- `get_widget()` → 控件（gtk 标准，保持）
- `thunarx_renamer_load/save` → 配置读写（xfce_rc → GKeyFile）
- `thunarx_renamer_get_actions` → 右键扩展动作（丢或保）

`thunarx` 库本身很小（`thunarx-renamer.c` + provider-factory + file-info 接口），静态链已有先例（sbr patch）。

---

### 3、复杂度评估

| 项 | 复杂度 | 说明 |
|---|---|---|
| 界面一致 | **易** | 对话框外壳代码全保留，只换符号名；UIManager XML 内嵌，无数据文件 |
| 逻辑保持 | **易** | 6 renamer `process()` 纯逻辑，不动；apply/progress 逻辑不动 |
| 剔 exo 绑定 | **中** | `exo_binding_new` 系列 ~31 处（dialog 10 + sbr 21）→ 手写绑定助手（~40 行），每 renamer 4 处 |
| 剔 xfce_rc | **中** | `xfce_rc_*` → GKeyFile（配置持久化：记住上次 renamer/窗口大小） |
| **ThunarFile→GFile** | **难（核心）** | model/dialog/progress 全用 `ThunarFile*`，需改成 `GFile*`/自定 struct；`thunar_file_rename` 的 desktop 特殊处理可简化；这是最大改动面（涉及 3 文件 ~1500 行） |
| 剔 launcher/properties/application | **中** | 直接删调用分支（standalone 场景这些功能无意义） |
| 图标渲染 | **中** | 文件列表图标：`ThunarIconRenderer` → `GtkCellRendererPixbuf` + `gtk_icon_theme` |
| 构建接入 | **中** | 新组件目录（如 `compile/src/bulkrename/`）+ build.sh 静态链（照 thunar 先例，用 `static_gtk_libs` + `--start-group`） |

**总体：中等偏上**。主要工作量在 **ThunarFile→GFile 重写**（~1500 行跨 3 文件）+ **exo 绑定替换**（~31 处）。sbr 6 renamer 的纯逻辑部分几乎零改。

**预估**：约 2-3 个完整构建-验证周期（对照 thunar 原版截图逐项核对界面）。

---

### 4、实现方案

#### 4.1、新组件结构

```
compile/src/bulkrename/          # 独立程序（新组件）
├── build.sh                     # 照 thunar 先例静态链（static_gtk_libs + --start-group）
├── bulk-rename-standalone.c     # 新 main：g_option --bulk-rename 语义 + g_object_new(DIALOG)
├── renamer-dialog.c/h           # 拷贝 thunar-renamer-dialog.c（改符号）
├── renamer-model.c/h            # 拷贝（改符号）
├── renamer-pair.c/h             # 拷贝（改符号）
├── renamer-progress.c/h         # 拷贝（改符号）
├── renamer-dialog-ui.h          # 拷贝（原样）
├── sbr-{case,date,insert,number,remove,replace}-renamer.c/h  # 拷贝 sbr 6 个
├── sbr-provider.c               # 拷贝（简化：直接返回 6 个 renamer，免 thunarx plugin 框架）
├── thunarx-renamer.c/h          # 最小 thunarx 基类（ThunarxRenamer 抽象 + FileInfo 接口）
└── gio-compat.c/h               # ThunarFile 替身（GFile 包装）
```

#### 4.2、关键替换（ThunarFile → GFile）

自定 `BrFile` 结构（替代 `ThunarFile`）：

```c
typedef struct {
    GFile *gfile;      /* 真实文件 */
    gchar *disp_name;  /* 显示名（basename） */
    GDateTime *mtime;  /* date renamer 用 */
} BrFile;
```

- `thunar_file_get_for_uri(uri)` → `br_file_new_for_uri(uri)`（`g_file_new_for_uri` + 查 info 取 display_name/mtime）
- `thunar_file_rename(file, name, ...)` → `g_file_set_display_name`（**丢 desktop 特殊处理**——standalone 批量重命名 .desktop 场景极少；若要保需 GKeyFile 解析，加复杂度）
- `thunar_file_get_display_name` → `br_file_get_display_name`（`g_file_get_basename`）
- `thunar_file_get_date` → `br_file_get_mtime`（`g_file_query_info` 取 `G_FILE_ATTRIBUTE_TIME_MODIFIED`）

#### 4.3、剔 exo 绑定（统一助手）

```c
/* bind two GObject properties bidirectionally（替代 exo_mutual_binding_new） */
void br_bind_prop(GObject *a, const char *pa, GObject *b, const char *pb, gboolean bidir);
```

用 `g_signal_connect(a, "notify::" pa, ...)` → `g_object_set(b, pb, val, NULL)`（+ bidir 反查）。~40 行，替换 31 处。

#### 4.4、可去/简化分支（standalone 语义）

- **launcher / Open With**：`thunar_launcher_new/set_widget` 删除（standalone 无文件管理器上下文）。
- **properties 对话框**：右键"Properties"项删掉或换 GAppInfo。
- **application 注册 / D-Bus**：`thunar_application_*`、`thunar_component_set_ui_manager` 删（无单实例）。
- **about**：保留简单 GtkAboutDialog 或丢。
- **icon factory**：文件列表图标换 `gtk_icon_theme_load_icon`（按 mime 取，如 text/目录/图片）。

#### 4.5、构建接入

- 新 `compile/src/bulkrename/build.sh`，照 `v-xfce4` 的 thunar 静态链先例：
  - `xx-clang -static` + `-Wl,--start-group $(OBJS) $(static_gtk_libs) -Wl,--end-group`
  - 依赖：gtk2/u-gtk 静态库（已有）+ libexif（若保 date EXIF）+ 无 xfce 库
- `Dockerfile` 加 stage 或并入既有 stage（照 `v-xfce4` 模式）。
- **验收**：`xx-verify --static`、`file` = statically linked stripped、无 `exo_`/`libxfce4`/`xfconf` 符号（`nm` 验证）。

---

### 5、历史与替代品（用户追加问题）

#### 5.1、历史：thunar bulk-rename **本来就有 standalone 模式**

- Bug #1597（2006-03-24，rev 20526）："Add a **standalone mode** in which the bulk rename dialog appears as standalone application and which can be invoked through the D-BUS service"——**2006 年就已实现**。
- `thunar -B` / `--bulk-rename`：直接开 bulk rename 对话框，**不显示文件管理器**。
- `Thunar-bulk-rename.desktop` + `ThunarBulkRename` 启动器：独立应用菜单入口（本仓库 build.sh:355-359 已补装）。
- 源码：`thunar-renamer-dialog.c` 有 `standalone` GObject 属性（`get/set_standalone`）；`main.c:225-269` `opt_bulk_rename` → `thunar_application_bulk_rename(..., standalone=TRUE)`。

**结论：thunar 从未把 bulk-rename 编成独立二进制，但对话框已原生支持 standalone 运行模式**——剥离工作 = 把 standalone 模式的对话框+逻辑抽成独立 main，而非重写。

#### 5.2、开源同类替代品（gh 搜索）

| 项目 | 语言/GTK | 说明 |
|---|---|---|
| `cat-in-136/gtk3-basic-bulk-renamer` | Rust/GTK3（已归档） | "GUI design is almost same as Thunar Bulk Rename utility"，但 GTK3+Rust，不用 |
| `karwler/sfbrename` | C/GTK3 | 简单批量重命名，GTK3，非 thunar 风格 |
| `qarmin/szyszka` | Rust/GTK4（988★） | "Thunar Bulk Rename - Szyszka bases a lot of its features on this app"，GTK4+Rust，不用 |
| `hb/gnome-bulk-rename` | Python/GNOME | 老旧，GNOME，不用 |
| GPRename | GTK2/Perl | 老牌 GTK2-Perl，界面不同，不用 |

**结论：无 GTK2 C 语言的 thunar-bulk-rename 同源替代品**。剥离 thunar 源码是唯一能"界面完全一致 + 逻辑保持 + GTK2 静态"的路径。

---

### 6、结论

1. **可行**，且比想象容易：界面是代码搭的（非 Glade）、6 renamer 控件全标准 GTK2、thunarx 静态链已有先例（sbr patch）。
2. **主要工作量**：ThunarFile→GFile（~1500 行跨 3 文件）+ exo 绑定替换（~31 处）。sbr 纯逻辑几乎零改。
3. **复杂度中等偏上**，预估 2-3 个构建-验证周期。
4. **历史上 thunar 已有 standalone 模式**（bug #1597，2006）——剥离 = 抽出 standalone 对话框为独立 main。
5. **无 GTK2 C 同类替代品**，剥离是唯一满足"界面一致+逻辑保持+轻量"的路径。

---

## 二、实现过程（v-bulkrename 组件，2026-12-17）

### 1、实现步骤概要与踩过的坑/注意项（2026-12-17 20:15）

#### 1.1、组件结构与构建流程

目录 `compile/src/v-bulkrename/`（`v-` = GTK2 应用，见 AGENTS 前缀分类规则）：

| 文件 | 作用 |
|---|---|
| `build.sh` | 构建入口：下载 Thunar-1.6.18 → 应用 v-xfce4 的 6 个 thunar 补丁 → 应用本组件 standalone 补丁 → 编译 compat + 上游源码 → xx-clang 静态链 → 装 desktop |
| `bulk-rename-standalone.patch` | 拆分补丁（3 个文件：renamer-dialog.c / thunarx.h / sbr-enum-types.c） |
| `compat/` | 兼容层实现：`br-thunar-file.c`（ThunarFile + ThunarxFileInfo）、`br-thunar-file-monitor.c`、`br-icon-renderer.c`、`br-thunarx-factory.c`、`br-xfce-rc.c`（GKeyFile 版 XfceRc）、`br-exo.c`（绑定）、`br-misc.c`（dialogs/gtk-ext/gio-ext/util）、`br-main.c`（入口）、`br-prelude.h`（`-include` 前置头）、`config.h` |
| `compat/thunar/` | 上游 configure 生成物 vendor：`thunar-enum-types.[ch]`、`thunarx-private.[ch]` |
| `include/` | shim 头：`exo/exo.h`（EXO_PARAM_*、I_）、`libxfce4ui/libxfce4ui.h`、`thunar/thunar-file.h`、`thunar/thunar-file-monitor.h` |

**关键决策（用户 2026-12-17 拍板）**：先应用 `v-xfce4/` 下已有的 6 个 thunar 补丁（static-dbus/uca/sbr、icon-force-size、icon-size-small、network-hide），**再**应用 standalone 补丁拆分——补丁顺序在 `build.sh` 里由 `apply_xfce4_patches` → `apply_standalone_patch` 保证，幂等锚点用 `thunar_renamer_tool_button_label`（icon-size-small 的独有串）。

#### 1.2、实现步骤概要

1. **不改上游逻辑**：renamer 套件（dialog/model/pair/progress）+ sbr 6 renamer + thunarx 最小集全部用 Thunar-1.6.18 原文件编译，只在 `compat/` 补它依赖的 thunar 主程序 API。
2. **standalone 补丁只动 3 处**：dialog 去掉 launcher / properties-dialog / application / icon-factory 依赖；`thunarx.h` 的 plugin/GTypeModule 注册宏换成 GLib 标准宏；sbr 枚举注册改 `g_enum_register_static`。
3. **入口**：`compat/br-main.c` 解析命令行文件/目录 → `ThunarFile` → `thunar_show_renamer_dialog(..., standalone=TRUE)`。
4. **构建**：`CFLAGS` 加 `-DHAVE_CONFIG_H -DTHUNARX_COMPILATION -include compat/br-prelude.h -Icompat -Iinclude -I$SRC -I$SRC/plugins`；静态链只含 gtk2/glib/gio/pcre/rsvg 等基础库。
5. **产物**：13.8M `statically linked, stripped`，`xx-verify --static` 通过，`nm -u` 无 exo/xfce 符号。

#### 1.3、踩过的坑 / 注意项

| # | 坑 | 现象 | 解法 |
|---|---|---|---|
| 1 | **`thunar-enum-types.[ch]` 是 configure 生成物**，tarball 里没有 | 编译报 `unknown type name 'ThunarDateStyle'` | 把生成文件 vendor 进 `compat/thunar/`，并把 `compat/thunar/*.c` 纳入编译 glob |
| 2 | 生成的 enum-types.c 用 `N_()` | `initializer element is not a compile-time constant`（N_ 未定义 → 当函数调用） | 加 `-include compat/br-prelude.h`（内含 `glib/gi18n.h` + `I_()` 宏），统一给所有上游源码补 i18n |
| 3 | **thunarx 头有直接包含守卫** | `"Only <thunarx/thunarx.h> can be included directly"` | 编译加 `-DTHUNARX_COMPILATION` |
| 4 | sbr 源码 include `<thunar-sbr/...>` | `fatal error: 'thunar-sbr/thunar-sbr-case-renamer.h' file not found` | 编译加 `-I$SRC/plugins` |
| 5 | **`THUNARX_DEFINE_TYPE_WITH_CODE` 二次预展开** | `too many arguments provided to function-like macro invocation`（`THUNARX_IMPLEMENT_INTERFACE(a, b)` 的逗号被当成实参分隔） | `thunar-sbr-provider.c` 直接写 `G_DEFINE_TYPE_WITH_CODE` + `G_IMPLEMENT_INTERFACE`（补丁里已含） |
| 6 | 上游用 `XfceRc*` 类型名 | `unknown type name 'XfceRc'; did you mean 'BrXfceRc'?` | `br-compat.h` 里 `typedef BrXfceRc XfceRc;` |
| 7 | **静态 musl 下 `g_object_bind_property_full` 的 transform 回调 SIGSEGV** | gdb 栈：`on_source_notify → g_value_get_boolean → type_check_is_value_type_U`，启动即崩（rc=139） | `br-exo.c` 不用 GBinding，改手动 `notify::<prop>` 同步（block/unblock 防环），见 1.4 |
| 8 | **删了 action 但 UI XML 还引用它** | 运行时 `Gtk-WARNING: properties: missing action properties` | 同步改 `thunar-renamer-dialog-ui.xml` **和**生成的 `-ui.h`（含 `_length` 776→742） |
| 9 | gdk-pixbuf 内置 svg loader 需要 rsvg | 链接期 `undefined reference to rsvg_handle_*` | 静态链补 `-lrsvg-2 -lcroco-0.6` |
| 10 | **手改补丁文件里的 hunk 行数** | `patch` 直接拒绝（`@@ -28,17 +28,11 @@` 与实际行数不符） | 不在补丁文件里手改：改源码树 → `diff -ruN` 生成 → `sed` 换 `a/` `b/` 前缀 |
| 11 | `docker cp` 本机不可用 | `no space left on device`（mount 故障） | 统一走 `/_ext/tmp/` 共享目录中转 |
| 12 | 验证环境 | rootfs-v3-dbg 容器内无 gdb/xdotool | gdb 用 `apk add gdb`；xdotool/scrot 在 hdmi 容器跨容器操作 `DISPLAY=127.0.0.1:12` |

#### 1.4、坑 7 的细节（最花时间的一个）

`exo_binding_new_with_negation` 最初用 `g_object_bind_property_full` + `GTransformFunc` 实现，静态链接后启动即 SIGSEGV。gdb 栈：

```
#0 type_check_is_value_type_U (gtype.c:4231)
#1 g_type_check_value_holds
#2 g_value_get_boolean          ← value 已损坏
#3 br_binding_transform_invert
#4 on_source_notify (gbinding.c:542)
#5 g_object_bind_property_full
#6 exo_binding_new_with_negation
#7 thunar_renamer_dialog_init   ← "progress.visible" → "toolbar.sensitive" 取反绑定
```

根因未深究（疑静态 musl 下 GBinding 的 transform 参数传递问题），**改为手写实现**：`notify::<prop>` 手动 `g_object_get_property` → 取反 → `g_object_set_property`，双向时用 `g_signal_handler_block/unblock` 防环，绑定本体由 `g_object_weak_ref` 在源对象销毁时释放。替换后启动/交互均正常。

#### 1.5、已知裁剪与用户裁定（2026-12-17 20:15）

首版为快速打通链路做了 5 处裁剪，用户裁定如下（**1/3/4/5 要补，2 保持现状**）：

| # | 裁剪项 | 首版做法 | 用户裁定 | 落地情况（2026-12-17 21:00） |
|---|---|---|---|---|
| 1 | 右键菜单 **Properties** | 删除（原依赖 thunar 的 properties-dialog） | **要补**：需要属性框 | ✅ 已补：`compat/br-properties-dialog.c` 自实现（名称/类型/大小/修改时间/权限/位置，单/多文件两种形态）+ `include/thunar/thunar-properties-dialog.h` shim（`ThunarPropertiesDialog` 退化为 `GtkWidget`，宏同名，上游 dialog 源码零改动）；patch 恢复 action entry / 函数 / 敏感度 / UI XML 菜单项（`_ui_length` 742→776） |
| 2 | Help 按钮 | 弹提示框（无文档） | 保持现状 | — 保持 |
| 3 | 文件图标 | 统一 `folder`/`text-x-generic` | **要补**：按 mime 细分 | ✅ 已补：`g_content_type_get_icon()` + `gtk_icon_theme_lookup_by_gicon()`，缺图退回 generic |
| 4 | libexif | 未启用（date renamer 无 "Date Picture Taken" 模式） | **要补** | ✅ 已补：`config.h` `HAVE_EXIF=1` + build.sh 补 `-lexif` 与 `-I/usr/local/include`；Date 下拉已出现 "Date Picture Taken" |
| 5 | ThunarFileMonitor | 空壳（外部改文件不刷新列表） | **要补** | ✅ 已补：GFileMonitor 逐文件 watch；`CHANGED/ATTRIBUTE_CHANGED` → 先 `br_thunar_file_refresh()` 刷新缓存再发 `::file-changed`；`DELETED/MOVED_OUT/RENAMED` → `::file-destroyed`（实测外部 `mv` 后列表行自动消失） |

**补这 4 项踩的两个坑**（2026-12-17 21:00）：

| 坑 | 现象 | 解法 |
|---|---|---|
| 监控单例引用计数错 | 启动即 3 条 `g_object_unref: assertion 'G_IS_OBJECT (object)' failed`（每个 ThunarFile 一条） | `thunar_file_monitor_get_default()` 首次创建时只 `ref_sink`，而调用方 `unref` → 单例被销毁、hash 表随之析构（双重 unref）。改为首次创建后额外 `g_object_ref()` 自持一个引用；`finalize` 里只 cancel + disconnect，**不再**手动 unref（value_destroy_func 已负责） |
| Properties 的 UI 项删了但 XML 没删 | `Gtk-WARNING: properties: missing action properties` | 恢复时 XML 与生成的 `-ui.h`（含 `_length`）必须同步改 |
| `ThunarPropertiesDialog` 类型 | shim 头里 typedef 到 `GtkWidget` 后，compat 实现里仍写 `GtkWidget *dialog` 参数 → `unknown type name` | 实现文件 include 自己的 shim 头并统一用 `ThunarPropertiesDialog *` |

#### 1.6、验证记录（rootfs-v3-dbg + Xvnc `:12`）

| 项 | 结果 |
|---|---|
| 静态性 | `file` = statically linked stripped；`ldd` = Not a valid dynamic program；`xx-verify --static` 通过 |
| 无 xfce/exo 符号 | `nm -u \| grep -c "exo_\|xfce4\|xfconf"` = 0 |
| 界面 | 510x490 对话框，工具条 + Name/New Name 双列 + renamer 下拉 + Help/Close/Rename Files，与 thunar 原版一致 |
| 6 个 renamer | Insert/Overwrite、Insert Date/Time、Numbering、Remove Characters、Search & Replace、Uppercase/Lowercase 全部列出 |
| 预览 | 输入 `pre_` → `a1.txt` 实时显示 `pre_a1.txt` |
| 实际重命名 | 点 Rename Files → 磁盘上 `a1.txt` 真变 `pre_a1.txt`（3 个文件全成功） |
| 正则 | Search & Replace + Regular Expression，`a([0-9])` → `file-\1` 预览 `file-1.txt` |
| 配置持久化 | `~/.config/Thunar/renamerrc`（GKeyFile），上次 renamer/文本被记住 |

效果图：`docs/img/tmp/v-bulkrename/`（01 初始对话框 / 02 Insert 预览 / 03 Rename 后列表 / 04 renamer 下拉 6 项 / 05 Uppercase / 06 Search&Replace 正则 / 07 mime 图标细分 / 08 属性框 / 09 Date renamer 的 exif 模式）。

**补回 4 项后的复验（2026-12-17 21:00）**：

| 项 | 结果 |
|---|---|
| 构建 | `xx-verify --static` 通过，14.0M（+exif 后），无 exo/xfce 未定义符号 |
| 运行 | 启动无任何 GLib CRITICAL/WARNING（监控引用计数修好后） |
| 属性框 | 右键 → Properties → 名称/类型（Plain text document）/大小/修改时间/权限/位置 全部正确 |
| mime 图标 | txt / png / bin / 目录 四种图标各异（截图 07） |
| exif | Date renamer 下拉出现 "Date Picture Taken"（截图 09） |
| 文件监控 | 外部 `mv b.sh b-moved.sh` → 列表对应行自动消失（`::file-destroyed` 生效） |

#### 1.7、多语言支持与 Dockerfile 接入（2026-12-17 21:41）

##### 1.7.1、多语言（i18n）三处

| 处 | 做法 | 结果 |
|---|---|---|
| **程序文案** | `compat/br-main.c` 启动时 `bindtextdomain (GETTEXT_PACKAGE, PACKAGE_LOCALE_DIR)` + `bind_textdomain_codeset (…, "UTF-8")` + `textdomain (…)`——等价上游 `xfce_textdomain()`（免 libxfce4util）。**翻译域沿用 `"Thunar"`**，直接复用 Thunar-1.6.18/po 里 61 个语言包（`po/POTFILES.in` 已含 renamer-dialog/model/pair 三个源文件） | 实测 `LANG=zh_CN.UTF-8` 启动，窗口标题显示「批量重命名-重命名多个文件」，控件文案全中文 |
| **语言包安装** | `build.sh`：`po/*.po` 逐个 `msgfmt` → `$TARGETPATH/share/locale/<lang>/LC_MESSAGES/Thunar.mo`（与 v-xfce4 的 xfce4-settings 同一手法：make 只编 .o 不产 .mo，必须手装） | 61 个语言目录，`du -sh` 后组件共 18.1M（locale 占大头） |
| **desktop 文件** | 照上游 `Thunar-bulk-rename.desktop.in.in` 写法：`_Name` / `_Comment` / `_GenericName` 用**下划线前缀**，`intltool-merge -d po/` 才会去 po 取翻译 | 生成 60 条 `Name[xx]`（含 `Name[zh_CN]=批量重命名`、`Comment[zh_CN]=重命名多个文件`），失败时退回未翻译 desktop |

**坑（已踩）**：最初 desktop 模板写成 `Name=`（无下划线），`intltool-merge` 不认翻译键 → 输出纯英文 desktop。必须 `_Name=` / `_Comment=`。

##### 1.7.2、产物布局（`/usr/local/static/bulkrename/`）

```
bin/bulk-rename                                  # 14.0M 静态 stripped
share/applications/bulk-rename.desktop           # 60 语言 Name[]，MimeType=inode/directory
share/locale/<61 lang>/LC_MESSAGES/Thunar.mo     # 与 Thunar 同域，zh_CN 已验证
```

desktop 要点：`Exec=/usr/local/static/bulkrename/bin/bulk-rename %F`（绝对路径，rootfs 链接段会把 `usr/local/static/*/bin/*` 链到 `/usr/bin`）、`Icon=thunar-bulk-rename`、`MimeType=inode/directory`（文件管理器里"用…打开目录"入口）、`Categories=Utility;FileTools;`。

##### 1.7.3、Dockerfile 接入

`compile/src/Dockerfile` 新增 stage（紧跟 `xfce4` stage 之后，命名 `bulkrename`）：

```dockerfile
FROM --platform=$BUILDPLATFORM base AS bulkrename
ARG TARGETPLATFORM
ARG COMPILE_BULKRENAME="yes"
ENV TARGETPATH=/usr/local/static/bulkrename
RUN mkdir -p $TARGETPATH; \
  test "yes" != "$COMPILE_BULKRENAME" && exit 0 || echo doMake; \
  sh /src/v-bulkrename/build.sh bulkrename; \
  test -x $TARGETPATH/bin/bulk-rename || exit 1; \
  test -f $TARGETPATH/share/locale/zh_CN/LC_MESSAGES/Thunar.mo || exit 1; \
  test -f $TARGETPATH/share/applications/bulk-rename.desktop || exit 1; \
  find ${TARGETPATH} -type f |grep -E "/bin/|/applications/" |sort |head -3;
```

merge 阶段补一行 `COPY --from=bulkrename ${STATIC} /tmp${STATIC}`。

**按 Dockerfile 原样 RUN 复验（2026-12-17 21:41）**：`build RC=0` / `OK bin` / `OK locale` / `OK desktop` 四项全过。

##### 1.7.4、中文界面截图

`docs/img/tmp/v-bulkrename/10-zh-cn-ui.png`（LANG=zh_CN.UTF-8，窗口标题「批量重命名-重命名多个文件」，文件列表 Name/New Name 列头亦为中文）。

### 2、体积与代码混入审计（问答原文）

#### 2.1、生成程序会不会偏大 / 混入非 bulk-rename 代码（2026-12-17 22:29）

##### 2.1.1、用户提问原文

1. 基于原有的代码 额外替换生成新程序，你这样的搞法，生成的程序会不会偏大 混入非bulkrename的代码/链接文件？？？
2. 所以rootfs是upx压缩过的，可以解压之后对比。
3. rootfs下的程序是upx压缩过的，可以解压之后对比。

##### 2.1.2、答复结论：不会。已用数据核对，结论是**体积主要来自静态 GTK2 栈，不是 thunar 文件管理器代码**

##### 2.1.3、1、参与链接的目标文件只有 24 个（全部与 bulk-rename 相关），合计 460K

```
thunar-renamer-dialog.o      83.7K   ← 对话框
thunar-renamer-model.o       40.0K   ← 列表模型
thunar-renamer-progress.o    16.5K   ← 进度
thunar-renamer-pair.o         4.7K
thunar-abstract-dialog.o      4.3K
sbr 6 renamer + provider + enum-types   ~130K
thunarx-renamer/file-info/renamer-provider  ~33K
compat/*.c（10 个）            ~83K
compat/thunar/{enum-types,thunarx-private}  ~16K
```

**没有编译任何 thunar 主程序源文件**（thunar-window.c / thunar-application.c / thunar-launcher.c / thunar-shortcuts-* / thunar-standard-view.c / thunar-clipboard-manager.c / thunar-device-monitor.c / thunar-dbus-service.c 全部未参与）。

##### 2.1.4、2、符号审计（用带符号的 debug 版 nm）

| 检查项 | 结果 |
|---|---|
| `thunar_window_*` / `thunar_application_*` / `thunar_launcher_*` / `thunar_shortcuts_*` / `thunar_standard_view_*` / `thunar_tree_view_*` / `thunar_details_view_*` / `thunar_icon_view_*` / `thunar_clipboard_manager_*` / `thunar_device_monitor_*` / `thunar_dbus_service*` | **全部 0** |
| `thunar_job_response_get_type` / `thunar_thumbnail_mode_get_type` | 各 1，来自 **vendored 的 `thunar-enum-types.c`**（renamer 的 mode 枚举与它同文件生成，只能整体带进来；两个 GType 函数，几百字节） |
| `thunar_properties_dialog_new/set_files` | 是**我们自己 compat 里写的属性框**，只是沿用了同名 API（不是上游 properties-dialog.c） |

##### 2.1.5、3、UI 文案审计（strings）

| 文件管理器文案 | 计数 |
|---|---|
| Create Folder / Open With / Open Terminal Here / Empty File / Paste Into Folder / Browse Network | **全部 0** |
| Rename Multiple Files / Bulk Rename / Uppercase / Lowercase / Search & Replace | 1 / 3 / 1 / 1 |

##### 2.1.6、4、体积的真正来源 —— 静态 GTK2 基线

| 二进制 | 解压后（UPX -d） | UPX -7 后 | 说明 |
|---|---|---|---|
| **bulk-rename** | **14,001,416（13.4M）** | **5,699,656（5.4M，40.7%）** | 本程序 |
| `thunar`（完整文件管理器） | 14,982,248（14.3M） | 6,124,016 | 比本程序只大 **0.9M** |
| `xfce4-display-settings` | 13,710,408（13.1M） | 5,574,456 | 另一独立小工具 |
| `exo-open`（**最简单的 GTK2 程序**，几十行） | 12.8M | — | **纯静态 GTK2 基线** |

关键对照：**`exo-open` 这种几十行的 GTK2 程序静态链出来就已经 12.8M**。bulk-rename 13.4M − 12.8M ≈ **0.6M**，正好等于我们自己的 460K 目标文件 + 少量对齐/符号表。

也就是说：**14M 里约 12.8M 是 gtk2/glib/pango/cairo/fontconfig/freetype 静态库的固定成本，与本程序写多少代码几乎无关。**

##### 2.1.7、5、UPX 压缩后与现有程序完全同档

```
bulk-rename   5,699,656 (5.4M)  40.71%
thunar        6,124,016 (5.8M)  40.88%
xfce4-disp    5,574,456 (5.3M)  40.66%
```
rootfs 的 `clear.sh` 会对 `/usr/local/static/*/bin/*` 统一 `upx -7`，所以镜像里落盘的就是 ~5.4M，和 thunar / display-settings 一个水平。

##### 2.1.8、6、唯一可再瘦的地方（收益很小，可选）

`compat/thunar/thunar-enum-types.c` 是 configure 生成物，把 thunar 全部 9 组枚举都注册了，其中只有 `ThunarRenamerMode` 和 `ThunarIconSize` 是 renamer 用得到的，其余（DateStyle/Column/ZoomLevel/ThumbnailMode/JobResponse/FileMode/RecursivePermissions）是死代码。**能省的量级：几 KB**（对象本身 13.5K）。要不要为了这点体积手写裁剪版，你定。

---

### 3、CI 修复与多架构验证明细（2026-12-18 14:49）

#### 3.1、两次 CI 失败现象（2026-12-18 14:49）

| # | 目标 | 失败现象 | 根因 |
|---|---|---|---|
| 1 | linux/amd64 | `thunar-sbr-date-renamer.c:42:10: fatal error: 'libexif/exif-data.h' file not found` | 干净 base `alpine-builder-gtk224-3` 无 libexif（`apk add libexif-dev` 也只有 `.so`，无 `.a` 静态库） |
| 2 | linux/arm64 | `Static-link bulk-rename` 阶段：`linux-arm64-ld: skipping incompatible /usr/local/lib/libatk-1.0.a / libgdk_pixbuf-2.0.a / libXdamage.a / librsvg-2.a / libcroco-0.6.a`；`cannot find -lrsvg-2/-lcroco-0.6` | v-bulkrename 原脚本无交叉支持：`XX_LIBS_PREFIX` 未设 → `-L/usr/local/lib` 指向 host x86_64 库；pkg-config 未走 sysroot；libexif 只装 host `/usr/local` |

#### 3.2、调整明细（2026-12-18 14:49）

`compile/src/v-bulkrename/build.sh`（commit `fbc5c3e3` → `ef0376eb`，本地 `a0140cc4`/`beb2a285` 为同内容前身）：

| 项 | 调整 |
|---|---|
| libexif 静态依赖 | 新增 `libexif()` 函数（照 v-xfce4 `libexif`）：跳过判据按目标根（`${XX_SYSROOT:-}`）+ `usr/local/include/libexif/exif-data.h` + `usr/local/lib/libexif.a`（或 `usr/lib/libexif.a`）；缺失则下载 0.6.23、`CC=xx-clang ./configure --prefix=/usr/local --enable-static --disable-shared --disable-nls $CROSS_HOST`、`make -j$(nproc)`、`make install $XX_DESTDIR`；交叉时落 sysroot，native 落 `/usr/local` |
| b_deps 职责与并行 | 新增 `b_deps)` 分支：`bulk_cross` 后 `doExec_mark`，`doExec libexif &` 与 `doExec prepare_thunar &` 两条独立链并行，`wait` 后 `doExec_check || exit 1`；`prepare_thunar` = `fetch_thunar`（下载/解包 Thunar-1.6.18）→ `apply_xfce4_patches`（6 个 v-xfce4 补丁）→ `apply_standalone_patch`（standalone 补丁）串行链 |
| bulkrename() 瘦身 | 只做：`bulk_cross` → 校验 libexif/Thunar 补丁已就绪（缺则提示先跑 b_deps）→ 编译 compat+renamer+sbr+thunarx → 静态链 → 装 61 语言 `Thunar.mo` + desktop → 校验；不再调用下载/补丁/libexif 构建 |
| 交叉编译环境 | 新增 `bulk_cross()`（照 v-geany `geany_cross`）：`XX_CROSS_FILE` 非空时设 `CROSS_HOST=--host=$(xx-info triple)`、`CC=xx-clang`、`CXX=xx-clang++`、`PKG_CONFIG=/usr/bin/pkg-config`、`PKG_CONFIG_LIBDIR=$XX_SYSROOT/{usr/local/lib/pkgconfig,usr/lib/pkgconfig,usr/share/pkgconfig}`、`PKG_CONFIG_SYSROOT_DIR=$XX_SYSROOT`、`unset PKG_CONFIG_PATH`、`XX_DESTDIR=DESTDIR=$XX_SYSROOT`、`XX_LIBS_PREFIX=$XX_SYSROOT`、`ac_cv_*` run-test 缓存；native 全部留空零影响 |
| 编译/链接路径 | `CFLAGS_BR` 的 `-I/usr/local/include` 改 `-I${XX_LIBS_PREFIX:-}/usr/local/include`，`pkg-config --cflags gtk+-2.0 gio-2.0` 在交叉时走 sysroot；`static_gtk_libs` 改 `-L${XX_LIBS_PREFIX:-}/usr/local/lib -L${XX_LIBS_PREFIX:-}/usr/lib` |
| 校验 | 交叉产物不用 `xx-verify`（按 build 架构校验会 mismatch），改 `file ... | grep -qE "ARM.*statically linked"`；native 保持 `xx-verify --static` |
| 日志与入口 | `case` 改为标准 `cache) ; b_deps) ... ; *) oneBuild $1`；b_deps 依赖构建走 `doExec`（全量落 `.logs/doExec/v-bulkrename/`，仅白名单行回显），bulkrename 编译走 `oneBuild` → `doExec`，CI 不再刷大堆 configure/make 输出 |

`compile/src/Dockerfile`（commit `68b37fb1`，已合入远端 `7ed34a4f` 之上并保留其注释掉的 3 条 test 行）：

- bulkrename stage 在 `sh /src/v-bulkrename/build.sh bulkrename;` 前增加 `sh /src/v-bulkrename/build.sh b_deps;`（依赖准备在 oneBuild/doExec 之外，由脚本内部 doExec 过滤日志）。

#### 3.3、干净环境验证明细（2026-12-18 14:49）

环境：本地 `alpine-builder-gtk224-3` 本地镜像新起容器 `br-clean-test`（`/tmp` 全新，无 `/usr/local/include/libexif`、无 `libexif.a`），命令与 Dockerfile stage 同序（先 `mkdir -p $TARGETPATH`，再 `build.sh b_deps`，再 `build.sh bulkrename`）：

| 目标 | 命令关键环境 | b_deps | bulkrename | 产物核验 |
|---|---|---|---|---|
| x64 native | `TARGETPATH=/usr/local/static/bulkrename` | rc=0；libexif 源码静态装 `/usr/local/lib/libexif.a`（902,218 字节）+ `/usr/local/include/libexif/exif-data.h`（8,926 字节）；Thunar 解包 + 补丁完成 | rc=0，耗时 17 秒 | `ELF 64-bit LSB executable, x86-64, statically linked, stripped`；`xx-verify --static` 通过；`share/locale/zh_CN/LC_MESSAGES/Thunar.mo`、`share/applications/bulk-rename.desktop`（60 语言 Name[]）齐 |
| arm64 cross | `TARGETPATH=/usr/local/static/bulkrename TARGETPLATFORM=linux/arm64`（xx_cross_init 自动设 sysroot `/aarch64-alpine-linux-musl/`、WS `/tmp/ws-aarch64`） | rc=0；libexif 交叉静态装 `/aarch64-alpine-linux-musl/usr/local/lib/libexif.a`（911,378 字节）+ 头文件；Thunar 解包 + 补丁完成 | rc=0，耗时 28 秒 | `ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, stripped`；`Thunar.mo`、`bulk-rename.desktop` 齐 |

CI 控制台输出（白名单过滤后）实录（`2026-12-18 14:44`）：

```
== b_deps ==
>>> [native] Build libexif static (headers + libexif.a -> /usr/local)...
>>> [native] Apply v-xfce4 patch: thunar-static-dbus.patch
...（共 6 补丁）
>>> [native] Apply bulk-rename-standalone.patch...
>>> [native] libexif static installed ()
b_deps_rc=0

bulkrename, start building..
>>> [native] Compile (compat shim + 上游 renamer/sbr/thunarx 源码)...
>>> [native] Static-link bulk-rename (xx-clang -static)...
>>> [native] OK: bulk-rename
>>> [native] Install locales (msgfmt: po/*.po → share/locale/*/LC_MESSAGES/Thunar.mo)...
>>> [native] locales installed: 61 langs (61 dirs)
>>> [native] Install desktop entry (intltool-merge 合 po 翻译，61 语言)...
>>> [native] desktop installed: .../bulk-rename.desktop (60 translated names)
>>> [native] Verify (static)...
>>> [native] All 1 binary static verified
err 0, pass
[bulkrename]本操作从2026年12月18日06:44:48 开始 , 到2026年12月18日06:45:05 结束,  共历时17秒
```

#### 3.4、掉坑注意项（2026-12-18 14:49）

1. **依赖与源码准备必须放 b_deps**：不要放进 `bulkrename()` / oneBuild 内；Dockerfile stage 要显式调用 `sh /src/v-bulkrename/build.sh b_deps;`（同 pcmanfm / geany stage 的规范）。依赖构建包在 `doExec` 里，CI 日志只回显白名单行；`bulkrename` 用 `oneBuild $1` 走统一过滤/耗时/buildinfo。
2. **并行组错误接收**：用 `doExec_mark` 写组边界 → `doExec ... &` 两条并行 → `wait` → `doExec_check || exit 1`；doExec 内部用 rcfile 抓真实退出码，不能靠管道 `$?`。
3. **测试时 TARGETPATH 目录必须先存在**：`doExec`/`doExec_mark` 日志路径为 `$TARGETPATH/../.logs/$UGTK_NS/...`，若 `$TARGETPATH`（如 `/usr/local/static/bulkrename`）不存在，`doExec` 写 `_exec_result.txt` 报 `nonexistent directory`（本地清空测试踩到；Dockerfile 的 `RUN mkdir -p $TARGETPATH` 天然保证）。新测试容器先 `mkdir -p $TARGETPATH` 再跑 b_deps。
4. **交叉环境三件套**：`bulk_cross` 必须设 `XX_LIBS_PREFIX=$XX_SYSROOT`（否则 `-L/usr/local/lib` 搜到 host x86_64 库 → `skipping incompatible ...`）、`PKG_CONFIG_LIBDIR/SYSROOT_DIR` 走 sysroot、libexif 用 `--host` + `make install DESTDIR=$XX_SYSROOT` 落 sysroot（ARM 库在 sysroot `/usr/local/lib`；`XX_SYSROOT` 实测 = `/aarch64-alpine-linux-musl/`，不是 `/usr/aarch64...`）。
5. **交叉产物校验用 `file`**：`xx-verify --static` 按构建机 amd64 校验交叉 ARM 产物必报架构不符；改 `file | grep -qE "ARM.*statically linked"`，native 仍用 `xx-verify --static`。
6. **同一容器测双架构要隔离源码树**：common.sh 的 `WS` 在 `xx_cross_init` 下按 `UGTK_NS` 重算（`/tmp/ws-aarch64`、`/tmp/ws-native`），`SRCROOT=$WS/src` 隔离；若手动在无 WS 的同容器先跑 native 再跑 cross，`libexif` 源码 configure 产物会串架构 → 先删 `/tmp/xfce-build` 或用不同 WS。
7. **libexif 包生态**：Alpine 无 `libexif-static`，`libexif-dev` 只有 `.so`；静态链只能源码构建。旧容器（跑过 v-xfce4 b_deps）可能残留 `/usr/local/lib/libexif.a` 掩盖缺失，验证必须用干净容器或先删 `/usr/local/include/libexif`、`/usr/local/lib/libexif.a`、`/usr/local/lib/pkgconfig/libexif*.pc`、`/tmp/xfce-build`、`$TARGETPATH` 后重测。
8. **远端并发改动**：本轮推送时远端已有 `7ed34a4f`（把 Dockerfile bulkrename stage 的 3 条 `test -x/-f` 注释掉）；合入时保留该注释行，只在其前插入 b_deps 调用（commit `68b37fb1`）。

---

### 4、关闭告警与不退出修复（2026-12-19 10:53）

#### 4.1、问题现象与实测（2026-12-19 10:53）

用户反馈：点击 bulk-rename 对话框 Close 后，控制台打印一堆提示信息，且程序不退出。

复现环境：`rootfs-v3-dbg` + Xvnc `:10`，`LANG=C` 启动 `/usr/local/static/bulkrename/bin/bulk-rename /var/tmp/ucademo/a.txt`，xdotool 点击 Close；实测：
- 进程 PID 仍在（`pidof bulk-rename` 有结果）
- `/tmp/br.log` 共 **80 行**告警，分两类：
  - `GLib-GObject-WARNING **: g_object_weak_unref: couldn't find weak ref 0x...`（约 30 行）
  - `GLib-GObject-WARNING **: ../gobject/gsignal.c:2732: instance '0x...' has no handler with id '...'`（约 50 行）

#### 4.2、根因（2026-12-19 10:53）

1. **告警来自 `compat/br-exo.c` 的 exo binding 兼容实现清理 bug**：
   - 原实现 `binding->object2 = g_object_ref(object2)`（强引用 object2），却把 weak ref 注册在 object1 上（`g_object_weak_ref(object1, br_binding_destroy, binding)`）；
   - 在 object1 的 weak notify `br_binding_destroy` 里又写了 `g_object_weak_unref(binding->object2, br_binding_destroy, binding)`——object2 从未注册过这个 weak ref，必然报 `couldn't find weak ref`；
   - 双向绑定的 `g_signal_handler_disconnect` 与 `g_signal_handler_block/unblock` 在销毁顺序中撞车，报 `instance has no handler with id`。
2. **不退出**：`compat/br-main.c` 调 `thunar_show_renamer_dialog()` 后进入 `gtk_main()`；点 Close 走 `GTK_RESPONSE_DELETE_EVENT` → `thunar_renamer_dialog_response` 的 else 分支 `gtk_widget_hide + gtk_widget_destroy`，但无任何地方调用 `gtk_main_quit()`，主循环空转，进程不退出。

#### 4.3、修复（2026-12-19 10:53）

| 文件 | 改动 |
|---|---|
| `compile/src/v-bulkrename/compat/br-exo.c` | 照 libexo `exo-binding.c` 语义重写绑定清理：不再持有任何强引用；单向绑定 src 侧 notify handler 的 `GClosureNotify` 负责释放、dst 侧只挂 weak ref（dst 先销毁由 weak notify 断开 src handler）；双向绑定两侧 handler 用 `pending` 计数互断，二者都断开后释放；另定义 `br_standalone_dialog_destroyed()` 调用 `gtk_main_quit()` |
| `compile/src/v-bulkrename/compat/br-prelude.h` | 声明 `br_standalone_dialog_destroyed(gpointer widget, gpointer data)`（`-include` 全局前置头，供上游 thunar 源码调用） |
| `compile/src/v-bulkrename/bulk-rename-standalone.patch` | `thunar_show_renamer_dialog()` 中 `if (standalone) g_signal_connect(dialog, "destroy", G_CALLBACK(br_standalone_dialog_destroyed), NULL)`；保留原 `gtk_widget_show(dialog)` 与 standalone 无 ThunarApplication 语义 |

#### 4.4、验证（2026-12-19 10:53）

- 干净构建：`br-clean-test` 容器（`alpine-builder-gtk224-3`）删 `/tmp/xfce-build/Thunar-1.6.18` + `TARGETPATH=/usr/local/static/bulkrename` 重跑 `build.sh b_deps` + `build.sh bulkrename` → rc=0，18 秒（重新应用更新后的 standalone patch）。
- 部署新二进制到 `rootfs-v3-dbg` 验证容器（Xvnc `:10`），启动 `bulk-rename /var/tmp/ucademo/a.txt`，xdotool 点击 Close：
  - `pidof bulk-rename` 无结果（**进程正常退出**）
  - `/tmp/br.log` **0 行**（`g_object_weak_unref` / `no handler with id` 等告警全部消失）

#### 4.5、提交（2026-12-19 10:53）

| 文件 | commit |
|---|---|
| `compile/src/v-bulkrename/compat/br-exo.c` | `06fb9450` |
| `compile/src/v-bulkrename/compat/br-prelude.h` | `18977934` |
| `compile/src/v-bulkrename/bulk-rename-standalone.patch` | `5d0c9348` |

### 5、程序窗口图标读取机制分析（2026-12-22 13:06）

> 用户提问：程序（bulkrename）一直没有窗口图标，参考其他程序（gpicview/geany）怎么读图标？要读几个图标？怎么识别主题？怎么取对应图标？完整答复。

#### 5.1、bulkrename vs gpicview/geany 窗口图标读取机制（2026-12-22 13:06）

##### 5.1.1、bulkrename 当前怎么读图标（br-main.c）

只读 **1 个窗口图标**，且只用 1 行：

```c
// br-main.c:56
gtk_window_set_default_icon_name ("thunar-bulk-rename");
```

`gtk_window_set_default_icon_name` 设的是**全局默认窗口图标名**。bulkrename 的 renamer 窗口是 `g_object_new(THUNAR_TYPE_RENAMER_DIALOG)` 建的（`thunar-renamer-dialog.c:1917`），**没显式设 icon**，所以窗口 realize 时 GTK 自动用这个默认名去当前图标主题里查。查不到 → 不设 `_NET_WM_ICON` → 标题栏/任务栏图标空白。

它读图标名只有这一个来源，无兜底、无自建图标目录、无文件加载。

##### 5.1.2、gpicview 怎么读图标（main-win.c）

**也是 1 个窗口图标，但两级保障**（`main-win.c:168-175`）：

```c
gtk_window_set_title(...);
if (gtk_icon_theme_has_icon(gtk_icon_theme_get_default(), "gpicview"))
    gtk_window_set_icon_name((GtkWindow*)mw, "gpicview");   // ① 主题里有 → 按名
else
    gtk_window_set_icon_from_file((GtkWindow*)mw,           // ② 主题没有 → 编译期文件兜底
        PACKAGE_DATA_DIR "/icons/hicolor/48x48/apps/gpicview.png", NULL);
```

- ① `gtk_icon_theme_has_icon` 先查**当前激活主题**里有没有 `gpicview` 图标名。
- 有 → `set_icon_name("gpicview")`，GTK 按主题解析。
- 没有 → 兜底从编译期 `PACKAGE_DATA_DIR`（= `$prefix/share/gpicview`）加载 png 文件。

gpicview 部署时 `gpicview.png` 装在 `share/pixmaps/`（build.sh:147），不在 `share/icons/hicolor/...`，所以**兜底路径其实也是空的**——但它图标正常，靠的是 ①：Papirus 主题里有 `16x16/apps/gpicview.svg`（实测存在）。

##### 5.1.3、geany 怎么读图标

**主窗口 1 个图标 + 自建图标目录**（geany 是 GtkBuilder/glade 方案）：

```c
// libmain.c:247-248  —— 把 geany 自带 icons 目录追加进主题搜索路径
gtk_icon_theme_append_search_path(gtk_icon_theme_get_default(),
    utils_resource_dir(RESOURCE_DIR_ICON));
```

```xml
<!-- data/geany.glade:6363 —— 主窗口 window1 直接声明 icon_name -->
<property name="icon_name">geany</property>
```

- glade 声明 `icon_name="geany"` → GtkBuilder 加载时调 `gtk_window_set_icon_name`。
- **同时**把 geany 自带的 `icons/hicolor/.../geany.png`、`icons/scalable/geany.svg` 目录追加进 icon theme 搜索路径（`libmain.c:248`）。
- Papirus 里也有 `16x16/apps/geany.svg` → 双保险，图标正常。

##### 5.1.4、GTK2 统一机制（三个程序最终都走同一套）

**怎么识别主题**：`gtk_icon_theme_get_default()` 读 GtkSettings 的 `gtk-icon-theme-name` 属性（来自 `~/.gtkrc-2.0` 的 `gtk-icon-theme-name = "..."` 或 XSETTINGS）。用户环境实测 `Papirus-Bunsen-bluegrey`（Inherits `Papirus,breeze,gnome,hicolor`）。

**怎么取对应图标**：`gtk_icon_theme_lookup_icon(theme, name, size, flags)` 在主题目录树找 `<theme>/<size>/<context>/<name>.<ext>`（`.svg`/`.png`），**找不到沿 Inherits 链向上找**（Papirus-Bunsen-bluegrey → Papirus → breeze → gnome → hicolor），**全链找不到返回 NULL** → 不设 `_NET_WM_ICON`。

**要读几个图标**：窗口图标（`_NET_WM_ICON`）**每个窗口 1 个**——bulkrename 读 1 个（`thunar-bulk-rename`）、gpicview 读 1 个（`gpicview`）、geany 读 1 个（`geany`）。列表/菜单里那些 file/toolbar 图标走另一个机制（`br-icon-renderer.c` / `gtk_image_new_from_stock`），**与窗口图标无关**。

##### 5.1.5、为什么 bulkrename 空白、其他正常

| 程序 | 读的图标名 | Papirus 里有没有 | 结果 |
|---|---|---|---|
| bulkrename | `thunar-bulk-rename` | ❌ 没有 | 主题查不到 → `_NET_WM_ICON` 缺失 → **空白** |
| gpicview | `gpicview` | ✅ `16x16/apps/gpicview.svg` | 正常 |
| geany | `geany` | ✅ `16x16/apps/geany.svg` | 正常 |

实测 Papirus 相关图标名：

```
16x16/apps/gpicview.svg        ✅
16x16/apps/geany.svg           ✅
16x16/apps/thunar.svg          ✅
16x16/apps/Thunar.svg          ✅
16x16/apps/org.xfce.thunar.svg ✅
16x16/apps/bulky.svg           ✅
16x16/apps/thunar-bulk-rename  ❌（无此文件）
```

**根因**：bulkrename 读 `thunar-bulk-rename`，但 Papirus 里**没有这个名字**（只有 `thunar`/`Thunar`/`org.xfce.thunar`/`bulky`）。GTK 沿 Inherits 链全找不到 → 无图标。gpicview/geany 的名字 `gpicview`/`geany` 在 Papirus 里都在 → 正常。

**结论**：bulkrename 的程序图标读取方式（`set_default_icon_name`）与 gpicview/geany 是**同一套 GTK2 主题机制**，没问题；唯一问题就是**图标名 `thunar-bulk-rename` 在激活主题里不存在**。gpicview/geany 之所以正常，是因为它们读的名字恰好是主题里现成的；bulkrename 读的名字主题里没有。若改读 `thunar`（Papirus 有）图标立即可见——但按之前拍板，用什么名字需用户确认。

#### 5.2、pcmanfm 实测：图标对应 `thunar.svg`，程序单名查不到（2026-12-22 13:2x）

> 用户实测：远程桌面进 rootfs-dbg 默认容器，用 pcmanfm 打开 `/usr/share/applications`，bulk-rename.desktop 图标**有显示**（上面灰色砖头、下面树枝）。问：这个图标对应哪个资源文件？能否给程序用？

##### 5.2.1、pcmanfm 能显示的根因（libfm 的 themed fallback）

pcmanfm 用 libfm 解析 desktop 图标，链路：

1. `fm-file-info.c:361-364`：读 desktop `Icon=thunar-bulk-rename` → `fm_icon_from_name("thunar-bulk-rename")`
2. `fm-icon.c:121`：`g_themed_icon_new_with_default_fallbacks("thunar-bulk-rename")` —— **会展开成候选名链**（含 `thunar`、`Thunar`、`application-x-executable` 等默认回退）
3. `fm-icon-pixbuf.c:110`：`gtk_icon_theme_lookup_by_gicon()` 逐个试候选名
4. **实测命中**：`/usr/share/icons/Papirus/16x16/apps/thunar.svg`

`thunar.svg` 形状：**`#485e6b` 蓝灰色圆角矩形（砖头）+ `#9e6b39` 棕色竖条（树枝）+ 红色装饰** —— 正是用户描述的"上面灰砖头、下面树枝"。

关键：`thunar-bulk-rename` 这个**名字本身**在 Papirus 里没有文件；libfm 靠 themed 回退链**兜到 `thunar`** 才显示。`bulky.svg`（蓝砖头+白 T）不是它。

##### 5.2.2、这个图标能否给程序用？

**能，但程序不能用 `thunar-bulk-rename` 这个名字**。

- 程序 `br-main.c:56` 用 `gtk_window_set_default_icon_name("thunar-bulk-rename")` —— GTK 窗口图标是**精确单名查找**（`gtk_icon_theme_load_icon`），**不做 themed 回退展开** → 实测 **FAIL**（`Icon 'thunar-bulk-rename' not present in theme`）→ 窗口无 `_NET_WM_ICON` → 空白。
- libfm 显示靠的是它特有的 `g_themed_icon_new_with_default_fallbacks` 展开，**程序没有这一步**，所以程序侧查不到。

**可用的现成图标名**（单名 lookup 实测 OK）：

| 名 | 实际文件 | 结果 |
|---|---|---|
| `thunar` | `16x16/apps/thunar.svg`（灰砖头+树枝） | ✅ 可用 |
| `Thunar` | `16x16/apps/Thunar.svg`（四色文件夹） | ✅ 可用 |
| `bulky` | `16x16/apps/bulky.svg`（蓝砖头） | ✅ 可用 |

**要让程序窗口显示"灰砖头+树枝"**，改 `br-main.c:56` 用 **`thunar`**（与 libfm 兜底一致，视觉完全一样）；或改 `Thunar`/`bulky`（另两个现成图标）。

##### 5.2.3、一句话

- 你看到的 pcmanfm 图标 = **`/usr/share/icons/Papirus/16x16/apps/thunar.svg`**（libfm 把 `thunar-bulk-rename` themed 回退到 `thunar`）。
- 程序要用它：把 `br-main.c:56` 的 `gtk_window_set_default_icon_name("thunar-bulk-rename")` 改为 `"thunar"`（或 `"Thunar"`/`"bulky"`）即可，图标立即可见。
- 是否动手改、用哪个名，等用户拍板。

#### 5.3、实现概要与验证结果，避坑注意项（2026-12-22 14:30）

> 用户拍板：用 Papirus 现成的 `thunar` 图标 + 参考 gpicview/geany 做两级兜底（主题有就用主题，没有回退程序自带文件）；图标拷贝进代码目录，**禁止自造 SVG/PNG、禁止加 hicolor 主题、禁止 clear.sh 链图标**。

##### 5.3.1、实现概要（改动 5 处）

1. **`compat/br-main.c`**（`:53-64`）：原 `gtk_window_set_default_icon_name("thunar-bulk-rename")`（Papirus 无此名 → 空白）改为**两级兜底**（参考 gpicview `main-win.c:168-175`）：
   - 主题有 `thunar`（`gtk_icon_theme_has_icon(get_default(),"thunar")`）→ `gtk_window_set_default_icon_name("thunar")`；
   - 没有 → `gtk_window_set_default_icon_from_file(PACKAGE_DATA_DIR "/bulkrename/icons/thunar.svg", NULL)`。
2. **`compat/config.h`**：加 `PACKAGE_DATA_DIR`（默认 `/usr/local/static/bulkrename/share`），`#ifndef` 守卫防与 `-D` 重复定义（同文件 `PACKAGE_LOCALE_DIR` 一并加守卫）。
3. **`build.sh`**：`CFLAGS` 加 `-DPACKAGE_DATA_DIR=\"$TARGETPATH/share\"`；desktop 模板 `Icon=thunar-bulk-rename` → `Icon=thunar`；新增图标安装段（`icon/thunar.svg` → `$TARGETPATH/share/bulkrename/icons/`）。
4. **`icon/thunar.svg`**（新文件）：Papirus `16x16/apps/thunar.svg` 拷贝（8734 B），运行时兜底文件。
5. **`bulk-rename-standalone.patch`**：`thunar-renamer-dialog.c` 的 `thunar_show_renamer_dialog` 里 `gtk_widget_show(dialog)` 前插入**窗口级**图标块（`gtk_icon_theme_has_icon(get_for_screen(screen),"thunar")` → `gtk_window_set_icon_name` else `gtk_window_set_icon_from_file(..., NULL)`），hunk `@@ -1993,12 +1935,21 @@`。

##### 5.3.2、验证结果（builder-g224 构建 + rootfs-dbg 最新镜像容器实测）

| 项 | 结果 |
|---|---|
| `b_deps`（干净源码 + 6 v-xfce4 补丁 + standalone 补丁） | **RC=0**，补丁干净应用（`renamer-dialog.c` marker=3，icon-block=1） |
| `bulkrename` 构建 | **RC=0**，`xx-verify --static` 通过，`file` = statically linked |
| 图标安装 | `$TARGETPATH/share/bulkrename/icons/thunar.svg`（8734 B，与源一致） |
| 窗口视觉图标 | 标题栏左侧 16x16 **有内容**（旧版全背景空白）；三特征色匹配 thunar：砖头 `rgb(65,93,106)`≈`#485e6b`、树枝 `rgb(156,105,57)`≈`#9e6b39`、装饰 `rgb(189,48,8)`≈`#be300d` |
| `_NET_WM_ICON` 属性 | **空**（GtkDialog 用 CSD 自绘标题栏，不依赖该属性；视觉图标可见，不影响） |
| 截图 | `docs/img/tmp/bulkrename-icon/bulkrename-window.png`（512x520 原图） |

##### 5.3.3、避坑注意项

1. **补丁 hunk 行号/计数不能擅改**：`bulk-rename-standalone.patch` 原版 hunk `@@ -1993,12 +1935,11 @@` 是对的（v-xfce4 补丁后 `for (lp=files)` 在 1993 行；standalone 补丁删 57 行 → 应用后 1936 行，与原版 new 行号 1935 吻合）。上次误改成 `-1936` 导致 patch 定位失败（差 57 行）；**改 hunk 必须同时核对 old/new 行数**（用脚本数 context+增删行，确保与头一致）。
2. **`gtk_window_set_default_icon_name` 对 GtkDialog 不生效**（探针 `iconprobe2/3` 实测）：`bulk-rename` 的对话框是 `THUNAR_TYPE_RENAMER_DIALOG`（GtkDialog，`g_object_new` + 显式 screen），`set_default_icon_name` 不写窗口图标；**必须用窗口级** `gtk_window_set_icon_name`（或 `set_icon_from_file`）。
3. **`_NET_WM_ICON` 空 ≠ 视觉空白**：GtkDialog 标题栏由 GTK CSD 自绘，图标在标题栏 widget 内绘制（`xwinprobe` 可见 `0x... 16x16+4+3`），`_NET_WM_ICON` 属性为空是 GTK 行为，视觉图标已显示即可。
4. **构建容器 vs 运行容器中转**：`rootfs-dbg` 验证容器**不挂载** `/_ext`（docker-compose 服务才挂）→ 容器→宿主文件中转用 `/ _ext/tmp` 需容器带 `-v /_ext:/_ext`；不带挂载时用 `docker exec -i` stdin/base64 传输。
5. **`docker exec` 输出被吞/进程被回收**（已知 3.1 坑）：启动后台程序必须 `setsid bash -c '... &'` + 输出重定向；`nohup` 单独用不够（exit 143 被回收）。
6. **验证容器跑不通就重建**（用户 2026-12-22 拍板）：`icon-verify` 无挂载跑不通时**删除重建**带 `-v /_ext:/_ext`（512m 限内存），别反复在旧容器里试。

---

## 三、pcmanfm 内置 uca（自定义动作）整套搬迁方案（2026-12-17 研究 / 2026-12-18 拍板）

### 1、需求原文与方案全文（问答原文）

#### 1.1、需求原文（2026-12-17 23:20）

```
uca重做
A配置界面:
1.主配置界面，尽量照搬原来的配置界面/保持一致，同时看下与pcmanfm界面是否有出入/是否需调整
2.条目项的增加/修改界面，该界面应该有两个tab的
B切入口:
1.界面顶部菜单:第一列有uca项，第二列尾部有配置入口。
2.右键菜单，文件，文件夹，还有空白区域的右键菜单都会有不同uca项
3.走查代码，看其他地方还有没有切入口

重做的目的是把整套的东西都给搬过来，尽量合理的/代码精简清爽的功能却不缺失的。
切入口的插入位置 比方在现有菜单项的哪一项的后面开始做切入 也是有讲究/需考量的！
你对这两个程序做深度的研究分析。给到这一个板块功能的完整搬迁方案吧。只回复不开工。
```

追加要求：**方案也结合 bulkrename 的拆出改造经验/免坑**。

#### 1.2、源插件实测剖析（4138 行 / 7 文件）

| 文件 | 行数 | 职责 |
|---|---|---|
| `thunar-uca-model.c` | 1700 | `uca.xml` 读写 + `GtkTreeModel` 实现（10 列）+ 匹配 + argv 生成 |
| `thunar-uca-editor.c` | 822 | 条目增/改对话框（2 tab） |
| `thunar-uca-chooser.c` | 514 | 主配置对话框 |
| `thunar-uca-provider.c` | 490 | 菜单注入 + 执行/child watch |
| `thunar-uca-context.c` / `-plugin.c` / `-private.c` | 146 / 91 / 53 | 窗口+文件引用容器 / 模块入口 / i18n init |

**入口走查结论（源插件只有 5 处）**

1. `thunar-window.c:3500` → 合并到 `/main-menu/file-menu/placeholder-custom-actions`（顶部 File 菜单）
2. `thunar-window.c:1968` → `/main-menu/edit-menu/placeholder-custom-preferences`（Edit 菜单尾部，紧邻 Preferences）
3. `thunar-standard-view.c:1998` → `/file-context-menu/placeholder-custom-actions`（文件右键）
4. 同上 → `/folder-context-menu/placeholder-custom-actions`（空白区右键，`get_folder_actions`）
5. 文件夹右键走 `get_folder_actions`（把 folder 伪造成单元素列表复用 `get_file_actions`，并打 folder quark 以定 cwd）

侧栏书签、标签页右键、工具栏、Send To 在源插件**均无** uca。

**关键机制（搬的时候必须照搬，缺一个就是"太简单"）**

- `multiple_selection` 由命令是否含 `%F/%D/%N/%U` **推导**（非配置项）；无 `%f` 类参数的动作多选时不显示
- `types_from_mime_type`：`inode/directory` / `audio/` / `image/` / `text/` / `video/` / `application/` 白名单（javascript、x-awk、x-csh、xhtml+xml、xml → text；ogg → audio）
- 非本地路径（ftp/sftp）直接 `return NULL` 不显示
- 匹配要求**所有选中文件**都命中 pattern 且类型位交集非空
- `<name xml:lang>` / `<description xml:lang>` 本地化，按 locale 择优
- 执行：`/bin/sh -c` + `g_shell_quote`，占位符 `%f %F %u %U %d %D %n %N %%`；cwd = 首个文件的 dirname，**文件夹动作 = 该目录本身**
- 子进程 child watch → 退出后刷新目录（libfm 对应 `fm_folder_reload`）
- action 名 `uca-action-<unique-id>`（GTK action group 重名会互相顶掉）
- 任何增删改/上下移 → 立即写盘（原子 rename）

#### 1.3、配置界面：与 pcmanfm 的出入 + 调整项

**A1 主配置（chooser）** 照搬：`GtkDialog` 500x350、标题「Custom Actions」、顶部 info banner 一句说明、无表头 treeview（GIcon + `<b>名</b>\n描述` markup）、右侧竖排 5 个 stock 图标按钮（Add/Edit/Delete/Up/Down）、Close 按钮、Esc 关闭、双击行 = 编辑、删除有确认框。

与 pcmanfm 的出入与调整：

| 项 | 源插件 | pcmanfm 调整 |
|---|---|---|
| Help 按钮 | 有（跳源程序文档） | **去掉**（pcmanfm 无对应文档） |
| 构建方式 | 纯代码 GtkTable | 保持纯代码（**不引入 glade**，免 `PACKAGE_UI_DIR` 部署面） |
| stock 图标 | ADD/EDIT/DELETE/GO_UP/GO_DOWN | 一致（pcmanfm 同风格） |
| 尺寸/主题 | 500x350 | 保持一致；Papirus/Greybird 下 stock 图标正常 |
| 中文 | 见 1.7（独立域 `pcmanfm-uca.po`） | 同 1.7 |

**A2 条目增改（editor）** 照搬 2 tab：`Basic`（Name / Description / Command+Browse / Use Startup Notification / Icon 按钮 / 参数说明表 `%f %F %d %D %n %N`）与 `Appearance Conditions`（File Pattern + Directories/Audio/Image/Text/Video/Other 六选 + 说明段）。OK/Cancel + `gtk_dialog_set_alternative_button_order`。

出入：
- Browse 默认目录：源插件用编译期 `BINDIR` → pcmanfm 侧改 `/usr/bin`（不引入新的 prefix 宏）
- Icon 按钮：源插件用 `exo_icon_chooser_dialog`（libexo-1.a 内 2 个 .o，约 12KB text，另需 `exo_icon_view`/`exo_binding` 等 12 个符号）→ **拍板：自写**（见 1.11）

#### 1.4、切入口：插在哪、为什么

| # | 入口 | 插入点 | 依据 |
|---|---|---|---|
| 1 | 顶部**第一列 File** | `main-win-ui.c` FileMenu：`CreateNew` 段之后、`Prop` **之前**，两侧 separator | 与源插件 file-menu 同序：新建 → **自定义动作** → 属性 → 关闭 |
| 2 | 顶部**第二列 Edit 尾部** | `InvSel` 之后、`Pref` **之前** | 源插件 `placeholder-custom-preferences` 就在 preferences 紧前，配置类入口聚尾 |
| 3 | **文件右键** | `fm-file-menu.c` `base_menu_xml`：`Rename` 之后、`ph3` 之后、`Prop` 之前 → 新增独立 placeholder `UcaCategory` | 源插件文件右键 custom-actions 位于 rename 之后、properties 之前；**不塞进 `ph3`**（已被 archiver Extract、gtk-menu-actions 模块占用，塞进去会互相顶位） |
| 4 | **文件夹右键（单个目录）** | 无需单独做：libfm 单目录也走 `FmFileMenu`，同一 `UcaCategory` 自动覆盖 | 等价 `get_folder_actions` 复用 `get_file_actions` |
| 5 | **空白区右键** | `fm-folder-view.c` `folder_popup_xml`：用现成 `CustomFolderOps`（`Rename` 之后、`CustomCommonOps` 之前） | `CustomFileOps` 属"新建"段、语义不对；`CustomCommonOps` 已被 gtk-menu-actions（`menu://applications`）占用；`CustomFolderOps` 空且语义正是"针对当前文件夹的扩展操作" |
| 6 | 桌面空白 | 同 5（Desktop 就是 FmFolderView） | 语义一致；**拍板：显示**（见 1.11） |
| 7 | **侧栏书签右键** | `FmPlacesView` 弹菜单 `ph1`（紧跟 "Open in New Tab/Window/Terminal"），即 `tab-page.c:_update_sidepane_popup` 的追加 XML | `ph1` = 针对该文件夹的动作，与"文件夹动作"语义一致；`ph3` 是书签管理（Rename/Remove/Move），不混放。**拍板：也做**（见 1.11） |
| 8 | 桌面图标右键 / 搜索窗口 | 自动覆盖（都走 `FmFileMenu`） | 零额外代码 |

**必须补的一处**：`fm-folder-view.c:on_menu()` 是"一次性构建、之后只改可见性"（`CustomFolderOps` 里的东西按目录不同）。UCA 文件夹动作要在 `on_menu` **每次弹菜单时重建**，否则切目录后菜单不变——这是源插件的语义，也是上次实现最容易漏的一条。

**不做**：标签页右键（源插件无）、Send To 菜单（源插件无）。

#### 1.5、代码落位与注入方式（三选一，推荐 ①）

| 方案 | 做法 | 评价 |
|---|---|---|
| ① 核心进 libfm-gtk | 新增 `fm-uca.c/h`（model+match+run）+ `fm-uca-ui.c/h`（chooser+editor）；`fm-file-menu.c`/`fm-folder-view.c` 各加 1 个 placeholder + 构建调用 | **推荐**：FmFileMenu/FolderView 的所有消费者（主窗、桌面、搜索、menu://）一处全覆盖；与源插件"provider 在库内"结构一致 |
| ② 只在 pcmanfm | 用 `update_popup` 回调往 `ph3`/`CustomFolderOps` 追加 XML | 文件右键可以，**空白区不行**（`update_popup` 只在 `fm_folder_view_add_popup` 时调一次，切目录不刷新）；且桌面/搜索各要单独接 |
| ③ 旧 patch 那种 | 只往 ph3 塞、无配置 UI、无 i18n | 即被 revert 的"太简单"版，弃 |

`fm-file-menu.c` 里注入点（`fm_file_menu_new_for_files` 内，`gtk_ui_manager_add_ui_from_string(ui, xml->str…)` 之前），写法照 `modules/gtk-menu-actions.c:171` 那套 `<popup><placeholder name='…'>` 追加。

pcmanfm 侧改动（4 文件）：
- `main-win-ui.c`：FileMenu 加 `<placeholder name='UcaCategory'/>`；EditMenu 加 `<menuitem action='UcaConfigure'/>`
- `main-win.c`：`UcaConfigure` action（打开 chooser）+ **FileMenu 动态重建**（照源插件 `thunar_window_update_custom_actions`：`remove_ui` + 重建 action group + `ensure_update`，挂到 `on_folder_view_sel_changed` 和 chdir）
- `main-win.h`：`custom_actions` / `custom_merge_id` 两个字段
- 链接：**不加 exo**（Icon 选择器自写，见 1.11）

#### 1.6、配置与执行语义（照搬清单）

- 读优先级：`~/.config/pcmanfm/uca.xml` → `~/.config/Thunar/uca.xml`（兼容现成 thunar 配置）→ `/etc/xdg/pcmanfm/uca.xml` → `/etc/xdg/Thunar/uca.xml` → `$TARGETPATH/share/pcmanfm/uca.xml`
- **写只写** `~/.config/pcmanfm/uca.xml`（绝不覆盖其它程序的），原子 rename
- 执行：`gdk_spawn_on_screen_with_pipes`（GDK2 有，签名含 `startup_notify` 与 working_directory，等价源插件的 `xfce_spawn_on_screen_with_child_watch`，**免 libxfce4ui 依赖**）+ `g_child_watch_add` → `fm_folder_reload`
- locale 匹配：`xfce_locale_match`（libxfce4util.a 99KB 已有）或自写 40 行 compat

#### 1.7、i18n：独立域 `pcmanfm-uca.po`（实测可行）

##### 1.7.1、抽取与命名

- 一次性把插件相关 msgid 抽成独立域 **`po-uca/pcmanfm-uca.po`**（不再沿用源程序域名与字样），落 `$TARGETPATH/share/locale/<lang>/LC_MESSAGES/pcmanfm-uca.mo`，代码侧 `bindtextdomain("pcmanfm-uca")`
- 抽取命令（按源文件位置过滤，自动**剔除无关翻译项**）：

```
msggrep -N "<源插件源码目录>/*" <lang>.po -o po-uca/<lang>.po
```

- 实测规模：源 po 共 **61 语言**，全部含该插件条目；每语言去重后 **52 条 msgid**（C 源 50 条 + 默认 `uca.xml` 示例 2 条：`Open Terminal Here` / `Example for a custom action`）；**50 语言为全译**；zh_CN 抽查 `Appearance Conditions`→「出现条件」、`Custom Actions`→「自定义动作」、`Configure c_ustom actions...`→「配置自定义动作(_U)...」

##### 1.7.2、与 `pcmanfm.po` 能否多份共存（实测：能，无需合并）

同一 `LC_MESSAGES` 目录下可并存多个 gettext 域（.mo 文件名 = 域名，互不覆盖）。本项目现有证据：`build.sh` 的 libfm 段与 pcmanfm 段分别把 `libfm.mo` 与 `pcmanfm.mo` 装到**同一个** `$TARGETPATH/share/locale/<lang>/LC_MESSAGES/`，二者长期并存且中文正常。

结论：`pcmanfm-uca.mo` 与 `pcmanfm.mo`、`libfm.mo` 三者同目录共存即可，**不需要合并进 `pcmanfm.po` 尾部**，也**不污染上游 `po/`**、**不依赖任何外部 tarball 下载**。

##### 1.7.3、中文（发布内容不再体现外部程序字样）

| 项 | 落法 |
|---|---|
| 域名 | `pcmanfm-uca`（独立域，文件 `pcmanfm-uca.po` / `.mo`） |
| 条目 | 只保留 uca 相关 52 条，无关项全部剔除（`msggrep` 按源文件位置过滤即天然剔除） |
| 共存 | 与 `pcmanfm.mo` / `libfm.mo` 同目录并存，无需合并（1.7.2 实测） |
| 代码 | `bindtextdomain("pcmanfm-uca", $TARGETPATH/share/locale)`，与现有 `bindtextdomain(GETTEXT_PACKAGE, …)` 并列 |

#### 1.8、bulkrename 经验 / 免坑（直接复用 + uca 新增）

1. **`<!DOCTYPE>` 不用剥离**（订正旧结论）：glib 2.70.5 的 GMarkup 实测直接解析带内部 DTD 子集的 `uca.xml`，`OK=1`；旧 patch 的"剥离 + 重算长度"可以不要。
2. `GMarkupParser` 5 字段、回调首参是 `GMarkupParseContext*`；glib 2.70 无 `g_markup_parse_file` → `g_file_get_contents` + `context_new/parse/end_parse`。
3. GTK2-only：`GtkTable`、`gtk_vbox_new/hbox_new`、`gtk_dialog_set_has_separator`、`gtk_misc_set_alignment`；`gtk_action_set_gicon` 存在（菜单图标可带）。
4. 静态图标：u-gtk 已把 png/jpeg/svg 做成 builtin loader，主题 SVG 图标（含 uca 自定义 icon name）可正常显示。
5. action 名唯一（`uca-action-<unique-id>`），GTK action group 同名会覆盖 → 菜单项消失。
6. `g_markup_printf_escaped` 生成 `<b>名</b>\n描述`，中文/`&`/`<` 不炸。
7. child watch 回调里 folder 可能已被销毁 → 弱引用保护，再 `fm_folder_reload`。
8. 静态链接：**新增依赖为零**（自写 Icon 选择器，不链 libexo）；若改用 libxfce4util 的 `xfce_locale_match` 才需进 `LIBS0`，注意 `--start-group` 包裹。
9. 路径带空格/中文：`g_shell_quote`（源插件已做，别自己拼）。
10. 判成功别信 `oneBuild`：`xx-verify --static` + `grep -c "undefined reference"` 兜底。
11. 不硬编码 `TARGETPATH`（`--prefix` 派生路径编进二进制）。

#### 1.9、工作量与阶段

| 阶段 | 内容 | 估量 |
|---|---|---|
| S1 | libfm：`fm-uca.c`（model/match/parse_argv/save，~900 行）+ `fm-uca-ui.c`（chooser+editor+自写 icon 选择器，~1150 行） | 大 |
| S2 | libfm 注入：file-menu placeholder + 构建调用；folder-view placeholder + `on_menu` 每弹重建；places-view 书签 `ph1` 注入 | 中 |
| S3 | pcmanfm：菜单项 + FileMenu 动态重建 | 中 |
| S4 | i18n `po-uca/pcmanfm-uca.po` + build.sh 装 mo + 默认 `uca.xml`（含示例） | 小 |
| S5 | 验证矩阵（见 1.10）+ 截图 | 中 |

#### 1.10、验证矩阵（rootfs-v3-dbg 最新镜像，Xvnc）

入口 × 类型：File 菜单 / 文件右键 / 文件夹右键 / 空白区右键 / 桌面空白 / 侧栏书签 × 文件/目录/多选/无选择；配置：增（默认 Text Files 勾选）、改、删（确认框）、上移下移、Esc 关闭、双击编辑；语义：pattern 过滤、`%f/%F/%n` 实际传参、cwd 正确（文件=dirname，目录=自身）、执行后目录自动刷新、非本地路径不出现；四项通用校验：图标（自定义 icon name 显示）、主题（Greybird 控件）、中文（「出现条件」「自定义动作」）、输入法。

#### 1.11、待拍板 → 拍板结果（2026-12-18 09:39）

| # | 待定项 | 拍板 |
|---|---|---|
| 1 | 桌面空白右键是否显示 UCA | **是** |
| 2 | Icon 选择器：链 libexo-1.a / 自写 | **自写** |
| 3 | 出厂 `uca.xml` 是否带示例条目 | **带示例** |
| 4 | 侧栏书签右键是否做 | **也做**（插入点见 1.4 #7） |

#### 1.12、默认终端 = st（2026-12-18 09:45）

出厂 `uca.xml` 示例条目的"在终端打开"命令用 **`st`**（`/usr/local/static/suckless/bin/st`，运行时有 `/usr/bin/st` 软链，PATH 可见）：

```xml
<action>
  <icon>utilities-terminal</icon>
  <patterns>*</patterns>
  <name>Open Terminal Here</name>
  <command>st</command>
  <description>Open a terminal in the current folder</description>
  <directories/>
</action>
```

（出厂文件是**静态 XML**，直接用 `<name>`/`<description>`，不走 intltool 的 `_name` 前缀——后者是 `uca.xml.in` 模板才用的。）

依据：插件对**文件夹动作**会把子进程 cwd 设成该目录本身（见 1.2），`st` 不带参数即继承 cwd，无需 `-e`/`--working-directory`（`st` 也没有后者）。多选/文件动作不带 `%F` 类占位符，因此该示例天然只在单目录选中时出现。

据此定稿：**零新增第三方静态依赖**（不链 libexo；locale 匹配优先自写 compat），全部入口共 6 处（File 菜单、Edit 菜单配置入口、文件/文件夹右键、空白区右键、桌面空白、侧栏书签），i18n 走独立域 `pcmanfm-uca.po` 与 `pcmanfm.mo` 同目录并存。

---


#### 1.13、复核订正（2026-12-18 10:40）——出入点 5 处 + 更优方案（零 libfm 改动）

逐条对照 libfm 1.4.1 / pcmanfm 1.4.0 / Thunar 1.6.18 / GTK 2.24 头文件复核，订正如下：

| # | 原处 | 原说法 | 复核结果（含依据） |
|---|---|---|---|
| 1 | 1.2 | 入口"5 处"，第 5 条"文件夹右键走 get_folder_actions" | **错**。Thunar 只有 **3 个菜单注入点 + 1 个配置入口**：`thunar-window.c:3500`（File 菜单）、`thunar-window.c:1968`（Edit 菜单配置项）、`thunar-standard-view.c:1998`（`merge_custom_actions`：有选中 → `/file-context-menu` + `get_file_actions`；无选中/空白区 → `/folder-context-menu` + `get_folder_actions(当前目录)`）。**文件夹图标右键属于"有选中"，走 get_file_actions（按 directories 类型位匹配）**；`get_folder_actions` 只用于**空白区**（把当前目录伪单文件并打 folder quark）。 |
| 2 | 1.4 #3 | "不塞进 ph3（已被 archiver Extract、gtk-menu-actions 模块占用）" | **错**。archiver 的 Extract/ExtractTo/Compress 走 `SendToCategory`（`fm-file-menu.c:470-483`），**不是 ph3**；`fm-folder-view.c:1338` 查 `/popup/ph3/Extract` 是遗留死代码（该 action 实际不在 ph3）。ph3 的唯一写入者是 libfm 模块 `gtk-menu-actions.c:171`（仅 `menu://applications` 视图），而**本仓静态构建清空 `pkglib_LTLIBRARIES=`，libfm 模块未编/未装**（运行时 `/usr/local/static/pcmanfm` 无任何 `.so`、pcmanfm 二进制 strings 无 `menu-actions/vfs-search` 0 命中）→ **ph3 在现构建中空闲**。同理 `CustomCommonOps` 在现构建未被 gtk-menu-actions 占用，但被 pcmanfm 桌面 `deskPref`（`desktop-ui.c:28-31`）占用。 |
| 3 | 1.5 ② | "空白区不行（update_popup 只在 fm_folder_view_add_popup 时调一次，切目录不刷新）" | **不成立**。`tab-page.c:695` 在每次文件夹加载完成（`on_folder_finish_loading`，含 chdir/reload）emit `loaded` → `main-win.c:2166 on_tab_page_loaded` → `main-win.c:2172 fm_folder_view_add_popup(folder_view, win, NULL)` —— **每次目录加载都会重调 add_popup 重建 folder 菜单**；只是 pcmanfm 这里传的 updater 是 `NULL`。给它换成 pcmanfm 自己的 updater，即可在重建时按当前目录往 `CustomFolderOps` 注入 UCA（`update_popup` 对 folder 菜单的调用形参 `files=NULL`，`fm_folder_view_add_popup:1565-1566`）。 |
| 4 | 1.6 | "`gdk_spawn_on_screen_with_pipes` 签名含 startup_notify 与 working_directory" | **半错**。`gdkspawn.h:44-55` 签名：`screen, working_directory, argv, envp, flags, child_setup, user_data, child_pid, stdin, stdout, stderr, error` —— **有 working_directory，没有 startup_notify 参数**（那是 `xfce_spawn_on_screen_with_child_watch` 的）。要支持「Use Startup Notification」需另走 `GdkAppLaunchContext`（`gdk_app_launch_context_new + set_screen/set_timestamp`，`g_app_launch_context_get_startup_notify_id` 可生成 `DESKTOP_STARTUP_ID`）或该选项仅存 `uca.xml` 运行时不强制生效。 |
| 5 | 1.3 A1 / 1.2 | "Help 按钮 有（跳源程序文档）" | **未核实/不实**。1.6.18 的 `thunar-uca-chooser.c` response 只处理 `CLOSE`（L380-395），Help 按钮（L110）**没接任何处理**=空按钮。照搬时直接去掉即可（理由修正）。 |

其余复核通过：chooser（500x350/标题 Custom Actions/无表头 treeview：gicon+`<b>名</b>\n描述` markup/5 个 stock 图标按钮/Close/Esc/双击行编辑/删除确认框）；editor 确为 **2 tab**（Basic + Appearance Conditions）、不可缩放、参数表 6 项 `%f %F %d %D %n %N`（`%u %U %%` 解析支持但表未列）；1.2 机制（multiple_selection 由 `%F/%D/%N/%U` 推导、types_from_mime_type 白名单、非本地路径 return NULL、全选匹配、xml:lang、`/bin/sh -c`+`g_shell_quote`、cwd=dirname/目录自身、`uca-action-<unique-id>`、立即写盘）；1.7 i18n 数字（61 语言全覆盖，52 条/语言 = C 源 50 + 示例 2，50 语言全译，多域并存：`br-verify` 实测 `share/locale/zh_CN/LC_MESSAGES/` 下 `libfm.mo` + `pcmanfm.mo` 已在）；1.12 st 用法（`st` 无 `--working-directory`/`-d`，`[[-e] command]`，继承 cwd）。

**补充订正（1.7 体量）**：抽出的 po-uca 实测 **61 文件共 948KB**（含源位置注释；`msgcat --no-location` 后 **720KB**），不是"约 40KB"量级；提交仓库前建议先 `msgcat --no-location` 瘦身或按需只留用到的语言。

**更优方案：UCA 整体落 pcmanfm、零 libfm 改动（替代 1.5 的 ① 改 libfm-gtk）**

注入全部走 pcmanfm 已有的 `update_popup` 回调 + **libfm 现成占位符**（无需在 `fm-file-menu.c`/`fm-folder-view.c` 加新 placeholder）：

| 入口 | 注入点（全部 pcmanfm 侧） | 用到的 libfm 占位符 |
|---|---|---|
| 文件/文件夹图标右键 | `tab-page.c:826 update_files_popup`（FmFileMenu 构建时由 `_make_file_menu` 调用，带 ui/act_grp/files）——UCA 段需放在其"非目录即 return"之前 | `ph3`（`base_menu_xml`，Rename 之后 / Prop 之前，与 Thunar 同位置；现构建空闲） |
| 空白区右键（主窗） | `main-win.c:2172 / :2347` 的 `fm_folder_view_add_popup(..., NULL)` → 传 pcmanfm 新回调；每次 loaded 重建，天然随 chdir 刷新 | `CustomFolderOps`（`folder_popup_xml`，Rename 之后 / CustomCommonOps 之前；现构建空闲） |
| 桌面图标右键 | `desktop.c` `fm_desktop_update_item_popup`（经 `_get_custom_menu_callbacks` 由 `_make_file_menu` 调用） | `ph3` |
| 桌面空白 | `desktop.c:4666` 已有 `fm_desktop_update_popup` 回调（`files=NULL`） | `CustomFolderOps`（`CustomCommonOps` 被 DeskPref 占） |
| 侧栏书签 / 目录树 | `tab-page.c:865 _update_sidepane_popup`（经 `fm-side-pane.c:316 on_item_popup` 每项弹菜单调用；places 菜单与 dir-tree 的 FmFileMenu 都有 `ph1`） | `ph1`（与 NewTab/NewWin/Term 同组） |
| 顶部 File 菜单 / Edit 菜单配置项 | `main-win-ui.c` 加占位符/菜单项 + `main-win.c` 动态重建（同 Thunar 的 `thunar_window_update_custom_actions`） | 自有 UI（不涉 libfm） |

优点：① 不动共享库 libfm（6 个补丁不变，不影响 lxde 其它消费者）；② 少一份 libfm 补丁、就地审阅；③ 与 Thunar 位置语义一致。注意点：`ph3`/`CustomFolderOps` 属"全局占位符"，日后若启用 libfm 模块需避免混排；空白区菜单在改完 uca.xml 后需重调 `fm_folder_view_add_popup`（或等下次目录 load）刷新；`update_files_popup` 的早退（非目录 return）要绕开。

**执行刷新简化**：libfm `FmFolder` 自带 `fm_monitor_directory`（`fm-folder.c:1176`，GFileMonitor）+ `on_folder_changed` → `queue_update/fm_folder_reload`，外部命令改目录内容后视图**自动刷新**；Thunar 的 child watch 只用于强制 emit 监控事件，此处可省略（若保留仅作兜底）。


---

### 2、实现步骤概要、验证总结与掉坑注意项（2026-12-18 12:34）

#### 2.1、实现步骤概要（2026-12-18 12:34）

落仓内容（5 个 commit，已推 `feat/ai-260925`）：

| 文件 | commit | 内容 |
|---|---|---|
| `compile/src/v-pcmanfm/pcmanfm-uca.patch` | `128ed273` | 13 文件 2286+ 行：新增 `src/uca.h`、`uca-model.c`、`uca-menu.c`、`uca-chooser.c`、`uca-editor.c`、`uca-icon-chooser.c`；修改 `src/Makefile.am`、`main-win.h`、`main-win-ui.c`、`main-win.c`、`tab-page.c`、`desktop.c`、`pcmanfm.c`。**零 libfm 改动** |
| `compile/src/v-pcmanfm/default-uca.xml` | `0b5b5c75` | 出厂默认 `uca.xml` 示例：`Open Terminal Here`（`cd %f && exec st`，`<directories/>`） |
| `compile/src/v-pcmanfm/po-uca/`（61 文件） | `cf01785e` | 独立 gettext 域 `pcmanfm-uca` 的 61 语言 po（只含自定义动作条目，62 msgid/语言，已去注释/源路径，无外部程序字样） |
| `compile/src/v-pcmanfm/build.sh` | `d26b5b6b` | 接入：apply uca 补丁、装默认 `share/pcmanfm/uca.xml`、po-uca 逐语言 `msgfmt` 成 `pcmanfm-uca.mo`；LIBS 按环境有无静态 libexif 条件补 `-lexif` |
| `docs/img/tmp/pcmanfm-uca2/`（8 张） | `b7942239` | 配置主界面、条目编辑 Basic/Appearance Conditions 两 tab、File/Edit 菜单入口、空白区/文件夹/文件右键菜单截图 |

实现要点：

- **模型与语义**（`uca-model.c`）：GMarkup 直吃带 `<!DOCTYPE>` 的 `uca.xml`；读优先级 5 级：`~/.config/pcmanfm/uca.xml` → `~/.config/Thunar/uca.xml` → `/etc/xdg/pcmanfm/uca.xml` → `/etc/xdg/Thunar/uca.xml` → `$TARGETPATH/share/pcmanfm/uca.xml`；写只写 `$XDG_CONFIG_HOME/pcmanfm/uca.xml`（临时文件 + 原子 rename）；`xml:lang` 择优；类型位（directory/audio/image/other/text/video）+ glob（分号分隔、全选匹配）+ `multiple_selection`（由 `%F/%D/%N/%U` 推导）；执行 `/bin/sh -c` + `g_shell_quote`，占位符 `%f %F %u %U %d %D %n %N %%`，`g_spawn_async` working dir = 首个文件 dirname（文件夹动作 = 目录本身）；失败弹框。
- **菜单注入**（`uca-menu.c` + 7 个既有文件改点）：

| 入口 | pcmanfm 改点 / 注入方式 | 占位符 |
|---|---|---|
| 文件 / 文件夹图标右键 | `tab-page.c` `update_files_popup`（`all_native` 早退之前）调 `uca_menu_add_file_items` | `ph3` |
| 主窗空白区右键 | `main-win.c` `fm_folder_view_add_popup(..., uca_folder_popup_update)`（`on_tab_page_loaded` / `on_notebook_page_added`） | `CustomFolderOps` |
| 桌面图标右键 | `desktop.c` `fm_desktop_update_item_popup` 后调 `uca_menu_add_file_items` | `ph3` |
| 桌面空白右键 | `desktop.c` `fm_desktop_update_popup` 后调 `uca_folder_popup_update` | `CustomFolderOps` |
| 侧栏书签右键 | `tab-page.c` `_update_sidepane_popup` 后调 `uca_menu_add_sidepane_items` | `ph1` |
| 顶部 File 菜单 | `main-win-ui.c` 加 `<placeholder name='UcaCategory'/>`；`main-win.c` 动态 `uca_mainwin_update_menu`（独立 action group + merge_id，选中为空时回退当前目录） | 自有 UI |
| Edit 菜单配置入口 | `main-win-ui.c` 加 `UcaConfigure`；`main-win.c` `on_uca_configure` 弹 chooser 并刷新菜单/空白区 | 自有 UI |

- **UI**（`uca-chooser.c` / `uca-editor.c` / `uca-icon-chooser.c`）：chooser 500x350、info 横幅、无表头 treeview（gicon + `<b>名</b>\n描述`）、右侧 Add/Edit/Delete/Up/Down + Close、Esc/双击/删除确认；editor 为 2 tab（Basic + Appearance Conditions）、不可缩放、参数表 6 项、命令 Browse、图标按钮 + 自写 Icon 选择器（图标网格 + 名称/文件输入 + Browse）；Create Action 新建时默认勾 Text Files。
- **i18n**：`uca_init()` 里 `bindtextdomain(UCA_DOMAIN, PACKAGE_LOCALE_DIR)`，代码统一 `U_(s)` = `dgettext(UCA_DOMAIN, s)`；`PACKAGE_LOCALE_DIR` 来自 Makefile `--localedir=$TARGETPATH/share/locale`；`pcmanfm-uca.mo` 与 `pcmanfm.mo`/`libfm.mo` 同 `LC_MESSAGES/` 目录并存。

#### 2.2、验证总结（2026-12-18 12:34）

构建验证（2026-12-18 12:17，干净 `alpine-builder-gtk224-3` 容器）：

| 项 | 结果 |
|---|---|
| 构建命令 | `bash /src/v-pcmanfm/build.sh b_deps`（libfm 1.4.1）+ `CONSOLE_LOG=no TARGETPATH=/usr/local/static/pcmanfm bash /src/v-pcmanfm/build.sh pcmanfm` → rc=0，历时 24 秒 |
| 静态产物 | `/usr/local/static/pcmanfm/bin/pcmanfm` 14,349,704 字节；`file` = statically linked, stripped；`xx-verify --static` 通过；日志 `undefined reference` 计数 0 |
| 安装内容 | `share/pcmanfm/uca.xml`（329B）；`share/locale/<61 语言>/LC_MESSAGES/pcmanfm-uca.mo`（61 个 po 逐个 msgfmt：ok=61 bad=0）；源码树生成 `pcmanfm-uca-{model,menu,chooser,editor,icon-chooser}.o` |
| 中文 mo | `msgunfmt pcmanfm-uca.mo` 核对 zh_CN：`Custom Actions`→「自定义动作」、`Appearance Conditions`→「出现条件」、`Configure c_ustom actions...`→「配置自定义动作(_U)...」 |

运行验证（2026-12-18 12:13-12:22，`rootfs-v3-dbg` 容器 + Xvnc `:13`，产物部署到容器 `/usr/local/static/pcmanfm`）：

| 项 | 结果 |
|---|---|
| 默认配置加载 | 未创建用户 uca.xml 时读到 `/usr/local/static/pcmanfm/share/pcmanfm/uca.xml`（Open Terminal Here） |
| 顶部 File 菜单 | Create New 之后、Folder Properties 之前出现 `Open Terminal Here` |
| Edit 配置入口 | Invert Selection 之后、Preferences 之前出现 `Configure custom actions...` |
| zh_CN 中文 | chooser 窗口标题显示「自定义动作」，菜单/状态栏为中文 → 独立域 `pcmanfm-uca.mo` 生效 |
| chooser / editor | 主配置为 500x350、2 条目；双击/Edit 打开 2 tab 编辑框（Basic / Appearance Conditions）；参数表、默认勾选、Browse 均正常 |
| 右键菜单 | 文件项出现 `Test Action`（text-files 匹配，Rename 之后）；文件夹项/空白区出现 `Open Terminal Here`；侧栏 Home 书签右键出现 `Open Terminal Here` |
| 新建并写盘 | 新建 Test Action（echo hello + text-files）→ 落 `$XDG_CONFIG_HOME/pcmanfm/uca.xml`（含 `<text-files/>`、unique-id） |
| 执行 | 触发 Open Terminal Here 成功拉起 `st` 进程（工作目录按目录动作规则传入） |
| Icon 选择器 | 点 editor 图标按钮弹出「Select an Icon」：图标网格 + `Icon name or file:` 输入 + Browse；Esc 关闭 |
| 删除确认 / Esc | Delete 弹出确认框（含 action 名与永久删除提示）；Esc 可关闭 icon chooser、editor、chooser |
| 截图 | `docs/img/tmp/pcmanfm-uca2/` 8 张（01 chooser / 02 editor Basic / 03 editor Conditions / 04 File 菜单 / 05 Edit 菜单 / 06 空白区 / 07 文件夹 / 08 文件项） |

未覆盖（留待用户镜像验收）：桌面空白/桌面图标右键（`desktop.c` 注入已编入，本轮未在 `pcmanfm --desktop` 会话实测）；多选时 `%F/%D/%N/%U` 展开、修改 Appearance 类型后的实时菜单刷新、文件夹动作 cwd 的进程级直接核对。

#### 2.3、掉坑注意项（2026-12-18 12:34）

1. **libexif 环境差异（本轮回滚一次）**：干净 `alpine-builder-gtk224-3` 镜像**没有 libexif** → libfm configure 不启 EXIF → pcmanfm 链接**不需要** `-lexif`（本轮第一次给 build.sh 加了 `-lexif` 反而 configure 报 `cannot find -lexif`）；而旧容器（如跑过 v-xfce4 `b_deps` 的 builder-thunar2）留下 `/usr/local/lib/libexif.a` 时 libfm 会启用 EXIF，链缺 `-lexif` 报 `exif_* undefined`。`apk add libexif-dev` 只有 `.so` 没有 `.a`，不能静态链。现 build.sh 用 `EXIF_OPT` 条件检测（存在 `${XX_SYSROOT:-}/usr/local/lib/libexif.a` 或 `/usr/lib/libexif.a` 才加 `-lexif`），两种环境均可过。
2. **补丁 apply 顺序不能换**：`pcmanfm-uca.patch` 是在 `pcmanfm-staticfix.patch` + `pcmanfm-localedir.patch` 之后的工作树生成的，build.sh 顺序固定为 staticfix → localedir → uca；`Makefile.am` 改动由 `./autogen.sh` 重新生成 `Makefile.in`（编译对象名带前缀 `pcmanfm-uca-*.o`）。
3. **Dockerfile 当前 base 是 `alpine-builder-gtk224-3`**（AGENTS.md 里仍写 `gtk224-2`），本地构建验证要以 `-3` 为基准。
4. **容器内 `/src` 软链**：镜像烘焙的 `/src` 是旧真实目录，需 `rm -rf /src && ln -s /_ext/home/headless/xm-zs01/docker-x11base/compile/src /src`；注意是 `/_ext` 不是 `/ext`（写错时 `ls /src/` 报 No such file）。
5. **i18n 抽取**：按 `#: ../plugins/thunar-uca/` 源路径过滤（含 `uca.xml.in.h` 两条示例），去掉 `#:`/注释行后每语言实测 **62 条 msgid**（不是 52；含 provider/chooser 重叠条目），61 文件共 704K；po header 带 `#, fuzzy` 不影响 `msgfmt`（61/61 通过）；域必须与 `dgettext` 一致（`pcmanfm-uca`），mo 与 `pcmanfm.mo`/`libfm.mo` 同目录并存。
6. **默认 uca.xml 安装路径**：`PACKAGE_DATA_DIR` 宏 = `$(datadir)/pcmanfm`，默认文件必须装到 `$TARGETPATH/share/pcmanfm/uca.xml`；代码读 5 级候选、写只写 `~/.config/pcmanfm/uca.xml`（原子 rename，不覆盖其它程序）。
7. **菜单占位符与刷新**：`ph3` 现构建空闲（libfm `pkglib_LTLIBRARIES=` 清空、模块未编），`CustomCommonOps` 被桌面 DeskPref 占用 → 桌面空白必须用 `CustomFolderOps`；`update_files_popup` 的 UCA 注入必须放在 `all_native`/非目录早退之前；空白区回调依赖每次 `loaded` 重建（传 `uca_folder_popup_update`）；改完 `uca.xml` 后需重新 `fm_folder_view_add_popup` 刷新（`on_uca_configure` 已做）。
8. **GTK2/C99 细节**：`uca.h` 统一 include `<gdk/gdkkeysyms.h>`、`<glib/gi18n.h>`（否则 `dgettext`/`GDK_Escape` 编译失败）；action 名必须唯一（`UcaAction_%u`）；主窗 File 菜单动态项用独立 `GtkActionGroup` + `merge_id`，先清旧再插 `/menubar/FileMenu/UcaCategory`；图标用 `gtk_action_set_gicon`；`gdk_spawn_on_screen_with_pipes` 没有 startup_notify 参数（Startup Notification 勾选只存 `uca.xml`）。
9. **容器/工具操作**：`docker cp` 本机不可用（走 `/_ext/tmp` 共享中转）；容器写 `/_ext/tmp` 后宿主读取前需 `sleep`（tar 曾遇短读）；验证容器一律 `--memory=512m --memory-swap=512m`；Xvnc 用空闲 display（本轮 `:13`，`:10` 已被其它容器占用）；杀 pcmanfm 用 `kill -9 $(pidof pcmanfm)`；截屏/点击走 hdmi 容器 `DISPLAY=127.0.0.1:<disp>`，OCR 用宿主 tesseract。


---

### 3、pcmanfm 体积对比与 uca 增量分析（2026-12-18 15:24）

结论：**这 47.4M 不是因为没有 strip，也不是 uca 导致的**。该目录大小主要由 3 个静态 GTK2 二进制组成，且 uca 之前的 hkccr 最新镜像也是这个量级（甚至更大一点）。

#### 3.1、当前 uca 构建（干净 `alpine-builder-gtk224-3` 同 Dockerfile stage 复现）

| 项 | 大小 | 说明 |
|---|---|---|
| 整目录 | `du -sh` 46.2M；文件字节合计 47,166,167 B（44.98 MiB / 47.17 MB） | 与 CI 47.4M 同档（du 块开销/CI base 库细微差异） |
| `bin/` | 40.4M | 三个静态二进制占目录 ~86% |
| `bin/pcmanfm` | 14,349,704 B（13.68 MiB） | `file` = `statically linked, stripped` |
| `bin/libfm-pref-apps` | 13,974,664 B（13.33 MiB） | `file` = `statically linked, stripped` |
| `bin/lxshortcut` | 13,974,856 B（13.33 MiB） | `file` = `statically linked, stripped` |
| `share/` | ~4.1M | locale 175 文件；其中 `pcmanfm-uca.mo` 61 个共 **507,779 B**；`uca.xml` 329B |
| `lib/` + `include/` + `etc/` | ~1.7M | libfm.a / libfm-gtk.a / 头文件等 |

三个 bin 都是 `-static -Wl,--strip-all` 编出（pcmanfm 的 `make LDFLAGS="-static -Wl,--strip-all"`、libfm_tools 的 `${CC} -static -Wl,--strip-all`），`file` 均显示 `stripped`，**不存在未 strip**。14M 是静态 GTK2 栈的基线（此前审计过，一个几十行的 GTK2 程序静态链也有 ~12.8M）。

#### 3.2、对比 hkccr `alpine-compile-3` 最新镜像（manifest 时间 2026-12-16 22:10 本地时间，uca 新改动之前）

从镜像 layer 里直接列出 `/rootfs/usr/local/static/pcmanfm`（362 项）：

| 项 | hkccr 旧镜像（12-16） | 当前 uca 构建（12-18） |
|---|---|---|
| 文件字节合计 | **48,676,026 B（46.42 MiB / 48.68 MB）** | 47,166,167 B（44.98 MiB） |
| `bin/pcmanfm` | 14,973,448 B | 14,349,704 B（反而小 623,744 B） |
| `bin/libfm-pref-apps` | 14,663,912 B | 13,974,664 B |
| `bin/lxshortcut` | 14,664,136 B | 13,974,856 B |
| `pcmanfm-uca.mo` | **0 个**（无独立 uca 域） | 61 个（507,779 B） |
| `share/pcmanfm/uca.xml` | 有（旧版 367 B） | 有（新版 329 B） |

即：**uca 之前 hkccr 最新镜像的 pcmanfm 目录本身就约 48.7MB 文件字节（47M 量级）**，和现在 CI 的 47.4M 基本持平。当前构建甚至比它小约 1.5MB（旧镜像静态二进制是在更早 base/库状态下编的，体积略大）。

#### 3.3、uca 本身实际增量

- `bin/pcmanfm` 对比旧版（Dec 2 镜像 14,333,320 B）仅 **+16,384 B**
- `share/locale/<61 lang>/LC_MESSAGES/pcmanfm-uca.mo` 共 **507,779 B**
- `share/pcmanfm/uca.xml` **329 B**
- 合计约 **0.5MB（~1%）**，远不是 10MB 级增长。

#### 3.4、为什么和 Dec 2 老镜像（37.2M）差约 10M

Dec 2 的 `alpine-compile-3`（阿里云镜像同 tag，较早）：
- `bin/` 只有 pcmanfm 14,333,320 B（没有 libfm-pref-apps / lxshortcut）
- 有 `libexec/menu-cache/` **18.0M**（`menu-cached` 15.1M + `menu-cache-gen` 3.3M）

之后仓库在 **12-06 新增 libfm_tools**（编译 `libfm-pref-apps` + `lxshortcut` 两个静态 GTK2 程序，各 ~14MB，共 +28MB），**12-08 关闭 menu-cache**（menu-cache 两个 libexec 二进制消失，−18MB），净增约 +9~10M。这是 37M → 47M 的真实原因，与 uca 无关；hkccr 12-16 镜像已含这三个 bin，也印证了这点。

另外 rootfs 的 `clear.sh` 后续会对 `/usr/local/static/*/bin/*` 做 `upx -7`，三个二进制最终各约 5M 级，落盘镜像体积会明显小于构建目录的 47M。

如果需要，我可以进一步核对 CI 日志里 3 个 bin 的 `file` 输出，或把 `libfm-pref-apps`/`lxshortcut` 的取舍（是否必须随 rootfs 打包）再评估。当前测试容器 `pcm-size`、`br-clean-test` 及拉下来的 `alpine-compile-3` 镜像仍在本机，需要清理可直接删除。


---

### 4、uca 二次改造问答明细+实现（问答原文）（2026-12-18 22:50）

#### 4.1、用户提问原文（2026-12-18 22:50）

pcmanfm uca二次改造的效果，ci编译后我看了大体都挺ok的。
1.条目项配置 图标哪里，自实现后 图标的宽度啊，当前是铺满整行的，它原来的版本不是的:宽度应该是按照实际图片的宽度来的。
2.有另外一个问题，两边点击图标按钮之后，跳出那个图标的筛选框要很长的时间大概要20多30秒。这块分析一下加载这么慢的原因，两边都该怎么样的优化 是不是同样的问题？
3.他原有那套实现就是会依赖那个库是吧？他原来实现 点图标跳出来的那个筛选框倒是挺漂亮的，有类别的选择。看一下这个框框是不是也移了那个库呢？图标的选择框能不能抄过来？

#### 4.2、答复全文（2026-12-18 22:50）

已按三点处理并推送（`feat/ai-260925`）：

**1. 编辑框「图标」按钮铺满整行 → 改为按图片实际宽度**
- 根因：`uca-editor.c` 里 alignment 用 `g_object_new(GTK_TYPE_ALIGNMENT, "xalign", 0.0f, NULL)`，`xscale/yscale` 仍为默认 `1.0`，子按钮被拉满表格单元格。
- 修复：改回原版 Thunar 的写法 `gtk_alignment_new(0.0f, 0.5f, 0.0f, 0.0f)`（xscale=0/yscale=0，左对齐、按内容自然大小）。实测 48px 图标按钮宽度收成约 56px（不再铺满整行）。

**2. 图标选择框 20~30 秒才弹出 → 根因与优化**
- 根因：旧 `uca-icon-chooser.c` 的 `uca_icon_fill_store()` 在弹框前对 `gtk_icon_theme_list_icons(theme, NULL)` 返回的**全部**主题图标逐个 `gtk_icon_theme_load_icon(theme, name, 24, 0, NULL)` 同步渲染 pixbuf（主题数千个 SVG，每个都走 librsvg），把整个加载塞在 `gtk_dialog_run` 之前，所以点按钮后界面冻结 20~30s。
- 「两边」问题相同：Create Action / Edit Action 的图标按钮都走同一个 `uca_icon_chooser_run()`，同一处预加载，修一处两边都好。
- 优化（已落 `pcmanfm-uca.patch` commit `2e82a490`）：
  - 模型只存 `icon-name + context`（不再存 pixbuf）；填充时只调用 `gtk_icon_theme_list_icons`（按 context 分类），不加载图片；
  - 图标渲染改用 `GtkCellRendererPixbuf` + `gtk_cell_renderer_set_fixed_size(48+8)` + `gtk_cell_layout_set_cell_data_func`，**只对当前可见单元格**按需 `gtk_icon_theme_load_icon(48)` 并放进 `pix_cache` 缓存；布局阶段固定 48px 尺寸，不触发加载；
  - 照 exo 加分类下拉（Actions/Animations/Applications/Categories/Devices/Emblems/Emotes/International/MimeTypes/Places/Status/Uncategorized + All Icons）和搜索过滤（Unicode normalize+casefold，清空按钮）；
  - 底部保留 `Icon name or file:` 输入 + `Browse...` 文件选择。
- 实测（`rootfs-v3-dbg` + Xvnc `:10`）：点图标按钮到选图框弹出 **<1s**（旧为 20~30s），图标正常显示，日志除启动两条目录 warning 外无 GObject/Atk CRITICAL。

**3. 原版选择框是否依赖库 / 能否抄**
- 是：Thunar 原版 `thunar-uca-editor.c:610` 调用 `exo_icon_chooser_dialog_new()` / `set_icon` / `get_icon`，这个带类别下拉的漂亮选择框是 **libexo 的 `ExoIconChooserDialog`**（由 `exo-icon-chooser-dialog.c` + `exo-icon-chooser-model.c` + `exo-icon-view.c` + `exo-cell-renderer-icon.c` 组成）；它本身也是「模型只存 icon name/context + 渲染可见项时才加载图标」的思路，不会预加载全部。
- 本项目仍保持**零新增 libexo 依赖**：按 exo 的布局/交互在 `uca-icon-chooser.c` 内自实现（分类下拉 + 搜索 + 48px 网格 + 文件名输入/Browse），并用 `exo-cell-renderer-icon` 的懒加载思路解决卡顿。
- 顺带补齐翻译（commit `0862e742`）：从 exo po 合并 15 条分类/搜索标签到 `po-uca`（57 语言共 802 条，zh_CN 含「动作图标」、「所有图标」、「从此选择图标(_I)：」等），61 语言 `msgfmt` 全部通过。

验证：干净容器 `pcm-size` 重跑 `build.sh pcmanfm` rc=0（21 秒）；临时验证容器 `uca-vfy` 仍保留，需要清理可 `docker rm -f uca-vfy pcm-size br-clean-test`。

#### 4.3、libexo 归属问答（2026-12-18 22:50）

##### 4.3.1、用户提问原文

libexo是xfce的组件库吗 还是三方库?

##### 4.3.2、答复

**是 Xfce 的官方组件库，不是与 Xfce 无关的第三方库。** 依据（exo 0.10.6 源码）：

- 官方项目/发布位置：Xfce 官方站点 `archive.xfce.org/src/xfce/exo/`（与 thunar 同属 Xfce 的 xfce 组件发布目录）。
- README 原文：“This is libexo, an extension library to Xfce, developed by os-cillation. While Xfce comes with quite a few libraries that are targeted at desktop development, libexo is targeted at application development.” —— 定位是 **Xfce 的应用开发扩展库**。
- 依赖：`configure.ac:173-176` 要求 `gtk+-2.0 >= 2.24.0`、`libxfce4util-1.0 >= 4.10.0`、`libxfce4ui-1 >= 4.10.0`，即 0.10.6（GTK2 版）本身就是 Xfce 库栈的一部分；本项目 `v-xfce4` 也把 `exo-0.10.6` 作为 xfce 库栈组件静态编过（libexo-1.a）。

不过对 pcmanfm uca 来说：链 libexo 属于**引入 Xfce 依赖栈**（exo 还会推 libxfce4util/libxfce4ui 等），所以此前定的是零新增 libexo 依赖、在 `uca-icon-chooser.c` 自实现等价 UI；功能上可以参考/移植 exo 的 `ExoIconChooserDialog` 布局与 `ExoCellRendererIcon` 懒加载思路（本次已完成移植/自实现），但不把 libexo 链进 pcmanfm。


---

### 5、exo 图标选择框整套移植方案问答（问答原文）（2026-12-18 23:55）

#### 5.1、用户提问原文（2026-12-18 23:55）

不过对 pcmanfm uca 而言，链接 libexo 就等于引入 Xfce 依赖栈（exo 还会依赖
libxfce4util、libxfce4ui），所以继续保持零新增 libexo 依赖，已在
uca-icon-chooser.c 中自行实现等价的分类、搜索、懒加载选择框。

这里的答复精准 没毛病。但是现有自行实现的效果方面是差一些的，显示效果方面。
深度查看他这个库的代码实现。原封不动照搬整套界面效果/处理逻辑，同时又免除xfce依赖串不？ 给到实现方案 以及评估代码量。只回复不开工

#### 5.2、答复全文（2026-12-18 23:55）

##### 5.2.1、结论

**可以做到“原封不动照搬 exo 图标选择框整套 UI/处理逻辑”，同时不引入 Xfce 依赖串**。可行且改动边界清晰——整个端口里只有 `exo-thumbnail.c` 有 3 处 `libxfce4util` 调用，`libxfce4ui` 在所需文件里 0 引用；其余都是 exo 自身代码 + GTK2/GDK/GIO/GLib/ATK。下面只给方案与代码量评估，不开工。

##### 5.2.2、为什么当前自实现显示效果差（对比 exo 原版）

| 模块 | exo 原版（0.10.6） | 我们当前自实现（uca-icon-chooser.c） |
|---|---|---|
| 对话框主体 | `exo-icon-chooser-dialog.c`：780x560；2x2 header table（"Select _icon from:" + 分类 combo，"Search icon:" + 带清除图标的 entry）；combo 含 12 个 context、分隔行 `#`、`All Icons`、`Image Files`；`Image Files` 切换为完整的 `GtkFileChooserWidget` + `ExoThumbnailPreview` 缩略图预览；`Ctrl+W` 关闭；OK/Apply/Accept/Yes 敏感度随选择联动；`set_icon` 自动定位并选中当前图标 | 720x520 简化布局；无 Image Files 页面/缩略图预览；combo 无分隔行与精确默认值；无 response 敏感度细节、无 Ctrl+W、无 style/screen 切换重建 model |
| 图标视图 | `exo-icon-view.c`（8,732 行 GtkIconView 的 fork 版）：完整布局行列算法、弹性/间距/边距、item 绘制与 hit-test、键盘导航、交互式搜索弹窗、拖拽、single-click timeout、a11y（`exo-icon-view-accessible.c` 2,102 行内嵌） | 标准 `GtkIconView`，布局/间距/交互均与 exo 原版不同 |
| 图标渲染 | `exo-cell-renderer-icon.c`：默认 `size=48`；`gtk_icon_theme_get_icon_sizes` 选最合适尺寸；SVG 走 exo 缩略图缓存；选中/预亮时 `exo_gdk_pixbuf_colorize` / `spotlight` 重绘图标；fixed size 布局时不加载图标；insensitive 重绘 | `GtkCellRendererPixbuf` + 固定 48px + 普通 pixbuf；选中只靠 GTK 默认背景，不重绘图标 |
| 文本渲染 | `exo-cell-renderer-ellipsized-text.c`：wrap-width=104、省略号截断、居中/顶部对齐、follow-state 配色 | 标准 `GtkCellRendererText`，换行/截断/对齐效果不同 |
| 数据模型 | `exo-icon-chooser-model.c`：自定义 `GtkTreeModel`，context 分类、symlink 合并去重、icon-theme 变化重载、全部/分类/文件名过滤（normalize+casefold） | `GtkListStore` + `GtkTreeModelFilter`，无 symlink 合并、无 theme 变化刷新 |
| 辅助能力 | `exo-binding.c`、`exo-string.c`、`exo-gtk-extensions.c`、`exo-thumbnail-preview.c`、`exo-thumbnail.c`、`exo-gdk-pixbuf-extensions.c` | 大多没有对应行为 |

结论：要“显示效果 + 处理逻辑原封不动”，等价于把 exo 图标选择框相关的整条组件链搬过来，而不是继续在自写上补丁。

##### 5.2.3、免除 Xfce 依赖串的可行性与改动点

可行。把下面文件 vendor 进 pcmanfm 后，**不需要 libexo、libxfce4util、libxfce4ui**，也不新增任何外部静态库（现有 GTK2 栈外最多补 `-lm`）。

| Xfce 触点 | 实际情况 | 替代方案 | 改动量 |
|---|---|---|---|
| `libxfce4util` | 仅 `exo-thumbnail.c:45` 的 include 与 3 处调用：`xfce_mkdirhier(dirname,0700,error)`（L130）；`xfce_get_homefile(".thumbnails", normal/large, name, NULL)`（L223/L286） | `g_mkdir_with_parents()`（失败填 `GError` 保持语义）；`g_build_filename(g_get_home_dir(), ".thumbnails", "normal"/"large", name, NULL)` | 约 15 行 |
| `libxfce4ui` | 所选的 chooser 子集内 **0 处引用**（仅 exo-autotools 的 `configure.ac` 要求；我们不是跑 exo 的 autotools，而是直接用 xx-clang 编这些 .c） | 无需替代 | 0 |
| `exo-enum-types.h/.c` | 头部 `#include <libxfce4util/libxfce4util.h>`；生成代码里混有 `ExoToolbarsModelFlags`（会牵引 exo-toolbars-model.h） | 改为 `#include <glib-object.h>`，只保留 `ExoIconViewDropPosition` / `ExoIconViewLayoutMode` 两个 enum | 约 30 行 |
| `exo-alias.h` / `exo-aliasdef.c` | 由 `HAVE_GNUC_VISIBILITY` 控制的 IA__ 符号别名机制；静态内链不需要导出符号别名 | 不定义 `HAVE_GNUC_VISIBILITY`（alias 头自动为空），或去掉 `#include <exo/exo-aliasdef.c>`、提供空 shim | 约 0~30 行 |
| `config.h` / `exo-config.h` | exo 文件 `#include <config.h>`；用到的宏主要是 `HAVE_*_H`、`GETTEXT_PACKAGE`、`PACKAGE_LOCALE_DIR`、`EXO_PARAM_*`、`DATADIR` | 复用 pcmanfm `config.h`（`-DHAVE_CONFIG_H` 同现有构建）；提供本地 `exo-config.h`（版本宏 + `EXO_PARAM_*`）；`HAVE_MMINTRIN_H` 仅 x86 定义（`exo-gdk-pixbuf-extensions.c` 的 MMX 分支有标量 fallback，arm64 不受影响）；`GETTEXT_PACKAGE` 对 exo 文件指向 `pcmanfm-uca`；`DATADIR` 打到 `$TARGETPATH/share` | 约 60~100 行 shim/编译宏 |
| i18n | exo 文件有约 74 条 msgid（12 分类标题、搜索/清除/选择标签、GObject 属性说明等）；exo po 覆盖 57 语言 | 按源文件从 `exo-0.10.6/po/*.po` 提取这些 msgid，合入现有 `po-uca/<lang>.po`（现有已合 15 条）；缺翻译语言走英文 fallback，61 文件仍统一 msgfmt | 脚本生成，纯数据 |
| 许可 | 这些文件是 **LGPL-2.1+**（os-cillation/Xfce 版权头） | vendor 文件保留 copyright/许可头，目录放来源说明（静态内链合规按项目既有 v-xfce4 做法处理） | 文档/头注释 |

`exo-private.c` 里的 `_exo_i18n_init()` 只需 `bindtextdomain("pcmanfm-uca", PACKAGE_LOCALE_DIR)`；`exo-gdk-pixbuf-extensions.c` 无需 libxfce；`exo-icon-view-accessible.c` 只依赖 Atk（GTK2 自带）。因此**依赖替代后 xfce 符号为 0**。

##### 5.2.4、需要搬的代码清单与代码量评估

**方案 A：全量原样移植（推荐，真正做到原封不动）**

| 文件 | 行数 | 作用 |
|---|---:|---|
| `exo-icon-chooser-dialog.c` | 780 | 选择框对话框（布局/分类/搜索/Image Files/响应控制） |
| `exo-icon-chooser-model.c` | 753 | 自定义 GtkTreeModel（context/symlink/主题刷新/过滤） |
| `exo-icon-view.c` | 8,732 | fork 版 GtkIconView（布局/绘制/交互/键盘搜索/拖放） |
| `exo-icon-view-accessible.c` | 2,102 | 被 `exo-icon-view.c` 内嵌 include 的 a11y 实现 |
| `exo-cell-renderer-icon.c` | 573 | 48px 图标渲染、选最适尺寸、SVG 缓存、选中/预亮重绘 |
| `exo-cell-renderer-ellipsized-text.c` | 375 | 104px 换行/省略号文本渲染 |
| **核心小计** | **13,315** | |
| `exo-gdk-pixbuf-extensions.c` | 915 | `scale_down`/`colorize`/`spotlight`/`frame` 等图标/缩略图处理 |
| `exo-thumbnail.c` | 299 | 缩略图缓存读写（替换 3 处 xfce_*） |
| `exo-thumbnail-preview.c` | 386 | Image Files 页右侧缩略图预览 |
| `exo-gtk-extensions.c` | 241 | `exo_gtk_file_chooser_add_thumbnail_preview` 等（只用到 2 个函数，可裁剪到 ~100 行） |
| `exo-binding.c` | 599 | dialog 里 `exo_binding_new` 可见性绑定（可原样保留） |
| `exo-string.c` | 441 | `exo_str_is_empty` 等（可原样保留，也可裁到 ~100 行） |
| `exo-private.c` | 82 | `_exo_i18n_init`、`_exo_gtk_widget_send_focus_change` |
| `exo-enum-types.c` | 64 | icon-view 两个枚举（去掉 toolbars 枚举后 ~45 行） |
| `exo-marshal.c` | 331 | ExoIconView 信号 marshal（生成代码） |
| **辅助小计** | **3,358** | |
| 头文件（`exo-*.h` + `exo-config.h`/`exo-utils.h`/`exo-gobject-extensions.h` 等） | ~1,478 | 14~17 个头文件 |
| **合计** | **约 18,150 行**（.c 16,673 + .h 1,478） | |

外加上层接入：
- 删除现有 `uca-icon-chooser.c`（约 460 行）→ 改为 `uca-editor.c` 里照 Thunar 原流程调用（dialog new + `set_icon` + `get_icon` + title `Select an Icon for "%s"` + `gtk_image_new_from_gicon(..., GTK_ICON_SIZE_DIALOG)`），接入胶水约 120~150 行；
- 净增仓库代码约 **17,700 行左右**（主要是 `exo-icon-view.c` 占 8,732 行 + 内嵌 accessible 2,102 行）。

**方案 B：精简移植（不建议，无法“原封不动”）**

只搬 dialog(780)+model(753)+两个 renderer(948)+helpers(~2,500)，用标准 `GtkIconView` 代替 `ExoIconView`：
- 约 **5,500~6,000 行**；
- 能拿到分类、搜索、48px 渲染、选中重绘、Image Files 预览的大部分效果；
- 但布局/间距/键盘搜索/焦点/拖拽/选中态绘制仍是 GTK2 原生 GtkIconView，和原版仍有差异，**不满足“原封不动”**。

**其它代价**

- 静态二进制体积：估 `strip` 后增加约 **200~500KB**（主要是 ExoIconView + helper，未实测）；无新增外部静态库；
- 编译时间：多编译 15 个 .c，CI 增加通常几秒内；
- 链接需求：现有 LIBS 基础上确认 `-lm`（`gdk-pixbuf-extensions` 等可能用 math）。

##### 5.2.5、落地实现方案（推荐方案 A）

1. **新增 `compile/src/v-pcmanfm/exo-port/`**
   - 原样拷贝上述 15 个 `.c` + 17 个 `.h`（保持 exo 0.10.6 版权头/LGPL 声明，附 `README.exo-port` 记来源版本）；
   - 只改 4 类最小点：`exo-thumbnail.c` 的 3 处 `xfce_*`→GLib、`exo-enum-types.c/h` 去 libxfce4util/去 toolbars 枚举、`exo-aliasdef.c`/`exo-alias.h` 空化或禁用 `HAVE_GNUC_VISIBILITY`、`exo-private.c`/config 宏对齐 `pcmanfm-uca` 域；其余代码一行不动（改动最好单独 patch 留痕便于以后升级 exo 对照）。

2. **`pcmanfm-uca.patch` 调整**
   - `Makefile.am` 的 `pcmanfm_SOURCES` 追加 exo 源文件（或子目录前缀 `exo/exo-*.c` + `-I...`）；
   - `uca-icon-chooser.c` 删除或阉成薄 wrapper；`uca-editor.c` 恢复 Thunar 1.6.18 原版 `thunar_uca_editor_icon_clicked / set_icon_name` 流程（含标题带动作名、`GTK_ICON_SIZE_DIALOG` gicon、`Unknown` 兜底），保留已修的图标按钮 alignment `xalign=0, xscale=0, yscale=0`；
   - `uca.h` 去掉旧 `uca_icon_chooser_run` 声明。

3. **`build.sh`**
   - `git apply` 后把 `/src/v-pcmanfm/exo-port/*.c *.h` 拷入 `$SRCROOT/pcmanfm/src/`（或 `src/exo/`）；
   - 确认编译参数：`-DHAVE_CONFIG_H -DEXO_COMPILATION -DEXO_INSIDE_EXO_H`（或让源码内部可见）、`GETTEXT_PACKAGE` 对 exo 文件用 `pcmanfm-uca`、`PACKAGE_LOCALE_DIR=$TARGETPATH/share/locale`；`-lm` 加进 `LIBS0`；
   - x64/arm64 cross 继续走现有 `fm_cross`（`xx-clang` + sysroot）。

4. **i18n**
   - 从 `exo-0.10.6/po/*.po` 按源文件抽取 74 条 msgid 合并进 `po-uca/*.po`（当前已有 15 条，补其余）；zh_CN 等 57 语言沿用 exo 原翻译，缺的走 msgid fallback；61 个 po 全量 `msgfmt` 回归。

5. **验证清单**
   - 干净容器 x64 + arm64 `build.sh b_deps && build.sh pcmanfm`，`xx-verify --static` 通过，`undefined reference=0`；
   - 核验**无 xfce 符号/无新增动态依赖**：`strings/nm` 查 `xfce4util/xfce4ui` 为 0；`file` = statically linked stripped；
   - 与原版 Thunar 截图逐项对比：780x560 布局、combo 分隔行与 12+All Icons+Image Files、48px 图标、选中/预亮 colorize/spotlight、文字 104px 换行省略、Image Files 缩略图预览、搜索清除按钮、Ctrl+W、OK 敏感度、set_icon 选中/切 Image Files；
   - 图标框打开耗时保持 <1s（exo 本身懒渲染 + SVG 缩略图缓存）；
   - zh_CN 分类/标签翻译回归；`docs/img/` 补对比截图。

##### 5.2.6、需要注意的坑（提前列出）

1. `exo-icon-view.c` 体量 8,732 行且是旧 GtkIconView fork，含大量 deprecated GTK2 API；在 GTK 2.24.33 + clang 12 下预计有警告，需确认不是 `-Werror` 编译；`exo-icon-view-accessible.c` 是文本内嵌 include，不能只拷 `.c` 不拷内容。
2. `exo-gdk-pixbuf-extensions.c` 的 MMX 路径要在 `config.h` 控制 `HAVE_MMINTRIN_H`（x86 才有，arm64 自动走标量；不要无条件 include `<mmintrin.h>`）。
3. `exo-thumbnail.c` 的 `~/.thumbnails` 目录在 headless 用户下要可写（它会 `mkdirhier`）；失败会降级但不崩——建议保留原错误路径并用 `TMPDIR/HOME` 验证。
4. `exo-alias.h`/`exo-aliasdef.c` 若泄漏 `IA__exo_*` 符号在静态链下会重复/缺符号；直接禁 `HAVE_GNUC_VISIBILITY` 最省事。
5. `GETTEXT_PACKAGE` 冲突：pcmanfm 自己的 `config.h` 定义 `pcmanfm`，exo 代码 include 同一 `config.h` 时 `gi18n-lib.h` 的 `_()` 会落到 `pcmanfm` 域；必须给 exo 端统一重定向到 `pcmanfm-uca` 域，否则分类标题/提示回退英文。
6. `DATADIR "/pixmaps"` 一行（exo dialog L278）在 STATIC 镜像里可能目录不存在；用 `$TARGETPATH/share` 或 `/usr/share` 并在无目录时验证不报错。
7. 静态内链 LGPL-2.1 代码保留版权/许可说明，并保持可重链接对象的分发合规（沿用项目现有 v-xfce4 的静态内链做法）。

以上仅为方案与评估，未改任何代码/仓库。
