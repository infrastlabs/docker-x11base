#!/bin/sh
# NOTE: This script is expected to be run under Alpine Linux.
set -e
source /src/common.sh
export DOEXEC_CALLER="${DOEXEC_CALLER:-openbox}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Define software versions.
PANGO_VERSION=1.49.3
LIBXRANDR_VERSION=1.5.3
OPENBOX_VERSION=3.6.1
# Define software download URLs.
PANGO_URL=https://download.gnome.org/sources/pango/${PANGO_VERSION%.*}/pango-${PANGO_VERSION}.tar.xz
LIBXRANDR_URL=https://www.x.org/releases/individual/lib/libXrandr-${LIBXRANDR_VERSION}.tar.xz
OPENBOX_URL=http://openbox.org/dist/openbox/openbox-${OPENBOX_VERSION}.tar.xz

# Define software versions.
FONTCONFIG_VERSION=2.14.0
# Define software download URLs.
FONTCONFIG_URL=https://www.freedesktop.org/software/fontconfig/release/fontconfig-${FONTCONFIG_VERSION}.tar.gz

####################################
# export CC=xx-clang
# export CXX=xx-clang++
export CC=xx-clang-wrapper
# 2026-11-26: 提前拷 wrapper 到 /usr/bin——b_deps 组1 pango/libxrandr 并行, libxrandr(configure 用
#   CC=xx-clang-wrapper) 可能在 pango_meson() 拷 wrapper 前 configure → "xx-clang-wrapper: not found"
#   (configure: error: C compiler cannot create executables)。脚本一加载即拷。
# 2026-11-27 修正: 原「两个并行进程各自兜底, 无竞态」不成立——组1 的 pango/libxrandr 两分支 source 本脚本
#   同时 cp 同一文件, 后到者撞 "cp: can't open '/usr/bin/xx-clang-wrapper': File exists"(rc=1, set -e 退出),
#   8 并发实测 1/8 必现(顺序跑两次 cp 均 rc=0, 查不出)。两边拷的是同一内容 → 先判存在性, 不存在才 cp;
#   仍输掉那一次 cp 无害(赢家已就位), || true 吞掉否则 set -e 直接退出。
if [ ! -x /usr/bin/xx-clang-wrapper ] && [ -f "$SCRIPT_DIR/xx-clang-wrapper" ]; then
  \cp -a "$SCRIPT_DIR"/xx-clang-wrapper /usr/bin/ 2>/dev/null || true
  chmod +x /usr/bin/xx-clang-wrapper 2>/dev/null || true
fi

ROOT_DEST_DIR="/" #/tmp/xx-install> /
INS_PREFIX=$TARGETPATH
#final: $SRCROOT/fontconfig-install/usr/local/share/X11/xkb> /usr/local/static/tigervnc/usr/local/share/X11/xkb
FONTCONFIG_DEST_DIR="$SRCROOT/fontconfig-install"
FONTCONFIG_INS_PREFIX=$TARGETPATH

#
# Install required packages.
#
# log "Installing required Alpine packages..."
# apk --no-cache add \
#     curl \
#     build-base \
#     clang \
#     meson \
#     pkgconfig \
#     patch \
#     glib-dev \

# xx-apk --no-cache --no-scripts add \
#     g++ \
#     glib-dev \
#     glib-static \
#     fribidi-dev \
#     fribidi-static \
#     harfbuzz-dev \
#     harfbuzz-static \
#     cairo-dev \
#     cairo-static \
#     libxft-dev \
#     libxml2-dev \
#     libx11-dev \
#     libx11-static \
#     libxcb-static \
#     libxdmcp-dev \
#     libxau-dev \
#     freetype-static \
#     expat-static \
#     libpng-dev \
#     libpng-static \
#     zlib-static \
#     bzip2-static \
#     pcre-dev \
#     libxrender-dev \
#     graphite2-static \
#     libffi-dev \
#     xz-dev \
#     brotli-static \


# Copy the xx-clang wrapper.  Openbox compilation uses libtool.  During the link
# phase, libtool re-orders all arguments from LDFLAGS.  Thus, libraries are no
# longer between the -Wl,--start-group and -Wl,--end-group arguments.  The
# wrapper detects this scenario and fixes arguments.
function pango_meson(){
  export CC=xx-clang-wrapper
  # 2026-11-27: 同文件顶部(:35)同一坑的第二处——openbox() case(:300) 无条件调 pango_meson,
  #   group1 pango 分支与别的 openbox 分支可能并发进这里, 后到者撞 "File exists"(rc=1, set -e 退出)。
  #   内容一致 → 先判存在性, 输掉那次 || true 吞掉(细节见 3.5.1)。
  if [ ! -x /usr/bin/xx-clang-wrapper ]; then
    \cp -a "$SCRIPT_DIR"/xx-clang-wrapper /usr/bin/ 2>/dev/null || true
    chmod +x /usr/bin/xx-clang-wrapper 2>/dev/null || true
  fi

  # Create the meson cross compile file.
  echo "[binaries]
pkgconfig = '$(xx-info)-pkg-config'

[properties]
sys_root = '$(xx-info sysroot)'
pkg_config_libdir = '$(xx-info sysroot)/usr/lib/pkgconfig'

[host_machine]
system = 'linux'
cpu_family = '$(xx-info arch)'
cpu = '$(xx-info arch)'
endian = 'little'
" > $SRCROOT/meson-cross.txt
}

#
# Build pango.
# The static library is not provided by Alpine repository, so we need to build
# it ourself.
#
#     # g++ \
#     # glib-dev \
#     # glib-static \
# xx-apk --no-cache --no-scripts add \
#     fribidi-dev \
#     fribidi-static \
#     harfbuzz-dev \
#     harfbuzz-static \
function pango(){
  set -e   # doExec 调入口子 shell 会 set +e, 重启用保函数内失败即终止(否则吞错)
  mkdir -p $SRCROOT/pango
  log "Downloading pango..."
  # curl -s -L -f ${PANGO_URL} | tar -xJ --strip 1 -C $SRCROOT/pango
  down_catfile ${PANGO_URL} | tar -xJ --strip 1 -C $SRCROOT/pango

  # 2026-11-24 方案二交叉: xx_cross_init 已生成 $XX_CROSS_FILE（正确 cross-file: xx-clang + pkg_config_libdir
  # + cpu_family=march），用之; native/未设 TARGETPLATFORM（XX_CROSS_FILE 空）走旧路径 pango_meson(生成 $SRCROOT/meson-cross.txt)。
  local CROSS_CF=""
  if [ -n "$XX_CROSS_FILE" ]; then
    CROSS_CF="$XX_CROSS_FILE"
    log "pango: CROSS ($XX_TRIPLE) using $XX_CROSS_FILE"
  else
    pango_meson #call
    CROSS_CF=$SRCROOT/meson-cross.txt
  fi

  log "Configuring pango..."
  (
      cd $SRCROOT/pango && LDFLAGS= abuild-meson \
          -Ddefault_library=static \
          -Dintrospection=disabled \
          -Dgtk_doc=false \
          --cross-file "$CROSS_CF" \
          build \
  )

  log "Compiling pango..."
  if [ -n "$XX_CROSS_FILE" ]; then
    # 交叉只编 4 个库目标（meson compile 接目标名，不能接 .a 文件路径）:
    # 跳过 cxx-test（唯一 C++ 目标，stdlib 头不在 sysroot，交叉编不过）和 utils 二进制(pango-view 等)。
    meson compile -C $SRCROOT/pango/build pango-1.0 pangoft2-1.0 pangoxft-1.0 pangocairo-1.0
  else
    meson compile -C $SRCROOT/pango/build
  fi

  log "Installing pango..."
  if [ -n "$XX_CROSS_FILE" ]; then
    # 交叉: 工具二进制(pango-view)未编 → meson install 在 .a/.pc/头装完后才报错; 容错 + 校验 .a 兜底
    #（targeted build 只编 .a 目标，install 的 pango-view 缺失是预期内）。
    DESTDIR=$XX_SYSROOT meson install --no-rebuild -C $SRCROOT/pango/build || true
    for f in libpango-1.0.a libpangoft2-1.0.a libpangoxft-1.0.a libpangocairo-1.0.a; do
      test -f "$XX_SYSROOT/usr/lib/$f" || { log "pango install MISSING $f"; exit 1; }
    done
    # 2026-11-26: 交叉 meson install 只装了 pango-enum-types.h + 4 .a(工具二进制 pango-view 未编 → install 中途
    #   || true 吞错, 主 pango 头未装); Alpine pango-dev 亦无 pango-markup.h → gtkmm/pangomm C++ 编译
    #   "pango/pango-markup.h file not found"。补拷主 pango 头(pango_headers, 含 pango-markup.h)到 sysroot。
    mkdir -p "$XX_SYSROOT/usr/include/pango-1.0/pango"
    \cp -a $SRCROOT/pango/pango/*.h "$XX_SYSROOT/usr/include/pango-1.0/pango/"
  else
    DESTDIR=$(xx-info sysroot) meson install --no-rebuild -C $SRCROOT/pango/build
  fi
}

#
# Build libXrandr.
# The static library is not provided by Alpine repository, so we need to build
# it ourself.
#
function libxrandr(){
  set -e
  mkdir -p $SRCROOT/libxrandr
  log "Downloading libXrandr..."
  # curl -s -L -f ${LIBXRANDR_URL} | tar -xJ --strip 1 -C $SRCROOT/libxrandr
  down_catfile ${LIBXRANDR_URL} | tar -xJ --strip 1 -C $SRCROOT/libxrandr

  log "Configuring libXrandr..."
  (
      cd $SRCROOT/libxrandr && LDFLAGS= ./configure \
          --build=$(TARGETPLATFORM= xx-clang --print-target-triple) \
          --host=$(xx-clang --print-target-triple) \
          --prefix=/usr \
          --disable-shared \
          --enable-static \
          --enable-malloc0returnsnull \
  )

  log "Compiling libXrandr..."
  make -C $SRCROOT/libxrandr -j$(nproc)

  log "Installing libXrandr..."
  make DESTDIR=$(xx-info sysroot) -C $SRCROOT/libxrandr install
}

#
# Build fontconfig.
#
# Fontconfig is already built by an earlier stage in Dockerfile.  The static
# library will be used by Openbox.  We need to compile our own version to adjust
# different paths used by fontconfig.
# Note that the fontconfig cache generated by fc-cache is architecture
# dependent.  Thus, we won't generate one, but it's not a problem since
# we have very few fonts installed.
#
# log "Installing required Alpine packages..."
# repeatd<< @builder;
# xx-apk --no-cache add \
#     curl \
#     build-base \
#     clang \
#     pkgconfig \
#     gperf \
#     python3 \
#     font-croscore \
#     \
#     glib-dev \
#     g++ \
#     freetype-dev \
#     expat-dev expat-static
# 
# apk add expat-static
#
# Install Noto fonts.
# Only the fonts used by JWM are installed.
#
# log "Installing Noto fonts..."
# mkdir -p $SRCROOT/fontconfig-install${TARGETPATH}/share/fonts
# for FONT in Arimo-Regular Arimo-Bold
# do
#     \cp -v /usr/share/fonts/noto/$FONT.ttf $SRCROOT/fontconfig-install${TARGETPATH}/share/fonts/
# done

#
# Build fontconfig.
# The static library will be used by some baseimage programs.  We need to
# compile our own version to adjust different paths used by fontconfig.
# Note that the fontconfig cache generated by fc-cache is architecture
# dependent.  Thus, we won't generate one, but it's not a problem since
# we have very few fonts installed.
#
function fontconfig_drop1(){
  mkdir -p $SRCROOT/fontconfig
  log "Downloading fontconfig..."
  down_catfile ${FONTCONFIG_URL} | tar -xz --strip 1 -C $SRCROOT/fontconfig

  log "Configuring FONTCONFIG..."
  (
      cd $SRCROOT/fontconfig && ./configure \
          --build=$(TARGETPLATFORM= xx-clang --print-target-triple) \
          --host=$(xx-clang --print-target-triple) \
          --prefix=/usr \
          --with-default-fonts=${FONTCONFIG_INS_PREFIX}/share/fonts \
          --with-baseconfigdir=${FONTCONFIG_INS_PREFIX}/share/fontconfig \
          --with-configdir=${FONTCONFIG_INS_PREFIX}/share/fontconfig/conf.d \
          --with-templatedir=${FONTCONFIG_INS_PREFIX}/share/fontconfig/conf.avail \
          --with-cache-dir=/config/xdg/cache/fontconfig \
          --disable-shared \
          --enable-static \
          --disable-docs \
          --disable-nls \
          --disable-cache-build \
  )

  log "Compiling FONTCONFIG..."
  # make -C $SRCROOT/fontconfig -j$(nproc)
  # -lfontconfig  -lXft -lX11 -lxcb -lXau    -lXrender -lXdmcp   -lbrotlidec -lbrotlicommon
  flags="-static -lfreetype -lpng -lexpat -lxml2 -lz -lbz2"
  make LDFLAGS="$flags" -C  $SRCROOT/fontconfig -j$(nproc)

  # $SRCROOT/fontconfig-install/usr/share/xml/fontconfig
  log "Installing FONTCONFIG..."
  make DESTDIR=$FONTCONFIG_DEST_DIR -C $SRCROOT/fontconfig install

  # log "Installing fontconfig..."
  # cp -av $SRCROOT/fontconfig-install/usr $(xx-info sysroot)
}

#
# Build Openbox.
#
function openbox(){
  set -e
  pango_meson #call
  # 交叉: 清洗 sysroot 里所有 .la——libtool 按 .la 的裸 dependency_libs/libdir 把 -lXrandr/
  #   -lrsvg-2/-lcroco-0.6 展开成原生绝对路径(/usr/lib/libXrandr.a、/usr/local/lib/*.a, x86 EM:62)
  #   → "file in wrong format"。解法(同 x-tigervnc 攻坚): ①注释全部 dependency_libs; ②libdir 补
  #   $XX_SYSROOT 前缀。native(XX_CROSS_FILE 空)跳过, .la 不动。
  if [ -n "$XX_CROSS_FILE" ]; then
    find "$XX_SYSROOT/usr/lib" "$XX_SYSROOT/usr/local/lib" -maxdepth 1 -name "*.la" 2>/dev/null | while read -r _la; do
      sed -i 's/^dependency_libs=/#dependency_libs=/' "$_la"
      # 幂等: 只给裸 /usr/ 或 /usr/local/ 开头的 libdir 加前缀(已带 $XX_SYSROOT 的跳过, 防重复叠加)
      sed -i "s|^libdir='/usr/|libdir='$XX_SYSROOT/usr/|" "$_la"
      sed -i "s|^libdir='/lib/|libdir='$XX_SYSROOT/lib/|" "$_la"
    done
    log "openbox: sysroot .la 清洗完成(dependency_libs 注释 + libdir 加 sysroot 前缀)"
  fi
  env |egrep "FLAGS|clang"
  rm -rf $SRCROOT/openbox; mkdir -p $SRCROOT/openbox
  log "Downloading Openbox..."
  # curl -s -L -f ${OPENBOX_URL} | tar -xJ --strip 1 -C $SRCROOT/openbox
  down_catfile ${OPENBOX_URL} | tar -xJ --strip 1 -C $SRCROOT/openbox

  log "Patching Openbox..."
  patch -p1 -d $SRCROOT/openbox < "$SCRIPT_DIR"/disable-x-locale.patch
  patch -p1 -d $SRCROOT/openbox < "$SCRIPT_DIR"/menu-file-order.patch

  # The config.sub provided with Openbox is too old.  Get a recent one from
  # https://github.com/gcc-mirror/gcc/blob/master/config.sub
  cp -v "$SCRIPT_DIR"/config.sub $SRCROOT/openbox

  log "Configuring Openbox..."
  (
      #cd $SRCROOT/openbox && LIBS="$LDFLAGS" ./configure \

      # deps:
      #  pango libxrandr fontconfig
      #  
      cd $SRCROOT/openbox && \
          OB_LIBS="-lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lXrandr -lfontconfig -lfreetype \
            -lpng -lXrender -lexpat -lxml2 -lz -lbz2 -llzma -lbrotlidec -lbrotlicommon \
            -lintl -lfribidi -lharfbuzz -lpangoxft-1.0 -lpangoft2-1.0 -lpango-1.0 \
            -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lpcre -lgraphite2 -lffi"
          # view libs
          grep1=$(echo $OB_LIBS |sed "s^ -l^|lib^g" |sed "s^-lX11^libX11^g"); echo "grep1: $grep1"
          find /usr/lib |egrep "$grep1" |grep "\.a$" |sort

          # librsvg/imlib2/xcursor 的传递依赖：PKG_CHECK_MODULES 只取非 static 的 Libs:
          # （imlib2.pc 干脆没有 Requires，librsvg-2.0.pc 的 Requires 里没有 pangocairo），
          # .a 镜像里都有，只能手工补进 group。
          # 按 undefined reference 逐轮暴露的顺序：rsvg_handle_* → g_module_* →
          # mnt_find_mount_point → pixman_region32_* → pango_cairo_*
          OB_LIBS="$OB_LIBS -luuid -lXfixes -lX11-xcb -lxcb-shm \
            -ljpeg -lturbojpeg -ltiff -lwebp -lwebpdecoder -lwebpdemux -lwebpmux -lXdamage \
            -lrsvg-2 -lcroco-0.6 -lgmodule-2.0 -lmount -lblkid -lpixman-1 -lpangocairo-1.0"
          # LDFLAGS=
          # 交叉: rsvg-2/croco-0.6 等 .a 在 $XX_SYSROOT/usr/LOCAL/lib(非 usr/lib), xx-clang --sysroot 默认不搜
          #   usr/local/lib → link-test 报 cannot find -lrsvg-2 → "C compiler cannot create executables"。
          #   故 cross 下给 LDFLAGS 前置 sysroot usr/lib + usr/local/lib 两个 -L(native 空 → 原路径零影响)。
          LDFLAGS="${XX_CROSS_FILE:+-L$XX_SYSROOT/usr/lib -L$XX_SYSROOT/usr/local/lib }$LDFLAGS -Wl,--start-group $OB_LIBS -Wl,--end-group" LIBS="$LDFLAGS" ./configure \
          --build=$(TARGETPLATFORM= xx-clang --print-target-triple) \
          --host=$(xx-clang --print-target-triple) \
          --prefix=$INS_PREFIX \
          --datarootdir=$INS_PREFIX/share \
          --disable-shared \
          --enable-static \
          --disable-nls \
          --disable-session-management \
          --disable-startup-notification
  )

  log "Compiling Openbox..."
    #sed -i 's|--silent|--verbose|' $SRCROOT/openbox/Makefile
    make V=1 -C $SRCROOT/openbox -j$(nproc)
    # make LDFLAGS="-static" V=1 -C $SRCROOT/openbox -j$(nproc) ##still dyn

    #view
    ls -lh $SRCROOT/openbox/openbox/openbox
    ldd $SRCROOT/openbox/openbox/openbox

  log "Installing Openbox..."
  make DESTDIR=$ROOT_DEST_DIR -C $SRCROOT/openbox install

  # static-verify
  # $RUN xx-verify --static \
  #     $ROOT_DEST_DIR${INS_PREFIX}/bin/openbox \
  #     $ROOT_DEST_DIR${INS_PREFIX}/bin/obxprop
  # $RUN upx $ROOT_DEST_DIR${INS_PREFIX}/bin/openbox
  # $RUN upx $ROOT_DEST_DIR${INS_PREFIX}/bin/obxprop
  xx-verify --static $ROOT_DEST_DIR${INS_PREFIX}/bin/openbox
}

function apkdeps(){ #avoid mutli-build apk lock
  # apk add fribidi-dev fribidi-static ##@each
  log "Installing required Alpine packages..."
  apk --no-cache add \
    curl \
    build-base \
    clang \
    meson \
    pkgconfig \
    patch \
    glib-dev \
    intltool   #libcroco 的 autogen.sh 需要 intltoolize
  xx-apk --no-cache --no-scripts add \
    g++ \
    glib-dev \
    glib-static \
    fribidi-dev \
    fribidi-static \
    harfbuzz-dev \
    harfbuzz-static \
    cairo-dev \
    cairo-static \
    libxft-dev \
    libxml2-dev \
    libx11-dev \
    libx11-static \
    libxcb-static \
    libxdmcp-dev \
    libxau-dev \
    freetype-static \
    expat-static \
    libpng-dev \
    libpng-static \
    zlib-static \
    bzip2-static \
    pcre-dev \
    libxrender-dev \
    graphite2-static \
    libffi-dev \
    xz-dev \
    brotli-static \
    libxfixes-dev \
    libxcursor-dev \
    imlib2-dev \
    tiff-dev \
    libwebp-static

  apk add expat-static #fontconfig
  apk add util-linux-dev #librsvg: libmount.a/libblkid.a（-lmount -lblkid）
}

case "$1" in
cache)
    down_catfile ${PANGO_URL} > /dev/null
    down_catfile ${LIBXRAND_URL} > /dev/null
    down_catfile ${FONTCONFIG_URL} > /dev/null
    down_catfile ${OPENBOX_URL} > /dev/null
    ;;
full)
    # fontconfig
    doExec libxrandr || exit 1
    doExec pango || exit 1
    doExec openbox || exit 1
    ;;
b_deps)
    doExec apkdeps || exit 1
    apk add fontconfig-dev fontconfig-static

    ####all@u-gtk/build.sh b_deps
    # doExec_mark "openbox b_deps grp1"
    # doExec bash /src/openbox/build.sh libxrandr &
    # doExec bash /src/openbox/build.sh pango &
    # doExec env STATIC=yes bash /src/w-tint2/build.sh libcroco & #librsvg 前置，复用 w-tint2 脚本
    # wait
    # doExec_check || exit 1
    # doExec_mark "openbox b_deps grp2"
    # doExec env STATIC=yes bash /src/w-tint2/build.sh librsvg & #librsvg > libcroco；STATIC=yes 只出 .a
    # wait
    # doExec_check || exit 1
    # view libs
    find /usr/lib |egrep "libpango|libXrandr|libfontconfig" |grep "\.a$" |sort
    find /usr/local/lib |egrep "librsvg|libcroco" |grep "\.a$" |sort
    ;;
*) #compile
    oneBuild $1
    ;;          
esac
exit 0

# dbg:
# root@tenvm2:~# docker run -it --rm --privileged -v /mnt:/mnt2 infrastlabs/x11-base:builder bash
apk add gawk git
cd /mnt2/docker-x11base/compile/
ln -s $(pwd)/src /src
export GITHUB=https://hub.njuu.cf # nuaa, yzuu, njuu
git pull; bash src/openbox/build.sh b_deps
export TARGETPATH=${TARGETPATH:-/usr/local/static/openbox}
bash src/openbox/build.sh openbox

# # 改export CC=xx-clang-wrapper后 编译成功
# bash-5.1# ls $SRCROOT/openbox/openbox/openbox -lh
# -rwxr-xr-x    1 root     root        6.3M Dec  1 19:11 $SRCROOT/openbox/openbox/openbox

# 单独再跑，还是不行：C compiler cannot create executables
# 之前OK: build.sh.bk1.sh 执行后，再执行build.sh b_deps及openbox??


# OBOX-ERR.Guess:
# 一、apk 多处并发执行导致依赖未装? （否）
# 二、fontconfig 安装后a库未拷贝到/usr/lib?  (apk add fontconfig-static: ./configure错误过了)
#     fontconfig-static: << -luuid

