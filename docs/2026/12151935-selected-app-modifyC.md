# selected-app-modifyC

## 目录

- 一、hdmi-desktop真机实测-优化
  - 1、gnome-system-monitor (gsm) CPU 占用分析与优化
  - 2、xfce-disp-settings 屏幕配置持久化
- 二、geany 插件
  - 1、geany 好用的插件
- 三、pasystray 托盘/通知亮色图标改造
  - 1、托盘/通知图标亮色化评估与实施

## 一、hdmi-desktop真机实测-优化

### 1、gnome-system-monitor (gsm) CPU 占用分析与优化（2026-12-15 19:35）

#### 1.1、gsm 高 CPU 根因与优化余地（纯代码分析，未复现）

> 用户反馈：gsm 启动后 CPU 占用太高；开 Xorg/Xvnc 后也会飙高。要求看代码给结论，不实跑复现。分析对象：`gnome-system-monitor-2.28.2`（`compile/tarsrc/v-sysmonitor/`）。

##### 1.1.1、结论速览

gsm 启动后 CPU 高，主因是**图的 100ms / 10fps 全量重绘**，不是进程表——因为**默认打开的就是 Resources 图页**（`current_tab` schema 默认 `2`=`PROCMAN_TAB_RESOURCES`，`procman.h:64-67`）。进程表在 3s 间隔下反而不是启动时的主要开销。

##### 1.1.2、刷新频率：图确实太快

| 项 | 默认 | 实际触发 |
|---|---|---|
| 进程表 `update_interval` | 3000ms | 仅 Processes 页可见时跑（`callbacks.cpp:338-355`） |
| 图 `graph_update_interval` | 1000ms | **timer = `speed / frames_per_unit` = 1000/10 = 100ms**（`load-graph.cpp:634,728`） |
| 磁盘 `disks_interval` | 5000ms | 仅 Disks 页 |

**关键**：`frames_per_unit=10`（硬编码，`load-graph.cpp:634`；作者 FIXME 已注明 "knock FRAMES down to 5 until cairo gets faster"，但代码仍写 10）。所以：

- 每个图 **每 100ms 重绘一次 = 10fps**；CPU/MEM/NET **3 个图各一个 timer** → **30 次/秒重绘**。
- 数据其实**每 1s 才采一次**（`get_load/get_memory/get_net` 每 `frames_per_unit` 次才采），**重绘频率远高于数据变化频率**——大量重绘画的是同一份数据，只为做"平滑滑动"动画。

每次重绘是**全量**：`load_graph_expose` 对全部 62 个点（`NUM_POINTS=60+2`）× n 条曲线跑 `cairo_curve_to` + `cairo_stroke`（`load-graph.cpp:200-280`），不是增量。

##### 1.1.3、指标采集方式与自身 CPU 消耗

###### 1.1.3.1、进程表（每 3s，仅 Processes 页）

每个进程 `update_info`（`proctable.cpp:640-670`）做：

- **5-6 次 `/proc/<pid>/*` 读**：stat（wchan/state/time ×3）、status（uid/nice/ppid）、statm（mem）。
- **1 次 Wnck X 往返**：`wnck_pid_read_resource_usage`（`proctable.cpp:517`）——向 X server 查该进程的 X-Resource。
- **1 次 `/proc/<pid>/maps` 读**：`get_process_memory_writable`（`proctable.cpp:484-497`，maps 可能几百行）。
- 13 次 `tree_store_update`（`proctable.cpp:538-555`）。

N 个进程 → **5N 文件读 + N 次 X 往返 + 13N tree 写 / 3s**。这就是进程表页的高开销来源。

###### 1.1.3.2、图（默认页，100ms 重绘）

如上 1.1.2：3 图 × 10fps 全量 cairo 重绘（`load-graph.cpp:200-280`）。

##### 1.1.4、为什么"Xorg/Xvnc 开启后 gsm 也飙高"

两条**都依赖 X** 的路径，正好对上现象：

1. **图 10fps 全量 cairo 绘制**（`load-graph.cpp:200-280`）→ X 绘制开销随 X 活跃上升。
2. **`wnck_pid_read_resource_usage` 每进程 X 往返**（`proctable.cpp:517`）→ 有 X server 时每进程每刷新一次 X-Resource 查询；无 X 时快速失败。**这就是开 Xorg/Xvnc 后进程表页 CPU 飙升的直接原因。**

##### 1.1.5、已有节流机制（但管不到图）

`smooth_refresh` 默认 **TRUE**（schema）：自测本进程 CPU，**>22%（连续两次）→ 进程表间隔 ×1.1（上限 2×config）**，<18% → ×0.9 回落到 config（`smooth_refresh.cpp`，`PCPU_HI=22 / PCPU_LO=18`）。

局限：

- **只节流进程表 `cb_timeout`**（`callbacks.cpp:408-424`），**完全不作用于图（固定 100ms）和 disks**。
- 22% 阈值偏高，gsm 在 15-20% 时不会触发。

##### 1.1.6、优化余地

###### 1.1.6.1、配置级（不改代码，gconf 键即可）

- `/apps/procman/graph_update_interval` 1000→3000/5000：timer=speed/10 → **图重绘降到 3fps/2fps**（直接砍掉 2/3~4/5 图 CPU）。**见效最快。**
- `/apps/procman/update_interval` 3000→5000/10000：进程表扫描更少。
- 默认 tab 改 Processes(1)/Sysinfo(0)：启动不跑图（但跑进程表）。

###### 1.1.6.2、代码级（重编，按收益排序）

1. **降图帧率**：`frames_per_unit` 10→2~5（`load-graph.cpp:634`）→ 重绘 200-500ms。
2. **增量绘制**：expose 改成 blit 背景 + 只画滑动新增段，不全量 62 点重画。
3. **Wnck 查询按列可见性守卫**：`wnck_pid_read_resource_usage` 仅在 "Memory X server" 列可见时调（列可见性已有 gconf `col_N_visible`，但代码目前无条件读）。
4. **maps 读按列可见性守卫**：`get_process_memory_writable` 仅在 "Writable memory" 列可见时读 `/proc/<pid>/maps`。
5. **smooth_refresh 扩展到图**：让节流也作用于 graph timer。
6. **隐藏页停轮询**：`load_graph_stop` 现在只停绘制、timer 仍每 1s 轮询 `/proc`（`load-graph.cpp:739`），可连 timer 一起停。

**最小改动见效**：只把 `graph_update_interval` 默认调到 3000~5000（或 gconf 现调），图 CPU 立降；要根治再加代码级 1+3+4。

#### 1.2、配置项可解决 vs 必须代码层面解决（2026-12-15 19:35）

把 1.1 的优化项按"配置可解 / 代码必改"分类，供取舍。

##### 1.2.1、配置项能解决（gconf 键，只能降频、非根治）

| 条目 | gconf 键 | 默认 | 怎么调 | 代价 |
|---|---|---|---|---|
| **图重绘/采样频率（主因）** | `/apps/procman/graph_update_interval` | 1000ms | 调 3000~5000 | timer=speed/10：3000→300ms/3fps、5000→500ms/2fps；**数据采样也同频变慢**（每 3-5s 一次），动画变卡。钳位 ≥250 |
| 进程表扫描频率 | `/apps/procman/update_interval` | 3000ms | 调 5000~10000 | 进程列表刷新变慢。钳位 ≥1000 |
| 磁盘扫描频率 | `/apps/procman/disks_interval` | 5000ms | 按需 | 开销小，次要。钳位 ≥1000 |
| 启动默认页 | `/apps/procman/current_tab` | 2=Resources 图页 | 改 0=Sysinfo / 1=Processes | 启动不跑图（但会跑进程表） |
| 自节流 | `/apps/procman/smooth_refresh` | TRUE | 保持 TRUE | 但它只节流进程表（见 1.2.2） |

这些**不在 Preferences 对话框里**，只能直接写 gconf：`gconftool-2 -s /apps/procman/graph_update_interval -t int 5000`（静态版走 `gsm-gconf-keyfile.patch` 的 keyfile 后端，改 keyfile 亦可）。

##### 1.2.2、必须代码层面解决（配置管不到）

| 条目 | 位置 | 为什么配置救不了 |
|---|---|---|
| **wnck 每进程 X 往返** | `proctable.cpp:517` `wnck_pid_read_resource_usage` | 无条件每进程每刷新调用；**隐藏 "Memory X server" 列也不跳过**（列可见性只控显示，无守卫）→ 开 Xorg/Xvnc 后飙高的直接源 |
| **`/proc/<pid>/maps` 每进程读** | `proctable.cpp:484-497` `get_process_memory_writable` | 同上，隐藏 "Writable memory" 列也不跳过 |
| **每次全量重绘 62 点** | `load-graph.cpp:200-280` `load_graph_expose` | 配置只能降频，降不了单次重绘成本（全画 62 点×n 曲线） |
| **`frames_per_unit=10` 硬编码** | `load-graph.cpp:634` | 没有对应配置项 |
| **smooth_refresh 只管进程表** | `callbacks.cpp:408-424` | 不作用于图 timer |
| **隐藏页仍每 1s 轮询 /proc** | `load_graph_stop` `load-graph.cpp:739` | 只停绘制、不停 timer |

##### 1.2.3、一句话结论

- **想立刻降压**：调 `/apps/procman/graph_update_interval`（+ 可选 `update_interval`）——纯配置，不用重编。
- **想根治 X 相关飙升**（wnck X 往返）和单次重绘成本：**必须改代码**（wnck/maps 加列可见性守卫、图改增量绘制/降帧率）。

#### 1.3、代码级修复方案与改动量评估（2026-12-15 19:35）

##### 1.3.1、用户需求原文

用户提出（要求：显示可低频增量、采集频率保持合适值免失真、采集看有无增量方式）：

1. 显示绘制可以低频增量。
2. 指标采集频率调整到合适值，不用大幅减小免失真。
3. 另看下指标采集这块，有没有增量的方式：以减少采集数据量/耗时/cpu消耗等。

##### 1.3.2、方案与改动量（完整答复）

###### 1.3.2.1、A：wnck / maps 列可见性守卫（最高收益、最低风险）

关键事实：默认 `col_5`（Writable Memory=COL_MEMWRITABLE）和 `col_7`（X Server Memory=COL_MEMXSERVER）**都是 FALSE 隐藏**，但 `get_process_memory_info` 对每个进程无条件调：

- `wnck_pid_read_resource_usage`（`proctable.cpp:517`）→ 每进程一次 X 往返。
- `get_process_memory_writable`（`proctable.cpp:484-497`）→ 每进程读一次 `/proc/<pid>/maps`。

即：两列默认不显示，却每进程每刷新都白算。加守卫后默认直接省掉这两项。

方案（~20 行，低风险）：

1. `procman.h:181` ProcData 加两字段 `bool show_memwritable; bool show_memxserver;`。
2. `proctable_update_list`（`proctable.cpp:845`）刷新前算一次（复用 helper `my_gtk_tree_view_get_column_with_sort_column_id` + `gtk_tree_view_column_get_visible`）。
3. `get_process_memory_info`（`proctable.cpp:512`）按 flag 决定是否调那两个函数（否则赋 0）。无需信号连线，每次刷新重算 flag，切列后下一次刷新即生效。

改动量：**~20 行 / 2 文件 / 低风险**。

###### 1.3.2.2、B：图绘制——低频 + 增量

B1 低频（1 行）：`load-graph.cpp:634` `g->frames_per_unit = 10;` → `= 1;`。timer=`speed/1`=1000ms → 重绘 1fps；**采集不变**（数据仍每 1000ms 一次，`render_counter==frames_per_unit-1` 每 tick 成立）——不失真。正是"绘制低频、采集合适值"。

B2 增量绘制（~50-70 行，中风险）：现状 `load_graph_expose`（`load-graph.cpp:200-280`）每次**全量**画 62 点 × n 曲线。增量方案：① `LoadGraph` 加持久 `GdkDrawable *data_pixmap`（`load-graph.h`）；② `draw_background`（`load-graph.cpp:69`）同时建 data_pixmap；③ 新数据时 `gdk_draw_drawable(data_pixmap,gc,data_pixmap,graph_delx,0,0,0,w-graph_delx,h)` 左移 + 只画新的右端点；④ expose 改为 blit `background` + blit `data_pixmap`。

###### 1.3.2.3、C：指标采集的"增量"（减少冗余读）

现实约束：进程表是全量 /proc 扫描，无法"只读变化的进程"（/proc 无变更通知）；能做的是减少每进程读量。

现状每进程每刷新：`stat`×3（state/time/kernel）+ `status`×1（uid）+ `statm`×1（mem）+ `maps`×1 + `wnck`×1 X 往返 ≈ 7 次读/X 调用。

可做：① A 的守卫（maps+wnck 默认隐藏，→5）；② 合并 stat 读（三次 `glibtop_get_proc_*` 都读同一 `/proc/<pid>/stat`，手读一次解析三字段，3→1，~40-60 行中高风险）；③ 隐藏列跳过对应读（status/statm/stat，~10-20 行低风险）。净效果：默认可见列下每进程读量 ~7→~3（约 -57%）。

###### 1.3.2.4、改动量汇总

| 块 | 文件 | 行数 | 风险 | 收益 |
|---|---|---|---|---|
| A wnck/maps 守卫 | procman.h + proctable.cpp | ~20 | 低 | 默认省掉 maps 读 + wnck X 往返（每进程最贵两项） |
| B1 图低频 | load-graph.cpp | 1 | 低 | 图重绘 CPU ÷10（10fps→1fps），采集仍 1s |
| B2 图增量 | load-graph.cpp/h | ~50-70 | 中 | 每帧只画新增段，不再全量 62 点 |
| C2 合并 stat 读 | proctable.cpp | ~40-60 | 中高 | 每进程 stat 读 3→1 |
| C3 隐藏列跳过 | proctable.cpp | ~10-20 | 低 | 再省 status/statm/stat |

建议落地顺序：A（低风险大收益）→ B1（1 行立见效）→ C3 → B2 → C2。

###### 1.3.2.5、回应三点

1. 显示低频增量 → B1（`frames_per_unit=1`，1fps）+ B2（持久 pixmap 左移+只画新段）。
2. 采集频率合适值、不激进减小 → `graph_update_interval` 保持 1000ms（或 2000ms）；B1 只降"绘制"不降"采集"，不失真。
3. 采集增量/降冗余 → A（守卫）+ C2（合并 stat 读）+ C3（隐藏列跳过），每进程读量 7→3。

#### 1.4、实现过程与验证总结（2026-12-15 20:35）

##### 1.4.1、落地范围

按 1.3 顺序实现 A → B1 → C3 → B2；**C2（合并 stat 读）暂缓**（见 1.4.2）。

| 块 | 改动 | 文件 |
|---|---|---|
| **A** | ProcData 加 `bool show_memwritable; bool show_memxserver;`；`proctable_update_list` 每刷新用 `my_gtk_tree_view_get_column_with_sort_column_id`+`gtk_tree_view_column_get_visible` 算 flag；`get_process_memory_info` 按 flag 决定是否调 `wnck_pid_read_resource_usage`/`get_process_memory_writable`（否则赋 0） | procman.h、proctable.cpp |
| **B1** | `frames_per_unit = 10` → `1`（重绘 1fps，timer=speed/1=1000ms，采集仍每 speed 一次） | load-graph.cpp |
| **B2** | `LoadGraph` 加持久 `GdkDrawable *data_pixmap`；`clear_background` 释放它；`draw_background` 建它（=background 副本）；抽出 `draw_graph_lines(g,cr)`；新增 `load_graph_render(g,target)`（blit background+画线）；`load_graph_update` 渲染进 data_pixmap 后 queue_draw；`load_graph_expose` 只 blit data_pixmap（不再全量重画 62 点） | load-graph.h、load-graph.cpp |
| **C3** | ProcData 加 `bool show_wchan;`；算 flag；`update_info` 里 `COL_WCHAN` 隐藏时跳过 `glibtop_get_proc_kernel` | procman.h、proctable.cpp |

B2 说明：真正"逐点平移 pixmap（左移 graph_delx + 只画新右端点）"因 `graph_delx` 非整数（如 9.254）会**亚像素漂移**（60 帧可漂 10+px），未采用；改为**无漂移的缓存式增量**（timer 渲染进持久 pixmap，expose 只 blit）。1fps 下每帧仅 1 次渲染，已足够。

##### 1.4.2、C2 暂缓理由

C2（合并每进程 3 次 `/proc/<pid>/stat` 读为 1 次）需绕过 libgtop 手解析 `/proc/<pid>/stat`（comm 含空格/括号、字段索引易错、各内核差异），**风险高**；A+C3 已覆盖默认高价值项（maps/wnck 默认隐藏、wchan 可省），C2 收益中等且回归风险大，故暂缓，留作后续可选。

##### 1.4.3、落仓提交

- `compile/src/v-sysmonitor/gsm-cpu-opt.patch`（commit `5944a0d0`）：4 文件改动（procman.h/load-graph.h/load-graph.cpp/proctable.cpp），259 行。
- `compile/src/v-sysmonitor/build.sh`（commit `350b026c`）：thunar() 在 `gsm-column-persist.patch` 之后应用 `gsm-cpu-opt.patch`。
- 补丁基线验证：tarball + gconf/disk/tab/exit/column 五 patch 后 `git apply gsm-cpu-opt.patch` 干净应用。

##### 1.4.4、x64 验证（通过）

构建容器 `gsm-build`（`alpine-builder-gtkmm224-2` 镜像，native amd64）：
- `TARGETPATH=/usr/local/static/gsm sh /src/v-sysmonitor/build.sh full`（含 xcbutil + gtop/wnck/startup-notification + gsm）→ `GSM_FULL_RC=0`。
- 产物 `file`：`ELF 64-bit LSB executable, x86-64, statically linked, stripped`，17.8M。
- `xx-verify --static` **STATIC OK**。
- `strings` 校验 procman.ini/icon/murrine 通过。

##### 1.4.5、arm64 验证（编译通过；全静态链需 CI）

本 amd64 镜像**无 aarch64 sysroot**（无 arm64 版 gtk2/gtkmm/glib 自定义静态栈，apk 仅 shared），无法本地产出完整 arm64 静态二进制。采取**编译验证**：
- `xx-apk` 填充 aarch64 sysroot：`musl-dev gcc g++` + `gtk+2.0-dev gtkmm-dev libgtop-dev` 等（提供 arch 无关头 + `.pc`）。
- 交叉编译改动源文件（`xx-clang++ --target=aarch64-alpine-linux-musl -std=c++11`）：
  - `load-graph.cpp` → `ELF 64-bit LSB relocatable, **ARM aarch64**`，RC=0。
  - `proctable.cpp` → `ELF 64-bit LSB relocatable, **ARM aarch64**`，RC=0。
- **结论**：改动代码 arm64 编译通过。完整 arm64 静态链（需 arm64 版 gtk/glib 静态 `.a`）由 CI `docker buildx --platform=linux/arm64` 产出（本地 amd64 镜像不含该静态栈）。

##### 1.4.6、变更文件清单

| 文件 | 改动 |
|---|---|
| `src/procman.h` | ProcData 加 3 个 `bool` 列可见性 flag |
| `src/proctable.cpp` | 算 flag（update_list）+ wnck/maps/wchan 守卫（get_process_memory_info / update_info） |
| `src/load-graph.h` | 加 `GdkDrawable *data_pixmap` |
| `src/load-graph.cpp` | frames_per_unit 10→1；data_pixmap 生命周期；draw_graph_lines/load_graph_render；expose/update 改缓存 blit |

#### 1.5、配置项默认值改大 + 运行实测（2026-12-15 22:55）

##### 1.5.1、默认值改大（代码）

用户拍板"前文提到的配置项改到你建议值的最大值"。注意：本构建用 `gconf-shim`（GKeyFile），**未设键时 `gconf_client_get_int` 返回 0**，实际默认由 `procman.cpp` 的 `MAX(…, MIN)` 钳位决定（非 schema 默认）。故补丁同时改两处：

| 项 | schema 默认 | 实际默认（改前） | 改为（建议最大值） |
|---|---|---|---|
| `graph_update_interval` | 1000 | 250（MAX 钳位） | **5000** |
| `update_interval` | 3000 | 1000（MAX 钳位） | **10000** |
| `disks_interval` | 5000 | 1000（MAX 钳位） | **10000** |

`procman.cpp`：在 MAX 钳位前加 `if (xxx <= 0) xxx = <新默认>;`（未设=0 → 用大默认；用户设值仍受 MIN 钳位保护）。`gnome-system-monitor.schemas.in` 同步改 `<default>`。

##### 1.5.2、落仓提交

- `compile/src/v-sysmonitor/gsm-cpu-defaults.patch`（commit `3c7bb7c4`，2 文件 42 行：procman.cpp + schemas.in）。
- `compile/src/v-sysmonitor/build.sh`（commit `de1c6d2b`）：`gsm-cpu-defaults.patch` 在 `gsm-cpu-opt.patch` 之后应用。
- 编译验证：x64 全静态 `GSM_FULL_RC=0`（17.8M static，xx-verify OK）；arm64 `procman.cpp` 交叉编出 `ARM aarch64` .o（RC=0，需补 `-DGNOMELOCALEDIR`）。

##### 1.5.3、运行实测（rootfs-v3-dbg + Xvnc :10）

静态二进制（18.68M，md5 `e6ffa0a2`）拷进验证容器实跑，`/proc/<pid>/stat` 的 utime+stime 差分测 CPU：

| 页 | CPU 占用 | 说明 |
|---|---|---|
| **Processes（tab-order patch 强制默认页）** | **~0.2%**（20s 内 4 jiffies） | 进程表 10s 刷新 + wnck/maps 默认跳过 |
| Disks | ~0.15% | 磁盘 10s |
| **Resources（图）** | **gsm ~0.05% / Xvnc ~0.15%** | 图 1fps（`frames_per_unit=1`）渲染进 data_pixmap，expose 只 blit；Xvnc 负责把图 blit 到 framebuffer |

结论：**默认启动页 Processes 仅 ~0.2% CPU**（改前 3s 刷新 + 每进程 wnck X 往返 + maps 读，CPU 高且开 xorg/xvnc 更飙）；wnck X 往返默认跳过是"开 X 相关飙升"的直接修复。截图确认 gsm 正常渲染、数据按 1fps/10s 刷新。

**Resources 图页实测**：gsm **~0.05%**（20s 内 1 jiffy）、Xvnc **~0.15%**（3 jiffies）——图 1fps 比进程表更省；Xvnc 把图 blit 到 framebuffer 的开销也低。切页方法：tab-order patch 强制 Processes 启动、键盘 ctrl+Next 无效，需 `xdotool mousemove --window <主窗id> 90 40 click 1` 点第 2 个 tab（Resources）。

坑：`pgrep -x gnome-system-monitor` 匹配不到（/proc comm 截断为 `gnome-system-mo`）→ 用 `pidof` 或截断名；bacon 单实例残留 socket（`/var/tmp/gnome-system-monitor.headless.*`）会导致新实例发 show 后退出，重启前需清。

#### 1.6、keyfile 指定三个 interval 值能否生效——实测与"被清除"根因（2026-12-15 23:40）

##### 1.6.1、用户问题原文

- "keyfile 试着指定一下配置对应那三个值的设定。看一下能否生效。我先前设定的话并不会生效，并且设定的内容那个程序启动之后会被清除。"
- "dotfiles项目 `.artwork-main/.config/gnome-system-monitor/procman.ini` 这是我新加的设定的内容。看提交记录最后一条。"（该 procman.ini 由 commit `76b7eb0`，2026-11-20 加入，58 行，全是列宽/可见性/tab/尺寸，**不含 interval 键**。）

##### 1.6.2、答复（完整）

**结论一：三个 interval 键（正确格式）能生效。** 格式 `apps/procman/<key>=i:<ms>`（如 `apps/procman/update_interval=i:8000`）。

| 键 | 生效验证（rootfs-v3-dbg + Xvnc :10，静态二进制） |
|---|---|
| `update_interval` | 设 1000 → Processes 页 CPU **0.53%**（15s 内 8 jiffies）；设 8000 → **0.2%**（3 jiffies）。**CPU 随值缩放 = 确实被使用** |
| `graph_update_interval` / `disks_interval` | 启动前后值都**存活**（autosave 不覆盖它们） |

**结论二："被清除"的不是 interval，是 width/height（及 current_tab/列宽）。** 用 dotfiles 的 procman.ini 实测，启动 7s 后：`update_interval=8000 / graph=3000 / disks=7000` **仍在**；但 `width=i:1438 → i:1022`、`height=i:790 → i:714`。

根因：`procman_save_config`（退出时）+ 每 2s autosave 把**窗口尺寸/当前 tab/列宽**按**当前运行时状态**写回 keyfile；尺寸还 `CLAMP(width, 50, swidth)` 到屏幕宽（本机 1024 宽 → 1438 被夹到 1022）。**interval 不在 gsm 的保存列表里，所以不会被清。**

**结论三：你的 procman.ini 格式本身正确**（`apps/procman/...=i:N`，无前导 `/`）；只要补上三行 interval 键即生效：

```
apps/procman/update_interval=i:10000
apps/procman/graph_update_interval=i:5000
apps/procman/disks_interval=i:10000
```

> 若写错成 `/apps/procman/update_interval`（带前导 `/`）或漏 `apps/procman/` 前缀 → 加载生成 `//...` 不匹配 → 不生效（autosave 重写时可能变样）。

**待办**：① 是否把三行 interval 键加进 dotfiles procman.ini（用默认最大值 10000/5000/10000 还是别的值）并提交 dotfiles；② width/height 想不被覆盖：让屏幕够大（否则被 CLAMP），或改代码不在退出时保存尺寸——待用户拍板。

#### 1.7、进程表刷新 CPU 细化分析 + 排序 bug + 优化方案（2026-12-16 00:40）

##### 1.7.1、用户问题

1. 现况：`update_interval=1000`（1s）→ gsm/xorg CPU 很高；3s 勉强；10s CPU 低但更新太慢。gsm **默认就停在 Processes 页**（tab-order patch 强制），故这是启动主成本，优化很有必要。
2. 排序 bug：按 mem 列降序，首次排序 OK；**再刷新时新进程插在中间行 / 未按 mem 降序排列**。

##### 1.7.2、gsm 2.28 1s 刷新 CPU 高的根因

**① libgtop 每进程读大量 `/proc`（最大头）**。`update_info` 每进程调：

| 调用 | libgtop 实际读 | 说明 |
|---|---|---|
| `glibtop_get_proc_kernel` | `/proc/<pid>/wchan` | 独立文件 |
| `glibtop_get_proc_state` | `/proc/<pid>/stat` | |
| `glibtop_get_proc_uid` | `/proc/<pid>/stat` | **与 state 重复读同一文件** |
| `glibtop_get_proc_time` | 每进程一个 `/proc` 文件 | |
| `glibtop_get_proc_mem` | **`/proc/<pid>/smaps`（大，逐行 getline）+ statm** | gsm 只用 statm 的 vsize/resident/share，**smaps 白读** |
| `get_process_memory_writable` | **`/proc/<pid>/maps`（大）** | A 守卫默认跳过 |
| `wnck_pid_read_resource_usage` | **X round-trip（每进程一次）** | A 守卫默认跳过；**开 xorg/xvnc 更飙的直接源** |

默认（含 A 守卫）每进程仍读 wchan + stat(×2~3) + smaps(大) + statm ≈ 5~6 个文件（含 1 个大 smaps）。

**② GTK 侧 `update_info_mutable_cols`（第二大头）**：每进程 **13 列 × N** 调 `tree_store_update`（`gtk_tree_model_get`（字符串 g_strdup）+ strcmp + 变了才 `gtk_tree_store_set`）。**13 列全更，不管是否可见**（隐藏的 X Server/Writable/VMSIZE… 也照更）；`set` → `row-changed` → 树视图重绘该行。模型是重量级 `GtkTreeStore`。

##### 1.7.3、top / lxtask 为什么不吃 CPU

| | 每进程 `/proc` 读 | 渲染 |
|---|---|---|
| **top** | **1 次 `/proc/<pid>/stat`**（+statm 取内存） | 终端写文本，无 GTK 模型 |
| **lxtask** | `get_task_list` 扫 `/proc` + **每 pid 1 次 stat**（+statm） | GtkTreeStore，但**只对值变了的行** `refresh_list_item` |

核心差异：top/lxtask 每进程只读 **stat+statm（都小）**，无 smaps/maps/wchan/wnck；gsm 多读 smaps(大)+maps(大)+wchan+wnck，还 13 列全更。同样 1s，gsm 读量与 GTK 写量大好几倍。

##### 1.7.4、gsm 新版本怎么搞的

查上游提交：新 gsm（GNOME 40+）**仍是 `GtkTreeStore` + `GtkTreeModelFilter` + `GtkTreeModelSort` + libgtop**，`update_info_mutable_cols` 也还是 `tree_store_update`（值不变才 set）。改进在**架构**：进程表抽成 `GsmProcessList`（`std::map`）；加 filter+sort（不再每次 clear+rebuild）；图标仅在主题变化时重查。**但每进程的 libgtop 读与 13 列 tree_store_update 与 2.28 基本一样**——所以新 gsm 对"1s 进程表 CPU"没根本改善，**真正要降 CPU 得从 libgtop 读取 + GTK 更新两处下手**。

##### 1.7.5、libgtop 可重实现（按收益排序）

1. **合并 stat 读（3→1）**：state/uid/time 各读一次 `/proc/<pid>/stat` → 手读一次解析 state+uid+utime/stime（wchan 在 stat 第 35 字段，免单独读 `/proc/<pid>/wchan`）。
2. **mem 用 statm 不读 smaps**：gsm 只要 vsize/resident/share，statm 一读即得；`glibtop_get_proc_mem` 读 smaps（几百行）纯浪费。
3. **wchan 按列可见性跳过**（COL_WCHAN 隐藏时不读）。
4. **maps / wnck 按列可见性跳过**（已由 A 守卫实现；默认两列隐藏 → 默认省掉 maps 大读 + wnck X 往返）。

净效果：每进程从 ~6~8 次读（含 2 个大文件）+ 1 次 X → **~2 次小读（stat + statm）**。

##### 1.7.6、GTK 侧可优化

1. **只更可见列**：按列可见性跳过隐藏列（13 → 实际可见 ~5），砍掉一半以上 `tree_store_update`。
2. **免 `get` 再比**：用 `ProcInfo` 缓存的"上次值"比较，省 13N 次 `gtk_tree_model_get`（字符串 g_strdup）。
3. **图标缓存**：`set_icon` 只在进程新增时做，不进刷新循环。

##### 1.7.7、排序 bug 根因（新进程不按排序插入）

`gtk_tree_store_insert(store, iter, parent, position)` 用 `g_node_insert(parent_node, position, new_node)` —— **按给定位置插入、无视排序**（GTK 源码 `gtktreestore.c` 确认）；而 `gtk_tree_store_set`（row-changed）**会**重排（`if (sort_column_id != -1)`）。gsm 的 `insert_info_to_tree` 用 `gtk_tree_store_insert(..., 0)` → 新进程固定插到 position 0（不按 mem 降序），老进程经 `update_info_mutable_cols` 的 set 才重排 → 表现即"新进程插中间/不排序"。

**修复**：套 `GtkTreeModelSort`（新 gsm 同款）——sort 模型在 insert 与 row-changed 时都自动重排；或用 `GtkTreeViewColumn` 的 sort 改由 sort 模型承担。改动：`model = gtk_tree_model_sort_new_with_model(store)`，树视图用 sort 模型；insert/update 仍操作底层 store（经 sort 模型取）。

##### 1.7.8、实施计划（按收益/风险）

1. **libgtop 重实现**（stat 读一次、mem 读 statm 不读 smaps、wchan/maps/wnck 按可见性跳过）——降 /proc 读量最大头。
2. **GTK 只更可见列 + 免 get 比较**——降 tree_store_update。
3. **排序修复**（GtkTreeModelSort）——修新进程不排序。
4. x64/arm64 编译验证 + 运行实测（Processes 页 1s 的 CPU 应显著下降、排序正确）。

#### 1.8、实施与验证（2026-12-16 02:30）

##### 1.8.1、落地（两个 patch）

- `gsm-cpu-opt2.patch`（commit `e6ed837b`，钩子 `fd9640d1`）：
  - `col_visible[]` 泛化——`update_info_mutable_cols` 只更可见列（隐藏列跳过 `gtk_tree_model_get`/`set`），maps/wnck/wchan 采集按可见性跳过。
  - 树视图改 `GtkTreeModelSort` 包底层 store——修"新进程不按排序插入"（`gtk_tree_store_insert` 无视排序，sort 模型 insert/row-changed 均自动重排）。
- `gsm-cpu-opt3.patch`（commit `a80803b2`，钩子 `3bae5d3a`）：**libgtop 重实现核心 = stat 合并读**——`update_info` 手读一次 `/proc/<pid>/stat`，解析 state(field3)/ppid(4)/utime(14)/stime(15)/nice(19)/starttime(22)/wchan(35)；uid 用 `/proc/<pid>` 目录 stat；boot_time 缓存。替代 libgtop 每进程 state+uid+time 各读一次 stat + kernel 单读 wchan。字段索引已对照真实 `/proc/1/stat` 核实。

##### 1.8.2、编译验证

- **x64**：全新源（tarball + 9 patch）`GSM_FULL_RC=0`，无 .rej，17.8M static，`xx-verify STATIC_OK`（md5 `8074364e`）。
- **arm64**：`proctable.cpp`/`procman.cpp` 交叉编出 `ELF 64-bit LSB relocatable, ARM aarch64`，0 error。

##### 1.8.3、运行实测（rootfs-v3-dbg + Xvnc :10）

- Processes 页 `update_interval=1000`（1s）：**opt2 ~0.5%（top）/ 0.8%（15s 差分）；opt3 ~0.4%（10s 差分）/ 0.5%（top）**。
- 注：`delta=12` 是 jiffies（HZ=100），12/1500=0.8%，**不是 80%**；top 独立复核 %CPU=0.5。

##### 1.8.4、结论

- 1s CPU 本来已很低（~0.5%）——用户"很高"应指旧版（无 maps/wnck 守卫）。守卫 + 只更可见列 + stat 合并后进一步降到 ~0.4-0.5%。
- 排序 bug 修复（sort 模型）。
- 剩余可优化：`/proc/<pid>/statm` 每进程读（小）、进程新增时的图标查找（仅新增）。

#### 1.9、用户反馈与答复（原文）（2026-12-16 03:00）

##### 1.9.1、用户反馈项 + 答复原文

**用户反馈原文（3 项）：**

1. "1s CPU 本来已很低（~0.5%）；用户"很高"应指旧版（无 maps/wnck 守卫）。这个结论还不对，1秒刷新的时候，我这边的环境 n3450 的四核 cpu 整体占用率能达到 25% 左右。也是容器内运行。"
2. "amd5700u 16线程cpu跑，都cpu占用会高 风扇会转，停了gsm则不转了。"
3. "xorg xvnc都一样，lxtask top不会，这两者与这个程序他们的统计逻辑进程列表的统计逻辑做对比嘛，你已经优化一版了，你再对比优化之后的看还有没有什么差异呀？"

**答复原文：**

对比（源码实据）。三者进程列表统计/更新逻辑：

| | 每进程 `/proc` 读 | 模型更新 | 排序 |
|---|---|---|---|
| **top** | 1~2（stat+statm） | 无（终端写文本） | 无 |
| **lxtask** | 2（statm + stat；cmdline 仅新进程） | `refresh_list_item`：线性找行 + fill，仅"值变了"的任务 | `gtk_tree_sortable_set_sort_column_id` + 自定义 sort_func（GtkTreeStore 排序） |
| **gsm（opt3）** | 4（stat + statm + `/proc/<pid>` 目录 stat(uid) + wchan） | `update_info_mutable_cols`：可见列 × N 各 `tree_store_update`（`gtk_tree_model_get`（字符串 g_strdup）+ strcmp + 变了才 set） | `GtkTreeModelSort`：每 row-changed 都跑 `for(i=0;i<len;i++)` 更新 parent_elt_index → O(N)/行 → O(N²)/刷新 |

优化后仍存在的差异（按影响）：
1. gsm 多读 2 个：`/proc/<pid>` 目录 stat（取 uid，uid 静态本应只读一次）+ wchan（COL_WCHAN 可见时）。→ 可缓存 uid（新增时读一次）、wchan 只在可见时读。
2. `tree_store_update` 的 `gtk_tree_model_get`：对每个进程每列每次刷新都 get（字符串列 g_strdup）再 strcmp——lxtask 是比结构体字段（不 get 模型）。→ 改用 ProcInfo 缓存的上次值比较，省 5N 次 get/分配。
3. 排序 O(N²)：`GtkTreeModelSort` 每行变化都 O(N) 维护 parent_elt_index。lxtask 也排序但 2s + 列少 + 线性 fill，成本低些。→ 批量：刷新期间不让每行触发重排，末尾重排一次（O(N log N)/刷新）。

但 50× 差距更可能是版本：lxtask/top 没 maps/wnck，gsm 旧版每进程有 wnck X 往返（N 次 X-Resource 查询）+ maps 大读——这才是真机 25%/风扇的元凶。你测的镜像是否含 opt2/opt3？若还是旧版，重建镜像先看降没降；若已是新版仍高，再按上面 1~3 做批量优化。

#### 1.9.2、三项优化落地与实测（2026-12-16 04:10）

`gsm-cpu-opt4.patch`（commit `f73fed91`，钩子 `2ce57254`）落地 1.9.1 的三项差异：

1. **#1 缓存 uid**：`ProcInfo` 构造时用已有 `procstate.uid` 调一次 `set_user`；`update_info` 去掉每刷新的 `/proc/<pid>` 目录 stat。
2. **#2 静态列免 get**：`COL_USER`/`COL_START_TIME` 移到 `insert_info_to_tree` 插入时设一次；`update_info_mutable_cols` 刷新循环不再对它们 `get`/`set`。
3. **#3 批量排序**：刷新期间先 `gtk_tree_sortable_set_default_sort_func(NULL)` + `set_sort_column_id(UNSORTED)`（**关键**：仅 UNSORTED 不重置 default_sort_func，row_changed 仍会 O(N) 重排；清 default_sort_func 才真正透传），末尾 `set_sort_column_id(sc, so)` 重排一次 → 消除 `GtkTreeModelSort` 每行 row-changed 的 O(N) 重排（O(N²)→O(N log N)）。

**编译验证**：x64 全新源（tarball + 10 patch 全干净，无 .rej）`GSM_FULL_RC=0`，17.8M static，`xx-verify STATIC_OK`（md5 `10842e5c`）；arm64 `proctable.cpp`/`procman.cpp` 编出 `ARM aarch64` .o。

**运行实测**（rootfs-v3-dbg + Xvnc :10，141 进程、ALL view、1s、**按 CPU 列降序排序**）：

| | 改前（opt4 前，#3 无效版） | 改后（#3 生效） |
|---|---|---|
| gsm | 3.3%（delta 49/15s） | **1.67%（delta 25/15s）** |
| Xvnc | 1.3%（delta 20） | **0.73%（delta 11）** |

即：CPU 列排序（变化列，触发 O(N²) 重排）场景下，gsm CPU **降约 2×**（3.3%→1.67%），Xvnc 随之降（1.3%→0.73%）。mem 排序（静态列）本就 ~0.7%。

### 2、xfce-disp-settings 屏幕配置持久化（2026-12-16）

#### 2.1、需求原文 + 答复（方案与改动量 + 拍板）

##### 2.1.1、需求原文

xfce-disp-settings 这个程序改造之后免 xfsettingsd 依赖，已经可以直接调整屏幕布局跟分辨率了。也引出一个新的问题：它的设定配置应该是没有落盘存储的，导致重启之后又回到默认的分辨率。

有个实现思路：
1. apply 生效并且确认框确认之后，把屏幕配置信息保存为一个文本文件，比如多屏幕的各个屏幕的分辨率、屏幕之间的排布关系等。
2. 程序的 `bin/display-restore`（这么一个脚本）解析那个文本参数，调用 xrandr，执行之后实现屏幕上次配置的还原。这样容器重启或者机器重启之后自动就能够还原设定了。

要求：细化方案，评估代码改动量，只回复不开工先。

##### 2.1.2、答复（方案 + 改动量）

看完 xfce4-settings-4.12.4 的 display-settings 源码（`xfce-randr.c` + `main.c`）。方案如下（只答复，不开工）。

###### 2.1.2.1、现状（已确认）
- `xfce_randr_apply_native()` 已能直接 `XRRSetCrtcConfig` + `XRRSetScreenSize`（免 xfsettingsd/xfconf），apply 生效没问题。
- `xfce_randr_save_output()` 本来负责"存配置"，但免 xfconf 改造后它成了 **no-op**（不落盘）→ 重启回默认分辨率。
- 它本要存的字段很全：per-output 的 **name / Active / Resolution(WxH) / RefreshRate / Rotation(度) / Reflection / Primary / Position(X,Y)**——正好是还原要的全部信息。
- apply 有两个入口：`display_setting_apply()`（Apply 按钮，**无确认框**，有 `TODO: Restore Confirmation Dialog`）+ `main.c:1116-1126` 的"变更→apply→10s 确认→否则回滚"流程。

###### 2.1.2.2、方案细化

**1、C 侧：把 no-op 的 save_output 换成"写文本文件"**
新增 `xfce_randr_save_to_file(XfceRandr*, const gchar *path)`（照 `save_output` 抄字段，`g_key_file` 或纯文本写出，**不碰 xfconf**）。在**确认成功后**调用：
- `display_setting_apply()`：`xfce_randr_apply()` 之后调一次；
- `main.c:1116-1126`：`if (!display_setting_timed_confirmation(...))` 的 **else 分支**（用户确认保留）调一次；回滚分支不写。
- 文件路径给个常量（如 `/etc/xfce4/display.conf` 或可配）。

**文件格式建议（每行一个 output，空格分隔，脚本好解析）：**
```
# name        active  mode        rate   rotate  reflect  primary  x     y
HDMI-1        1       1920x1080   60.00  normal  0        1        0     0
DP-1          1       1280x1024   75.00  normal  0        0        1920  0
```
（镜像 = 两 output 的 mode+pos 相同，天然覆盖；rotation 用 normal/left/right/inverted，reflect 0/X/Y/XY。）

**2、`bin/display-restore` 脚本（shell，~100 行）**
```
读 /etc/xfce4/display.conf → 逐行拼 xrandr：
  --output <name> --mode <WxH> [--rate <r>] [--rotate <rot>] [--reflect <refl>] [--primary] --pos <x>x<y>
  active=0 → --output <name> --off
末尾 --fb <maxW>x<maxH>（由各 output pos+mode 算）
无配置文件 → 直接 exit 0
```

**3、启动自动还原**
把 `display-restore` 加进 **X 会话启动**（rootfs-v3-dbg 是 openbox-autostart / 会话脚本；要在 X 起来之后、WM 之后跑）。容器/机器重启 → 自动 `xrandr` 还原上次配置。

###### 2.1.2.3、代码改动量评估
| 块 | 内容 | 行数 |
|---|---|---|
| C：`xfce_randr_save_to_file` + 头文件声明 | 照 save_output 抄字段写文件 | ~60-70 |
| C：两个 hook 调用（apply 按钮 + 确认成功分支） | 各 1 行 + 路径常量 | ~8-10 |
| `bin/display-restore` 脚本 | 解析 + xrandr + fb 计算 | ~90-110 |
| 启动集成 | openbox-autostart/会话脚本加一行 | ~5 |
| 落仓（patch 改 xfce4settings-xfconf-free.patch 或新增 `xfce4settings-display-persist.patch` + build.sh 钩子） | | ~10 |
| 文档 | 方案 + 验证 | ~40 |
| **合计** | | **~220 行** |

###### 2.1.2.4、几个要你拍板的点
1. **配置文件路径**：容器内 `/etc/xfce4/display.conf`（随容器重启存活；**容器 recreate 会丢**）还是挂载卷（如 `/_ext/...` 下，跨 recreate 存活）？
2. **持久化落点**：改现有 `xfce4settings-xfconf-free.patch`（同文件），还是**新增独立 patch**（我倾向新增，职责清晰）？
3. **rate/rotation/reflect**：是否都要还原（一般 rate + rotation + primary + pos 就够；reflect 很少用）。
4. **单屏/无多屏**：脚本无配置文件时 no-op（保持 X 默认）——可接受吧？

要我按这个开工就说一声（我按"新增独立 patch + 路径走可配 + rate/rotation/primary/pos 全还原"先做）。

##### 2.1.3、用户拍板（4 点）

1. 配置文件路径：**用户目录 `~/.config/xfce4/display.conf`**。
2. 落点：**新增独立 patch**（不动现有 xfconf-free patch）。
3. 还原字段：**rate / rotation / reflect / primary / pos 全部都要**。
4. 匹配策略：
   - **4a**：无配置文件 → 用 X 默认；单屏 + 有单屏配置 → 也对应还原。
   - **4b**：双屏/多屏配置、但只接了一个屏 → 该屏的 **x/y 起始坐标取最前（最小）**，其他参数不变，也做还原。
   - **4c**：多屏配置（如三个屏）、但只接了其中部分（如两个）→ **用 X 默认，不做还原**。

#### 2.2、实现与验证（2026-12-16 20:50）

##### 2.2.1、落地内容（3 个提交）

| 文件 | 内容 |
|---|---|
| `compile/src/v-xfce4/xfce4settings-display-persist.patch`（新增） | `xfce_randr_save_to_file()` 写 `~/.config/xfce4/display.conf`（`name active mode rate rotate reflect primary x y`）；`main.c` 加 `xds_save_display_config()` 及 **7 处 hook**（Apply 确认框确认分支、output 开关确认分支、primary 切换、单屏 1/2、镜像、扩展） |
| `compile/src/v-xfce4/display-restore`（新增，shell 4.4K） | 解析 conf → 拼 `xrandr`；含 4a/4b/4c 三策略；X 未就绪最多重试 10s |
| `compile/src/v-xfce4/build.sh` | 接入 display-persist patch（`grep xfce_randr_save_to_file` 幂等判重）+ 安装 `bin/display-restore` |

**启动集成不做**（2026-12-16 用户：到时候我自己搞）。

##### 2.2.2、构建验证（builder-thunar2，全新解压源码）

`rm -rf /tmp/xfce-build/xfce4-settings-4.12.4` 后跑 `TARGETPATH=/usr/local/static/xfce4 sh /src/v-xfce4/build.sh xfce4settings`：三个 patch（gtkbuilder / xfconf-free / display-persist）全部干净应用，静态链接 OK，`xx-verify --static` 通过，`strings` 含 `display.conf`，`bin/` 下有 `display-restore`。

##### 2.2.3、实跑验证（rootfs-v3-dbg 新容器 + Xvnc `:12`）

| 链路 | 结果 |
|---|---|
| GUI 改分辨率 → Apply → 确认框 Keep | `~/.config/xfce4/display.conf` 生成，内容 `VNC-0 1 1280x800 60.00 normal 0 1 0 0` ✅ |
| `xrandr` 改回 1024x768 → 跑 `display-restore` | 恢复到 **1280x800** ✅（日志 `restored from ... (1280x800)`） |

**GUI 自动化关键（复用 `11280955-cross-check01.md` 1.3/1.4 的做法，别再估坐标）**：

- **坐标一律用宿主 `tesseract` OCR 出 TSV 包围盒**（`tesseract shot.png out --psm 6 tsv` → `$7/$8/$9/$10` + 文本），不要按比例估推——本次估推点到了 Rotation 行（y≈620），真实 Resolution combo 在 y≈517。
- 窗口用 `xdotool windowfocus <id>`（**不是** `windowactivate`，openbox 无 `_NET_ACTIVE_WINDOW`）；点击须 XTEST 真实鼠标（`mousemove x y click 1`）。
- 截图落 `/_ext/tmp/` 共享目录，宿主 OCR；容器内无 python3/PIL 也能做（本机 hdmi 容器有，rootfs 没有）。


#### 2.3、配置文件细节问答：路径/内容、目录创建、写入失败（2026-12-16 21:54）

##### 2.3.1、用户提问原文

1. 配置文件的路径是啥？配置的内容又是啥？
2. 写配置文件的时候，如果上层目录没有，是否会创建？
3. 如果写入失败是怎么处理？是否有失败提示？失败的时候是否还让分辨率生效呢？

##### 2.3.2、答复（完整）

**1、路径与内容**

路径：`$XDG_CONFIG_HOME/xfce4/display.conf`，未设 `XDG_CONFIG_HOME` 时即 **`~/.config/xfce4/display.conf`**（`g_get_user_config_dir()` + `"xfce4"` + `"display.conf"`，patch:152-154）。

内容（纯文本，空格分隔，每行一个 output；首行注释）：

```
# name active mode rate rotate reflect primary x y
VNC-0 1 1280x800 60.00 normal 0 1 0 0
```

| 字段 | 含义 |
|---|---|
| name | RandR output 名（如 `VNC-0` / `HDMI-1`） |
| active | 1=启用；0=关闭（关闭时 mode 写 `-`、rate `0.00`） |
| mode | `宽x高`（当前选中的 mode，非旋转后尺寸） |
| rate | 刷新率，两位小数 |
| rotate | `normal` / `left` / `inverted` / `right` |
| reflect | `0` / `x` / `y` / `xy` |
| primary | 1=主屏 |
| x y | crtc 位置（原始值，还原时脚本统一按最小 x/y 归零） |

多屏就是多行（每行一个 output，顺序同 RandR 枚举）。

**2、上层目录不存在会不会创建**

会。`g_mkdir_with_parents(dir, 0755)`（patch:153）——`~/.config/xfce4` 整条路径缺哪层建哪层（连 `~/.config` 本身没有也会建）。

**3、写入失败怎么处理**

当前实现只打日志，不做任何 UI 提示，且不影响分辨率生效：

- `xfce_randr_save_to_file()` 用 `g_file_set_contents()`，失败返回 `FALSE` 并 `g_warning("Unable to save display configuration to %s", path)`（patch:85-86）；
- `main.c` 的 `xds_save_display_config()` 再补一句 `g_printerr("xds: failed to persist display config to %s\n", path)`（patch:157）；
- 两条都只进 **stderr**（容器里进 tinylog/启动日志），没有弹窗。

分辨率是否生效：是，照常生效。执行顺序是「`xfce_randr_apply_native()` 先改屏 → 10 秒确认框 → 用户点 Keep 才落盘」，落盘失败只意味着"下次重启还原不了"，本次改的屏不受影响，也不会回退。

失败场景主要是：磁盘满、目录/文件权限（如属主不是当前用户）、只读挂载。`g_file_set_contents` 是"写临时文件 + rename"语义，不会留下半截文件。

**结论**：现有行为已满足需要，不做额外增强（2026-12-16 用户拍板：暂不用额外处理）。可选的后续增强（未做）：① 失败时弹 `xfce_dialog_show_warning`；② 目录不可写时回退 `$XDG_RUNTIME_DIR` 或 `/tmp` 并提示"重启后不保留"。

## 二、geany 插件

### 1、geany 好用的插件（2026-12-19 14:34）

#### 1.1、问答原文与答复

**用户提问**：

> geany 有哪些好用的插件，

**答复**：

Geany 自带插件不算多，但有几个很实用，按用途归类：

**编辑增强**

- **Addons**：内置插件集，提供自动补全、日期插入、书签、选中行高亮、任务列表等。
- **Auto-closer**：自动补全括号、引号。
- **Code navigation**：跳转到定义、查找符号（部分功能在新版本里已内置）。
- **Line Operations**：行排序、去重、删除空行、反转行等。
- **Smart Tag**：在标签行内补全 HTML/XML 等标记。

**文件与目录**

- **File Browser**：侧边栏文件树/文件浏览。
- **Tree Browser**：目录树插件。
- **Project Organizer**：侧边栏项目文件浏览、项目内搜索。
- **Genius Paste**：从网络粘贴代码片段（pastebin）。

**编程辅助**

- **GeanyLua / GeanyPy / GeanySimple**：用脚本扩展编辑器。
- **GeanyVC**：Git/SVN/Mercurial 版本控制集成，可在菜单里 diff、commit、annotate。
- **Git**：轻量 Git 操作入口。
- **Debugger**：GDB 图形前端。
- **MultiTerm**：内嵌终端。
- **Split Window**：分屏查看/编辑同一文件。
- **Overview**：右侧代码缩略图。
- **Markdown**：Markdown 预览。
- **Spell Check**：拼写检查。
- **Send Selection to Terminal**：把选中文本发到终端执行。

**其他**

- **Export**：导出为 HTML/RTF/LaTeX。
- **Save Actions**：保存时自动执行整理/格式化等动作。
- **Commander**：双栏文件管理器。
- **Numbered Bookmarks**：编号书签跳转。

如果只是日常用，最推荐装：**Project Organizer、GeanyVC/Git、MultiTerm、Overview、File Browser、Line Operations、Split Window**。

注：Geany 插件通常要单独装对应发行版的 `geany-plugins` 包；自编静态 geany 若只编了主体，插件能否加载还取决于插件是否匹配同一版本/ABI。

#### 1.2、Ubuntu 22.04 插件安装方式、C 实现与 Lua 支持（2026-12-19 14:42）

**用户提问**：

> ubt22环境，这些插件都是怎么装的，插件是c实现？支持lua插件吗？

**答复**：

Ubuntu 22.04（jammy）里 Geany 插件直接从 apt 装，官方 `geany-plugins` 源包版本是 **1.38+dfsg-1**，和 apt 的 `geany 1.38-1` 配套。

##### 1.2.1、安装方式

系统仓库需启用 `universe`：

```sh
sudo apt update
# 全部装上（元包，会拉 40 多个 geany-plugin-* 子包）
sudo apt install geany-plugins
# 或按需单独装
sudo apt install geany-plugin-projectorganizer geany-plugin-vc \
  geany-plugin-git-changebar geany-plugin-lineoperations \
  geany-plugin-overview geany-plugin-treebrowser \
  geany-plugin-lua geany-plugin-markdown
```

装完在 Geany 里打开 **工具 → 插件管理器** 勾选启用（部分插件需重启 Geany）。插件 `.so` 装到 `/usr/lib/x86_64-linux-gnu/geany/`。

当前 ubt22 容器里 apt 版 geany 是 `1.38-1`（GTK 3.24 动态链接），自带内置插件有 `classbuilder / export / filebrowser / htmlchars / saveactions / splitwindow`；apt 装 `geany-plugins` 是往同一个目录加其余插件。

另外修正一下前面清单在 Ubuntu 22.04 的可装性：

- **GeanyPy**：jammy 仓库里没有 `geany-plugin-py`，要自己编译。
- **MultiTerm**：jammy 的 geany-plugins 里也没有对应子包。
- **Git 相关**：用 `geany-plugin-vc`（GeanyVC）和 `geany-plugin-git-changebar`；没有单独的 `geany-plugin-git`。

jammy 的 `geany-plugins` 元包依赖以下 41 个子包（`geany-plugins-common` 含翻译）：

```
geany-plugin-addons            geany-plugin-autoclose
geany-plugin-automark          geany-plugin-codenav
geany-plugin-commander         geany-plugin-ctags
geany-plugin-debugger          geany-plugin-defineformat
geany-plugin-doc               geany-plugin-extrasel
geany-plugin-gendoc            geany-plugin-geniuspaste
geany-plugin-git-changebar     geany-plugin-insertnum
geany-plugin-keyrecord         geany-plugin-latex
geany-plugin-lineoperations    geany-plugin-lipsum
geany-plugin-lua               geany-plugin-macro
geany-plugin-markdown          geany-plugin-miniscript
geany-plugin-numberedbookmarks geany-plugin-overview
geany-plugin-pairtaghighlighter geany-plugin-pg
geany-plugin-pohelper          geany-plugin-prettyprinter
geany-plugin-prj               geany-plugin-projectorganizer
geany-plugin-scope             geany-plugin-sendmail
geany-plugin-shiftcolumn       geany-plugin-spellcheck
geany-plugin-tableconvert      geany-plugin-treebrowser
geany-plugin-updatechecker     geany-plugin-vc
geany-plugin-vimode            geany-plugin-workbench
geany-plugin-xmlsnippets
```

##### 1.2.2、插件是 C 实现吗？

是。官方 `geany-plugins` 全部是 **C 语言**（GTK3 + GLib）写的，编译成共享库 `.so`，由 Geany 进程用 `dlopen` 加载，入口是 C 插件 API（`geanyplugin.h` 的 `plugin_set_info` / `plugin_init` 等）。

所以有 ABI 要求：

- jammy 的插件依赖虚拟包 `geany-abi-18432`，只能配 Ubuntu 自带的 `geany 1.38-1`（同 ABI 的动态 GTK3 构建）。
- 仓库里 `/usr/local/static/geany` 那种 musl 静态自编 Geany（GTK2/不同 ABI）不能直接加载 apt 的 `.so` 插件，得插件和 Geany 同源码版本/同 ABI 一起编译。

##### 1.2.3、支持 Lua 插件吗？

支持，但要区分"插件本身"和"写插件"：

- 装 `geany-plugin-lua`（插件名 **Lua Script**），它本身仍是 C 写的插件，内部嵌入 **Lua 5.1** 解释器（jammy 包依赖 `liblua5.1-0`）。
- 启用后可以把 `.lua` 脚本放到 `~/.config/geany/plugins/geanylua/`（可建 `events/` 放 `init.lua`、`saved.lua`、`opened.lua` 等事件脚本），Geany 的 **工具 → Lua Scripts** 菜单会列出脚本；增删脚本可能需要重启 Geany。
- 脚本能力走 GeanyLua 自己暴露的 API，不是直接写 C 插件 API；要深度扩展 Geany（新增停靠面板、复杂信号等）还是写 C 插件。
- 另外 jammy 还有 `geany-plugin-miniscript`（MiniScript 脚本插件），但随 Ubuntu 仓库版本较旧。

## 三、pasystray 托盘/通知亮色图标改造

### 1、托盘/通知图标亮色化评估与实施（2026-12-22 11:13）

#### 1.1、问答原文与答复

**用户提问**：

> b1.pasystray托盘/通知图标改用亮色系图标，desktop也用对应音量图标。前者的托盘图标它是根据音量动态的，当前是暗色系的在tint2环境显示效果不友好，看如何的调整思路？是改配置还是改代码？ 只回复，不开工。

**答复**：

结论：**只改配置基本不行，建议改代码（小改）**。原因是：

- pasystray 图标名写死在 `src/ui.c`：
  - `audio-volume-muted/low/medium/high`（麦克风同理 `microphone-sensitivity-*`）
  - 现有配置项只有 `--symbolic-icons`（`options.c`），只会把名字换成 `*-symbolic`，并没有“亮色/暗色/面板版”配置。
- 图标主题实际解析（以 Papirus 为例）：
  - `16x16/actions/audio-volume-*.svg` 是暗色 `#444444`（当前按 `audio-volume-high` 查到它）
  - `16x16/panel/audio-volume-*-panel.svg` / panel 目录下同名文件是亮色 `#dfdfdf`
  - `symbolic/status/audio-volume-*-symbolic.svg` 也可能是暗色 `#444444`
- `GtkStatusIcon` 在 tint2 托盘里不会按面板背景自动反色，只是把主题里查到的 pixbuf 交给托盘，所以拿到暗色就是暗色。
- 通知图标走 `mii->icon`（`pulseaudio_action.c` → `notify.c`），与托盘同一个名字；desktop 目前是 `Icon=pasystray`，静态不改的话也不会跟音量图标一致。

##### 1.1.1、两种方案对比

**方案 1：纯配置/主题（不改程序）**

- 在外部 Papirus 主题里把 `audio-volume-{muted,low,medium,high}` 覆盖成亮色版本（或统一使用亮色主题图标），desktop 改 `Icon=audio-volume-high`。
- 优点：零代码。
- 缺点：全局影响其他用同名图标的程序（pavucontrol 等）；依赖外部主题维护；当前 Papirus 的 `audio-volume-high` 默认命中的是 `actions` 暗色版，必须靠主题覆盖才会亮。

**方案 2：改代码（推荐，改动不大）**

1. `src/ui.c`：把 `volume_icon_names` / `mic_icon_names` 做成候选列表，优先亮色/panel 名，找不到再回退：
   - 例如四态各试 `audio-volume-high-panel` → `audio-volume-high-symbolic` → `audio-volume-high`
   - 用现有 `gtk_icon_theme_has_icon()` 探测（`ui_find_icon_name()` 已有类似逻辑）
2. `src/options.c` / `settings_t`：可加 `--icon-style=auto|light|dark` 或 `--panel-icons`（或默认 light/auto），tint2 环境默认拿亮色。
3. 托盘和通知自动同步：`ui_set_volume_icon()` 改完 `mii->icon` 后，`systray_impl_set_icon()` 和 `notify()` 都跟着用亮色名，无需单独改。
4. desktop：`data/pasystray.desktop` 的 `Icon=pasystray` 改为对应音量图标（静态 desktop 不能动态随音量，取代表态如 `audio-volume-high-panel` 或选定主题的亮色 `audio-volume-high`）。

##### 1.1.2、建议

建议走方案 2，在 `ui.c` 加亮色候选名探测 + 一个小开关，默认适配 tint2；外部主题不需要改，也不影响别的程序。如果你们愿意让外部 Papirus 主题统一覆盖 `audio-volume-*` 为亮色，那可以纯配置，desktop 用对应音量图标名即可，但要注意全局影响。

#### 1.2、方案 2 实现过程与验证（2026-12-22 11:53）

##### 1.2.1、实现明细

- 新增 `compile/src/v-pasystray/pasystray-light-icons.patch`（125 行）：
  - `src/ui.c`：新 `ui_try_icon_name()` / `ui_find_icon_name()` 候选探测：
    - `auto` / `light`：依次试 `<name>-panel` → `<name>-light` → `<name>`（Papirus `-panel` 为 `#dfdfdf` 亮色）
    - `dark`：只试 `<name>`（保持旧暗色行为）
    - `symbolic`：试 `<name>-symbolic` → `<name>`（兼容原 `-S/--symbolic-icons`）
    - 麦克风候选 `microphone-sensitivity-*` 找不到时按同风格回退到音量图标
  - `src/menu_info.h`：`settings_t` 增加 `const gchar *icon_style`
  - `src/options.c`：新增 `--icon-style=auto|light|dark|symbolic`（默认 `auto`；未显式指定且传 `-S` 时为 `symbolic`；非法值 warning 后回退 `auto`）
  - `data/pasystray.desktop`：`Icon=pasystray` → `Icon=audio-volume-high-panel`（亮色 panel 版）
- `compile/src/v-pasystray/build.sh`：在已有三补丁之后幂等应用 `pasystray-light-icons.patch`（`grep -q ui_try_icon_name src/ui.c` 判已打，patch 失败显式 exit 1）。

**落仓提交**（已推送 `feat/ai-260925`）：

| 文件 | 远端提交 |
|---|---|
| `compile/src/v-pasystray/pasystray-light-icons.patch` | `04615a11`（初版）/ `ec5c6170`（desktop 改亮色 `-panel`） |
| `compile/src/v-pasystray/build.sh` | `4bb15c85` |

##### 1.2.2、验证结果

| 项 | 结果 |
|---|---|
| 补丁按序应用（glade-types → i18n → no-icon-tooltip → light-icons） | 全部 apply OK（`options.c` offset 1 行、`ui.c` offset 25 行自动对齐） |
| 语法编译（builder-g224，`xx-clang -fsyntax-only` + gtk+-2.0 cflags + pulse/config 桩） | `ui.c` / `options.c` `SYNTAX_RC=0` |
| 图标候选探测（真实 Papirus 子集：`16x16/actions/audio-volume-high.svg` 暗色、`16x16/panel/` 亮色、`symbolic/status/` 暗色 symbolic） | `has audio-volume-high-panel=1`、`audio-volume-high=1`、`audio-volume-high-light=0`；`auto/light -> audio-volume-high-panel`、`dark -> audio-volume-high`、`symbolic -> audio-volume-high-symbolic` |
| 输出 desktop | patched source `data/pasystray.desktop` 的 `Icon=audio-volume-high-panel`（与托盘同为亮色 panel 图标体系；Papirus `has audio-volume-high-panel=1`） |

##### 1.2.3、未验证项

- 未做完整 pasystray 静态构建/链接及 tint2 托盘/通知实机截图验证：当前 `builder-g224` 无静态 pulse 栈（`/usr/local/static/pulseaudio/lib/libpulse*.a` 与 pulse 头文件），需在 CI/带 pulse 栈的构建环境重编后验收。
- 桌面图标已改为 `Icon=audio-volume-high-panel`（亮色）；若部署主题无 `-panel` 变体，desktop 需由外部主题提供同名图标或改回 `audio-volume-high`。

### 1.3、亮色改造回归修复：dunst 通知图标丢失 + 托盘 tooltip 彻底移除（2026-12-22 16:09）

**用户反馈（2026-12-22 16:09）**：

- 三章 1 节改造后 desktop tray 图标正常；托盘鼠标中键改音量时，dunst 通知没（白色）图标了——之前是有黑色图标显示的。
- 托盘鼠标悬停提示信息要彻底不要；之前改过，有时还会有。

**根因**：

| 问题 | 根因 |
|---|---|
| dunst 通知无图标 | 亮色改造后 `mii->icon` 变成 `audio-volume-*-panel`，`pulseaudio_update_volume_notification()` 仍把该名字原样传给 `notify()`。dunst 不走 GTK 图标主题，只在 `icon_path`（Papirus `16x16/devices`/`status`/`actions`）里找 `<name>.svg/png`；`panel` 目录不在其中（旧黑色图标来自 `actions/audio-volume-*.svg`）→ `-panel` 名字找不到 → 通知无图标。 |
| tray tooltip 有时还有 | `--no-icon-tooltip` 补丁只控制 `PA_CONTEXT_READY` 后的连接状态 tooltip；`systray_impl_create_statusicon()` 启动时无条件设置 `"connecting to server..."` 初始 tooltip，且 tooltip setter 仍会在状态变化时生效，导致初始/重连等时机仍会弹出。 |

**修复**（新增 `compile/src/v-pasystray/pasystray-notify-tooltip.patch`）：

- `src/ui.c` / `src/ui.h`：新增 `ui_icon_path()`，用 `gtk_icon_theme_lookup_icon()` 把主题图标名解析为实际文件路径（GTK2 用 `gtk_icon_info_free()`，GTK3 兼容 `g_object_unref()`）。
- `src/pulseaudio_action.c`：`pulseaudio_update_volume_notification()` 先把 `mii->icon` 解析为文件路径再传给 `notify()` / `notify_update()`；解析失败回退原图标名。通知侧因拿到 Papirus `panel` 目录下亮色 SVG 文件路径，dunst 直接按路径渲染白色图标；托盘仍用 `mii->icon` 主题名。
- `src/pulseaudio.c`：`PA_CONTEXT_READY` 不再构造/设置连接状态 tooltip，只调用 `systray_impl_set_has_tooltip(FALSE)`。
- `src/systray_impl.c`：移除启动时 `"connecting to server..."` 的 `gtk_status_icon_set_tooltip_text()`；`systray_impl_set_tooltip()` 改为 no-op；`systray_impl_set_has_tooltip()` 对 GtkStatusIcon/GtkImage 两个后端都强制 `FALSE`。tray tooltip 在本构建中彻底关闭（`-t/--no-icon-tooltip` 仍可传，向后兼容）。
- `compile/src/v-pasystray/build.sh`：light-icons 之后幂等应用新补丁（以 `grep -q "ui_icon_path" src/ui.c` 判已打，失败显式 `exit 1`）。

**验证**：

| 项 | 结果 |
|---|---|
| 新补丁在既有 4 补丁（glade-types → i18n → no-icon-tooltip → light-icons）之后应用 | `git apply --check` 通过 |
| builder-g224 `xx-clang -fsyntax-only -Wall`：`ui.c`、`systray_impl.c`、`pulseaudio_action.c`、`pulseaudio.c` | 全部 `RC=0`（仅 GTK2 头文件原有 deprecated warning） |
| `sh -n compile/src/v-pasystray/build.sh` | 通过 |
| 完整静态构建 + dunst/tint2 实机验证 | 待 CI/带 pulse 栈环境重编后验收（builder-g224 无静态 pulse 栈） |
