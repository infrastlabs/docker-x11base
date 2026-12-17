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
TARGETPATH=${TARGETPATH:-/usr/local/static/bulk-rename}
THUNAR_VER=1.6.18
SRC=$SRCROOT/xfce-build/Thunar-$THUNAR_VER
PATCH_DIR=$(dirname "$0")

# 静态链库集（照 v-xfce4 static_gtk_libs 精简：去掉 exo/xfce 系）
static_gtk_libs() {
  LIBS="-L${XX_LIBS_PREFIX:-}/usr/local/lib"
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

function bulkrename(){
  fetch_thunar
  apply_xfce4_patches
  apply_standalone_patch

  log "Compile (compat shim + 上游 renamer/sbr/thunarx 源码)..."
  local OBJDIR=$SRCROOT/bulk-rename-obj
  rm -rf $OBJDIR && mkdir -p $OBJDIR

  # 编译参数：compat 头目录（含 config.h / exo shim / thunar-file shim）+ 上游源码树
  local CFLAGS_BR="-DHAVE_CONFIG_H -DTHUNARX_COMPILATION -include $PATCH_DIR/compat/br-prelude.h -I$PATCH_DIR/compat -I$PATCH_DIR/include -I$SRC -I$SRC/plugins -I/usr/local/include \
    -DPACKAGE_LOCALE_DIR=\"$TARGETPATH/share/locale\" \
    $(PKG_CONFIG_PATH="$PKGCONF" pkg-config --cflags gtk+-2.0 gio-2.0)"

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

  log "Install desktop entry..."
  mkdir -p $TARGETPATH/share/applications
  cat > $TARGETPATH/share/applications/bulk-rename.desktop <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=Bulk Rename
Name[zh_CN]=批量重命名
Comment=Rename multiple files at once
Comment[zh_CN]=批量重命名多个文件
Exec=$TARGETPATH/bin/bulk-rename %F
Icon=thunar-bulk-rename
Terminal=false
Categories=Utility;FileTools;
MimeType=inode/directory;
EOF

  log "Verify (xx-verify --static)..."
  xx-verify --static $TARGETPATH/bin/bulk-rename || { log "xx-verify FAILED: bulk-rename"; exit 1; }
  log "All 1 binary static verified"
}

case "$1" in
  bulkrename|"") bulkrename ;;
  *) log "unknown target: $1 (use: bulkrename)"; exit 1 ;;
esac
