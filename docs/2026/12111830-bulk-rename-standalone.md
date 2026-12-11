# thunar bulk-rename 剥离独立程序——复杂度分析与实现方案（2026-12-11 18:30）

## 目录
- 一、需求与前提
- 二、依赖画像（实测，thunar 1.6.18 源码）
- 三、复杂度评估
- 四、实现方案
- 五、历史与替代品（用户追加问题）
- 六、结论

---

## 一、需求与前提

用户拍板（2026-12-11）：**把 thunar 的 bulk-rename 从 thunar 剥离成独立程序**，要求：

1. **界面完全一致**（thunar 原版 renamer dialog）
2. **处理逻辑保持**（sbr 6 个 renamer + apply 逻辑）
3. **轻量化，剔除 xfce 相关库依赖**（exo/libxfce4ui/libxfce4util/xfconf）

前提事实（已核实）：

- 本项目 thunar 是 **1.6.18 = GTK2 最后版**（`compile/src/v-xfce4/build.sh:256`，`archive.xfce.org/.../thunar/1.6/`；build.sh:18、:291 明写"GTK2 最后版"）。
- **thunar-sbr 插件已静态内置**（`compile/src/v-xfce4/thunar-static-sbr.patch` + build.sh `-DTHUNARX_STATIC_SBR` + `$SBR_OBJS` 链入；commit `69a6c13f`）。文档 `12080935-selected-app-modifyB.md:554-563`（1.8.4）有据。
- 因此 **GTK2/插件框架两个"障碍"不存在**——之前答复有误，已纠正。

---

## 二、依赖画像（实测，thunar 1.6.18 源码）

### 2.1 剥离对象清单（renamer 套件 + sbr 插件）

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

### 2.2 关键：界面是代码搭的，非 Glade

- `thunar-renamer-dialog-ui.h` 是 **GtkUIManager XML**（`<ui><toolbar><menubar><popup>`），`gtk_ui_manager_add_ui_from_string` 内嵌加载。
- 主界面全在 `.c`：`gtk_dialog_get_content_area` + `gtk_vbox_new` + `GtkTreeView`（文件列表）+ `gtk_notebook_new`（隐藏 tab，`append_page` 放各 renamer 的控件）+ `gtk_combo_box`（Name/Suffix/All）。
- **无 `.glade`/`.ui` 数据文件依赖**——剥离无需数据文件。

### 2.3 xfce/exo 依赖（要剔除的，实测去重）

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

### 2.4 thunar 主程序内部符号依赖（真正的坑）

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

### 2.5 sbr renamer 接口（ThunarxRenamer）

6 个 renamer 是 `ThunarxRenamer` GObject 子类，接口：

- `thunarx_renamer_process(file, text, index)` → 新名（核心逻辑，保持）
- `get_widget()` → 控件（gtk 标准，保持）
- `thunarx_renamer_load/save` → 配置读写（xfce_rc → GKeyFile）
- `thunarx_renamer_get_actions` → 右键扩展动作（丢或保）

`thunarx` 库本身很小（`thunarx-renamer.c` + provider-factory + file-info 接口），静态链已有先例（sbr patch）。

---

## 三、复杂度评估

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

## 四、实现方案

### 4.1 新组件结构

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

### 4.2 关键替换（ThunarFile → GFile）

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

### 4.3 剔 exo 绑定（统一助手）

```c
/* bind two GObject properties bidirectionally（替代 exo_mutual_binding_new） */
void br_bind_prop(GObject *a, const char *pa, GObject *b, const char *pb, gboolean bidir);
```

用 `g_signal_connect(a, "notify::" pa, ...)` → `g_object_set(b, pb, val, NULL)`（+ bidir 反查）。~40 行，替换 31 处。

### 4.4 可去/简化分支（standalone 语义）

- **launcher / Open With**：`thunar_launcher_new/set_widget` 删除（standalone 无文件管理器上下文）。
- **properties 对话框**：右键"Properties"项删掉或换 GAppInfo。
- **application 注册 / D-Bus**：`thunar_application_*`、`thunar_component_set_ui_manager` 删（无单实例）。
- **about**：保留简单 GtkAboutDialog 或丢。
- **icon factory**：文件列表图标换 `gtk_icon_theme_load_icon`（按 mime 取，如 text/目录/图片）。

### 4.5 构建接入

- 新 `compile/src/bulkrename/build.sh`，照 `v-xfce4` 的 thunar 静态链先例：
  - `xx-clang -static` + `-Wl,--start-group $(OBJS) $(static_gtk_libs) -Wl,--end-group`
  - 依赖：gtk2/u-gtk 静态库（已有）+ libexif（若保 date EXIF）+ 无 xfce 库
- `Dockerfile` 加 stage 或并入既有 stage（照 `v-xfce4` 模式）。
- **验收**：`xx-verify --static`、`file` = statically linked stripped、无 `exo_`/`libxfce4`/`xfconf` 符号（`nm` 验证）。

---

## 五、历史与替代品（用户追加问题）

### 5.1 历史：thunar bulk-rename **本来就有 standalone 模式**

- Bug #1597（2006-03-24，rev 20526）："Add a **standalone mode** in which the bulk rename dialog appears as standalone application and which can be invoked through the D-BUS service"——**2006 年就已实现**。
- `thunar -B` / `--bulk-rename`：直接开 bulk rename 对话框，**不显示文件管理器**。
- `Thunar-bulk-rename.desktop` + `ThunarBulkRename` 启动器：独立应用菜单入口（本仓库 build.sh:355-359 已补装）。
- 源码：`thunar-renamer-dialog.c` 有 `standalone` GObject 属性（`get/set_standalone`）；`main.c:225-269` `opt_bulk_rename` → `thunar_application_bulk_rename(..., standalone=TRUE)`。

**结论：thunar 从未把 bulk-rename 编成独立二进制，但对话框已原生支持 standalone 运行模式**——剥离工作 = 把 standalone 模式的对话框+逻辑抽成独立 main，而非重写。

### 5.2 开源同类替代品（gh 搜索）

| 项目 | 语言/GTK | 说明 |
|---|---|---|
| `cat-in-136/gtk3-basic-bulk-renamer` | Rust/GTK3（已归档） | "GUI design is almost same as Thunar Bulk Rename utility"，但 GTK3+Rust，不用 |
| `karwler/sfbrename` | C/GTK3 | 简单批量重命名，GTK3，非 thunar 风格 |
| `qarmin/szyszka` | Rust/GTK4（988★） | "Thunar Bulk Rename - Szyszka bases a lot of its features on this app"，GTK4+Rust，不用 |
| `hb/gnome-bulk-rename` | Python/GNOME | 老旧，GNOME，不用 |
| GPRename | GTK2/Perl | 老牌 GTK2-Perl，界面不同，不用 |

**结论：无 GTK2 C 语言的 thunar-bulk-rename 同源替代品**。剥离 thunar 源码是唯一能"界面完全一致 + 逻辑保持 + GTK2 静态"的路径。

---

## 六、结论

1. **可行**，且比想象容易：界面是代码搭的（非 Glade）、6 renamer 控件全标准 GTK2、thunarx 静态链已有先例（sbr patch）。
2. **主要工作量**：ThunarFile→GFile（~1500 行跨 3 文件）+ exo 绑定替换（~31 处）。sbr 纯逻辑几乎零改。
3. **复杂度中等偏上**，预估 2-3 个构建-验证周期。
4. **历史上 thunar 已有 standalone 模式**（bug #1597，2006）——剥离 = 抽出 standalone 对话框为独立 main。
5. **无 GTK2 C 同类替代品**，剥离是唯一满足"界面一致+逻辑保持+轻量"的路径。
