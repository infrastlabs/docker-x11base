#!/bin/sh
set -e
export DOEXEC_CALLER="${DOEXEC_CALLER:-v-pcmanfm}"
source /src/common.sh

# git clone https://hub.nuaa.cf/GNOME/atk #3.29 MiB 1985> ATK_2_36_0 1943
# git clone https://hub.nuaa.cf/GNOME/gtk #644.58 MiB 78343> 2.24.33 21885
# git clone https://hub.nuaa.cf/GNOME/gdk-pixbuf #177.02 MiB 6226> 2.42.8 6113
# git clone https://hub.nuaa.cf/lxde/menu-cache #297 commits


# tmux-3
# bash-5.1# history |grep "apk add"
#   949  apk x gdk-pixbuf-dev pango-dev
#libatk-1.0
#libatk
#atk
#gobject-introspection
#gobject-introspection-dev
#fontconfig-static
#  1411  history |grep "apk add"
# 
# 
# bash-5.1# apk x gdk-pixbuf-dev #@tmux-8
# (1/10) Installing shared-mime-info (2.1-r2)
# (2/10) Installing libwebp (1.2.2-r2)
# (3/10) Installing tiff (4.4.0-r4)
# (4/10) Installing gdk-pixbuf (2.42.8-r0)
# (5/10) Installing libwebp-dev (1.2.2-r2)
# (6/10) Installing xz-dev (5.2.5-r1)
# (7/10) Installing zstd-dev (1.5.0-r0)
# (8/10) Installing libtiffxx (4.4.0-r4)
# (9/10) Installing tiff-dev (4.4.0-r4)
# (10/10) Installing gdk-pixbuf-dev (2.42.8-r0)
# 
# bash-5.1# apk x atk
# (1/1) Installing atk (2.36.0-r0)
# 
# bash-5.1# apk x gobject-introspection-dev
# (1/2) Installing gobject-introspection (1.70.0-r1)
# (2/2) Installing gobject-introspection-dev (1.70.0-r1)
# 
# bash-5.1# apk x fontconfig-static
# (1/1) Installing fontconfig-static (2.13.1-r4)

# 2026-11-24 方案二交叉: pcmanfm 栈共用交叉环境(libfm→menu-cache→pcmanfm 全链)。
# 设置 CROSS_HOST/XX_DESTDIR 供各函数 configure 追加 --host、make install 加 DESTDIR(装 sysroot)。
# native(未设 TARGETPLATFORM): 变量留空 → 原路径零影响。
fm_cross(){
  CROSS_HOST=""; XX_DESTDIR=""
  if [ -n "$XX_CROSS_FILE" ]; then
    CROSS_HOST="--host=$(xx-info triple)"
    export CC=xx-clang
    export CXX=xx-clang++
    export PKG_CONFIG=/usr/bin/pkg-config
    export PKG_CONFIG_LIBDIR="$XX_SYSROOT/usr/lib/pkgconfig:$XX_SYSROOT/usr/local/lib/pkgconfig:$XX_SYSROOT/usr/share/pkgconfig"
    export PKG_CONFIG_SYSROOT_DIR="$XX_SYSROOT"
    unset PKG_CONFIG_PATH   # 顶部 native /usr/local 旧 .pc 抢先(同 gtk 坑②)
    XX_DESTDIR="DESTDIR=$XX_SYSROOT"
    log "fm: CROSS ($XX_TRIPLE)"
    # gpg-error 实测 lxtask+pcmanfm 都用→归公共 u-gtk(1.4.3 单次出入, 2026-11-27 验证); 不再本组件单次装
  fi
}

# libfm
function libfm(){
  export TARGETPATH=${TARGETPATH:-/usr/local/static/pcmanfm}
  fm_cross
  # 2026-11-24 交叉: libfm configure 硬查 libmenu-cache>=0.3.2 (native 靠 apk menu-cache-dev);
  #   sysroot 缺 .pc -> xx-apk menu-cache-dev 补(仅 is-cross; configure 仍需要 .pc，源码已不用 menu_cache)。
  [ -n "$XX_SYSROOT" ] && xx-apk add menu-cache-dev >/dev/null 2>&1
  # intltool #builder装过了？？ (调试img:没得)
  # apk update; apk add gtk-doc intltool vala \
  #  menu-cache-dev gtk+2.0-dev menu-cache-dev #1.1.0-r0


  log "Downloading libfm..."
  # down_catfile ${IMLIB2_URL} | tar -zx --strip 1 -C $SRCROOT/libfm
  branch="--branch=1.3.1" #1.3.2
  branch="--branch=1.4.1" # #ok with automake @alpine315; 2026-11-23 升级(配套 pcmanfm 1.4.0)
  rm -rf $SRCROOT/libfm; gitclone https://gitee.com/g-system/fk-libfm $SRCROOT/libfm $branch
  cd $SRCROOT/libfm
    # FIX: 默认 quick_exec=TRUE（desktop/可执行文件直接执行不弹确认框，2026-11-08）
    git apply /src/v-pcmanfm/libfm-quickexec.patch
    # 2026-11-23 项目场景: 屏蔽 cdrom/usb 侧栏设备（当下及项目用不着，按名称/挂载点过滤）
    git apply /src/v-pcmanfm/libfm-hide-cdrom-usb.patch
    # 261208: GAppInfo 改造——OpenWith 应用列表/去重换 GIO GAppInfo，弃 menu-cache（menu-cached daemon）
    git apply /src/v-pcmanfm/libfm-app-menu-gappinfo.patch
    # 261208: 补充——fm-file-info.c/.h menu_cache 函数加 ENABLE_MENU_CACHE 条件编译 + stub（configure 后 sed 注入=0）
    git apply /src/v-pcmanfm/libfm-menu-cache-stub.patch
    # attempted static link of dynamic object `/usr/lib/libmenu-cache.so'
    #ref_pcmanfm.md>> # 改动态编译：OK
    export LDFLAGS="-Wl,--strip-all -Wl,--as-needed"
    # export LDFLAGS="-static -Wl,--strip-all -Wl,--as-needed"

    #
    ##./autogen.sh: line 45: intltoolize: not found  ##1.3.2也不行
    # ./autogen.sh
    bash autogen.sh #错误同上
    # 2026-11-14: --disable-shared --enable-static——libtool 链 libfm-gtk.so 时报
    #   undefined reference to g_module_open: 方案A 后 gdk_pixbuf 的 loader(io-png/jpeg/svg)整链拉入需 g_module_*,
    #   但 gdk-pixbuf-2.0.la 不存在(meson 只产 .a), libtool 无法从 .la 的 dependency_libs 拿到 gmodule
    #   → make LIBS 补的 -lgmodule-2.0 只对 automake 主链接行生效, 不进 libtool .so 的 $deplibs → .so 必 undefined。
    #   库只被静态消费(pcmanfm cp libfm.a/libfm-gtk.a), 直接不产 .so 从源头消掉该链接阶段;
    #   make LIBS 补库仍保留(libfm-pref-apps 等可执行文件链接仍需要)。
    # 2026-11-23: --prefix=$TARGETPATH——PACKAGE_UI_DIR=$(datadir)/libfm/ui、PACKAGE_LOCALE_DIR=$(prefix)/locale
    #   默认编入 /usr/local（builder 路径），部署后 UI/locale 找不到 → 属性框/chooser 崩、菜单英文。
    #   库/头/.pc 仍手动装 /usr/local（build.sh 后段），prefix 只影响 UI/LOCALE 宏编入路径。
    ./configure --disable-shared --enable-static --prefix=$TARGETPATH $CROSS_HOST;
    # 261208: menu-cache 禁用——config.h 里不定义 ENABLE_MENU_CACHE（#ifdef 假=跳过 menu_cache 代码）
    sed -i '/^#define.*ENABLE_MENU_CACHE/d' config.h
    # 261208: 从生成的 Makefile 删 MENU_CACHE_CFLAGS（避免 -I/usr/include/menu-cache）
    find . -name Makefile -exec sed -i 's/$(MENU_CACHE_CFLAGS) //g' {} \; 2>/dev/null || true

  log "Compiling libfm..."
  # 2026-11-14: 方案A(自动注册)后 gdk_pixbuf loader(io-png/jpeg/svg + gdk-pixbuf-io 的 g_module_*)整链拉入,
  #   libfm-gtk 链接报 undefined(g_module_*/jpeg_*/png_*/rsvg_*)——make LIBS 补依赖(libfm 取 libs 非 --static 不展开 pc private);
  #   CI pcmanfm stage 已踩; 选 b(用户拍板): libfm 链接单点补。
  #   (2026-11-14 再修: --disable-shared 后 make 不再链 libfm-gtk.so, 但 libfm-pref-apps 等 bin_PROGRAMS
  #   动态链 libgtk-x11-2.0.so(apk menu-cache-dev 只有 .so) 仍报 g_module_open——非核心工具, -k 容忍;
  #   库已产出在 .libs/, make install 会因工具失败中断, 改手动 cp .a 到 /usr/local/lib。)
  # 261210: 从源头不编测试/演示/工具程序——src/tests 的 fm-path/file-search-cli-demo 是
  #   noinst_PROGRAMS(无条件收录, configure.ac:321), LDADD 只有 libfm.la+GIO_LIBS, 缺静态闭包
  #   → 各架构链接失败被本 warn 掩盖(多架构 CI 日志噪声)。产品只需 3 个 .a(工具由 libfm_tools 单独编),
  #   命令行变量清空各 program 变量(经 MAKEFLAGS 传子目录 make)根除; 详见 v-oth-impl03 二章3.4。
  make -k LDFLAGS="$LDFLAGS" LIBS=" -lgmodule-2.0 -ljpeg -lpng -lrsvg-2 -lcroco-0.6 -lxml2 -llzma" \
    bin_PROGRAMS= pkglib_LTLIBRARIES= noinst_PROGRAMS= EXTRA_PROGRAMS= 2>&1 \
    || log "make libfm warn (非核心工具失败可容忍, 静态库已产出)"

  log "Installing libfm..."
  # make install 因 libfm-pref-apps(工具)失败会中断 src/ 段 → .a 未装; 手动从 .libs/ 拷(静态库已生成)
  cp -a src/.libs/libfm.a src/.libs/libfm-gtk.a src/.libs/libfm-extra.a ${XX_SYSROOT:-}/usr/local/lib/ \
    || log "manual libfm .a copy warn"
  make install bin_PROGRAMS= noinst_PROGRAMS= EXTRA_PROGRAMS= ${XX_DESTDIR:-} >/dev/null 2>&1 || log "make install warn (工具失败可容忍, .a 已手动装)"
  # 2026-11-15 补: make install 因 bin_PROGRAMS(libfm-pref-apps/lxshortcut)失败中断 → 头文件只装了 fm-actions.h;
  #   手动平铺拷全部源码头文件到 /usr/local/include/libfm-1.0/(libfm 头互 include 为平铺式 "fm-xxx.h", 无子目录路径)。
  mkdir -p ${XX_SYSROOT:-}/usr/local/include/libfm-1.0
  find $SRCROOT/libfm/src -name "*.h" -exec cp -f {} ${XX_SYSROOT:-}/usr/local/include/libfm-1.0/ \; \
    || log "manual libfm headers copy warn (平铺拷贝)"
   # 2026-12-08 补: pcmanfm.c 用 #include <libfm/fm-gtk.h>(带 libfm/ 前缀), 但头文件平铺在 libfm-1.0/。
   #   make install 的 install-data-local 在 $TARGETPATH/include/ 建 libfm→libfm-1.0 软链, 但 sed 修正 .pc prefix 后
   #   Cflags 指向 /usr/local/include, 该处无 libfm/ → CI fatal error: 'libfm/fm-gtk.h' file not found。
   ln -sf libfm-1.0 ${XX_SYSROOT:-}/usr/local/include/libfm \
     || log "libfm symlink warn"
  # 2026-11-15 补: make install 中断 → pkg-config .pc 也没装(menu_cache/pcmanfm 的 configure 需 libfm-extra.pc/libfm.pc)——手动拷(prefix=/usr/local 与落点一致)
  mkdir -p ${XX_SYSROOT:-}/usr/local/lib/pkgconfig
  cp -f $SRCROOT/libfm/libfm.pc $SRCROOT/libfm/libfm-extra.pc $SRCROOT/libfm/libfm-gtk.pc ${XX_SYSROOT:-}/usr/local/lib/pkgconfig/ \
    || log "manual libfm .pc copy warn"

  \cp -a ${XX_SYSROOT:-}/usr/local/lib/libfm.a ${XX_SYSROOT:-}/usr/local/lib/libfm-gtk.a ${XX_SYSROOT:-}/usr/lib/ ##拷贝两个静态库到/usr/lib

  # 2026-11-23: libfm .pc 是 --prefix=$TARGETPATH 生成的（libdir=$TARGETPATH/lib），但库实际在 /usr/local/lib、
  #   头在 /usr/local/include——pcmanfm configure 用 libfm.pc 会找不到库；sed 修正 prefix 回 /usr/local。
  sed -i "s|$TARGETPATH|/usr/local|g" ${XX_SYSROOT:-}/usr/local/lib/pkgconfig/libfm.pc ${XX_SYSROOT:-}/usr/local/lib/pkgconfig/libfm-extra.pc ${XX_SYSROOT:-}/usr/local/lib/pkgconfig/libfm-gtk.pc 2>/dev/null || true

  # 2026-11-28(问题③, 用户拍板A): 交叉下运行时数据(UI/locale)装最终 $TARGETPATH(不带 DESTDIR/无 sysroot 前缀),
  #   否则落 sysroot 路径→最终镜像 /usr/local/static/pcmanfm 空。仅 .a/.pc/头装 sysroot(见上)。
  log "Install libfm UI (GtkBuilder file-prop.ui/app-chooser.ui 等，PACKAGE_UI_DIR=$TARGETPATH/share/libfm/ui；漏装则属性框/openwith 崩)..."
    mkdir -p $TARGETPATH/share/libfm/ui
    cp -f $SRCROOT/libfm/data/ui/*.ui $TARGETPATH/share/libfm/ui/ 2>/dev/null \
      || log "manual libfm ui copy warn"
    ls $TARGETPATH/share/libfm/ui/ 2>/dev/null | head

  log "Install libfm archivers/terminals list (PACKAGE_DATA_DIR=$TARGETPATH/share/libfm；make install 交叉不可靠漏装 data，漏 archivers.list 则右键无压缩项/压缩管理器列表空)..."
    cp -f $SRCROOT/libfm/data/archivers.list $SRCROOT/libfm/data/terminals.list $TARGETPATH/share/libfm/ 2>/dev/null \
      || log "manual libfm .list copy warn"
    ls -la $TARGETPATH/share/libfm/ 2>/dev/null | head

  log "Install libfm locale (静态 LOCALEDIR=$TARGETPATH/share/locale；libfm 域=libfm，右键菜单由 libfm 构建，漏装则菜单英文)..."
    if [ -d $SRCROOT/libfm/po ]; then
      for p in $SRCROOT/libfm/po/*.po; do
        lang=$(basename "$p" .po)
        mkdir -p $TARGETPATH/share/locale/$lang/LC_MESSAGES
        msgfmt "$p" -o $TARGETPATH/share/locale/$lang/LC_MESSAGES/libfm.mo 2>/dev/null \
          || log "libfm msgfmt warn: $lang"
      done
      log "libfm locales installed: $(ls $SRCROOT/libfm/po/*.po | wc -l) langs"
    fi
}

# lxde/menu-cache
# 
# /usr/bin/x86_64-alpine-linux-musl-ld: menu-compose.o:(.bss+0x30): multiple definition of `verbose'; main.o:(.bss+0x10): first defined here
# clang-12: error: linker command failed with exit code 1 (use -v to see invocation)
# 
# try: 先编译>> atk gdk-pixbuf gtk (错误依旧)
# openbox两个依赖项 (错误依旧) >> 改master (编译OK)
# pango:
# (1/7) Installing cairo-static (1.16.0-r5)
# (2/7) Installing expat-static (2.5.0-r0)
# (3/7) Installing fribidi-static (1.0.11-r0)
# (4/7) Installing glib-static (2.70.5-r0)
# (5/7) Installing graphite2-static (1.3.14-r0)
# (6/7) Installing harfbuzz-static (3.0.0-r2)
# (7/7) Installing libxml2-dev (2.9.14-r2)
# 
#   .a 在 $XX_SYSROOT/usr/local|usr/lib, 头在 $XX_SYSROOT/usr/local/include, $CC=xx-clang。
function libfm_tools(){
  fm_cross
  export TARGETPATH=${TARGETPATH:-/usr/local/static/pcmanfm}
  local S=$SRCROOT/libfm
  local L=/usr/local; local U=/usr
  [ -n "$XX_SYSROOT" ] && L=$XX_SYSROOT/usr/local && U=$XX_SYSROOT/usr
  log "Build libfm-pref-apps + lxshortcut (EXTRA_PROGRAMS, static)..."
  [ -f $S/src/Makefile ] || { log "libfm src/Makefile 缺失, 跳过工具构建"; return; }
  cd $S
  local GTKC=$(grep '^GTK_CFLAGS' src/Makefile | sed 's/^GTK_CFLAGS = //')
  local MCC=$(grep '^MENU_CACHE_CFLAGS' src/Makefile | sed 's/^MENU_CACHE_CFLAGS = //')
  local CF="-include $S/config.h -I$S/src -I$S/src/gtk -I$L/include/libfm-1.0 $GTKC $MCC -DPACKAGE_UI_DIR=\"$TARGETPATH/share/libfm/ui\" -DPACKAGE_LOCALE_DIR=\"$TARGETPATH/share/locale\""
  local OUT=/tmp/lfm-tools; rm -rf $OUT; mkdir -p $OUT
  ${CC:-gcc} -O2 $CF -c $S/src/glib-compat.c -o $OUT/glib-compat.o 2>/dev/null \
    || { log "libfm-pref-apps 编译失败(glib-compat)"; return; }
  ${CC:-gcc} -O2 $CF -c $S/src/gtk-compat.c -o $OUT/gtk-compat.o 2>/dev/null \
    || { log "libfm-pref-apps 编译失败(gtk-compat)"; return; }
  ${CC:-gcc} -O2 $CF -c $S/src/tools/libfm-pref-apps.c -o $OUT/libfm-pref-apps.o 2>/dev/null \
    || { log "libfm-pref-apps 编译失败"; return; }
  ${CC:-gcc} -O2 $CF -c $S/src/tools/lxshortcut.c -o $OUT/lxshortcut.o 2>/dev/null \
    || { log "lxshortcut 编译失败"; return; }
  # 2026-12-07: 交叉缺 -L$L/lib——librsvg/croco 在 sysroot /usr/local/lib（非 xx-clang 默认 sysroot /usr/lib），
  #   pcmanfm 主程序链接(行 LIBS0)有 -L${XX_SYSROOT:-}/usr/local/lib 而本函数漏 → arm64 链接失败（x64 成功）。
  local SYS="-L$L/lib -lXinerama -lXfixes -lXrandr -lgdk-x11-2.0 -lgtk-x11-2.0 -latk-1.0 -lgdk_pixbuf-2.0 -lrsvg-2 -lcroco-0.6 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig -lcairo -lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lfreetype -lpng -lXrender -lXcursor -lexpat -lxml2 -lz -lbz2 -llzma -lbrotlidec -lbrotlicommon -lintl -lfribidi -lharfbuzz -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lpcre -lgraphite2 -lffi -lgmodule-2.0 -lgpg-error -lpixman-1 -ljpeg -luuid -lmount -lblkid -lXcomposite -lXdamage"
  local ARCH="-Wl,--start-group $L/lib/libfm.a $L/lib/libfm-gtk.a $L/lib/libfm-extra.a $SYS -Wl,--end-group"
  mkdir -p $TARGETPATH/bin
  # 2026-12-07: 去 2>/dev/null——交叉链接失败曾被吞（仅 log "静态链接失败" 无原因），去重定向让 ld 错误可见。
  ${CC:-gcc} -static -Wl,--strip-all -o $TARGETPATH/bin/libfm-pref-apps \
    $OUT/libfm-pref-apps.o $OUT/glib-compat.o $OUT/gtk-compat.o $ARCH \
    || log "libfm-pref-apps 静态链接失败"
  ${CC:-gcc} -static -Wl,--strip-all -o $TARGETPATH/bin/lxshortcut \
    $OUT/lxshortcut.o $ARCH \
    || log "lxshortcut 静态链接失败"
  ls -lh $TARGETPATH/bin/libfm-pref-apps $TARGETPATH/bin/lxshortcut 2>/dev/null
  file $TARGETPATH/bin/libfm-pref-apps $TARGETPATH/bin/lxshortcut 2>/dev/null | head -2
}

#
# Build pcmanfm
#
# 
# checking whether the C compiler works... no
# configure: error: in `$SRCROOT/pcmanfm':
# configure: error: C compiler cannot create executables
# See `config.log' for more details
# 
# export TARGETPATH=/usr/local/static/pcmanfm
# LDFLAGS去 -static （一样错误）
# 
# 检查静态库;
# bash-5.1# find /usr/lib |grep pango |grep "\.a$"
# /usr/lib/libpangoxft-1.0.a
# /usr/lib/libpango-1.0.a
# /usr/lib/libpangocairo-1.0.a
# /usr/lib/libpangoft2-1.0.a
# 
# bash-5.1# find /usr/lib |egrep "g.*bject-2.0.a"
# /usr/lib/libgobject-2.0.a #少了gmodule-2.0
# 
# bash-5.1# find /usr/lib |grep Xcomposite
# /usr/lib/libXcomposite.so.1  #无静态库
# /usr/lib/libXcomposite.so.1.0.0
# # bash-5.1# apk x libxcomposite-dev
# (1/1) Installing libxcomposite-dev (0.4.5-r0)
# OK: 935 MiB in 321 packages
# bash-5.1# find /usr/lib |grep Xcomposite
# /usr/lib/libXcomposite.a
# 
function pcmanfm(){
  # libxcomposite-dev ##装后，手动configure:  C compiler cannot create executables错误过了;
  # apk update; apk add fontconfig-static libxcomposite-dev

  fm_cross
  log "Downloading PCMANFM..."
  rm -rf $SRCROOT/pcmanfm; # mkdir -p $SRCROOT/pcmanfm
  # down_catfile ${PCMANFM_URL} | tar -zx --strip 1 -C $SRCROOT/pcmanfm
  branch="--branch=1.4.0" #2026-11-23 升级
  rm -rf $SRCROOT/pcmanfm; gitclone https://gitee.com/g-system/fk-pcmanfm $SRCROOT/pcmanfm $branch #;
  log "Configuring PCMANFM..."
  cd $SRCROOT/pcmanfm #&& ./bootstrap;
    # FIX: 静态链接修复 (2026-11-05): 信号pipe读端非阻塞(问题3 SIGTERM不杀) + GTK类型强制注册(问题1+2 GtkBuilder加载失败)
    git apply /src/v-pcmanfm/pcmanfm-staticfix.patch
    # FIX: 中文 localedir (2026-11-06): Makefile.am 硬编码 PACKAGE_LOCALE_DIR=$(prefix)/share/locale, 忽略 --localedir
    git apply /src/v-pcmanfm/pcmanfm-localedir.patch
    # 261218: 内置自定义动作 uca（照 Thunar uca 功能：uca-model/menu/chooser/editor/icon-chooser）
    git apply /src/v-pcmanfm/pcmanfm-uca.patch
    # 正式出包默认 strip；调试时 PCMANFM_DEBUG=1 跳过 strip 保留符号（便于 gdb 验证）(2026-11-05)
    if test -n "$PCMANFM_DEBUG"; then
      export LDFLAGS="-Wl,--as-needed"
    else
      export LDFLAGS="-Wl,--strip-all -Wl,--as-needed"
    fi
    ./autogen.sh $CROSS_HOST
    # ./configure  --enable-static --prefix=$TARGETPATH
    # make
    # make LDFLAGS="-static --static -lImlib2 -L/usr/local/lib -lX11-xcb -lxcb-shm $OB_LIBS"
    # 
    # --enable-static --prefix=$TARGETPATH
    #  --enable-static
    OB_LIBS="-lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lfreetype -lpng -lXrender -lXcursor -lexpat -lxml2 -lz -lbz2 -llzma -lbrotlidec -lbrotlicommon -lintl -lfribidi -lharfbuzz -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lpcre -lgraphite2 -lffi" #ref tmux-3
    ex0="-lgmodule-2.0 -lgobject-2.0 -lgpg-error -lgraphite2 -lpixman-1 -ljpeg -luuid -lmount -lpcre -lblkid -lXcomposite"
    # -lXdamage注释也会用到;
    ex1="-lfontconfig -lgio-2.0 -lcairo    -lfm -lfm-gtk -lXdamage "
    # 2026-11-24 交叉: conftest/make 缺 -L$XX_SYSROOT/usr/local/lib (librsvg/croco 在 sysroot /usr/local/lib, 非默认路径) -> 加 -L (native XX_SYSROOT 空 -> /usr/local/lib 无害)
    # 261218: 若环境带静态 libexif（如先跑过 v-xfce4 b_deps），libfm 的 fm-thumbnail-loader 会引用 exif_*，需补 -lexif；干净 base 无 libexif 则不链。
    EXIF_OPT=""
    if [ -f "${XX_SYSROOT:-}/usr/local/lib/libexif.a" ] || [ -f "${XX_SYSROOT:-}/usr/lib/libexif.a" ]; then
      EXIF_OPT="-lexif"
    fi
    LIBS0=" -L${XX_SYSROOT:-}/usr/local/lib -lgdk-x11-2.0 -lgtk-x11-2.0 -latk-1.0 -lgdk_pixbuf-2.0 -lrsvg-2 -lcroco-0.6 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig $OB_LIBS $ex0 $ex1 $EXIF_OPT"
    LIBS="$LIBS0" ./configure --prefix=$TARGETPATH --localedir=$TARGETPATH/share/locale $CROSS_HOST

  log "Compiling PCMANFM..."
    # # x86_64-alpine-linux-musl/bin/ld: cannot find -lXdamage
    # make LDFLAGS="-static " 2>&1
    # # build.sh>> 手动make @tmux-8 OK;
    # # bash-5.1# ls src/pcmanfm -lh
    # # -rwxr-xr-x    1 root     root       37.6M Dec  1 04:16 src/pcmanfm
    # 
    # 正式出包默认 strip；调试时 PCMANFM_DEBUG=1 跳过 strip 保留符号（便于 gdb 验证）(2026-11-05)
    if test -n "$PCMANFM_DEBUG"; then
      log "PCMANFM DEBUG build (keep symbols for gdb)"
      LDFLAGS_MK="-static"
    else
      log "PCMANFM release build (strip)"
      LDFLAGS_MK="-static -Wl,--strip-all"
    fi
    make LDFLAGS="$LDFLAGS_MK" \
      LIBS="-Wl,--start-group -lXinerama -lXfixes -lXrandr $LIBS0 -Wl,--end-group" 2>&1 \
      || { log "PCMANFM build FAILED"; exit 1; }

  log "Install PCMANFM..."
    # 2026-11-28(问题③, 用户拍板A): 交叉下 make install 不带 DESTDIR→bin+share 装最终 $TARGETPATH
    #   (否则落 sysroot 路径→最终镜像 /usr/local/static/pcmanfm 空)。pcmanfm 仅产 bin+share 无 .a, 无需装 sysroot。
    # make;
    make install 2>&1 > /dev/null

  log "Install PCMANFM locale (静态 LOCALEDIR=$TARGETPATH/share/locale；po/ 各 .po 由 msgfmt 转 .mo——make 默认只产 .o，po 未生成 .mo，手装才带中文)..."
    if [ -d $SRCROOT/pcmanfm/po ]; then
      for p in $SRCROOT/pcmanfm/po/*.po; do
        lang=$(basename "$p" .po)
        mkdir -p $TARGETPATH/share/locale/$lang/LC_MESSAGES
        msgfmt "$p" -o $TARGETPATH/share/locale/$lang/LC_MESSAGES/pcmanfm.mo 2>/dev/null \
          || log "msgfmt warn: $lang"
      done
      log "locales installed: $(ls $SRCROOT/pcmanfm/po/*.po | wc -l) langs"
    fi

  log "Install PCMANFM uca (default uca.xml + independent gettext domain pcmanfm-uca.mo)..."
    mkdir -p $TARGETPATH/share/pcmanfm
    cp -f /src/v-pcmanfm/default-uca.xml $TARGETPATH/share/pcmanfm/uca.xml
    if [ -d /src/v-pcmanfm/po-uca ]; then
      for p in /src/v-pcmanfm/po-uca/*.po; do
        lang=$(basename "$p" .po)
        mkdir -p $TARGETPATH/share/locale/$lang/LC_MESSAGES
        msgfmt "$p" -o $TARGETPATH/share/locale/$lang/LC_MESSAGES/pcmanfm-uca.mo 2>/dev/null \
          || log "msgfmt warn (uca): $lang"
      done
      log "uca locales installed: $(ls /src/v-pcmanfm/po-uca/*.po | wc -l) langs"
    fi
    ls -lh $TARGETPATH/share/pcmanfm/uca.xml

  # view
  ls -lh $TARGETPATH/bin/pcmanfm
  # FIX: 产包需含UI(问题1+2): make install已装到TARGETPATH/share/pcmanfm/ui; 打包时须整体拷贝TARGETPATH(含share)
  ls $TARGETPATH/share/pcmanfm/ui/
  xx-verify --static $TARGETPATH/bin/pcmanfm #$SRCROOT/pcmanfm/src/pcmanfm
}

function apkdeps(){
  apk update; 
  apk add gtk-doc shared-mime-info \
    gobject-introspection-dev \
    \
    gtk-doc intltool vala \
      menu-cache-dev
}

case "$1" in
cache)
    # down_catfile ${XRDP_URL} > /dev/null
    # down_catfile ${FDKAAC_URL} > /dev/null
    ;;
full)
    doExec atk || exit 1
    doExec gdk-pixbuf || exit 1
    doExec gtk || exit 1 ##long-cost: 共历时766秒 (比首次手动长??)
    doExec libfm || exit 1
    # 2026-12-18 15:27: 停编 libfm-pref-apps / lxshortcut（功能鸡肋、实际用不到；两者各 ~14MB 静态 GTK2，打包白占 ~28MB）
    # 仅注释编译入口、函数 libfm_tools 保留（需要时手动 bash build.sh libfm_tools 可恢复）。
    # doExec libfm_tools || exit 1
    doExec pcmanfm || exit 1
    ;;
b_deps)
    # bash /src/openbox/build.sh apkdeps
    # bash /src/openbox/build.sh pango & ##needed by gtk
    # bash /src/openbox/build.sh libxrandr & #same: x-xrdp/build.sh
    # bash /src/xcompmgr/build.sh Xdamage &
    # wait
    # # 
    apkdeps
    # bash /src/v-pcmanfm/build.sh atk & #needed by gtk
    # bash /src/v-pcmanfm/build.sh gdk-pixbuf & #needed by gtk
    # wait
    # bash /src/v-pcmanfm/build.sh gtk
    doExec bash /src/v-pcmanfm/build.sh libfm || exit 1
    # 2026-12-18 15:27: 停编 libfm-pref-apps / lxshortcut（功能鸡肋、实际用不到；两者各 ~14MB 静态 GTK2，打包白占 ~28MB）
    # 仅注释编译入口、函数 libfm_tools 保留（需要时手动 bash build.sh libfm_tools 可恢复）。
    # doExec bash /src/v-pcmanfm/build.sh libfm_tools || exit 1 #tools: libfm-pref-apps/lxshortcut 静态

    # view x8; +libgdk
    # lost: Xrandr, atk, gtk
    find /usr/lib |egrep "libpango|Xrandr|Xdamage|libatk|pixbuf|libgdk|libgtk|libfm|menu-cache" |grep "\.a$" |sort
    # /usr/lib/libXdamage.a
    # /usr/lib/libXrandr.a
    # /usr/lib/libatk-1.0.a
    # /usr/lib/libfm-gtk.a
    # /usr/lib/libfm.a
    # /usr/lib/libpango-1.0.a
    # /usr/lib/libpangocairo-1.0.a
    # /usr/lib/libpangoft2-1.0.a
    # /usr/lib/libpangoxft-1.0.a
    ;;
*) #compile
    oneBuild $1
    ;;          
esac

# dbg:
# # root@tenvm2:~# docker run -it --rm --privileged -v /mnt:/mnt2 infrastlabs/x11-base:builder bash
# apk add gawk git
# cd /mnt2/docker-x11base/compile/
# ln -s $(pwd)/src /src
# export GITHUB=https://hub.njuu.cf # nuaa, yzuu, njuu
# git pull; bash src/v-pcmanfm/build.sh b_deps
# export TARGETPATH=${TARGETPATH:-/usr/local/static/pcmanfm}
# bash src/v-pcmanfm/build.sh pcmanfm

# # #gtk全部构建>> build.sh pcmanfm>> 生成pcmanfm静态文件成功
# # >>> Install PCMANFM...
# -rwxr-xr-x    1 root     root       37.1M Dec  1 19:23 /opt/base/bin/pcmanfm

# # 单独再重试，pcmanfm又出现依赖错: 
# # gdkscreen-x11.c:(.text+0xd69): undefined reference to `XineramaQueryScreens'
# # libgdk-x11-2.0.a(gdkscreen-x11.o): in function `_gdk_x11_screen_size_changed'

