#!/bin/sh
set -e
export DOEXEC_CALLER="${DOEXEC_CALLER:-v-xfce4}"
source /src/common.sh

#
# v-xfce4 多模块静态构建（GTK2，模块参数调用：xfce4settings/thunar/ristretto）
#
# 依赖（静态库，需先就位）：
#   xfce 库栈：libxfce4util/xfconf/libxfce4ui/libxfce4kbd-private-2/exo-1/garcon（impl01 十章 §3-4）
#   dbus/dbus-glib（impl01 十章 §1-2）+ u-gtk GTK2 静态树 + xorg 栈
# 静态链：手动 xx-clang -static（impl01 十章 §5.4 库集，--start-group 全组）
# 中文方案 A：make localedir=/usr/share/locale 命令行覆盖（Makefile.am 用 $(localedir)；
#             --localedir configure 无效——configure.ac 未 AC_SUBST(localedir)，impl01 十章 §5.8）
# patch：xfce4settings-gtkbuilder-types.patch（gtk_builder 静态链类型注册坑，impl01 十章 §5.6）
#        thunar/ristretto 用 GtkUIManager 内嵌 .xml（exo-csource→.ui.h），无 GtkBuilder，不需 patch
#
# 2026-11-06 重构：模块化。thunar 1.6.3 / ristretto 0.8.5 同为 GTK2 最后版，共享 xfce 库栈。
#   - thunar：libthunarx 内链；全插件 disable（tpa/uca/wallpaper/apr/sbr）；GtkUIManager 内嵌 UI
#   - ristretto：前置 libexif 静态库（Alpine 无 -static 包，源码自建）；UI 手写+UIManager 内嵌
#   - 两者均：disable 可选依赖（exif/notify/gudev/startup-notification），LOCALEDIR 方案 A
#
# 2026-12-05 用户拍板「参考二章 dbus-glib 搞法」：xfce 库栈 + libexif 装默认系统目录 /usr/local
#   （非 /usr/local/static/ 出包目录）→ 其 .pc 落 /usr/local/lib|share/pkgconfig，不再被
#   Dockerfile `COPY ${STATIC} /rootfs${STATIC}` 当组件拷进 rootfs。dbus 仍 /usr/local/static/dbus（x-dbus 组件，未在本轮范围）。
PKGCONF="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:/usr/local/static/dbus/lib/pkgconfig"

# 静态链库集（thunar/ristretto 共用；含 -lexif 对 thunar 无害——未引用不拉入）
static_gtk_libs() {
  # xfce 库栈 + libexif 已装 /usr/local/lib（2026-12-05），下方 -L/usr/local/lib 覆盖，不再单列
  LIBS="-L${XX_LIBS_PREFIX:-}/usr/local/static/dbus/lib -L${XX_LIBS_PREFIX:-}/usr/local/lib"
  LIBS="$LIBS -Wl,--start-group -lexo-1 -lxfce4ui-1 -lxfconf-0 -lxfce4util -lexif -ldbus-glib-1 -ldbus-1"
  LIBS="$LIBS -lgtk-x11-2.0 -lgdk-x11-2.0 -latk-1.0 -lgdk_pixbuf-2.0 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0"
  LIBS="$LIBS -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lgthread-2.0 -lgmodule-2.0 -lcairo -lfontconfig -lfreetype"
  LIBS="$LIBS -lXrender -lX11 -lXft -lXrandr -lintl -lfribidi -lharfbuzz -lexpat -lpthread -ldl -lm"
  LIBS="$LIBS -lgraphite2 -lXext -lXfixes -lXdamage -lXcomposite -lxcb -lXau -lXdmcp -lz -lbz2 -lpng16 -lbrotlidec -lbrotlicommon"
  LIBS="$LIBS -lpcre -lpixman-1 -luuid -lffi -lmount -lblkid -lrsvg-2 -lcroco-0.6 -lxml2"
  LIBS="$LIBS -lXcursor -lXinerama -llzma -ljpeg -lbsd -lmd"
  LIBS="$LIBS -Wl,--end-group"
}

# 源码 tarball 获取（archive.xfce.org 文件名区分大小写；libexif 走 github releases——容器内 github
# 偶发不通，但 .a 已装则跳过下载）
fetch_src() { # name url
  local name=$1 url=$2
  if test -d $SRCROOT/xfce-build/$name; then
    log "source present, skip download"
  else
    mkdir -p $SRCROOT/xfce-build
    local TARBALL=$TARGETPATH/../.cache/$name.tar.bz2
    mkdir -p $(dirname "$TARBALL")
    test -s $TARBALL || down_catfile "$url" > $TARBALL
    tar xjf $TARBALL -C $SRCROOT/xfce-build || { log "TARBALL EXTRACT FAILED: $name"; exit 1; }
  fi
}

# 2026-11-24 方案二交叉: xfce 模块共用交叉环境（仿 u-gtkmm mm_cross）。
# 设 CROSS_HOST/XX_DESTDIR/XX_LIBS_PREFIX 供各函数: configure 追加 --host、make install 加 DESTDIR（装 sysroot）、
#   手工 xx-clang 静态链的 -L 前缀 sysroot（交叉产物 .a 在 sysroot 内，native 路径不可见）。
# native（未设 TARGETPLATFORM/XX_CROSS_FILE 空）: 变量留空 → 原路径零影响。
xf_cross(){
  CROSS_HOST=""; XX_DESTDIR=""; XX_LIBS_PREFIX=""
  if [ -n "$XX_CROSS_FILE" ]; then
    CROSS_HOST="--host=$(xx-info triple)"
    export CC=xx-clang
    export PKG_CONFIG=/usr/bin/pkg-config
    # 顶部 PKGCONF 是 native 路径（/usr/local/...）→ 交叉时前缀 sysroot（.pc 经 DESTDIR 落 sysroot）。
    #   守卫防重复调用二次前缀（sed 匹配 /usr/local 子串会再拼 sysroot → 双前缀）。
    case "$PKGCONF" in "$XX_SYSROOT"/*) ;; *) PKGCONF=$(echo "$PKGCONF" | sed "s|/usr/local|$XX_SYSROOT/usr/local|g");; esac
    # 关键: xfce 库栈 .pc 在 /usr/local/lib/pkgconfig（autotools 默认 $prefix/lib/pkgconfig）→ PKG_CONFIG_LIBDIR 必须含
    #   PKGCONF（sysroot 前缀），否则 xfconf/libxfce4ui 等 configure 找不到 libxfce4util-1.0.pc（"not found"）。
    export PKG_CONFIG_LIBDIR="$PKGCONF:$XX_SYSROOT/usr/lib/pkgconfig:$XX_SYSROOT/usr/local/lib/pkgconfig:$XX_SYSROOT/usr/share/pkgconfig"
    export PKG_CONFIG_SYSROOT_DIR="$XX_SYSROOT"
    unset PKG_CONFIG_PATH   # 顶部 native /usr/local 旧 .pc 抢先（同 u-gtk gtk 坑②）
    # 交叉 configure run-test 缓存: AC_FUNC_MMAP 的"working mmap"在 cross 下不能 run（cannot run test program
    #   while cross compiling）→ Linux mmap 可用，显式 yes（exo 实证）。只影响 cross 分支，native 不设。
    export ac_cv_func_mmap_fixed_mapped=yes
    XX_DESTDIR="DESTDIR=$XX_SYSROOT"
    XX_LIBS_PREFIX="$XX_SYSROOT"
    log "xfce: CROSS ($XX_TRIPLE)"
  fi
}

# 2026-11-25 交叉: autoconf AC_TRY_RUN(无 cross action) 在 cross 下报
#   "cannot run test program while cross compiling" 中断 configure（exo strftime %EY 实证；musl 支持 %EY 但
#   cross 不能 run → 置为 if-false(跳过为失败)，exo 用回退格式，构建不受影响）。
#   锚定 if test "$cross_compiling" = yes; then :（AC_RUN_IFELSE 专属），不误删 ac_fn_c_check_header 等头检查块。
# 仅 is-cross 生效；须在 configure 前于源码树根调用（对生成的 configure 打补丁）。
xx_runfix(){
  [ -n "$XX_CROSS_FILE" ] || return 0
  [ -f configure ] || return 0
  perl -0pi -e 's/(if test "\$cross_compiling" = yes; then :\s*)\{.*?\}\s*as_fn_error\s+\$\?\s+"cannot run test program while cross compiling.*?5;\s*\}\s*(else)/$1$2/gs' configure
  log "xx_runfix: configure cross run-test neutralized"
}

function xfce4settings(){
  local VER=4.12.4
  local SRC=$SRCROOT/xfce-build/xfce4-settings-$VER
  xf_cross

  log "Download xfce4-settings..."
  if test -d $SRC; then
    log "source present, skip download"
  else
    mkdir -p $SRCROOT/xfce-build
    TARBALL=$TARGETPATH/../.cache/xfce4-settings-$VER.tar.bz2
    mkdir -p $(dirname "$TARBALL")
    test -s $TARBALL || down_catfile https://archive.xfce.org/src/xfce/xfce4-settings/4.12/xfce4-settings-$VER.tar.bz2 > $TARBALL
    tar xjf $TARBALL -C $SRCROOT/xfce-build
  fi

  # gtkbuilder 静态链类型注册 patch（force-register glade 用到的 GType，避免 -O2+gc-sections 弃值被优化）
  PATCH_DIR=$(dirname "$0")
  if grep -q "force-register types" $SRC/dialogs/accessibility-settings/main.c; then
    log "gtkbuilder types patch already applied"
  else
    log "Apply gtkbuilder types patch..."
    patch -p1 -d $SRC < "$PATCH_DIR/xfce4settings-gtkbuilder-types.patch" || { log "GTKBUILDER PATCH FAILED"; exit 1; }
  fi

  # xfconf-free 直接应用 patch：xfce4-display-settings 免 xfsettingsd/xfconf daemon 依赖
  # （xfce_randr_apply_native 直接 XRRSetCrtcConfig；无 daemon 时降级不崩溃，仅硬件应用）
  if grep -q "xfce_randr_apply_native" $SRC/dialogs/display-settings/xfce-randr.c; then
    log "xfconf-free patch already applied"
  else
    log "Apply xfconf-free patch..."
    patch -p1 -d $SRC < "$PATCH_DIR/xfce4settings-xfconf-free.patch" || { log "XFCONF-FREE PATCH FAILED"; exit 1; }
  fi

  # display-persist：屏幕配置落盘（确认 Apply 后写 ~/.config/xfce4/display.conf），
  # 配合 bin/display-restore 脚本在会话启动时 xrandr 还原（2026-12-16，新独立 patch）。
  if grep -q "xfce_randr_save_to_file" $SRC/dialogs/display-settings/xfce-randr.c; then
    log "display-persist patch already applied"
  else
    log "Apply display-persist patch..."
    patch -p1 -d $SRC < "$PATCH_DIR/xfce4settings-display-persist.patch" || { log "DISPLAY-PERSIST PATCH FAILED"; exit 1; }
  fi

  log "Configure..."
  cd $SRC
  ./configure --prefix=$TARGETPATH --enable-static --disable-shared \
    --enable-nls --disable-gtk-doc --disable-libnotify $CROSS_HOST \
    LDFLAGS="$LDFLAGS" \
    PKG_CONFIG_PATH="$PKGCONF" \
    || { log "CONFIGURE FAILED"; exit 1; }

  # 只编 .o 不触发 CCLD 链接：automake 链接走 libtool 依赖 .la（libICE.la 等缺失）→ 静态链必败，
  # 刷海量 "undefined reference"（CI 日志 570 条）。改为 make 只编对象目标（$OBJS），不尝试链接；
  # 最终二进制走下方手动 xx-clang 静态链（CCLD 失败本就是"expected，只用 .o"，见 log）。
  OBJS="xfce4_display_settings-main.o xfce4_display_settings-display-name.o xfce4_display_settings-edid-parse.o xfce4_display_settings-foo-marshal.o xfce4_display_settings-scrollarea.o xfce4_display_settings-xfce-randr.o"
  log "Make 只编对象 (localedir=/usr/share/locale，不触发 CCLD 链接)..."
  # 其余 9 个二进制屏蔽（只留 xfce4-display-settings），注释保留不删——需要时取消注释并入 for 列表：
  # for d in xfsettingsd xfce4-settings-editor xfce4-settings-manager \
  #          dialogs/display-settings dialogs/appearance-settings dialogs/keyboard-settings \
  #          dialogs/mime-settings dialogs/mouse-settings dialogs/accessibility-settings; do
  for d in dialogs/display-settings; do
    make -C $d clean localedir=$TARGETPATH/share/locale >/dev/null 2>&1 || true
    make -C $d localedir=$TARGETPATH/share/locale $OBJS 2>&1 || log "make $d objects FAILED (need .o for manual link)"
  done

  log "Static-link 1 binary (xx-clang -static)..."
  mkdir -p $TARGETPATH/bin
  LIBS="-L${XX_LIBS_PREFIX:-}/usr/local/static/dbus/lib -L${XX_LIBS_PREFIX:-}/usr/local/lib"
  LIBS="$LIBS -Wl,--start-group -lexo-1 -lgarcon-gtk2-1 -lgarcon-1 -lxfce4ui-1 -lxfce4kbd-private-2 -lxfconf-0 -lxfce4util -ldbus-glib-1 -ldbus-1"
  LIBS="$LIBS -lgtk-x11-2.0 -lgdk-x11-2.0 -latk-1.0 -lgdk_pixbuf-2.0 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0"
  LIBS="$LIBS -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lgthread-2.0 -lcairo -lfontconfig -lfreetype"
  LIBS="$LIBS -lXrender -lX11 -lXft -lXrandr -lintl -lfribidi -lharfbuzz -lexpat -lpthread -ldl -lm"
  LIBS="$LIBS -lgraphite2 -lXext -lXfixes -lXdamage -lXcomposite -lxcb -lXau -lXdmcp -lz -lbz2 -lpng16 -lbrotlidec -lbrotlicommon"
  LIBS="$LIBS -lpixman-1 -luuid -lpcre -lffi -lmount -lblkid -lgmodule-2.0 -lrsvg-2 -lcroco-0.6 -lxml2"
  LIBS="$LIBS -lXcursor -lXinerama -llzma -ljpeg -lbsd -lmd"
  LIBS="$LIBS -Wl,--end-group"

  link_bin() { # dir out objs...
    local dir=$1 out=$2; shift 2
    ( cd $SRC/$dir && xx-clang -static -Wl,--strip-all -o $TARGETPATH/bin/$out "$@" $LIBS ) \
      || { log "STATIC LINK FAILED: $out"; exit 1; }
    log "OK: $out"
  }

  link_bin dialogs/display-settings xfce4-display-settings $OBJS

  # display-restore：屏幕配置还原脚本（shell，读 ~/.config/xfce4/display.conf → xrandr）
  # 与 C 侧 xfce_randr_save_to_file 配对；会话启动时由 autostart 调用（2026-12-16）。
  cp -f "$PATCH_DIR/display-restore" $TARGETPATH/bin/display-restore || { log "INSTALL display-restore FAILED"; exit 1; }
  chmod +x $TARGETPATH/bin/display-restore
  log "OK: display-restore (shell script)"
  # 其余 9 个二进制 link_bin 屏蔽（注释保留不删，需要时取消注释）：
  # link_bin xfsettingsd xfsettingsd \
  #   xfsettingsd-main.o xfsettingsd-accessibility.o xfsettingsd-debug.o xfsettingsd-clipboard-manager.o \
  #   xfsettingsd-gtk-decorations.o xfsettingsd-keyboards.o xfsettingsd-keyboard-shortcuts.o \
  #   xfsettingsd-keyboard-layout.o xfsettingsd-pointers.o xfsettingsd-workspaces.o xfsettingsd-xsettings.o \
  #   xfsettingsd-displays.o
  # link_bin xfce4-settings-editor xfce4-settings-editor \
  #   xfce4_settings_editor-main.o xfce4_settings_editor-xfce-settings-cell-renderer.o \
  #   xfce4_settings_editor-xfce-settings-editor-box.o xfce4_settings_editor-xfce-settings-marshal.o \
  #   xfce4_settings_editor-xfce-settings-prop-dialog.o
  # link_bin xfce4-settings-manager xfce4-settings-manager \
  #   xfce4_settings_manager-main.o xfce4_settings_manager-xfce-settings-manager-dialog.o \
  #   xfce4_settings_manager-xfce-text-renderer.o
  # link_bin dialogs/appearance-settings xfce4-appearance-settings xfce4_appearance_settings-main.o
  # link_bin dialogs/keyboard-settings xfce4-keyboard-settings \
  #   xfce4_keyboard_settings-main.o xfce4_keyboard_settings-command-dialog.o xfce4_keyboard_settings-xfce-keyboard-settings.o
  # link_bin dialogs/mime-settings xfce4-mime-settings \
  #   xfce4_mime_settings-main.o xfce4_mime_settings-xfce-mime-chooser.o xfce4_mime_settings-xfce-mime-window.o
  # link_bin dialogs/mouse-settings xfce4-mouse-settings xfce4_mouse_settings-main.o
  # link_bin dialogs/accessibility-settings xfce4-accessibility-settings xfce4_accessibility_settings-main.o
  # link_bin dialogs/accessibility-settings xfce4-find-cursor xfce4_find_cursor-find-cursor.o

  log "Install XFCE4SETTINGS locale (静态 LOCALEDIR=$TARGETPATH/share/locale；po/ 各 .po 由 msgfmt 转 .mo——make 默认只产 .o，po 未生成 .mo，手装才带中文)..."
    if [ -d $SRC/po ]; then
      for p in $SRC/po/*.po; do
        lang=$(basename "$p" .po)
        mkdir -p $TARGETPATH/share/locale/$lang/LC_MESSAGES
        msgfmt "$p" -o $TARGETPATH/share/locale/$lang/LC_MESSAGES/xfce4-settings.mo 2>/dev/null \
          || log "msgfmt warn: $lang"
      done
      log "locales installed: $(ls $SRC/po/*.po | wc -l) langs"
    fi

  # Install display-settings desktop（automake install-desktopDATA 清单：xfce-display-settings.desktop.in
  #   经 intltool-merge 合并 po/ 翻译生成 xfce-display-settings.desktop，装 $(datadir)/applications。
  #   之前只装 bin+locale 漏了 desktop → 装后无 applications/ 入口。照 mousepad intltool-merge+cp 搞法补。
  #   注意源文件名无 "4"（xfce-display-settings.desktop.in，非 xfce4-…）。
  log "Install display-settings desktop (intltool-merge 合并 po 翻译)..."
  mkdir -p $TARGETPATH/share/applications
  intltool-merge -d $SRC/po $SRC/dialogs/display-settings/xfce-display-settings.desktop.in \
    $SRC/dialogs/display-settings/xfce-display-settings.desktop >/dev/null 2>&1 || log "intltool-merge desktop warn"
  [ -f $SRC/dialogs/display-settings/xfce-display-settings.desktop ] \
    && cp -f $SRC/dialogs/display-settings/xfce-display-settings.desktop $TARGETPATH/share/applications/ \
    || log "display-settings desktop not generated"
  log "desktop installed: $(ls $TARGETPATH/share/applications/ 2>/dev/null | wc -l) file(s)"

  log "Verify (xx-verify --static)..."
  # 其余 9 个二进制 verify 屏蔽（注释保留不删，需要时取消注释）：
  # for b in xfsettingsd xfce4-settings-editor xfce4-settings-manager xfce4-display-settings \
  #          xfce4-appearance-settings xfce4-keyboard-settings xfce4-mime-settings xfce4-mouse-settings \
  #          xfce4-accessibility-settings xfce4-find-cursor; do
  for b in xfce4-display-settings; do
    xx-verify --static $TARGETPATH/bin/$b || { log "xx-verify FAILED: $b"; exit 1; }
  done
  log "All 1 binary static verified"
}

function libexif(){
  local VER=0.6.23
  local SRC=$SRCROOT/xfce-build/libexif-$VER
  local PREFIX=/usr/local   # 2026-12-05: 装默认系统目录（原 /usr/local/static/exif，参考二章 dbus-glib 搞法）
  xf_cross
  # 交叉: .a 经 DESTDIR 落 sysroot，跳过/校验判 sysroot 路径（native 判 $PREFIX 原路径不变）。
  local LIBEXIF_A=$PREFIX/lib/libexif.a
  [ -n "$XX_CROSS_FILE" ] && LIBEXIF_A=$XX_SYSROOT$LIBEXIF_A
  if test -f $LIBEXIF_A; then
    log "libexif.a present, skip"
    return
  fi
  log "Download libexif..."
  fetch_src libexif-$VER "https://github.com/libexif/libexif/releases/download/v$VER/libexif-$VER.tar.bz2"
  log "Configure libexif (xx-clang static)..."
  cd $SRC
  CC=xx-clang CFLAGS="$CFLAGS" ./configure --prefix=$PREFIX --enable-static --disable-shared --disable-nls $CROSS_HOST \
    || { log "LIBEXIF CONFIGURE FAILED"; exit 1; }
  make 2>&1 || { log "LIBEXIF BUILD FAILED"; exit 1; }
  make install $XX_DESTDIR 2>&1 || { log "LIBEXIF INSTALL FAILED"; exit 1; }
  # 交叉兜底: 若 make install 未把 .a 落 sysroot（libtool 布局差异），从源码树 cp 到 sysroot /usr/lib（找不到不致命）。
  cp "$(find $SRC -name libexif.a 2>/dev/null | head -1)" ${XX_SYSROOT:-}/usr/lib/ 2>/dev/null || true
  test -f $LIBEXIF_A || { log "libexif.a not produced"; exit 1; }
  log "libexif static installed"
}

function thunar(){
  local VER=1.6.18
  local SRC=$SRCROOT/xfce-build/Thunar-$VER
  local PREFIX=/usr/local/static/thunar
  xf_cross
  # 2026-12-07 订正: DEST 恢复 native（撤销 261206 cross 落 sysroot）——sysroot 产物不被 Dockerfile 集成段
  #   COPY --from=xfce4 ${STATIC} /rootfs${STATIC}（只拷 native /usr/local/static）→ thunar 不进 rootfs。
  #   thunarx 强制 clean（261206）保留：防 native/arm64 .o 混合。
  local DEST=$PREFIX

  log "Download Thunar (文件名大写 T)..."
  fetch_src Thunar-$VER "https://archive.xfce.org/src/xfce/thunar/1.6/Thunar-$VER.tar.bz2"

  PATCH_DIR=$(dirname "$0")
  log "Apply static patches (D-Bus 名隔离 + UCA 内置注册)..."
  if grep -q "org.xfce.Thunar.static" $SRC/thunar/thunar-dbus-service.c; then
    log "thunar-static-dbus.patch already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/thunar-static-dbus.patch" || { log "THUNAR DBUS PATCH FAILED"; exit 1; }
  fi
  if grep -q "THUNARX_STATIC_UCA" $SRC/thunarx/thunarx-provider-factory.c; then
    log "thunar-static-uca.patch already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/thunar-static-uca.patch" || { log "THUNAR UCA PATCH FAILED"; exit 1; }
  fi
  # sbr（bulk-rename）静态内置注册：thunar-bulk-rename 桌面入口调 thunar --bulk-rename，其重命名对话框靠
  #   thunarx_provider_factory_list_providers(RENAMER_PROVIDER) 取 renamer，而这些 provider 由 GModule 从
  #   plugins/*.so 加载（静态链无 .so → "没有模块"）。照 THUNARX_STATIC_UCA 先例静态注册 sbr 插件。
  #   ⚠️ sbr 与 UCA 都定义 thunar_extension_* 同名符号 → thunar-static-sbr.patch 把 sbr 三入口重命名为
  #   sbr_thunar_extension_* 避冲突，并给 provider-module.c/factory.c 加 static-sbr 分支。
  if grep -q "THUNARX_STATIC_SBR" $SRC/thunarx/thunarx-provider-factory.c; then
    log "thunar-static-sbr.patch already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/thunar-static-sbr.patch" || { log "THUNAR SBR PATCH FAILED"; exit 1; }
  fi
  # 2026-12-12 图标偏大修复：thunar-icon-factory.c lookup 不带 GTK_ICON_LOOKUP_FORCE_SIZE → 主题缺精确尺寸时
  #   GTK2 返回最近（可能更大）图标且不缩放到请求 size → 部分图标偏大。backport 上游 0382d8ee
  #   （"Fix icon sizing issues"，2017-08-01，仅落 master/GTK3 分支，1.6 分支于 8827c233 分叉后未 backport，
  #   1.6.3~1.6.18 全系带此缺陷）。gtk2.24 兼容（该 flag 自 GTK 2.6 起）。
  # ⚠️ 幂等守卫不能用裸 "GTK_ICON_LOOKUP_FORCE_SIZE"：1.6.18 源码 :840（gicon 预览路径）本来就有该 flag，
  #   裸串守卫会误判"已应用"而漏打补丁（2026-12-12 实测首次构建即中招）。必须锚定 :498 补丁后的唯一串。
  if grep -q "name, size, GTK_ICON_LOOKUP_FORCE_SIZE" $SRC/thunar/thunar-icon-factory.c; then
    log "thunar-icon-force-size.patch already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/thunar-icon-force-size.patch" || { log "THUNAR ICON-FORCE-SIZE PATCH FAILED"; exit 1; }
  fi
  # 2026-12-12 图标尺寸统一（根因二）：FORCE_SIZE 只治"主题解析到更大 PNG/SVG"，治不了"请求尺寸本身偏大"。
  #   实测三类偏大处与地址栏的对比（改程序，不动主题）：
  #     地址栏左边图标  thunar-path-entry.c:676 GtkEntry "icon-size" 风格 = GTK_ICON_SIZE_SMALL_TOOLBAR = 16px（基准）
  #     工具栏 前/后/上/家  thunar-window.c:1885 misc-small-toolbar-icons 默认 FALSE → LARGE_TOOLBAR = 24px
  #     bulk-rename 顶部  thunar-renamer-dialog.c:386 取 /toolbar 未 set_icon_size → GtkToolbar 默认 LARGE_TOOLBAR = 24px
  #     侧边栏            shortcuts-icon-size 默认 THUNAR_ICON_SIZE_SMALLER（enum-types.h:134 = 24px）；
  #                      且 thunar-shortcuts-view.c:336 把该偏好绑到 renderer 的 "size" 属性，但该 renderer
  #                      无 size 属性（仅 DEVICE/GICON）→ 绑定静默失效，render 恒用 cell_area->width（列宽，
  #                      大 SVG 再缩到行高 ~24px）→ 24px
  #   → 三处均 24px，地址栏 16px，故偏大 1.5×。本补丁三处一律改为 16px（GTK_ICON_SIZE_SMALL_TOOLBAR）。
  # ⚠️ 必须在 thunar-icon-force-size.patch 之后应用：scicon.c hunk 上下文含 FORCE_SIZE 行（force-size 已先打），
  #   对 pristine 源码打本补丁会因该上下文缺失而失败。
  if grep -q "thunar_renamer_tool_button_label" $SRC/thunar/thunar-renamer-dialog.c; then
    log "thunar-icon-size-small.patch already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/thunar-icon-size-small.patch" || { log "THUNAR ICON-SIZE-SMALL PATCH FAILED"; exit 1; }
  fi
  # 2026-12-12 用户拍板：NETWORK 整个去掉 + USB/CDROM 屏蔽。
  #   NETWORK 三处入口：① thunar-shortcuts-model.c init 的 shortcut_network()（header + Browse Network 条目）
  #                    ② device_added() 的 MOUNT_REMOTE 分支（网络挂载 device）
  #                    ③ device-monitor 的 volume_is_visible()（网络卷可见性）
  #   前 10 行改 ①②：init 去掉 network 调用；MOUNT_REMOTE 分支释放并 return（不加入侧边栏）。
  #   USB/CDROM 屏蔽：volume_is_visible() 原判据 can_eject||can_unmount||is_removable||can_mount。
  #   ① 有 GDrive（真实环境 udisks）：is_media_removable=TRUE（USB 移动盘/CD 光驱）→ 屏蔽；固定盘 FALSE 不误伤。
  #   ② 无 GDrive（容器/无 udisks）：is_removable 恒 FALSE 失效 → id_dev 路径兜底（/dev/cdrom /dev/sr* /dev/usb* /dev/fd*），
  #      不用 /dev/sd*（真实 SATA 固定盘 /dev/sda 会误伤）。
  #   → 可移动介质（光驱/移动盘）不显示；固定盘（rootfs 等）走原 can_eject||can_unmount||can_mount 不变。
  if grep -q "USB/CDROM 屏蔽" $SRC/thunar/thunar-device-monitor.c; then
    log "thunar-network-hide.patch already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/thunar-network-hide.patch" || { log "THUNAR NETWORK-HIDE PATCH FAILED"; exit 1; }
  fi

  log "Configure (disable 可选依赖；UCA 插件启用并内置静态注册；GTK2 最后一版，GtkUIManager 内嵌 .xml)..."
  cd $SRC
  ./configure --prefix=$PREFIX --enable-static --disable-shared \
    --disable-exif --disable-notifications --disable-gudev \
    --disable-tpa-plugin --disable-wallpaper-plugin --disable-apr-plugin --disable-sbr-plugin \
    $CROSS_HOST \
    CFLAGS="$CFLAGS -DTHUNARX_STATIC_UCA -DTHUNARX_STATIC_SBR" \
    LDFLAGS="$LDFLAGS" PKG_CONFIG_PATH="$PKGCONF" \
    || { log "THUNAR CONFIGURE FAILED"; exit 1; }

  log "Build libthunarx..."
  # 261206: 强制 clean——增量归档会保留跨切换前的 native .o（libthunarx-2.a 混 x86_64+aarch64，
  #   aarch64 链接报 "file in wrong format"）。thunar 主程序已有 clean，thunarx 曾漏。
  make -C thunarx clean >/dev/null 2>&1 || true
  make -C thunarx 2>&1 || { log "THUNARX BUILD FAILED"; exit 1; }

  log "Make thunar (localedir=/usr/share/locale；CCLD 动态链 libICE.la 缺失可容错，只用 .o)..."
  make -C thunar clean localedir=$PREFIX/share/locale >/dev/null 2>&1 || true
  # 2026-12-04 B 路径：make thunar_LINK=true 命令行覆盖跳 CCLD bin 链接（libtool 缺 .la 必败刷 615 undefined），只编对象（命令行覆盖不改 Makefile，避免多行 _LINK 变量被 sed 破坏语法）
  make -C thunar thunar_LINK=true localedir=$PREFIX/share/locale 2>&1 || log "make thunar failed (objects built?)"

  log "Build UCA plugin objects (static 内链)..."
  UCA_OBJS=""
  UCA_CFLAGS="-DHAVE_CONFIG_H -DTHUNARX_STATIC_UCA -I$SRC -I$SRC/plugins \
    -DBINDIR=\"/usr/bin\" -DPACKAGE_LOCALE_DIR=\"$PREFIX/share/locale\" -DDATADIR=\"/usr/share\" \
    $(PKG_CONFIG_PATH="$PKGCONF" pkg-config --cflags exo-1 libxfce4ui-1 libxfce4util-1.0)"
  mkdir -p $SRCROOT/thunar-uca-obj
  for f in $SRC/plugins/thunar-uca/*.c; do
    b=$(basename $f .c)
    xx-clang -c $f -o $SRCROOT/thunar-uca-obj/$b.o $UCA_CFLAGS || { log "UCA OBJ FAILED: $b"; exit 1; }
    UCA_OBJS="$UCA_OBJS $SRCROOT/thunar-uca-obj/$b.o"
  done

  log "Build SBR (bulk-rename) plugin objects (static 内链；THUNARX_STATIC_SBR)..."
  SBR_OBJS=""
  SBR_CFLAGS="-DHAVE_CONFIG_H -DTHUNARX_STATIC_SBR -I$SRC -I$SRC/plugins \
    -DBINDIR=\"/usr/bin\" -DPACKAGE_LOCALE_DIR=\"$PREFIX/share/locale\" -DDATADIR=\"/usr/share\" \
    $(PKG_CONFIG_PATH="$PKGCONF" pkg-config --cflags exo-1 libxfce4ui-1 libxfce4util-1.0)"
  mkdir -p $SRCROOT/thunar-sbr-obj
  for f in $SRC/plugins/thunar-sbr/*.c; do
    b=$(basename $f .c)
    xx-clang -c $f -o $SRCROOT/thunar-sbr-obj/$b.o $SBR_CFLAGS || { log "SBR OBJ FAILED: $b"; exit 1; }
    SBR_OBJS="$SBR_OBJS $SRCROOT/thunar-sbr-obj/$b.o"
  done

  log "Static-link thunar (libthunarx + UCA 内链；UCA 对象放 --start-group 内解决跨库符号顺序)..."
  mkdir -p $DEST/bin
  static_gtk_libs
  ( cd $SRC/thunar && xx-clang -static -Wl,--strip-all -o $DEST/bin/thunar \
      *.o -Wl,--start-group $UCA_OBJS $SBR_OBJS ../thunarx/.libs/libthunarx-2.a -Wl,--end-group $LIBS ) \
    || { log "THUNAR STATIC LINK FAILED"; exit 1; }

  log "Install data (desktop/pixmaps/thunar-settings script, best-effort)..."
  make -C $SRC/thunar install-data >/dev/null 2>&1 || log "thunar install-data warn"
  # thunar-settings 是 bin_SCRIPTS（configure 从 thunar-settings.in 生成的 shell 脚本，非二进制，
  #   调 dbus-send org.xfce.FileManager.DisplayPreferencesDialog）——install-data 只装数据 desktop/pixmaps，
  #   不装 SCRIPTS（走 install-exec，而 install-exec 会触发二进制重链/失败）→ 手动 cp 脚本进 bin/。
  # desktop 已由 install-data 装齐（thunar-settings.desktop，60 语言翻译），无需另补。
  if [ -f $SRC/thunar/thunar-settings ]; then
    cp -f $SRC/thunar/thunar-settings $DEST/bin/thunar-settings
    log "OK: thunar-settings script installed"
  else
    log "WARN: thunar-settings script not generated (configure 产物缺)"
  fi
  # 3 个主入口 desktop 由根目录 Makefile install-desktopDATA 装（Thunar.desktop/
  #   Thunar-folder-handler.desktop/Thunar-bulk-rename.desktop），但 build.sh 只跑 make -C thunar
  #   install-data（子目录，只装 thunar-settings.desktop），顶层 install-data 从未跑 → 主 desktop 全缺。
  #   照顶层两步规则手动生成：① sed 替换 @HELPERDIR@→$DEST/lib（HELPER_PATH_PREFIX=libdir，仅
  #   bulk-rename 有此占位，统一做对另两个无害）得 .desktop.in；② intltool-merge 合 po 翻译得 .desktop。
  local HELPER=$DEST/lib
  log "Install Thunar main desktop (sed @HELPERDIR@ + intltool-merge，3 个入口)..."
  mkdir -p $DEST/share/applications
  for df in Thunar Thunar-folder-handler Thunar-bulk-rename; do
    sed -e "s,\@HELPERDIR\@,$HELPER,g" < $SRC/$df.desktop.in.in > $SRC/$df.desktop.in
    intltool-merge -d $SRC/po $SRC/$df.desktop.in \
      $DEST/share/applications/$df.desktop >/dev/null 2>&1 || log "intltool-merge warn: $df"
    [ -f $DEST/share/applications/$df.desktop ] && log "OK: $df.desktop" || log "WARN: $df.desktop not generated"
  done
  # ThunarBulkRename 也是 thunar_scripts_SCRIPTS（ThunarBulkRename.in 生成的脚本，调
  #   @bindir@/Thunar --bulk-rename），install-data 不装 → 手动 sed @bindir@ + cp 到 lib/Thunar/，
  #   否则 Thunar-bulk-rename.desktop 的 Exec 指向的 helper 缺失。
  #   ⚠️ .in 模板二进制名是大写 Thunar，但产物 bin_PROGRAMS=thunar（小写）→ 须同时 sed
  #   Thunar→thunar，否则脚本 exec .../bin/Thunar 找不到程序（实测报找不到）。
  if [ -f $SRC/ThunarBulkRename.in ]; then
    mkdir -p $HELPER/Thunar
    sed -e "s,\@bindir\@,$DEST/bin,g" -e "s,/Thunar ,/thunar ,g" \
      < $SRC/ThunarBulkRename.in > $HELPER/Thunar/ThunarBulkRename
    chmod +x $HELPER/Thunar/ThunarBulkRename
    log "OK: ThunarBulkRename script installed ($(grep '^exec' $HELPER/Thunar/ThunarBulkRename))"
  fi
  # D-Bus service 文件（org.xfce.FileManager/org.xfce.Thunar）——thunar-settings 靠 dbus-send
  #   org.xfce.FileManager.DisplayPreferencesDialog 激活 thunar，无 service 文件则报
  #   "org.xfce.FileManager was not provided by any .service files"（ServiceUnknown）。
  #   install-data 不装（走 install-dbusDATA）→ 手动 sed @bindir@ + Thunar→thunar + cp 到
  #   share/dbus-1/services/（clear.sh 末尾动态 find *.service 软链到 /usr/share/dbus-1/services/）。
  log "Install Thunar D-Bus service files (sed @bindir@ + Thunar->thunar)..."
  mkdir -p $DEST/share/dbus-1/services
  for svc in org.xfce.FileManager.service org.xfce.Thunar.service; do
    if [ -f $SRC/$svc.in ]; then
      sed -e "s,\@bindir\@,$DEST/bin,g" -e "s,/Thunar ,/thunar ,g" \
        < $SRC/$svc.in > $DEST/share/dbus-1/services/$svc
      log "OK: $svc ($(grep '^Exec' $DEST/share/dbus-1/services/$svc))"
    else
      log "WARN: $svc.in not found in source"
    fi
  done

  # exo-open（thunar-exec.c:140 "右键在终端打开"硬编码调外部 exo-open --launch TerminalEmulator，
  #   而静态 thunar 只编了 libexo-1.a 没编 exo-open 二进制 → 运行时 PATH 找不到 exo-open → 终端打开失败。
  #   exo 源码树 b_deps 编 exo 时已下载到 $SRCROOT/xfce-build/exo-0.10.6（同 stage 保留）。
  #   libexo-1.a 已含 exo_execute_preferred_application 等符号（nm 实证）→ 手动编 exo-open/main.c + 静态链。
  #   装到 $DEST/bin/（clear.sh 软链进 /usr/bin/），并装 4 个 preferred-application desktop。
  local EXOSRC=$SRCROOT/xfce-build/exo-0.10.6
  if [ -f "$EXOSRC/exo-open/main.c" ]; then
    log "Build exo-open (thunar-exec open-terminal 依赖的外部命令)..."
    mkdir -p $DEST/bin $DEST/share/applications
    static_gtk_libs
    xx-clang -c $EXOSRC/exo-open/main.c -o $EXOSRC/exo-open/exo-open.o \
      -DHAVE_CONFIG_H -I$EXOSRC -I$EXOSRC/exo \
      -DPACKAGE_LOCALE_DIR=\"$DEST/share/locale\" -DGETTEXT_PACKAGE=\"exo-1\" \
      $(PKG_CONFIG_PATH="$PKGCONF" pkg-config --cflags gtk+-2.0 libxfce4util-1.0 gio-2.0 gio-unix-2.0) \
      || { log "EXO-OPEN OBJ FAILED"; exit 1; }
    xx-clang -static -Wl,--strip-all -o $DEST/bin/exo-open \
      $EXOSRC/exo-open/exo-open.o -Wl,--start-group $LIBS -Wl,--end-group \
      || { log "EXO-OPEN STATIC LINK FAILED"; exit 1; }
    xx-verify --static $DEST/bin/exo-open || { log "exo-open xx-verify FAILED"; exit 1; }
    log "OK: exo-open static"
    for ed in exo-file-manager exo-mail-reader exo-terminal-emulator exo-web-browser; do
      intltool-merge -d $EXOSRC/po $EXOSRC/exo-open/$ed.desktop.in \
        $DEST/share/applications/$ed.desktop >/dev/null 2>&1 || log "intltool-merge warn: $ed"
      [ -f $DEST/share/applications/$ed.desktop ] && log "OK: $ed.desktop" || log "WARN: $ed.desktop"
    done
  else
    log "WARN: exo source tree absent, skip exo-open (open-terminal 将不可用)"
  fi

  log "Install THUNAR locale (静态 LOCALEDIR=$PREFIX/share/locale；po/ 各 .po 由 msgfmt 转 .mo——make 默认只产 .o，po 未生成 .mo，手装才带中文)..."
    if [ -d $SRC/po ]; then
      for p in $SRC/po/*.po; do
        lang=$(basename "$p" .po)
        mkdir -p $DEST/share/locale/$lang/LC_MESSAGES
        # GETTEXT_PACKAGE="Thunar"（大写 T，见 config.h）→ .mo 文件名须与 domain 匹配，
        # 否则 gettext 找 Thunar.mo 找不到（曾只输出小写 thunar.mo → 窗口标题英文）。双输出保兼容。
        msgfmt "$p" -o $DEST/share/locale/$lang/LC_MESSAGES/Thunar.mo 2>/dev/null \
          && cp -f $DEST/share/locale/$lang/LC_MESSAGES/Thunar.mo $DEST/share/locale/$lang/LC_MESSAGES/thunar.mo \
          || log "msgfmt warn: $lang"
      done
      log "locales installed: $(ls $SRC/po/*.po | wc -l) langs"
    fi

  log "Verify..."
  xx-verify --static $DEST/bin/thunar || { log "THUNAR xx-verify FAILED"; exit 1; }
  log "thunar 1.6.18 static verified"
}

function ristretto(){
  local VER=0.8.5
  local SRC=$SRCROOT/xfce-build/ristretto-$VER
  local PREFIX=/usr/local/static/ristretto
  xf_cross
  # 2026-12-07 订正: DEST 恢复 native（同 thunar 订正——sysroot 产物不进 rootfs）。
  local DEST=$PREFIX

  libexif   # 前置：ristretto 必需 libexif>=0.6.0

  log "Download ristretto..."
  fetch_src ristretto-$VER "https://archive.xfce.org/src/apps/ristretto/0.8/ristretto-$VER.tar.bz2"

  # xfconf-free patch：xfconf_init 判返回值 + channel 判有效（无 xfconf daemon 时降级内存默认值不段错误；
  # 有 xfconf 时保留持久化）。另含 gio-dbus 保护：thumbnailer/filemanager proxy 判空（无 dbus 会话总线时
  # 缩略图/属性对话框降级不崩）。文件：main/settings/xfce_wallpaper_manager/thumbnailer/main_window + util.h extern xfconf_ok
  PATCH_DIR=$(dirname "$0")
  if grep -q "xfconf_ok" $SRC/src/main.c; then
    log "ristretto xfconf-free patch already applied"
  else
    log "Apply ristretto xfconf-free patch..."
    patch -p1 -d $SRC < "$PATCH_DIR/ristretto-xfconf-dbus-free.patch" || { log "RISTRETTO XFCONF-FREE PATCH FAILED"; exit 1; }
  fi

  log "Configure ristretto (UI 手写+UIManager 内嵌 .xml，无 GtkBuilder；nls 保留)..."
  cd $SRC
  ./configure --prefix=$PREFIX LDFLAGS="$LDFLAGS" PKG_CONFIG_PATH="$PKGCONF" $CROSS_HOST \
    || { log "RISTRETTO CONFIGURE FAILED"; exit 1; }

  log "Make src (localedir=/usr/share/locale；链接失败可容错——pixman/pcre 手工链才给，只用 .o)..."
  make -C src clean localedir=$PREFIX/share/locale >/dev/null 2>&1 || true
  # 2026-12-04 B 路径：make ristretto_LINK=true 命令行覆盖跳 CCLD bin 链接（缺 pixman/pcre 刷 584 undefined），只编对象
  make -C src ristretto_LINK=true localedir=$PREFIX/share/locale 2>&1 || log "make src failed (objects built?)"

  log "Static-link ristretto..."
  mkdir -p $DEST/bin
  static_gtk_libs
  ( cd $SRC/src && xx-clang -static -Wl,--strip-all -o $DEST/bin/ristretto *.o $LIBS ) \
    || { log "RISTRETTO STATIC LINK FAILED"; exit 1; }

  log "Install data (desktop/icons, best-effort)..."
  make -C $SRC install-data >/dev/null 2>&1 || log "ristretto install-data warn"

  log "Install RISTRETTO locale (静态 LOCALEDIR=$PREFIX/share/locale；po/ 各 .po 由 msgfmt 转 .mo——make 默认只产 .o，po 未生成 .mo，手装才带中文)..."
    if [ -d $SRC/po ]; then
      for p in $SRC/po/*.po; do
        lang=$(basename "$p" .po)
        mkdir -p $DEST/share/locale/$lang/LC_MESSAGES
        msgfmt "$p" -o $DEST/share/locale/$lang/LC_MESSAGES/ristretto.mo 2>/dev/null \
          || log "msgfmt warn: $lang"
      done
      log "locales installed: $(ls $SRC/po/*.po | wc -l) langs"
    fi

  log "Verify..."
  xx-verify --static $DEST/bin/ristretto || { log "RISTRETTO xx-verify FAILED"; exit 1; }
  log "ristretto 0.8.5 static verified"
}

# mousepad 0.4.2（最后支持 GTK+2.24 版本；去 xfconf——只读系统字体那一支，参考 xfce4settings 搞法；
# 配置走 GSettings keyfile 后端默认启用；语法高亮/行号默认开，见 mousepad-defaults.patch）。
function mousepad(){
  local VER=0.4.2
  local SRC=$SRCROOT/xfce-build/mousepad-$VER
  local PREFIX=/usr/local/static/mousepad
  # 261206 cross: 安装/产出落 sysroot（DEST=${XX_LIBS_PREFIX:-}$PREFIX），baked 路径（configure/localedir）
  #   仍用 $PREFIX（rootfs 里就是这些路径）；native 时 XX_LIBS_PREFIX 空 → DEST=$PREFIX 零影响。
  #   否则 cross 时 mousepad 二进制/数据装 native 路径（不在 sysroot），而 gsv(xfce_lib make install
  #   DESTDIR) 装 sysroot → 两者分离，arm64 rootfs 缺 mousepad（或缺 gsv 数据，见实测）。
  xf_cross
  # 2026-12-07 订正: DEST 恢复 native（撤销 261206 cross 落 sysroot，同 thunar/ristretto——sysroot 不进 rootfs）。
  local DEST=$PREFIX

  log "Download mousepad $VER..."
  fetch_src mousepad-$VER "https://archive.xfce.org/src/apps/mousepad/0.4/mousepad-$VER.tar.bz2"

  PATCH_DIR=$(dirname "$0")
  log "Apply static patches (xfconf-free + defaults)..."
  if grep -q "xfconf-free" $SRC/mousepad/mousepad-view.c 2>/dev/null && grep -q "tango" $SRC/mousepad/org.xfce.mousepad.gschema.xml 2>/dev/null; then
    log "mousepad patches already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/mousepad-xfconf-free.patch" || { log "MOUSEPAD XFCONF-FREE PATCH FAILED"; exit 1; }
    patch -p1 -d $SRC < "$PATCH_DIR/mousepad-defaults.patch" || { log "MOUSEPAD DEFAULTS PATCH FAILED"; exit 1; }
  fi
  # 261206: 判空防御补丁（upstream bug——缺语言规格时 get_language_ids 返回 NULL，while(*languages) 解引用崩）。
  #   独立幂等守卫（xfconf-free/defaults 已应用但 null-guard 未应用时也要补上）。
  if grep -q "G_UNLIKELY (languages == NULL)" $SRC/mousepad/mousepad-action-group.c 2>/dev/null; then
    log "mousepad null-guard patch already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/mousepad-null-guard.patch" || { log "MOUSEPAD NULL-GUARD PATCH FAILED"; exit 1; }
  fi
  # 261206: tab 复用补丁（dbus LaunchFiles 复用运行实例窗口开新 tab，而非永远新窗口）。
  #   独立幂等守卫（前几个补丁已应用但本补丁未应用时也要补上）；标记串 open_files_in_window。
  if grep -q "open_files_in_window" $SRC/mousepad/mousepad-application.c 2>/dev/null; then
    log "mousepad open-tabs-reuse patch already applied"
  else
    patch -p1 -d $SRC < "$PATCH_DIR/mousepad-open-tabs-reuse.patch" || { log "MOUSEPAD OPEN-TABS-REUSE PATCH FAILED"; exit 1; }
  fi

  log "Configure (GTK2 强制；去 xfconf；dbus 保留单实例；keyfile 后端默认)..."
  cd $SRC
  # 261206: gsv 已用组件 prefix 装（.pc 在 $PREFIX/lib/pkgconfig），并入 pkg-config 搜索路径。
  #   cross: PKGCONF 已 sysroot 前缀（xf_cross），$PREFIX/lib/pkgconfig 需同样加 XX_LIBS_PREFIX（=sysroot）前缀，
  #   否则 arm64 下 pkg-config 找不到 gsv .pc（native 时 XX_LIBS_PREFIX 空 → 原路径零影响）。
  MP_PC="$PKGCONF:${XX_LIBS_PREFIX:-}$PREFIX/lib/pkgconfig"
  # gio-unix cflags：gdbus-codegen 生成代码 include <gio/gunixfdlist.h>（Alpine 装 /usr/include/gio-unix-2.0，
  # 非 glib-2.0 默认路径——缺则 fatal error: 'gio/gunixfdlist.h' file not found）。
  MP_GSV_CFLAGS=$(PKG_CONFIG_PATH=$PKGCONF pkg-config --cflags gio-unix-2.0 2>/dev/null)
  # LDFLAGS 补 -L：gsv/gtk 在 /usr/local、dbus 在 static/dbus（pkg-config 只给 -l 不给 -L，静态链需 .a 路径）。
  ./configure --prefix=$PREFIX --enable-gtk3=no --enable-dbus=yes --disable-maintainer-mode \
    $CROSS_HOST \
    CFLAGS="$CFLAGS $MP_GSV_CFLAGS" \
    LDFLAGS="$LDFLAGS -L${XX_LIBS_PREFIX:-}/usr/local/lib -L${XX_LIBS_PREFIX:-}/usr/local/static/dbus/lib -L${XX_LIBS_PREFIX:-}$PREFIX/lib" \
    PKG_CONFIG_PATH="$MP_PC" \
    || { log "MOUSEPAD CONFIGURE FAILED"; exit 1; }

  log "Make mousepad objects (mousepad_LINK=true 跳 libtool bin 链接，只编 .o；autotools LDADD 缺 libpng 等静态依赖，改手动链接)..."
  # 261206: 强制清 .o 重编——configure 改 CC/prefix 后 make 不会自动重编 .o（.o 比源新则跳过），
  #   cross 切换时残留 native .o 会让 aarch64 链接报 "Relocations in generic ELF (EM: 62)" 失败。
  rm -f mousepad/*.o
  make -C mousepad mousepad_LINK=true localedir=$PREFIX/share/locale 2>&1 || log "make mousepad failed (objects built?)"

  log "Static-link mousepad (static_gtk_libs + gtksourceview-2.0 入组；*.o 24 个)..."
  mkdir -p $DEST/bin
  static_gtk_libs
  # gsv 插进 --start-group 内（依赖 gtk/xml2，组内重复扫描解跨库顺序）。
  MOUSE_LIBS=$(echo "$LIBS" | sed 's/-Wl,--end-group/-lgtksourceview-2.0 -Wl,--end-group/')
  # 261206: gsv .a 在组件目录（-L$PREFIX/lib 放最前，避免命中 /usr/local/lib 的旧 gsv）。
  MOUSE_LIBS="-L${XX_LIBS_PREFIX:-}$PREFIX/lib $MOUSE_LIBS"
  ( cd $SRC/mousepad && xx-clang -static -Wl,--strip-all -o $DEST/bin/mousepad \
      *.o $MOUSE_LIBS ) \
    || { log "MOUSEPAD STATIC LINK FAILED"; exit 1; }

  log "Install mousepad data (desktop/policy/locale/schema 手动装——make install 会因 libtool 重链 mousepad 失败中止，故绕开；对照 make install-data 权威清单 50mo+1xml+1desktop+1policy)..."
  # desktop: intltool-merge 生成 mousepad.desktop（_Name 等翻译；Exec=mousepad %F 靠 clear.sh 软链 bin→/usr/bin）
  intltool-merge -d $SRC/po $SRC/mousepad.desktop.in.in $SRC/mousepad.desktop >/dev/null 2>&1 || log "intltool-merge warn"
  mkdir -p $DEST/share/applications
  [ -f $SRC/mousepad.desktop ] && cp -f $SRC/mousepad.desktop $DEST/share/applications/
  # polkit policy（sudo 编辑文件授权，intltool-merge 同 desktop 处理 .policy.in.in）
  intltool-merge -d $SRC/po $SRC/org.xfce.mousepad.policy.in.in $SRC/org.xfce.mousepad.policy >/dev/null 2>&1 || log "intltool-merge policy warn"
  mkdir -p $DEST/share/polkit-1/actions
  [ -f $SRC/org.xfce.mousepad.policy ] && cp -f $SRC/org.xfce.mousepad.policy $DEST/share/polkit-1/actions/
  # locale（GETTEXT_PACKAGE=mousepad → .mo 名 mousepad.mo）
  if [ -d $SRC/po ]; then
    for p in $SRC/po/*.po; do
      lang=$(basename "$p" .po)
      mkdir -p $DEST/share/locale/$lang/LC_MESSAGES
      msgfmt "$p" -o $DEST/share/locale/$lang/LC_MESSAGES/mousepad.mo 2>/dev/null || log "msgfmt warn: $lang"
    done
    log "locales installed: $(ls $SRC/po/*.po | wc -l) langs"
  fi
  # GSettings schema（改默认值 patch 后编译 gschemas.compiled；交叉需 native glib-compile-schemas，engrampa 先例）
  mkdir -p $DEST/share/glib-2.0/schemas
  cp -f $SRC/mousepad/org.xfce.mousepad.gschema.xml $DEST/share/glib-2.0/schemas/ 2>/dev/null
  glib-compile-schemas $DEST/share/glib-2.0/schemas 2>/dev/null || log "glib-compile-schemas warn"

  log "Verify..."
  xx-verify --static $DEST/bin/mousepad || { log "MOUSEPAD xx-verify FAILED"; exit 1; }
  log "mousepad $VER static verified"
}

# 构建单个 xfce 库到 /usr/local（2026-12-05 原 /usr/local/static/xfce；参考 libexif 模式；xfce 库栈 util→conf→ui→exo→garcon 依赖序）。
# $1=name-ver $2=url $3=检查相对 lib/ 的 .a $4..=configure 额外参数。
function xfce_lib(){
  local NV=$1 URL=$2 CHECK=$3; shift 3
  # 2026-12-05: 装默认系统目录（原 /usr/local/static/xfce，参考二章 dbus-glib 搞法）
  # 2026-12-06: XFCE_PREFIX 可覆盖——gtksourceview 单独用组件 prefix 装（/usr/local/static/mousepad），
  #   使 gsv 的 baked datadir(语言规格) 落到组件目录，rootfs 只带 /usr/local/static 也能找到。
  local PREFIX=${XFCE_PREFIX:-/usr/local}
  xf_cross
  # 交叉: .a 经 DESTDIR 落 sysroot，跳过/校验判 sysroot 路径（native 判 $PREFIX 原路径不变）。
  local CHK=$PREFIX/lib/$CHECK
  [ -n "$XX_CROSS_FILE" ] && CHK=$XX_SYSROOT$CHK
  # 2026-12-10 多库组件跳过坑（CI arm64 实查：libgarcon-1.a 在但伴生 garcon-gtk2-1.a 缺 →
  #   skip 整组件不重建 → 下游 xfce4-display-settings 链 -lgarcon-gtk2-1 报 "cannot find: Invalid argument"）。
  #   只判主库 $CHECK 漏伴生库；XFCE_LIB_EXTRAS（空格分隔伴生 .a 名）任一缺失 → 不 skip 重建。
  local SKIP=1
  for _c in $CHECK ${XFCE_LIB_EXTRAS:-}; do
    local _ck=$PREFIX/lib/$_c
    [ -n "$XX_CROSS_FILE" ] && _ck=$XX_SYSROOT$_ck
    test -f "$_ck" || SKIP=0
  done
  if [ "$SKIP" = 1 ]; then log "xfce $NV present, skip"; return; fi
  log "Fetch xfce $NV..."
  fetch_src $NV "$URL"
  local SRC=$SRCROOT/xfce-build/$NV
  # 261206: 应用可选 <NV>-*.patch（如 gtksourceview-datadir.patch——静态下让语言/样式搜索含 baked
  # DATADIR，见组件目录）。幂等守卫：patch 后源码含标记串则跳过。
  PATCH_DIR=$(dirname "$0")
  for p in $PATCH_DIR/$NV-*.patch; do
    if [ -f "$p" ]; then
      # 幂等：补丁已应用则源码含 "DATADIR"（gtksourceview-datadir.patch 加的标记串；原始 utils.c 不含 DATADIR）
      if grep -q "DATADIR" $SRC/gtksourceview/gtksourceview-utils.c 2>/dev/null; then
        log "xfce patch already applied: $p"
      else
        patch -p1 -d $SRC < "$p" >/dev/null 2>&1 || log "XFCE PATCH WARN: $NV ($p)"
      fi
    fi
  done
  # 261206: 交叉时旧源树 config.sub 不认 aarch64（gsv 2.10.5 的 2010 版 config.sub 只认到 armv7，
  #   "machine `aarch64' not recognized"）→ 用系统 automake/autoconf 现代版替换（strictly 更全）。
  #   native 不替换（零影响，避免不必要改动源树）；libxfce4util 等自带新 config.sub 的组件不受影响。
  if [ -n "$XX_CROSS_FILE" ]; then
    for csub in /usr/share/automake-*/config.sub /usr/share/autoconf/build-aux/config.sub /usr/share/libtool/build-aux/config.sub; do
      if [ -f "$csub" ]; then
        cp -f "$csub" $SRC/config.sub 2>/dev/null || true
        log "config.sub replaced (cross): $csub"
        break
      fi
    done
    for cguess in /usr/share/automake-*/config.guess; do
      if [ -f "$cguess" ]; then
        cp -f "$cguess" $SRC/config.guess 2>/dev/null || true
        break
      fi
    done
  fi
  log "Configure xfce $NV (xx-clang static)..."
  cd $SRC
  xx_runfix
  CC=xx-clang CFLAGS="$CFLAGS" ./configure --prefix=$PREFIX --enable-static --disable-shared $CROSS_HOST "$@" \
    || { log "XFCE CONFIGURE FAILED: $NV"; exit 1; }
  # make/install 允许失败：xfce 包常含 daemon（如 xfconfd），其链接需 pcre/ffi，
  # thunar/ristretto 只需库本身。真正的闸门是下方 $CHECK 存在性检查。
  make -j$(nproc) >/dev/null 2>&1 || log "XFCE MAKE WARN: $NV (daemon/subtarget 失败，继续)"
  make install $XX_DESTDIR >/dev/null 2>&1 || log "XFCE INSTALL WARN: $NV"
  # 交叉兜底: 若 make install 未把 .a 落（sysroot）$PREFIX/lib（libtool 布局差异），从源码树 cp 到 $PREFIX/lib（找不到不致命）。
  # 2026-12-06 改: 原写死 /usr/lib，不满足 CHK=$PREFIX/lib/$CHECK（gsv 组件 prefix 时 CHK=组件 lib，兜底落 /usr/lib 判不到）。
  # 2026-12-07 改: 递归兜底所有 .a（不只 $CHECK 主库）——garcon make 部分失败时 garcon-gtk2-1.a（附属 GTK2 库）
  #   在 garcon-gtk/.libs/ 已产出但未装/未兜底，下游 xfce4settings 链 -lgarcon-gtk2-1 报 "cannot find: Invalid argument"。
  mkdir -p ${XX_SYSROOT:-}$PREFIX/lib 2>/dev/null || true
  for a in $(find $SRC -name "*.a" 2>/dev/null); do
    cp -f "$a" ${XX_SYSROOT:-}$PREFIX/lib/ 2>/dev/null || true
  done
  # .pc 兜底（261206 gsv 实测：make install 部分失败不装 .pc → 下游 pkg-config 找不到库）。
  # 从源码树补装 *.pc 到（sysroot）$PREFIX/lib/pkgconfig（2026-12-06 改：跟随 PREFIX，gsv 组件 prefix 时落组件目录）。
  # 2026-12-07 改: 递归 find 所有子目录 .pc（garcon-gtk/garcon-gtk2-1.pc 等在子目录，原 $SRC/*.pc 取不到）。
  mkdir -p ${XX_SYSROOT:-}$PREFIX/lib/pkgconfig 2>/dev/null || true
  for pc in $(find $SRC -name "*.pc" 2>/dev/null); do
    cp -f "$pc" ${XX_SYSROOT:-}$PREFIX/lib/pkgconfig/ 2>/dev/null || true
  done
  # 2026-12-10: 交叉 .la libdir 修正（xx_la_fix，仿 w-xlunch imlib2 用法）。
  #   实查（fresh b_deps，garcon-0.4.0）：libtool 报 `libxfce4util.la' is not a valid libtool archive /
  #   `/aarch64-.../usr/local/lib/libxfce4util.la' seems to be moved → garcon-gtk/.libs/libgarcon-gtk2-1.a
  #   不产出（xfce_lib 的 make WARN 吞掉）→ 下游 xfce4-display-settings 链 -lgarcon-gtk2-1 "cannot find"。
  #   .la 的 libdir 装成 native 路径（/usr/local/lib），须在后续组件链之前改 sysroot 相对（本次库+前面已装库一并修）。
  xx_la_fix
  test -f $CHK || { log "XFCE CHECK FAILED: $NV ($CHECK)"; exit 1; }
  # 2026-12-10 多库组件伴生库后置校验（同 XFCE_LIB_EXTRAS）：构建后仍缺 → 显式 fail（不再静默装主库后继续）。
  for _c in ${XFCE_LIB_EXTRAS:-}; do
    local _ck=$PREFIX/lib/$_c
    [ -n "$XX_CROSS_FILE" ] && _ck=$XX_SYSROOT$_ck
    test -f "$_ck" || { log "XFCE EXTRA CHECK FAILED: $NV ($_c)"; exit 1; }
  done
  log "xfce $NV installed"
}

case "$1" in
cache)
    ;;
b_deps)
    # gtk2 静态库：确保最新（base 镜像 builder-gtk224 可能旧，u-gtk 有更新则重编）。
    # doExec ensure_gtk_libs || exit 1        ##261130:交叉编译模式后，img瘦身不留中间产物。旧增量模式已废弃无用了;
    
    # dbus / dbus-glib（xfce 库栈与 app 静态链依赖，x-dbus 建到 /usr/local/static/dbus[/-glib]）。
    # 注意：x-dbus 的 ${TARGETPATH:-...} 回退会被 common.sh 默认(static_temp1)/调用方污染——必须显式传对。
    # 注意：TARGETPATH=... doExec func 不生效(dash 函数前缀 env 不传到子进程)，故经 env 显式传（env 前缀在 doExec 内仍会 word-split，但 TARGETPATH=... 无空格，安全）。
    # 261206 cross: dbus 产物（.a/.pc）经 XX_SYSROOT 落 sysroot，判存在须加 XX_SYSROOT 前缀——否则 native 已有就
    #   跳过 cross 构建，下游 xfconf configure 报 "dbus-1 not found"（实跑根因）。
    if ! test -f ${XX_SYSROOT:-}/usr/local/static/dbus/lib/libdbus-1.a; then
      doExec env TARGETPATH=/usr/local/static/dbus sh /src/x-dbus/build.sh dbus || exit 1
    fi
    if ! test -f ${XX_SYSROOT:-}/usr/local/lib/libdbus-glib-1.a; then
      doExec sh /src/x-dbus/build.sh dbus_glib || exit 1   # 2026-12-04 用户拍板「参考其他库装法」：去 env TARGETPATH（dbus_glib 函数已改 PREFIX=/usr/local，不 oneBuild 不写 buildinfo）
    fi
    # xfce 库栈（依赖序；xfconf 起需 pc 链：xfce + dbus + dbus-glib）。
    export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:/usr/local/static/dbus/lib/pkgconfig"
    doExec xfce_lib libxfce4util-4.12.1 "https://archive.xfce.org/src/xfce/libxfce4util/4.12/libxfce4util-4.12.1.tar.bz2" libxfce4util.a --disable-nls --disable-gtk-doc || exit 1
    doExec xfce_lib xfconf-4.12.1 "https://archive.xfce.org/src/xfce/xfconf/4.12/xfconf-4.12.1.tar.bz2" libxfconf-0.a --disable-nls --disable-perl-bindings || exit 1
    doExec xfce_lib libxfce4ui-4.12.1 "https://archive.xfce.org/src/xfce/libxfce4ui/4.12/libxfce4ui-4.12.1.tar.bz2" libxfce4ui-1.a --disable-nls --disable-gtk3 --disable-startup-notification --disable-gladeui || exit 1
    doExec xfce_lib exo-0.10.6 "https://archive.xfce.org/src/xfce/exo/0.10/exo-0.10.6.tar.bz2" libexo-1.a --disable-nls || exit 1
    # 2026-12-10: garcon 双库（主 libgarcon-1.a + 伴生 libgarcon-gtk2-1.a）。伴生库缺失必须重建（见 xfce_lib 跳过坑），
    #   XFCE_LIB_EXTRAS 声明伴生库，skip/后置校验都判它（否则只判主库，伴生缺 → 下游链 -lgarcon-gtk2-1 失败）。
    export XFCE_LIB_EXTRAS="libgarcon-gtk2-1.a"
    doExec xfce_lib garcon-0.4.0 "https://archive.xfce.org/src/xfce/garcon/0.4/garcon-0.4.0.tar.bz2" libgarcon-1.a --disable-nls || exit 1
    unset XFCE_LIB_EXTRAS
    # libexif（thunar/ristretto 需要）。
    doExec libexif || exit 1
    # gtksourceview-2.10.5（mousepad 0.4.2 语法高亮需要；最后 GTK2 版，依赖仅 gtk2+libxml2 均已有）。
    # xfce_lib 复用（装 /usr/local；--disable-nls/--disable-gtk-doc 受支持已核）。
    # 261206: gsv 用组件 prefix 装——.a/.pc/.lang(语言规格) 全落 /usr/local/static/mousepad，
    #   baked datadir=组件目录，rootfs 只带 /usr/local/static 也能找到语言规格，无需 Dockerfile 补 COPY。
    export XFCE_PREFIX=/usr/local/static/mousepad
    doExec xfce_lib gtksourceview-2.10.5 "https://download.gnome.org/sources/gtksourceview/2.10/gtksourceview-2.10.5.tar.bz2" libgtksourceview-2.0.a --disable-nls --disable-gtk-doc || exit 1
    # 2026-12-07: gsv 数据（language-specs/styles）经 xfce_lib DESTDIR 落 sysroot，但 mousepad 运行时读 baked
    #   DATADIR（native /usr/local/static/mousepad/share/gtksourceview-2.0/，编译进 libgtksourceview）→ 拷 native
    #   供 rootfs（Dockerfile 集成段只 COPY native /usr/local/static，sysroot 产物不进 rootfs）。
    if [ -n "$XX_SYSROOT" ] && [ -d "$XX_SYSROOT/usr/local/static/mousepad/share" ]; then
      mkdir -p /usr/local/static/mousepad/share 2>/dev/null || true
      cp -r "$XX_SYSROOT/usr/local/static/mousepad/share/." /usr/local/static/mousepad/share/ 2>/dev/null || true
      log "gsv 数据 sysroot->native 拷贝完成"
    fi
    unset XFCE_PREFIX
    ;;
full)
    # export TARGETPATH=/usr/local/static/xfce4
    sh /src/v-xfce4/build.sh xfce4settings &
    export TARGETPATH=/usr/local/static/ristretto #spec for xx/.buildinfo.txt @oneBuild
    sh /src/v-xfce4/build.sh ristretto &
    export TARGETPATH=/usr/local/static/thunar
    sh /src/v-xfce4/build.sh thunar &
    export TARGETPATH=/usr/local/static/mousepad
    sh /src/v-xfce4/build.sh mousepad &
    wait; doExec_check || exit 1   # 并发组2 错误码识别
    ;;
*) #compile
    oneBuild $1
    ;;
esac
