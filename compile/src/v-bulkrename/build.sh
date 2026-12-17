#!/bin/sh
set -e
export DOEXEC_CALLER="${DOEXEC_CALLER:-v-bulkrename}"
source /src/common.sh

#
# v-bulkrename —— thunar bulk-rename 剥离的独立程序（GTK2 静态，免 xfce/exo 依赖）
#
# 设计（2026-12-17，方案见 docs/2026/12111830-bulk-rename-standalone.md）：
#   1. 取上游 Thunar-1.6.18 源码（与 v-xfce4 同版本 = GTK2 最后版）
#   2. 先应用 v-xfce4 的 6 个 thunar 补丁（用户拍板：先应用已有补丁改造，再拆分）
#   3. 再应用本组件的 bulk-rename-standalone.patch：
#        - renamer dialog 去掉 launcher/properties-dialog/application/icon-factory 依赖
#        - thunarx 注册框架（plugin/GTypeModule）换成 GLib 标准宏
#        - sbr 枚举注册改用 g_enum_register_static
#   4. 用 compat/ 下的 shim 实现补上 ThunarFile/ThunarFileMonitor/ThunarIconRenderer/
#      XfceRc/exo 绑定 等最小 API（上游 renamer/sbr 源码逻辑零改动）
#   5. xx-clang 静态链（只链 gtk2/glib/gio/pcre 等基础库，无 exo/libxfce4ui/xfconf）
#
# 产物：$TARGETPATH/bin/bulk-rename
#
TARGETPATH=${TARGETPATH:-/usr/local/static/bulkrename}
THUNAR_VER=1.6.18
SRC=$SRCROOT/xfce-build/Thunar-$THUNAR_VER
PATCH_DIR=$(dirname "$0")

# 261218: 交叉编译环境（照 v-geany geany_cross / v-pcmanfm fm_cross）。
# is-cross 时：CROSS_HOST/XX_DESTDIR/XX_LIBS_PREFIX + pkg-config 走 sysroot；native 留空零影响。
bulk_cross(){
  CROSS_HOST=""; XX_DESTDIR=""; XX_LIBS_PREFIX=""
  if [ -n "$XX_CROSS_FILE" ]; then
    CROSS_HOST="--host=$(xx-info triple)"
    export CC=xx-clang
    export CXX=xx-clang++
    export PKG_CONFIG=/usr/bin/pkg-config
    export PKG_CONFIG_LIBDIR="$XX_SYSROOT/usr/local/lib/pkgconfig:$XX_SYSROOT/usr/lib/pkgconfig:$XX_SYSROOT/usr/share/pkgconfig"
    export PKG_CONFIG_SYSROOT_DIR="$XX_SYSROOT"
    unset PKG_CONFIG_PATH
    # 交叉 configure run-test 缓存（同 v-geany）
    export ac_cv_func_mmap_fixed_mapped=yes
    export ac_cv_func_realloc_0_nonnull=yes
    export ac_cv_func_malloc_0_nonnull=yes
    export ac_cv_prog_cc_cross=yes
    XX_DESTDIR="DESTDIR=$XX_SYSROOT"
    XX_LIBS_PREFIX="$XX_SYSROOT"
    log "bulkrename: CROSS ($XX_TRIPLE)"
  fi
}

# 静态链库集（照 v-xfce4 static_gtk_libs 精简：去掉 exo/xfce 系）
static_gtk_libs() {
  LIBS="-L${XX_LIBS_PREFIX:-}/usr/local/lib -L${XX_LIBS_PREFIX:-}/usr/lib"
  LIBS="$LIBS -Wl,--start-group -lgtk-x11-2.0 -lgdk-x11-2.0 -latk-1.0 -lgdk_pixbuf-2.0 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0"
  LIBS="$LIBS -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lgthread-2.0 -lgmodule-2.0 -lcairo -lfontconfig -lfreetype"
  LIBS="$LIBS -lXrender -lX11 -lXft -lXrandr -lintl -lfribidi -lharfbuzz -lexpat -lpthread -ldl -lm"
  LIBS="$LIBS -lgraphite2 -lXext -lXfixes -lXdamage -lXcomposite -lxcb -lXau -lXdmcp -lz -lbz2 -lpng16 -lbrotlidec -lbrotlicommon"
  LIBS="$LIBS -lpcre -lpixman-1 -luuid -lffi -lmount -lblkid -lxml2 -lrsvg-2 -lcroco-0.6 -lexif"
  LIBS="$LIBS -lXcursor -lXinerama -llzma -ljpeg -lbsd -lmd"
  LIBS="$LIBS -Wl,--end-group"
}

fetch_thunar() {
  if test -d $SRC; then
    log "Thunar source present, skip download"
  else
    mkdir -p $SRCROOT/xfce-build
    local TARBALL=$TARGETPATH/../.cache/Thunar-$THUNAR_VER.tar.bz2
    mkdir -p $(dirname "$TARBALL")
    test -s $TARBALL || down_catfile "https://archive.xfce.org/src/xfce/thunar/1.6/Thunar-$THUNAR_VER.tar.bz2" > $TARBALL
    tar xjf $TARBALL -C $SRCROOT/xfce-build || { log "THUNAR TARBALL EXTRACT FAILED"; exit 1; }
  fi
}

function libexif(){
  # 261218: b_deps 依赖——干净 base（alpine-builder-gtk224-3）无 libexif（apk 只有 .so 无 .a）→ 源码自建静态
  # 头 + libexif.a（照 v-xfce4 libexif；有则跳过）。sbr date-renamer 需要 exif-data.h/-lexif。
  # 交叉时经 CROSS_HOST/XX_DESTDIR 落 sysroot；native 落 /usr/local。
  bulk_cross
  local VER=0.6.23
  local LSRC=$SRCROOT/xfce-build/libexif-$VER
  local ROOT="${XX_SYSROOT:-}"
  local EXIF_H="$ROOT/usr/local/include/libexif/exif-data.h"
  local EXIF_A="$ROOT/usr/local/lib/libexif.a"
  if [ -f "$EXIF_H" ] && { [ -f "$EXIF_A" ] || [ -f "$ROOT/usr/lib/libexif.a" ]; }; then
    log "libexif static present ($ROOT), skip"
    return
  fi
  if test -d $LSRC; then
    log "libexif source present, skip download"
  else
    mkdir -p $SRCROOT/xfce-build
    local TARBALL=$TARGETPATH/../.cache/libexif-$VER.tar.bz2
    mkdir -p $(dirname "$TARBALL")
    test -s $TARBALL || down_catfile "https://github.com/libexif/libexif/releases/download/v$VER/libexif-$VER.tar.bz2" > $TARBALL
    tar xjf $TARBALL -C $SRCROOT/xfce-build || { log "LIBEXIF TARBALL EXTRACT FAILED"; exit 1; }
  fi
  log "Build libexif static (headers + libexif.a -> /usr/local)..."
  cd $LSRC
  CC=xx-clang CFLAGS="$CFLAGS" ./configure --prefix=/usr/local --enable-static --disable-shared --disable-nls $CROSS_HOST \
    || { log "LIBEXIF CONFIGURE FAILED"; exit 1; }
  make -j$(nproc) 2>&1 || { log "LIBEXIF BUILD FAILED"; exit 1; }
  make install $XX_DESTDIR 2>&1 || { log "LIBEXIF INSTALL FAILED"; exit 1; }
  test -f "$EXIF_H" && test -f "$EXIF_A" \
    || { log "LIBEXIF install incomplete ($ROOT)"; exit 1; }
  log "libexif static installed ($ROOT)"
}

# 先应用 v-xfce4 的 thunar 补丁（用户拍板：复用已有改造，再拆分）
apply_xfce4_patches() {
  local P=$PATCH_DIR/../v-xfce4
  # 幂等判重：icon-size-small 是本组补丁的唯一锚点（它最后应用）
  if grep -q "thunar_renamer_tool_button_label" $SRC/thunar/thunar-renamer-dialog.c; then
    log "v-xfce4 thunar patches already applied"
    return
  fi
  for f in thunar-static-dbus.patch thunar-static-uca.patch thunar-static-sbr.patch \
           thunar-icon-force-size.patch thunar-icon-size-small.patch thunar-network-hide.patch; do
    log "Apply v-xfce4 patch: $f"
    patch -p1 -d $SRC < "$P/$f" || { log "V-XFCE4 PATCH FAILED: $f"; exit 1; }
  done
}

apply_standalone_patch() {
  if grep -q "bulk-rename standalone" $SRC/thunar/thunar-renamer-dialog.c; then
    log "bulk-rename-standalone.patch already applied"
  else
    log "Apply bulk-rename-standalone.patch..."
    patch -p1 -d $SRC < "$PATCH_DIR/bulk-rename-standalone.patch" || { log "STANDALONE PATCH FAILED"; exit 1; }
  fi
}

# b_deps 依赖组：Thunar 源码下载/解包 → 6 个 v-xfce4 补丁 → standalone 补丁（串行链）
function prepare_thunar(){
  fetch_thunar
  apply_xfce4_patches
  apply_standalone_patch
}

function bulkrename(){
  bulk_cross
  local ROOT="${XX_SYSROOT:-}"
  test -f "$ROOT/usr/local/include/libexif/exif-data.h" && \
    { test -f "$ROOT/usr/local/lib/libexif.a" || test -f "$ROOT/usr/lib/libexif.a"; } \
    || { log "libexif static missing ($ROOT), run: build.sh b_deps"; exit 1; }
  grep -q "bulk-rename standalone" $SRC/thunar/thunar-renamer-dialog.c 2>/dev/null \
    || { log "Thunar source/patches missing ($SRC), run: build.sh b_deps"; exit 1; }

  log "Compile (compat shim + 上游 renamer/sbr/thunarx 源码)..."
  local OBJDIR=$SRCROOT/bulk-rename-obj
  rm -rf $OBJDIR && mkdir -p $OBJDIR

  # 编译参数：compat 头目录（含 config.h / exo shim / thunar-file shim）+ 上游源码树
  local CFLAGS_BR="-DHAVE_CONFIG_H -DTHUNARX_COMPILATION -include $PATCH_DIR/compat/br-prelude.h -I$PATCH_DIR/compat -I$PATCH_DIR/include -I$SRC -I$SRC/plugins -I${XX_LIBS_PREFIX:-}/usr/local/include \
    -DPACKAGE_LOCALE_DIR=\"$TARGETPATH/share/locale\" \
    -DPACKAGE_DATA_DIR=\"$TARGETPATH/share\" \
    $(pkg-config --cflags gtk+-2.0 gio-2.0)"

  local OBJS=""

  compile_one() { # src
    local src=$1
    local b=$(echo "$src" | sed 's|/|_|g; s|\.c$||')
    xx-clang -c "$src" -o "$OBJDIR/$b.o" $CFLAGS_BR || { log "COMPILE FAILED: $src"; exit 1; }
    OBJS="$OBJS $OBJDIR/$b.o"
  }

  # compat 层（含 compat/thunar/ 下的 enum-types 生成实现）
  for f in $PATCH_DIR/compat/*.c $PATCH_DIR/compat/thunar/*.c; do compile_one "$f"; done

  # renamer 套件（上游源码，零改动）
  for f in thunar-renamer-dialog.c thunar-renamer-model.c thunar-renamer-pair.c \
           thunar-renamer-progress.c thunar-abstract-dialog.c; do
    compile_one "$SRC/thunar/$f"
  done

  # thunarx 最小集
  for f in thunarx-renamer.c thunarx-file-info.c thunarx-renamer-provider.c; do
    compile_one "$SRC/thunarx/$f"
  done

  # sbr 6 renamer + provider + enum types
  for f in thunar-sbr-case-renamer.c thunar-sbr-date-renamer.c thunar-sbr-insert-renamer.c \
           thunar-sbr-number-renamer.c thunar-sbr-remove-renamer.c thunar-sbr-replace-renamer.c \
           thunar-sbr-provider.c thunar-sbr-enum-types.c; do
    compile_one "$SRC/plugins/thunar-sbr/$f"
  done

  log "Static-link bulk-rename (xx-clang -static)..."
  mkdir -p $TARGETPATH/bin
  static_gtk_libs
  xx-clang -static -Wl,--strip-all -o $TARGETPATH/bin/bulk-rename $OBJS $LIBS \
    || { log "BULK-RENAME STATIC LINK FAILED"; exit 1; }
  log "OK: bulk-rename"

  # ---- 多语言：po/*.po → share/locale/<lang>/LC_MESSAGES/Thunar.mo ----
  # 上游 thunar 的翻译域就是 "Thunar"（GETTEXT_PACKAGE），bulk-rename 沿用该域，
  # 因此可直接复用 Thunar-1.6.18/po/ 的 61 个语言包（含 zh_CN）。
  # 二进制编译期写死 LOCALEDIR=$TARGETPATH/share/locale，运行时由 main() 里
  # bindtextdomain(GETTEXT_PACKAGE, PACKAGE_LOCALE_DIR) 加载。
  log "Install locales (msgfmt: po/*.po → share/locale/*/LC_MESSAGES/Thunar.mo)..."
  if [ -d $SRC/po ]; then
    for p in $SRC/po/*.po; do
      lang=$(basename "$p" .po)
      mkdir -p $TARGETPATH/share/locale/$lang/LC_MESSAGES
      msgfmt "$p" -o $TARGETPATH/share/locale/$lang/LC_MESSAGES/Thunar.mo 2>/dev/null \
        || log "msgfmt warn: $lang"
    done
    log "locales installed: $(ls $SRC/po/*.po 2>/dev/null | wc -l) langs ($(ls $TARGETPATH/share/locale 2>/dev/null | wc -l) dirs)"
  else
    log "WARN: $SRC/po missing, skip locales"
  fi

  log "Install desktop entry (intltool-merge 合 po 翻译，61 语言)..."
  mkdir -p $TARGETPATH/share/applications
  # 照上游 Thunar-bulk-rename.desktop.in.in 的写法：Name/Comment/GenericName
  # 用 _ 前缀，intltool-merge 才会去 po/ 里取翻译（域 = Thunar，
  # 与 renamer 对话框同一套文案，含 zh_CN "批量重命名"）。
  cat > $SRC/bulk-rename.desktop.in <<EOF
[Desktop Entry]
_Name=Bulk Rename
_Comment=Rename Multiple Files
_GenericName=Bulk Rename
Exec=$TARGETPATH/bin/bulk-rename %F
Icon=thunar
Terminal=false
StartupNotify=true
Type=Application
Categories=Utility;FileTools;
MimeType=inode/directory;
EOF
  intltool-merge -d $SRC/po $SRC/bulk-rename.desktop.in \
    $TARGETPATH/share/applications/bulk-rename.desktop >/dev/null 2>&1 \
    || { log "WARN: intltool-merge failed, fallback to untranslated desktop"; \
         cp -f $SRC/bulk-rename.desktop.in $TARGETPATH/share/applications/bulk-rename.desktop; }
  rm -f $SRC/bulk-rename.desktop.in
  log "desktop installed: $TARGETPATH/share/applications/bulk-rename.desktop ($(grep -c '^Name\[' $TARGETPATH/share/applications/bulk-rename.desktop 2>/dev/null) translated names)"

  # ---- 窗口图标兜底文件：主题（Papirus 等）有 thunar 就用主题的；没有则回退
  #      程序自带的 share/bulkrename/icons/thunar.svg（br-main.c 的
  #      gtk_window_set_default_icon_from_file(PACKAGE_DATA_DIR "/bulkrename/icons/thunar.svg")）。
  #      图标取自 Papirus 16x16/apps/thunar.svg（灰砖头+树枝），随仓库 icon/ 分发。
  log "Install fallback window icon (icon/thunar.svg → share/bulkrename/icons/)..."
  mkdir -p $TARGETPATH/share/bulkrename/icons
  cp -f $PATCH_DIR/icon/thunar.svg $TARGETPATH/share/bulkrename/icons/thunar.svg \
    || { log "ICON INSTALL FAILED"; exit 1; }
  test -f $TARGETPATH/share/bulkrename/icons/thunar.svg \
    || { log "ICON MISSING AFTER INSTALL"; exit 1; }

  log "Verify (static)..."
  file $TARGETPATH/bin/bulk-rename
  if [ -n "$XX_CROSS_FILE" ]; then
    # 交叉真验: xx-verify 按 build 架构(amd64) 校验, 交叉产物(ARM) 必报 mismatch——用 file 判 static + 目标架构
    file $TARGETPATH/bin/bulk-rename | grep -qE "ARM.*statically linked" \
      || { log "file 非 ARM static"; exit 1; }
  else
    xx-verify --static $TARGETPATH/bin/bulk-rename || { log "xx-verify FAILED: bulk-rename"; exit 1; }
  fi
  log "All 1 binary static verified"
}

case "$1" in
  cache)
    ;;
  b_deps)
    # 依赖两条独立链并行：A) libexif 源码静态构建  B) Thunar 下载/解包 + 补丁（内部串行）
    bulk_cross
    doExec_mark "bulkrename b_deps: libexif + thunar source/patches (parallel)"
    doExec libexif &
    doExec prepare_thunar &
    wait
    doExec_check || exit 1
    ;;
  *) #compile
    oneBuild $1
    ;;
esac
