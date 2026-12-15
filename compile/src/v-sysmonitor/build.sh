#!/bin/sh
set -e
source /src/common.sh
export DOEXEC_CALLER="${DOEXEC_CALLER:-v-sysmonitor}"

#
# Build gnome-system-monitor 2.28.2 (GTK2/gtkmm-2.4) 静态
#
# 组装容器 = builder-awe（主题/图标库 murrine/pixmap/rsvg/svg 在此；gtkmm 栈 + pulse 栈已拷入）。
# gconf patch：gsm 2.28 依赖 gconf-2.0（CORBA 配置守护进程，静态链无 ORBit2）→ 打补丁去掉，
#   偏好改 GKeyFile 存 ~/.config/gnome-system-monitor/procman.ini（见 gsm-gconf-keyfile.patch
#   的 src/gconf-shim.h：gconf-2.0 API 子集的 GKeyFile 实现，含 get/set/notify/dir_exists/list）。
#   dbus-glib-1 也从 PKG_CHECK_MODULES 去掉——gsm 的单实例用 Unix socket（bacon-message-
#   connection.c），代码实际不用 dbus。
# 依赖静态库：libgtop-2.40.0 + libwnck-2.30.7（libwnck 无 Xres 时条件编译降级，configure 输出
#   "XRes support: no"）。
# 版本 2.28.2 = 最后 GTK2 版。CXXFLAGS 需 -std=c++11（glibmm-2.48 头要求；configure 默认 -std=c++98
#   会报 sigc++/glibmm "requires C++11"）。
# 网络坑（2026-11-05）：容器外网不可达，host 下载 tarball docker cp 到 /tmp（离线复用）；
#   /_ext mount 直接可见（._ext 下的 .gsm / .gsm-deps）。
#
# 静态链（xx-clang++ -static）需额外：-lstartup-notification-1 -lxcb-util -lX11-xcb
#   （libwnck → libstartup-notification → xcb-util/X11-xcb），其余同 v-pavucontrol 的 LIBS0。
#
GNOME=https://download.gnome.org/sources

# 离线 tarball 优先 /tmp，否则 /_ext（docker mount），否则下载
fetch(){
  name=$1; path=$2
  mkdir -p $SRCROOT/gsm-deps
  for cand in $SRCROOT/gsm-deps/$name /_ext/home/headless/xm-zs01/docker-x11base/.gsm-deps/$name \
             /_ext/home/headless/xm-zs01/docker-x11base/.gsm/$name; do
    if [ -f "$cand" ]; then echo "use $cand"; cp "$cand" $SRCROOT/gsm-deps/$name; break; fi
  done
  if [ -f $SRCROOT/gsm-deps/$name ]; then
    echo "unpack $name (offline)"; 
    case $name in *.xz) tar xJf $SRCROOT/gsm-deps/$name -C $SRCROOT/gsm-build;; *.gz) tar xzf $SRCROOT/gsm-deps/$name -C $SRCROOT/gsm-build;; *) tar xjf $SRCROOT/gsm-deps/$name -C $SRCROOT/gsm-build;; esac
  else
    echo "download $name"; down_catfile $path | tar -xJ -C $SRCROOT/gsm-build 2>/dev/null || down_catfile $path | tar -xj -C $SRCROOT/gsm-build 2>/dev/null || down_catfile $path | tar -xz -C $SRCROOT/gsm-build
  fi
}

# 2026-11-24 方案二交叉: gsm 栈共用交叉环境(gtop/wnck/startup-notification/gsm 全链)。
# 设置 CROSS_HOST/XX_DESTDIR 供各函数 configure 追加 --host、make install 加 DESTDIR(装 sysroot)。
# native(未设 TARGETPLATFORM): 变量留空 → 原路径零影响。
sm_cross(){
  CROSS_HOST=""; XX_DESTDIR=""
  if [ -n "$XX_CROSS_FILE" ]; then
    CROSS_HOST="--host=$(xx-info triple)"
    export CC=xx-clang
    export CXX=xx-clang++
    export PKG_CONFIG=/usr/bin/pkg-config
    export PKG_CONFIG_LIBDIR="$XX_SYSROOT/usr/lib/pkgconfig:$XX_SYSROOT/usr/local/lib/pkgconfig:$XX_SYSROOT/usr/share/pkgconfig"
    export PKG_CONFIG_SYSROOT_DIR="$XX_SYSROOT"
    unset PKG_CONFIG_PATH   # 顶部 native /usr/local 旧 .pc 抢先(同 gtk 坑②)
    # 交叉 configure run-test 缓存: musl/glibc 下 realloc(NULL,0)/malloc(0)/mmap 均可用，
    #   AC_FUNC_* 在 cross 下不能 run（cannot run test program while cross compiling）→ 显式 yes。
    # 注: startup-notification 自检用 lf_cv_sane_*（非标准 ac_cv_func_*_0_nonnull，configure 实测）。
    export ac_cv_func_realloc_0_nonnull=yes
    export ac_cv_func_malloc_0_nonnull=yes
    export ac_cv_func_mmap_fixed_mapped=yes
    export lf_cv_sane_realloc=yes
    export lf_cv_sane_malloc=yes
    XX_DESTDIR="DESTDIR=$XX_SYSROOT"
    log "sm: CROSS ($XX_TRIPLE)"
  fi
}

# 2026-11-24 交叉: 旧源码树自带 config.sub(2011前后) 不识 aarch64-alpine-linux-musl
#   (configure: host system type Invalid configuration `aarch64-alpine-linux-musl') → 用 automake/autoconf 新版替换。
# 仅 is-cross 生效; native 零影响。须在 clone 后、configure 前于源码树根调用。
xx_config_sub_fix(){
  [ -n "$XX_CROSS_FILE" ] || return 0
  for f in config.sub config.guess; do
    cp /usr/share/automake-1.16/$f "$f" 2>/dev/null || cp /usr/share/autoconf/build-aux/$f "$f" 2>/dev/null || true
  done
}

build_gtop(){
  set -e   # doExec 调入口子 shell 会 set +e, 重启用保函数内失败即终止(否则吞错)
  sm_cross
  if [ -s ${XX_SYSROOT:-}/usr/local/lib/libgtop-2.0.a ]; then
    log "reuse existing libgtop-2.0.a (skip build)"; return 0
  fi
  log "Build libgtop-2.40.0 static..."
    mkdir -p $SRCROOT/gsm-build; rm -rf $SRCROOT/gsm-build/libgtop-2.40.0
    fetch libgtop-2.40.0.tar.xz $GNOME/libgtop/2.40/libgtop-2.40.0.tar.xz
    cd $SRCROOT/gsm-build/libgtop-2.40.0
    xx_config_sub_fix
    ./configure --enable-static --disable-shared --disable-introspection --prefix=/usr/local $CROSS_HOST >$OTHLOG/gtop-cfg.log 2>&1 || true
    make -j$(nproc) >$OTHLOG/gtop-make.log 2>&1 || true   # gir/introspect 用静态 glib 缺 -lpcre，会失败但 .a 已产出 (--disable-introspection 2026-12-04 试消 gir undefined)
    test -f lib/.libs/libgtop-2.0.a || { log "libgtop-2.0.a MISSING"; exit 1; }
    mkdir -p ${XX_SYSROOT:-}/usr/local/lib/pkgconfig ${XX_SYSROOT:-}/usr/local/include/libgtop-2.0
    cp lib/.libs/libgtop-2.0.a ${XX_SYSROOT:-}/usr/local/lib/
    cp libgtop-2.0.pc ${XX_SYSROOT:-}/usr/local/lib/pkgconfig/
    cp libgtopconfig.h ${XX_SYSROOT:-}/usr/local/include/libgtop-2.0/
    cp -r include/glibtop ${XX_SYSROOT:-}/usr/local/include/libgtop-2.0/
    cp glibtop.h ${XX_SYSROOT:-}/usr/local/include/libgtop-2.0/
    # glibtop.h:61 用无前缀 #include <glibtop_server.h>; 该头是平台相关(sysdeps/<plat>/), 需显式 cp linux 版。
    cp sysdeps/linux/glibtop_server.h ${XX_SYSROOT:-}/usr/local/include/libgtop-2.0/
    ls -lh ${XX_SYSROOT:-}/usr/local/lib/libgtop-2.0.a
}

build_wnck(){
  set -e
  sm_cross
  if [ -s ${XX_SYSROOT:-}/usr/local/lib/libwnck-1.a ]; then
    log "reuse existing libwnck-1.a (skip build)"; return 0
  fi
  log "Build libwnck-2.30.7 static (no Xres, conditional)..."
    mkdir -p $SRCROOT/gsm-build; rm -rf $SRCROOT/gsm-build/libwnck-2.30.7
    fetch libwnck-2.30.7.tar.xz $GNOME/libwnck/2.30/libwnck-2.30.7.tar.xz
    cd $SRCROOT/gsm-build/libwnck-2.30.7
    xx_config_sub_fix
    ./configure --enable-static --disable-shared --disable-gtk-doc --prefix=/usr/local $CROSS_HOST >$OTHLOG/wnck-cfg.log 2>&1 || true
    ./config.status >/dev/null 2>&1 || true
    # 2026-11-24 交叉: apk gdk.h 声明 gdk_error_trap_push/pop 为函数，但交叉 u-gtk 的 libgdk 只导出 IA__gdk_error_trap_push/pop
    #   （GDK_COMPILATION 内部别名）→ libwnck 引用裸 gdk_error_trap_* 在 gsm 链时未定义。编译期 -D 把裸名映射到 IA__（仅 is-cross；native 无此问题）。
    WNCK_CFLAGS=""
    [ -n "$XX_CROSS_FILE" ] && WNCK_CFLAGS="-Dgdk_error_trap_push=IA__gdk_error_trap_push -Dgdk_error_trap_pop=IA__gdk_error_trap_pop"
    make -j$(nproc) -C libwnck libwnck-1.la CFLAGS="$CFLAGS $WNCK_CFLAGS" >$OTHLOG/wnck-make.log 2>&1 || true  # 2026-12-04 A 路径：只编库目标跳过 noinst 测试程序（免 -ljpeg/-lxcb undefined）
    test -f libwnck/.libs/libwnck-1.a || { log "libwnck-1.a MISSING"; exit 1; }
    mkdir -p ${XX_SYSROOT:-}/usr/local/lib/pkgconfig ${XX_SYSROOT:-}/usr/local/include/libwnck-1.0/libwnck
    cp libwnck/.libs/libwnck-1.a ${XX_SYSROOT:-}/usr/local/lib/
    cp libwnck-1.0.pc ${XX_SYSROOT:-}/usr/local/lib/pkgconfig/
    cp libwnck/*.h ${XX_SYSROOT:-}/usr/local/include/libwnck-1.0/libwnck/
    ls -lh ${XX_SYSROOT:-}/usr/local/lib/libwnck-1.a
}

# startup-notification（libwnck → libstartup-notification → xcb-util/X11-xcb 传递依赖）。
# 纯 C autotools，装 /usr/local/lib（同 x-rofi build_dep），供 gsm 静态链 -lstartup-notification-1。
build_startup_notification(){
  set -e
  sm_cross
  if [ -s ${XX_SYSROOT:-}/usr/local/lib/libstartup-notification-1.a ]; then
    log "reuse existing libstartup-notification-1.a (skip build)"; return 0
  fi
  log "Build startup-notification-0.12 static..."
    mkdir -p $SRCROOT/gsm-build; rm -rf $SRCROOT/gsm-build/startup-notification-0.12
    fetch startup-notification-0.12.tar.gz \
      https://www.freedesktop.org/software/startup-notification/releases/startup-notification-0.12.tar.gz
    cd $SRCROOT/gsm-build/startup-notification-0.12
    xx_config_sub_fix
    ./configure --enable-static --disable-shared --prefix=/usr/local $CROSS_HOST >$OTHLOG/sn-cfg.log 2>&1 || true
    make -j$(nproc) LIBS="-lXau -lXdmcp" >$OTHLOG/sn-make.log 2>&1 || true
    make install ${XX_DESTDIR:-} >$OTHLOG/sn-inst.log 2>&1 || true
    # libtool install-exec 不装 .a(同 u-gtkmm 坑③) -> 手动 cp 兜底落 sysroot /usr/local/lib
    [ -f ${XX_SYSROOT:-}/usr/local/lib/libstartup-notification-1.a ] || cp "$(find . -name libstartup-notification-1.a 2>/dev/null | head -1)" ${XX_SYSROOT:-}/usr/local/lib/ 2>/dev/null || true
    xx_la_fix
    test -s ${XX_SYSROOT:-}/usr/local/lib/libstartup-notification-1.a || { log "libstartup-notification-1.a MISSING"; exit 1; }
    ls -lh ${XX_SYSROOT:-}/usr/local/lib/libstartup-notification-1.a
}

# gnome-icon-theme / gnome-doc-utils 是 data/构建工具，无 .a；pkg-config 检查需 .pc
stub_pc(){
  log "Create stub pc (gnome-icon-theme, gnome-doc-utils)..."
    printf "prefix=/usr\nexec_prefix=\${prefix}\ndatadir=\${prefix}/share\nName: GNOME Icon Theme\nDescription: GNOME Icon Theme data\nVersion: 2.15.3\n" > ${XX_SYSROOT:-}/usr/local/lib/pkgconfig/gnome-icon-theme.pc
    printf "prefix=/usr\nexec_prefix=\${prefix}\ndatadir=\${prefix}/share\nlibdir=\${exec_prefix}/lib\nincludedir=\${prefix}/include\nName: gnome-doc-utils\nDescription: GNOME documentation utilities\nVersion: 0.32.3\n" > ${XX_SYSROOT:-}/usr/local/lib/pkgconfig/gnome-doc-utils.pc
}

function gnome_system_monitor(){
  set -e
  sm_cross
  export TARGETPATH=${TARGETPATH:-/usr/local/static/gsm}
  if [ -n "$XX_CROSS_FILE" ]; then
    # 交叉: gtop/wnck .pc 现落 sysroot 标准位 /usr/local/lib/pkgconfig（已在 LIBDIR）→ 无需追加
    export PKG_CONFIG_LIBDIR="$PKG_CONFIG_LIBDIR"
  else
    export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:$PKG_CONFIG_PATH"
  fi
  # configure 测试程序用非 -static LDFLAGS（pavucontrol 式）；最终二进制手动 xx-clang++ -static
  export LDFLAGS="-Wl,--strip-all -Wl,--as-needed"

  stub_pc

  log "Download/unpack GSM (2.28.2 tarball)..."
    # 复用已就绪源码（configure 通过且 Makefile 已生成），避免每次 rm+重下（网络抖动/离线）
    if [ -f $SRCROOT/gsm-build/gsm/Makefile ] && [ -f $SRCROOT/gsm-build/gsm/src/procman.cpp ]; then
      log "reuse existing $SRCROOT/gsm-build/gsm source (skip download)"
    else
      rm -rf $SRCROOT/gsm-build/gsm; mkdir -p $SRCROOT/gsm-build
      # gsm 源码已在 /_ext/.gsm/gnome-system-monitor-2.28.2（已打 gconf patch）
      if [ -d /_ext/home/headless/xm-zs01/docker-x11base/.gsm/gnome-system-monitor-2.28.2 ]; then
        cp -r /_ext/home/headless/xm-zs01/docker-x11base/.gsm/gnome-system-monitor-2.28.2 $SRCROOT/gsm-build/gsm
      else
        mkdir -p $SRCROOT/gsm-build/gsm
        down_catfile $GNOME/gnome-system-monitor/2.28/gnome-system-monitor-2.28.2.tar.bz2 \
          | tar -xj --strip 1 -C $SRCROOT/gsm-build/gsm
        cd $SRCROOT/gsm-build/gsm
        git apply /src/v-sysmonitor/gsm-gconf-keyfile.patch 2>/dev/null \
          || patch -p1 < /src/v-sysmonitor/gsm-gconf-keyfile.patch 2>/dev/null || true
      fi
    fi
    cd $SRCROOT/gsm-build/gsm
    # 磁盘 tab 卡顿修复 patch（两分支统一应用；.gsm 源码亦不含，见 2026-11-08）
    git apply /src/v-sysmonitor/gsm-disk-icon-static.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-disk-icon-static.patch 2>/dev/null || true
    # 2026-11-17: tab 顺序调整（System 移最后 + 枚举顺序一致）+ 默认激活 Processes（强制 current_tab + CLAMP 边界修复，见 docs/2026/11170850-selected-app-use.md 1.2）
    git apply /src/v-sysmonitor/gsm-tab-order.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-tab-order.patch 2>/dev/null || true
    # 2026-11-18: 退出 segfault + 配置不生效修复（cb_app_delete 先停 timeout/置 quitting 标志，cb_timeout/cb_update_disks 防护；见 docs/2026/11170850-selected-app-use.md 1.4）
    git apply /src/v-sysmonitor/gsm-exit-crash.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-exit-crash.patch 2>/dev/null || true
    # 2026-11-18: 列配置持久化修复（destroy 期间 columns-changed 连发→save_tree_state 把递减/空 columns_order
    # 写入覆盖已存顺序→重开回默认；cb_columns_changed/cb_disk_columns_changed 加 gsm_procman_quitting 守卫；
    # 列显隐 field_toggled 的 set_visible 不触发 columns-changed→手动发信号持久化）
    git apply /src/v-sysmonitor/gsm-column-persist.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-column-persist.patch 2>/dev/null || true
    # 2026-12-15 CPU 占用优化（见 docs/2026/12151935-selected-app-modifyC.md 一.1.3/1.4）：
    #   A: maps/wnck 按列可见性守卫（默认两列隐藏→跳过最贵的 maps 读 + wnck X 往返）
    #   B1: 图 frames_per_unit 10→1（重绘 1fps，采集仍 1s 不失真）
    #   B2: 图渲染进持久 data_pixmap，expose 只 blit（不再全量重画 62 点）
    #   C3: COL_WCHAN 隐藏时跳过 kernel 读
    git apply /src/v-sysmonitor/gsm-cpu-opt.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-cpu-opt.patch 2>/dev/null || true
    # 2026-12-15 默认值改大（用户拍板：改到建议值最大值）：graph 1000→5000、update 3000→10000、disks 5000→10000；
    #   注意 gconf-shim 未设键返回 0 → 实际默认由 procman.cpp 的 MAX 钳位决定，故补丁同时改 procman.cpp 未设(<=0)默认 + schema 默认。
    git apply /src/v-sysmonitor/gsm-cpu-defaults.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-cpu-defaults.patch 2>/dev/null || true
    # 2026-12-16 进程表刷新 CPU 优化二（见 docs 一.1.7）：col_visible[] 泛化——隐藏列跳过 maps/wnck/wchan 采集 + GTK 更新；
    #   树视图改 GtkTreeModelSort 包底层 store（修"新进程不按排序插入"，gtk_tree_store_insert 无视排序）。
    git apply /src/v-sysmonitor/gsm-cpu-opt2.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-cpu-opt2.patch 2>/dev/null || true
    # 2026-12-16 进程表刷新优化三（libgtop 重实现核心）：stat 合并读——手读一次 /proc/<pid>/stat 解析
    #   state/ppid/utime/stime/nice/starttime/wchan，替代 libgtop 每进程 state+uid+time(各读 stat)+kernel(wchan) 多次读。
    git apply /src/v-sysmonitor/gsm-cpu-opt3.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-cpu-opt3.patch 2>/dev/null || true
    # 2026-12-16 优化四：缓存 uid（构造时设一次，刷新不再读目录stat）+ 静态列(USER/START_TIME)插入时设一次（刷新循环不 get/set）
    #   + 批量排序（刷新期间临时取消 sort，末尾重排一次，避免每行 row-changed 触发 GtkTreeModelSort 的 O(N) 重排 → O(N²)）。
    git apply /src/v-sysmonitor/gsm-cpu-opt4.patch 2>/dev/null \
      || patch -p1 < /src/v-sysmonitor/gsm-cpu-opt4.patch 2>/dev/null || true

  log "Configuring GSM (GTK2, static only)..."
    xx_config_sub_fix
    ./configure --enable-static --disable-shared --prefix=/usr/local/static/gsm $CROSS_HOST >$OTHLOG/gsm-cfg.log 2>&1 || true
    test -f Makefile || ./config.status >$OTHLOG/gsm-cs.log 2>&1
    test -f Makefile || { log "GSM configure FAILED"; tail -20 $OTHLOG/gsm-cfg.log; exit 1; }
    # 2.28.2 旧 automake：configure 未替换 GCONF_SCHEMAS_INSTALL_TRUE/FALSE 条件
    # （src/Makefile 残留 @...@ 字面量 → make "missing separator"）。只编对象，剥掉条件前缀即可
    # （install-data-local 规则冗余但仅 install 用，不影响编译；/_ext/.gsm 预打源码已失，落回官方 tarball 触发）。
    # 同时修 Makefile.in(模板, config.status 会再生成 Makefile)与 Makefile; 剥掉未替换的条件前缀
    sed -i 's/^@GCONF_SCHEMAS_INSTALL_TRUE@//; s/^@GCONF_SCHEMAS_INSTALL_FALSE@//' src/Makefile.in src/Makefile

  log "Compiling GSM objects (-std=c++11; link step later)..."
    make -j$(nproc) CXXLINK=true CFLAGS="-Os -fomit-frame-pointer" CXXFLAGS="-Wall -std=c++11 -Os -fomit-frame-pointer" \
      >$OTHLOG/gsm-make.log 2>&1 || true   # 2026-12-04 B 路径：CXXLINK=true 跳 CCLD（src/Makefile:408 用 $(CXXLINK) 非 gnome_system_monitor_LINK——gsm 无该变量，错名未生效；实测 CXXLINK=true 跳过，只编对象）
    test -f src/procman.o || { log "GSM objects MISSING"; exit 1; }

  log "Static-link GSM (direct, xx-clang++ -static)..."
    if [ ! -f /usr/lib/libgcc_s.a ]; then
      GCCDIR=$(dirname $(find /usr/lib/gcc -name libgcc.a | head -1)); cp $GCCDIR/libgcc.a /usr/lib/libgcc_s.a
    fi
    # GTK2 print 后端（file/lpr）由静态 libgtk 提供；gnome-system-monitor 不调用 gtk_print_*，
    # 这些 .o 不会被静态链自动拉取 → -Wl,-u 强制符号未定义从 libgtk.a 拉入真实后端
    # （替代早期 no-op 存根，同 v-pavucontrol，2026-11-08 gtk 重建后验证可链）。
    OB_LIBS="-lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lfreetype -lpng -lXrender -lXcursor -lexpat -lxml2 -lz -lbz2 -llzma -lbrotlidec -lbrotlicommon -lintl -lfribidi -lharfbuzz -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lpcre -lgraphite2 -lffi"
    ex0="-lgmodule-2.0 -lgobject-2.0 -lgpg-error -lgraphite2 -lpixman-1 -ljpeg -luuid -lmount -lpcre -lblkid -lXcomposite"
    ex1="-lfontconfig -lgio-2.0 -lcairo -lXdamage"
    LIBS0="-lgdk-x11-2.0 -lgtk-x11-2.0 -latk-1.0 -lgdk_pixbuf-2.0 -lrsvg-2 -lcroco-0.6 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig $OB_LIBS $ex0 $ex1"
    mkdir -p $TARGETPATH/bin
    # 2026-11-24 交叉: xcb-util 交叉产物经 make install DESTDIR=$XX_SYSROOT 落 sysroot /usr/local/lib（非源码树 $SRCROOT/xcb-util/src/.libs，那是 native 构建期路径）→ 与 startup-notification 共用 -L 即可
    cd $SRCROOT/gsm-build/gsm/src
    xx-clang++ -static -Wl,--strip-all -o $TARGETPATH/bin/gnome-system-monitor \
      *.o \
      -Wl,-u,_gtk_print_backend_file_init -Wl,-u,_gtk_print_backend_file_exit -Wl,-u,_gtk_print_backend_file_create \
      -Wl,-u,_gtk_print_backend_lpr_init -Wl,-u,_gtk_print_backend_lpr_exit -Wl,-u,_gtk_print_backend_lpr_create \
      -Wl,--start-group \
      -lgtkmm-2.4 -latkmm-1.6 -lgdkmm-2.4 -lgiomm-2.4 -lpangomm-1.4 -lglibmm-2.4 -lcairomm-1.0 -lsigc-2.0 \
      -L${XX_SYSROOT:-}/usr/local/lib \
      -lgtop-2.0 -lwnck-1 \
      -L${XX_SYSROOT:-}/usr/local/lib -lstartup-notification-1 -lxcb-util -lX11-xcb \
      -lXinerama -lXrandr -lXfixes -lstdc++ -lsupc++ -lgcc -lgcc_eh -lgthread-2.0 \
      $LIBS0 \
      -Wl,--end-group \
      -lintl || { log "GSM static-link FAILED"; exit 1; }

  log "Install GSM data (desktop + pixmaps; make install 会重链失败，手装)..."
    mkdir -p $TARGETPATH/share/applications $TARGETPATH/share/pixmaps/gnome-system-monitor
    sed "s/^_Name=/Name=/;s/^_Comment=/Comment=/" $SRCROOT/gsm-build/gsm/gnome-system-monitor.desktop.in \
      > $TARGETPATH/share/applications/gnome-system-monitor.desktop
    cp $SRCROOT/gsm-build/gsm/pixmaps/side.png $TARGETPATH/share/pixmaps/gnome-system-monitor/
    cp $SRCROOT/gsm-build/gsm/pixmaps/download.svg $SRCROOT/gsm-build/gsm/pixmaps/upload.svg $TARGETPATH/share/pixmaps/gnome-system-monitor/ 2>/dev/null || true

  log "Install GSM locale (静态 LOCALEDIR=$TARGETPATH/share/locale；po/ 各 .po 由 msgfmt 转 .mo——make 默认只产 .o，po 未生成 .mo，手装才带中文)..."
    if [ -d $SRCROOT/gsm-build/gsm/po ]; then
      for p in $SRCROOT/gsm-build/gsm/po/*.po; do
        lang=$(basename "$p" .po)
        mkdir -p $TARGETPATH/share/locale/$lang/LC_MESSAGES
        msgfmt "$p" -o $TARGETPATH/share/locale/$lang/LC_MESSAGES/gnome-system-monitor.mo 2>/dev/null \
          || log "msgfmt warn: $lang"
      done
      log "locales installed: $(ls $SRCROOT/gsm-build/gsm/po/*.po | wc -l) langs"
    fi

  log "Verify GSM..."
    file $TARGETPATH/bin/gnome-system-monitor
    xx-verify --static $TARGETPATH/bin/gnome-system-monitor || { log "GSM xx-verify FAILED"; exit 1; }
    strings $TARGETPATH/bin/gnome-system-monitor | grep -q "procman.ini" && echo "strings: procman.ini OK (gconf-shim)"
    strings $TARGETPATH/bin/gnome-system-monitor | grep -q "utilities-system-monitor" && echo "strings: icon OK"
    strings $TARGETPATH/bin/gnome-system-monitor | grep -q "MurrineRcStyle" && echo "strings: murrine OK"
    ls -lh $TARGETPATH/bin/gnome-system-monitor
}

case "$1" in
cache)
    # down_catfile $GNOME/gnome-system-monitor/2.28/gnome-system-monitor-2.28.2.tar.bz2 > /dev/null
    # down_catfile $GNOME/libgtop/2.40/libgtop-2.40.0.tar.xz > /dev/null
    # down_catfile $GNOME/libwnck/2.30/libwnck-2.30.7.tar.xz > /dev/null
    ;;
full)
    # 显式 || exit 1: 不依赖 set -e 隐式捕获——doExec 返回 rc, 任一失败立即退出
    # (尾部 exit 0 仅在所有 doExec 成功时到达; set -e 关掉/调用上下文变化也不掩盖)
    doExec build_gtop || exit 1
    doExec build_wnck || exit 1
    doExec build_startup_notification || exit 1
    doExec gnome_system_monitor || exit 1
    ;;
b_deps)
    # 静态库依赖检查
    echo "== gtop/wnck =="; ls /usr/local/lib/libgtop-2.0.a /usr/local/lib/libwnck-1.a 2>&1
    echo "== gtkmm stack =="; ls /usr/lib/libgtkmm-2.4.a /usr/lib/libglibmm-2.4.a 2>&1
    echo "== xcb-util (startup-notification 依赖) =="; ls $SRCROOT/xcb-util/src/.libs/libxcb-util.a 2>&1
    echo "== startup-notification =="; ls /usr/local/lib/libstartup-notification-1.a 2>&1
    ;;
*) #compile
    oneBuild $1
    ;;
esac
exit 0
