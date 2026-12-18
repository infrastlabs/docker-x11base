#!/bin/sh
set -e
source /src/common.sh
export DOEXEC_CALLER="${DOEXEC_CALLER:-u-gtk}"

# 静态库链装在 /usr/local，其 .pc 也在 /usr/local/lib/pkgconfig；Alpine pkgconf 默认不含该路径
# → 前置 PKG_CONFIG_PATH，让 librsvg configure 能找到组1 新装的 libcroco-0.6.pc（gdk-pixbuf/atk 同理，供 gtk 用）。
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

function atk(){ ##@meson
  # apk update; apk add gobject-introspection-dev

  log "Downloading atk..."
  branch="--branch=ATK_2_35_1" #ATK_2_36_0  [2.35.1@ubt2004; 2.36.0@alpine315]
  branch="--branch=ATK_2_36_0"
  # 源码源切到 gitee 镜像: GNOME/atk 仓库已归档消失(github 404), 改由 g-system/fk-atk 提供 (tag ATK_2_36_0)
  rm -rf $SRCROOT/atk; gitclone https://gitee.com/g-system/fk-atk $SRCROOT/atk $branch
  cd $SRCROOT/atk
    # [44/53] Linking static target atk/libatk-1.0.a
    # [45/53] Linking target atk/libatk-1.0.so.0.23510.1 ##err attempted static link of dynamic object '/usr/lib/libglib-2.0.so'
    # export LDFLAGS="-Wl,--as-needed --static -static -Wl,--strip-all"
    export LDFLAGS="-Wl,--as-needed -Wl,--strip-all"
    # ./autogen.sh 
    # ./configure --enable-static; 
    # meson build
    # static>> undefined reference to 'png_destroy_write_struct'
    meson build  --default-library=both ${XX_CROSS_FILE:+--cross-file "$XX_CROSS_FILE" -Dintrospection=false} #both static
    xx_meson_crossfix build  # 2026-11-24: meson 交叉 native 头泄漏修复(armv7 ILP32 暴露, 见 common.sh)

  log "Compiling atk..."
    if [ -n "$XX_CROSS_FILE" ]; then
      # 交叉：只编 .a 目标（全量 ninja/install 会链 libatk-1.0.so → 拉 host x86 libglib-2.0.so "wrong format"）；.a 手动落 sysroot
      ninja -C build/ atk/libatk-1.0.a
      cp -a build/atk/libatk-1.0.a ${XX_SYSROOT:-}/usr/lib/
    else
      # make
      ninja -C build/
      ninja -C build/ install
      cp -a /usr/local/lib/libatk-1.0.a /usr/lib/
    fi
}

# meson build>> clone: gi-docgen [by meson_py slow..; meson两个文件未找到docgen信息]
function gdk_pixbuf(){ ##@meson
  # apk update; apk add shared-mime-info

  log "Downloading gdk-pixbuf..."
  branch="--branch=2.40.0" #2.42.8 [2.40.0@ubt2004; 2.42.8@alpine315]
  branch="--branch=2.42.8"
  # 源码源切到 gitee 镜像 g-system/fk-gdk-pixbuf (tag 2.42.8 镜像内已确认)
  rm -rf $SRCROOT/gdk-pixbuf; gitclone https://gitee.com/g-system/fk-gdk-pixbuf $SRCROOT/gdk-pixbuf $branch
  cd $SRCROOT/gdk-pixbuf
  log "Patching gdk-pixbuf (builtin svg loader)..."
    patch -p1 < /src/u-gtk/gdk-pixbuf-2.42.8-lxtask-static.patch || { log "GDKPIXBUF PATCH FAILED"; exit 1; }
    # 2026-12-04: io-svg.c 改用 rsvg_handle_render_cairo（pixbuf-free）替代 rsvg_handle_get_pixbuf
    #   ——配合 librsvg pixbuf-free（w-tint2 剥 get_pixbuf），使 gdk_pixbuf↔librsvg 环从源头断。
    #   io-svg.c 自产 GdkPixbuf（render_cairo → cairo ARGB32 → 转 RGBA），librsvg 侧不再依赖 pixbuf。
    #   须在 lxtask-static.patch 之后（本 patch 基于其 io-svg.c 版本）。见三章 6.7.2/6.8。
    patch -p1 < /src/u-gtk/gdk-pixbuf-2.42.8-svg-render-cairo.patch || { log "GDKPIXBUF SVG RENDER-CAIRO PATCH FAILED"; exit 1; }
    # 2026-11-14 方案A：库层 svg 注册根治——注册函数导出 + get_type 必然调用（patch hunk 行号不稳，内联 python 修缮，不依赖补丁格式）
    python3 - <<'PYEOF'
import re
def p(fn, old, new):
    f = fn; s = open(f).read()
    assert s.count(old) == 1, (fn, old[:40], s.count(old))
    open(f, 'w').write(s.replace(old, new))
# 1) io.c: 导出 init_builtin + 幂等 guard
p('gdk-pixbuf/gdk-pixbuf-io.c',
  'static void\ngdk_pixbuf_io_init_builtin (void)\n{',
  'void\ngdk_pixbuf_io_init_builtin (void)\n{\n  static gboolean inited = FALSE;\n  if (inited) return;\n  inited = TRUE;')
# 2) io.h: 声明
p('gdk-pixbuf/gdk-pixbuf-io.h',
  'G_END_DECLS',
  'void gdk_pixbuf_io_init_builtin (void);\nG_END_DECLS')
# 3) gdk-pixbuf.c: include io.h + get_type 时调用注册
p('gdk-pixbuf/gdk-pixbuf.c',
  '#include "gdk-pixbuf-private.h"',
  '#include "gdk-pixbuf-private.h"\n#include "gdk-pixbuf-io.h"')
p('gdk-pixbuf/gdk-pixbuf.c',
  'G_IMPLEMENT_INTERFACE (G_TYPE_LOADABLE_ICON, gdk_pixbuf_loadable_icon_iface_init))',
  'G_IMPLEMENT_INTERFACE (G_TYPE_LOADABLE_ICON, gdk_pixbuf_loadable_icon_iface_init)\n                         gdk_pixbuf_io_init_builtin ();)')
print("reg-A applied")
PYEOF
    export LDFLAGS="-Wl,--as-needed -Wl,--strip-all" #同atk
    # ./autogen.sh 
    # ./configure; 
    # 2026-11-14: 补全 librsvg-2.0.pc 的 Requires.private（w-tint2 编的 .pc 为空）——否则 meson dependency('librsvg-2.0')
    #   静态链接测试 undefined reference（pango_cairo_*/Fc*/xml*）→ 判 NOT FOUND → svg loader 缺失（图标打叉根因）
    for pc in $XX_SYSROOT/usr/local/lib/pkgconfig/librsvg-2.0.pc $XX_SYSROOT/usr/lib/pkgconfig/librsvg-2.0.pc; do
      test -f "$pc" && sed -i 's/^Requires\.private:.*/Requires.private: pangocairo fontconfig libxml-2.0 libcroco-0.6/' "$pc" && echo "fixed: $pc"
    done
    # meson build
    # 2026-11-14: --default-library=both 链 libgdk_pixbuf-2.0.so 时把 non-PIC 的 libcairo.a/librsvg-2.a(w-tint2 STATIC=yes)塞入 →
    #   "relocation R_X86_64_TPOFF32/PC32 can not be used when making a shared object" → 链接失败(oneBuild 吞错, 产物仍是旧 .a 无 svg)。
    #   静态应用只需 .a → 改 static 只产 .a(不链 .so, 绕过 non-PIC 重定位检查), svg loader 才能进产物。
    meson build  --default-library=static -Dbuiltin_loaders=png,jpeg,svg -Dintrospection=disabled ${XX_CROSS_FILE:+--cross-file "$XX_CROSS_FILE"} #static only .a; 2026-11-14: introspection 禁用——否则 GdkPixbuf-2.0 临时二进制链新 .a 缺 librsvg 依赖→ninja cannot make progress→install 没跑
    xx_meson_crossfix build  # 2026-11-24: meson 交叉 native 头泄漏修复(armv7 ILP32 暴露, 见 common.sh)

  log "Compiling gdk-pixbuf..."
    # 2026-11-15 源头修（不再 ninja 全量 + install）：
    #   builtin 之外的 loader，meson 会当共享模块(libpixbufloader-*.so)链接；每条 .so 都把
    #   libgdk_pixbuf-2.0.a + libstaticpixbufloader-*.a + librsvg-2.a + libcairo.a/libintl.a/libxml2.a
    #   整链拉进 -shared → non-PIC(cairo/intl) → "relocation R_X86_64_TPOFF32/PC32 can not be used
    #   when making a shared object" → 12 连败(error 刷屏, 原 oneBuild 吞成 err 0,pass + install 兜底 cp
    #   均治标)。我们只需主静态库(含 png/jpeg/svg builtin loader, ar 自证 io-svg.c.o ∈ .a) →
    #   只编该 ninja 目标即可绕开一切 .so 链接与 query-loaders/csource 工具。
    ninja -C build gdk-pixbuf/libgdk_pixbuf-2.0.a || { log "GDKPIXBUF NINJA FAILED"; exit 1; }

  log "Installing gdk-pixbuf (manual .a cp)..."
    # 头文件/.pc 沿用 apk gdk-pixbuf-dev 既有，下游 pkg-config gdk-pixbuf-2.0 → -L/usr/lib → 命中本 .a
    cp -f build/gdk-pixbuf/libgdk_pixbuf-2.0.a $XX_SYSROOT/usr/local/lib/ || { log "GDKPIXBUF LIB CP FAILED"; exit 1; }
    ls -lh $XX_SYSROOT/usr/local/lib/libgdk_pixbuf-2.0.a #hand: 1016.6K> build.sh_ver2.40.0_hand: 807.2K
    cp -f $XX_SYSROOT/usr/local/lib/libgdk_pixbuf-2.0.a $XX_SYSROOT/usr/lib/ #1016.4K @alpine's_ver_2.42.8
}

# You must have automake 1.7.x, 1,10.x, 1.11.x, 1.12.x, 1.13.x, 1.14.x
# or 1.15.x installed to compile Gtk+.
# Install the appropriate package for your distribution,
# or get the source tarball at http://ftp.gnu.org/gnu/automake/
# bash-5.1# apk list |grep automake  ##版本过高?
# automake-1.16.4-r1 x86_64 {automake} (GPL-2.0-or-later MIT Public-Domain) [installed]

# 改2.24.33;
# checking for gdk-pixbuf-csource... /usr/local/bin/gdk-pixbuf-csource
# checking for XOpenDisplay... no
# configure: error: *** libX11 not found. Check 'config.log' for more details.
# 
# xcompmgr>> # ref: opbox>> deps: 已全装
# 试着改回: meson的两个; （一样错：libX11 not found）
function gtk_ibus_a2(){
  # 方案A2(2026-11-07 定案+实测通过): 把 ibus im 模块静态注册进 libgtk-x11-2.0.a。
  # 前置: IBUS_BUILD 指向已构建的 ibus 源码树(client/gtk2/.libs 三对象 + src/.libs/libibus-1.0.a),
  # 默认 $SRCROOT/ibus; 产物缺失则跳过(基座 gtk 仍可用)。最终合并进 ./gtk/.libs/libgtk-x11-2.0.a。
  # 说明: gtkimmodule.o 用 make -n 捕获编译命令+追加 -DINCLUDE_IM_ibus 重编; ibusim.o 用守卫
  # 补丁+ -DINCLUDE_IM_ibus 重编(排除 g_module_check_init, 避免与 murrine_theme_main.o 冲突);
  # 其余 ibus 对象/libibus.a 直接取自 IBUS_BUILD 构建产物, ar r 按名合并。
  local IBUS="${IBUS_BUILD:-$SRCROOT/ibus}"
  local OBJ=$SRCROOT/ibus-a2-merge
  local IMD=$IBUS/client/gtk2/.libs
  git config --global --add safe.directory "$IBUS" 2>/dev/null || true
  [ -f "$IBUS/client/gtk2/.libs/im_ibus_la-ibusim.o" ] || IMD=$IBUS/client/gtk2
  # --enable-static --disable-shared(2026-12-18) 时 libtool 把对象编到 build 目录、.libs/ 只剩 im-ibus.a
  [ -f "$IMD/im_ibus_la-ibusim.o" ] || { log "A2 SKIP: ibus module objects NOT found ($IBUS)"; return 0; }
  [ -f "$IBUS/src/.libs/libibus-1.0.a" ] || { log "A2 SKIP: libibus-1.0.a NOT found ($IBUS)"; return 0; }
  log "A2: merge ibus im module -> ./gtk/.libs/libgtk-x11-2.0.a (IBUS=$IBUS)"
  rm -rf "$OBJ"; mkdir -p "$OBJ"; cd $SRCROOT/gtk
  # 1) gtkimmodule.c: 加 INCLUDE_IM_ibus do_builtin(ibus)
  grep -q "do_builtin (ibus)" gtk/gtkimmodule.c || patch -p1 < /src/u-gtk/gtk-ibus-builtin.patch || { log "A2 gtk patch FAILED"; exit 1; }
  # 2) 重编 gtkimmodule.o (继承配置宏 + INCLUDE_IM_ibus)
  # 2b) 强制源文件比 .o 新: 主 build 刚把对象编到最新, make -n 不打印命令 → touch 保证捕获到
  touch gtk/gtkimmodule.c
  local CMD; CMD=$(make -n -C gtk gtkimmodule.lo 2>/dev/null | grep -m1 "mode=compile")
  CMD=$(printf '%s' "$CMD" | sed -n 's#^.* xx-clang #xx-clang #p')
  CMD=$(printf '%s' "$CMD" | sed "s#-o gtkimmodule\.lo#-o $OBJ/gtkimmodule.o#; s#-DINCLUDE_IM_xim#-DINCLUDE_IM_xim -DINCLUDE_IM_ibus#")
  [ -n "$CMD" ] || { log "A2 FAIL: gtkimmodule compile cmd NOT captured"; exit 1; }
  ( cd $SRCROOT/gtk/gtk && eval "$CMD" ) || { log "A2 FAIL: gtkimmodule.o compile"; exit 1; }
  # 3) glue: im_module_* -> _gtk_immodule_ibus_*
  xx-clang $(pkg-config --cflags gtk+-2.0) -c /src/u-gtk/ibus-builtin-glue.c -o "$OBJ/ibus-builtin.o" || { log "A2 FAIL: glue compile"; exit 1; }
  # 4) ibusim.o: 守卫补丁 + -DINCLUDE_IM_ibus 重编
  # patch 文件上下文对 1.5.35 不匹配（上游已含 g_module_check_init）→ sed 就地包裹，与 v-ibus ibus_tree 同法
  if ! grep -q "#ifndef INCLUDE_IM_ibus" "$IBUS/client/gtk2/ibusim.c"; then
    log "A2: sed 包裹 ibusim.c 的 g_module_check_init"
    sed -i '/^G_MODULE_EXPORT const gchar\*$/i #ifndef INCLUDE_IM_ibus' "$IBUS/client/gtk2/ibusim.c"
    sed -i '/^g_module_check_init (GModule \*module)$/,/^}$/ s/^}$/}\n#endif/' "$IBUS/client/gtk2/ibusim.c"
  fi
  # 树刚编完时 make -n 认为目标已最新、不打印命令（make -B 在本机 make 上也不打印）→ touch 源文件强制重编
  touch "$IBUS/client/gtk2/ibusim.c"
  local IBCMD; IBCMD=$(make -n -C "$IBUS/client/gtk2" im_ibus_la-ibusim.lo 2>/dev/null | grep -m1 "mode=compile")
  IBCMD=$(printf '%s' "$IBCMD" | sed -n 's#^.* \(xx-clang\|gcc\) #\1 #p')
  # 2026-12-18: 树里编译器可能是 xx-clang(native/cross 均)或 gcc(旧树)，两者都认；只匹配 gcc 会让 cross 静默失败
  IBCMD=$(printf '%s' "$IBCMD" | sed "s#-o im_ibus_la-ibusim\.lo#-o $OBJ/ibusim.o#; s#-DHAVE_CONFIG_H#-DHAVE_CONFIG_H -DINCLUDE_IM_ibus#")
  [ -n "$IBCMD" ] || { log "A2 FAIL: ibusim compile cmd NOT captured"; exit 1; }
  ( cd "$IBUS/client/gtk2" && eval "$IBCMD" ) || { log "A2 FAIL: ibusim.o compile"; exit 1; }
  cp "$IMD/im_ibus_la-ibusimcontext.o" "$OBJ/ibusimcontext.o"
  cp "$IMD/im_ibus_la-iconwidget.o" "$OBJ/iconwidget.o"
  # 5) 解出 libibus-1.0.a 全部 .o
  ( cd "$OBJ" && ar x "$IBUS/src/.libs/libibus-1.0.a" )
  [ -n "$(ls "$OBJ"/libibus_1_0_la-*.o 2>/dev/null)" ] || { log "A2 FAIL: no libibus .o extracted"; exit 1; }
  # 6) ar r 按名替换/加入 (gtkimmodule.o 替换原版; 其余新增)
  ar r ./gtk/.libs/libgtk-x11-2.0.a "$OBJ/gtkimmodule.o" "$OBJ/ibus-builtin.o" "$OBJ/ibusim.o" "$OBJ/ibusimcontext.o" "$OBJ/iconwidget.o" "$OBJ"/libibus_1_0_la-*.o || { log "A2 FAIL: ar r"; exit 1; }
  log "A2 merged; _gtk_immodule_ibus_init count: $(nm ./gtk/.libs/libgtk-x11-2.0.a 2>/dev/null | grep -c ' T _gtk_immodule_ibus_init')"
}

# 增量应用 patch: 内容 hash 未变则跳过(文件 mtime 保持 → make 复用 .o);
# 变更则先 git checkout 还原触及文件到 HEAD, 再重打(新 mtime → 只重编这些 .o)。
# 依赖 gtk() 设置的 PATCHDIR / STATEDIR 全局。
function inc_patch(){
  local name="$1" files="$2"
  local pf="$PATCHDIR/$name"
  local h; h=$(sha256sum "$pf" 2>/dev/null | cut -d' ' -f1)
  [ -n "$h" ] || { log "inc_patch: $name MISSING ($pf)"; exit 1; }
  local prev; prev=$(cat "$STATEDIR/$name.sha" 2>/dev/null || true)
  if [ "$prev" = "$h" ]; then log "inc_patch: $name unchanged (skip)"; return 0; fi
  log "inc_patch: $name changed -> reset+apply"
  for f in $files; do git checkout --force -- "$f" 2>/dev/null || true; done
  patch -p1 < "$pf" || { log "PATCH FAILED: $name"; exit 1; }
  mkdir -p "$STATEDIR"  # fresh clone 后目录被 rm -rf 删; 写前再保证(见 gtk() clone 后 mkdir)
  echo "$h" > "$STATEDIR/$name.sha"
}

# ---- A2 前置：确保 ibus 构建树（2026-12-18 方案 B2：建树逻辑下沉 v-ibus/build.sh 的 a2prep）----
# 增量：树已有契约产物则直接复用；v-ibus 脚本缺失则维持旧行为（A2 自然 SKIP，不阻断构建）
function ibus_a2_prep(){
  local T="${IBUS_BUILD:-$SRCROOT/ibus}"
  if [ -f "$T/src/.libs/libibus-1.0.a" ] && \
     { [ -f "$T/client/gtk2/im_ibus_la-ibusim.o" ] || [ -f "$T/client/gtk2/.libs/im_ibus_la-ibusim.o" ]; }; then
    log "A2: reuse ibus tree ($T)"; return 0
  fi
  [ -f /src/v-ibus/build.sh ] || { log "A2: /src/v-ibus/build.sh absent -> keep SKIP"; return 0; }
  log "A2: preparing ibus tree via v-ibus/build.sh a2prep"
  doExec /src/v-ibus/build.sh a2prep || { log "A2: ibus tree prep FAILED"; exit 1; }
}

function gtk(){
  # apk update; apk add gtk-doc shared-mime-info

  log "Preparing gtk source tree..."
  branch="--branch=2.24.33"
  local GTK=$SRCROOT/gtk
  # 2026-11-27(4.1.5 ④): 交叉与 native 统一用 $SRCROOT/gtk(串行=/tmp/gtk, 并行=$WS/src/gtk);
  #   设 autotools 交叉环境(强制宿主 pkg-config——xx 交叉 pkg-config 忽略 PKG_CONFIG_LIBDIR; --host 交叉; 装 sysroot)。
  CROSS_HOST=""
  if [ -n "$XX_CROSS_FILE" ]; then
    GTK=$SRCROOT/gtk
    CROSS_HOST="--host=$(xx-info triple)"
    export CC=xx-clang
    export PKG_CONFIG=/usr/bin/pkg-config
    export PKG_CONFIG_LIBDIR="$XX_SYSROOT/usr/lib/pkgconfig:$XX_SYSROOT/usr/local/lib/pkgconfig:$XX_SYSROOT/usr/share/pkgconfig"
    export PKG_CONFIG_SYSROOT_DIR="$XX_SYSROOT"
    # 2026-11-24 方案二: 顶部 PKG_CONFIG_PATH 含 native /usr/local/lib/pkgconfig(旧 atk.pc/librsvg.pc)，
    #   会抢先于 PKG_CONFIG_LIBDIR → gtk configure 解析 native atk → 链 native libatk-1.0.so 失败。
    #   cross 下清掉(只用 sysroot PKG_CONFIG_LIBDIR)；native 路径不动。
    unset PKG_CONFIG_PATH
    log "gtk: CROSS ($XX_TRIPLE) tree=$GTK"
  fi
  local PATCHDIR="${PATCH_DIR:-/src/u-gtk}"
  local SIGFILE="$GTK/.u-gtk-config.sig"
  local STATEDIR="$GTK/.u-gtk-state"
  mkdir -p "$STATEDIR"
  # 安全目录: 树可能由外部(host/另一容器)拷贝进来, 属主非 root, git 拒绝操作。
  git config --global --add safe.directory "$GTK" 2>/dev/null || true
  # ① 源码树缓存: 已有完整配置的树则复用(增量), 否则全新 clone。
  #    复用判定需 .git(能 checkout 还原) + config.status(已 configure 过)。
  #    当前 broken 状态(无 .git 或半成品)会被丢弃重 clone。
  if [ -d "$GTK/.git" ] && [ -f "$GTK/config.status" ]; then
    log "Reuse $SRCROOT/gtk source tree (incremental)"
    cd "$GTK"
  else
    log "Fresh clone gtk (no usable cache)"
    # 源码源切到 gitee 镜像 g-system/fk-gtk (tag 2.24.33 镜像内已确认; 默认分支 main 为 gtk4, 必须按 tag 拉)
    rm -rf "$GTK"; gitclone https://gitee.com/g-system/fk-gtk "$GTK" $branch
    cd "$GTK"
  fi
  mkdir -p "$STATEDIR"  # fresh clone 的 rm -rf 会删掉 .u-gtk-state, clone 后重建; 增量则幂等
  # ② patch 增量: 按 patch 内容 hash 判定是否变更; 变更才 reset+重打(只重编该 patch
  #    触及的 .o), 未变则跳过(文件 mtime 保持 → make 时间戳增量复用 .o)。
  #    .libs/*.o、Makefile、config.status 是 untracked 生成物, 不受 checkout 影响。
  log "Applying gtk patches (incremental)..."
    inc_patch gtkthemes-builtin-murrine.patch "gtk/gtkthemes.c"
    inc_patch gtk2-2.24.33-lxtask-static.patch "gtk/gtkmain.c gtk/gtkmodules.c gtk/gtkprintbackend.c modules/engines/pixbuf/pixbuf-main.c"
    inc_patch gtk2-2.24.33-printbackends-static.patch "gtk/Makefile.am modules/printbackends/file/gtkprintbackendfile.c modules/printbackends/lpr/gtkprintbackendlpr.c"
    inc_patch gtkbuilder-static-types.patch "gtk/gtkbuilder.c"
    args="--disable-option-checking \
      --disable-FEATURE  \
      --disable-silent-rules \
      --disable-dependency-tracking \
      --enable-fast-install=yes \
      --disable-libtool-lock  \
      --disable-largefile  \
      --disable-maintainer-mode \
      --enable-shm=no \
      --enable-xkb=yes \
      --enable-xinerama=no \
      --disable-rebuilds \
      --disable-visibility \
      --enable-explicit-deps=no \
      --disable-glibtest    \
      --disable-modules     \
      --disable-cups \
      --disable-papi \
      --enable-introspection=no \
      --enable-gtk-doc=no \
      --enable-gtk-doc-html=no \
      --enable-gtk-doc-pdf=no \
      --enable-man=no"
      # --enable-static=yes \
      # --enable-shared=no \
    # export LDFLAGS="-Wl,--as-needed --static -static -Wl,--strip-all"
    export LDFLAGS="-Wl,--as-needed -Wl,--strip-all"
    CONFIG_ARGS="--enable-static --disable-shared --with-included-immodules=xim --prefix=/usr"  # --disable-shared: 项目只要 .a; 原默认建 .so 在 murrine/pixmap merge 前链接 → theme_* undefined
    # ③ configure 缓存: 参数 + Makefile.am 补丁未变 → 跳过 configure (省 ~5min)。
    #    Makefile.am 补丁(printbackends)变更才需重新生成 Makefile.in; 只改 .c 的补丁不需要。
    local SIG=$( { cat "$PATCHDIR/gtk2-2.24.33-printbackends-static.patch"; echo "$CONFIG_ARGS${CROSS_HOST:+ $CROSS_HOST}"; } | sha256sum | cut -d' ' -f1 )
    if [ -f config.status ] && [ "$(cat "$SIGFILE" 2>/dev/null)" = "$SIG" ]; then
      log "Skip configure (args + Makefile.am patch unchanged)"
    else
      # NOCONFIGURE=1: GNOME autogen.sh 无参自动跑 configure（交叉下不带 --host 报 cannot run C compiled programs）
      if [ -n "$XX_CROSS_FILE" ]; then
        NOCONFIGURE=1 ./autogen.sh
      else
        ./autogen.sh
      fi
      # 2026-11-04: 内置 XIM(输入法)走 --with-included-immodules=xim → libstatic-im-xim + -DINCLUDE_IM_xim,
      # 静态下无需 dlopen(实测 3.5.1)。注意 args1 是死代码(从未定义), 参数必须真传这里, 别塞进 args= 块。
      ./configure $CONFIG_ARGS $CROSS_HOST
      echo "$SIG" > "$SIGFILE"
    fi

  log "Compiling gtk..."
    # make -j$(nproc) #gtk全部构建>> build.sh pcmanfm>> 生成pcmanfm静态文件成功
    # 
    # retry2
    # 2026-11-11: 串行——原并行(gdk & gtk)无依赖协调, gtk 会先于 gdk 生成 gdkenumtypes.h
    # → fatal error: gdk/gdkenumtypes.h not found (可恢复但报错刷屏); 先 gdk 完(生成头)再 gtk 彻底避免。
    # 2026-11-11: 只建库目标(.la→.a), 不建工具(gtk-query-immodules-2.0/g-ir-scanner 临时可执行
    # 会静态链 .a, 而 .a 的 gtkthemes.o 引用 theme_*(murrine/pixmap) 尚未 merge → undefined reference;
    # 项目只要 .a, 工具无需构建。库目标依赖含 gdkenumtypes.h 生成。
    # || log 容忍部分失败(如 .so 目标), 真正门在下方 [ -f .a ] 检查。
    # 2026-11-11: gdkenumtypes.h 由 stamp-gdkenumtypes.h 标记控制——make libgdk 并行编 .o 时,
    # gdkenumtypes.h(无recipe, 仅依赖 stamp)不等待 stamp 生成头 → 头缺失 fatal。
    # 强制 rm 头+stamp 重跑 glib-mkenums 生成头, 再并行编库, 消除竞争(d9d3e1e 只 make 头, stamp 在则跳过无效)。
    rm -f gdk/gdkenumtypes.h gdk/stamp-gdkenumtypes.h
    # 2026-11-11: BUILT_SOURCES(生成头/源: gdkconfig.h gdkalias.h gdkenumtypes.* gdkmarshalers.* gdkaliasdef.c)
    # 是 all 的依赖, 不是 libgdk-x11-2.0.la 的依赖——直接建 .la 目标会跳过生成头
    # (CI fresh: gdkalias.h 缺失 → fatal error 'gdkalias.h' file not found; 同理 gtktypebuiltins.h)。
    # 先显式生成全部 BUILT_SOURCES, 再建库目标(不建 all 的工具: 工具链 .a 未 merge theme_* 会 undefined; 项目只要 .a)。
    # 同 gdkenumtypes.h 教训(d9d3e1e/292e74b), 别只补出错的头, 一次把 BUILT_SOURCES 全生成。
    make -j$(nproc) -C gdk gdkconfig.h gdkalias.h gdkenumtypes.h gdkmarshalers.h gdkaliasdef.c gdkenumtypes.c gdkmarshalers.c || log "gdk BUILT_SOURCES rc=$? (continue)"
    # 2026-11-12: libgdk-x11-2.0.la 的 DEPENDENCIES/LIBADD 引用 x11/libgdk-x11.la(X11 后端子库), 但
    # gdk/Makefile 无其构建规则——它只由 SUBDIRS 递归(make all 的 all-recursive; gdk SUBDIRS=$(gdktarget) . tests,
    # gdktarget=x11)构建。直接建 .la 目标不触发 SUBDIRS 递归 → fresh 树缺 x11/libgdk-x11.la → "No rule to make target"。
    # 显式先建 x11 子库, 再建 gdk 主库(其 link 依赖 x11/.la), 否则 gtk 再因缺 ../gdk/libgdk-x11-2.0.la 亡。
    # 同 BUILT_SOURCES(121a4de)/gdkenumtypes.h(292e74b) 教训: .la 目标不触发子库递归, 需显式补建。
    make -j$(nproc) -C gdk/x11 libgdk-x11.la || log "gdk x11 rc=$? (continue)"
    make -j$(nproc) -C gdk libgdk-x11-2.0.la || log "gdk make rc=$? (partial, .a checked below)"
    # gtk 3 个头由 stamp 标记控制(同 gdkenumtypes.h): stamp 在但头缺失 → make 跳过重建。
    # 仅头缺失时 rm stamp 强制重建(增量复用头在则不动, 免无谓重编; fresh clone 无 stamp 天然全重建)。
    [ -f gtk/gtktypebuiltins.h ] || rm -f gtk/stamp-gtktypebuiltins.h
    [ -f gtk/gtkmarshal.h ] || rm -f gtk/stamp-gtkmarshal.h
    [ -f gtk/gtkmarshalers.h ] || rm -f gtk/stamp-gtkmarshalers.h
    make -j$(nproc) -C gtk gtkalias.h gtktypebuiltins.h gtkmarshal.h gtkmarshalers.h gtkbuiltincache.h gtkaliasdef.c gtktypebuiltins.c gtktypefuncs.c gtkmarshalers.c gtkmarshal.c || log "gtk BUILT_SOURCES rc=$? (continue)"
    make -j$(nproc) -C gtk libgtk-x11-2.0.la || log "gtk make rc=$? (partial, .a checked below)"
    find |egrep "g.*k-x11.*\.a$"
    [ -f ./gtk/.libs/libgtk-x11-2.0.a ] || { log "libgtk-x11-2.0.a MISSING"; exit 1; }

  log "Building murrine theme engine (static)..."
    # 源码源切到 gitee 镜像 g-system/fk-murrine (master); 环境变量 MURRINE_GIT 仍可覆盖
    MURRINE_GIT="${MURRINE_GIT:-https://gitee.com/g-system/fk-murrine}"
    # ④ murrine 缓存: 已有构建树则复用, make 增量; 否则全新 clone+configure。
    git config --global --add safe.directory $SRCROOT/murrine 2>/dev/null || true
    git config --global --add safe.directory "$SRCROOT/murrine" 2>/dev/null || true
    # 2026-11-27(4.1.5 ④): 交叉与 native 统一 $SRCROOT/murrine(串行=/tmp/murrine, 并行=$WS/src/murrine)。
    MURRINE=$SRCROOT/murrine
    if [ -d "$MURRINE/.git" ] && [ -f "$MURRINE/config.status" ]; then
      log "Reuse $MURRINE (incremental)"
      ( cd "$MURRINE" && unset LDFLAGS; make -j$(nproc) )
    else
      rm -rf "$MURRINE"; gitclone "$MURRINE_GIT" "$MURRINE"
      ( cd "$MURRINE" && unset LDFLAGS; \
        if [ -n "$XX_CROSS_FILE" ]; then \
          ./autogen.sh --enable-static --disable-shared $CROSS_HOST; \
        else \
          ./autogen.sh && ./configure --enable-static --disable-shared; \
        fi; \
        make -j$(nproc) )
    fi
    [ -f "$MURRINE/.libs/libmurrine.a" ] || { log "MURRINE build FAILED"; exit 1; }
    ar r ./gtk/.libs/libgtk-x11-2.0.a "$MURRINE"/*.o
    log "Merged murrine into ./gtk/.libs/libgtk-x11-2.0.a"
  log "Pixmap theme engine (builtin via Makefile.am source, no separate make/ar r)..."
    # 2026-11-11: pixbuf engine 改为编进 libgtk——printbackends-static.patch 的 gtk/Makefile.am
    # 已加 modules/engines/pixbuf/pixbuf-draw.c+pixbuf-main.c 到 gtk_os_unix_c_sources, make -C gtk
    # 自然编进 libgtk-x11-2.0.a(提供 pixmap_theme_* 符号, gtkthemes-builtin-murrine.patch 已 extern 声明;
    # 2026-11-12: 补 pixbuf-rc-style.c+pixbuf-render.c(初版漏——pixmap engine 共 4 .c, 只加 2 导致
    # 应用链 libgtk 拉入 pixmap theme 对象时 theme_pixbuf_render/get_pixbuf/pixbuf_rc_style_register_type/
    # pixbuf_type_rc_style undefined, pavucontrol 静态链失败; 现 4 个全编进 libgtk 自含)。
    # pixbuf-main.c 的 theme_*→pixmap_theme_* 改名由 lxtask-static.patch 完成, 免与 murrine 冲突)。
    # 替代旧独立 make -C modules/engines/pixbuf + ar r merge(同 printbackends 复盘, 弃 ar r 魔改)。
    # 产物检查仍靠下方 [ -f .a ] + xx-verify。
  gtk_ibus_a2
  # 2026-12-18: A2 构建期自检——有树却静默 SKIP 会让镜像缺内置 ibus（生产镜像就踩过），必须硬失败
  if [ -f "${IBUS_BUILD:-$SRCROOT/ibus}/src/.libs/libibus-1.0.a" ]; then
    _n=$(nm ./gtk/.libs/libgtk-x11-2.0.a 2>/dev/null | grep -c ' T _gtk_immodule_ibus_init')
    [ "$_n" = "1" ] || { log "A2 ASSERT FAIL: libgtk 缺 _gtk_immodule_ibus_init (n=$_n)"; exit 1; }
    log "A2 assert OK: _gtk_immodule_ibus_init present"
  fi
  log "Print backends (file/lpr) built via Makefile.am sources..."
    # gtk2-2.24.33-printbackends-static.patch: ①改 gtkprintbackend{file,lpr}.c 的
    # pb_module_* → _gtk_print_backend_{file,lpr}_*（对齐 gtkprintbackend.c builtin 表）；
    # ②把两个 .c 加进 gtk/Makefile.am 的 gtk_os_unix_c_sources → make -C gtk 自然编进
    # libgtk-x11-2.0.a。替代旧 objcopy --redefine-sym + 手动 ar r（不正规，2026-11-05 复盘）。
    # 此段无需任何手动编/合并，产物检查靠下方 [ -f ... ] + xx-verify。
    # ./gdk/.libs/libgdk-x11-2.0.a
    # ./gtk/.libs/libgtk-x11-2.0.a
    # ./gdk/x11/.libs/libgdk-x11.a
    # # bash-5.1# ls -lh ./gdk/.libs/libgdk-x11-2.0.a ./gtk/.libs/libgtk-x11-2.0.a 
    # -rw-r--r--    1 root     root        5.0M Dec  1 17:12 ./gdk/.libs/libgdk-x11-2.0.a
    # -rw-r--r--    1 root     root       33.2M Dec  1 17:14 ./gtk/.libs/libgtk-x11-2.0.a
    # with args lite?
    # # bash-5.1# ls -lh ./gdk/.libs/libgdk-x11-2.0.a ./gtk/.libs/libgtk-x11-2.0.a 
    # -rw-r--r--    1 root     root        1.1M Dec  1 17:52 ./gdk/.libs/libgdk-x11-2.0.a
    # -rw-r--r--    1 root     root        8.6M Dec  1 17:56 ./gtk/.libs/libgtk-x11-2.0.a
    # without args
    # # bash-5.1# ls -lh ./gdk/.libs/libgdk-x11-2.0.a ./gtk/.libs/libgtk-x11-2.0.a
    # -rw-r--r--    1 root     root        1.2M Dec  1 18:26 ./gdk/.libs/libgdk-x11-2.0.a
    # -rw-r--r--    1 root     root        8.9M Dec  1 18:33 ./gtk/.libs/libgtk-x11-2.0.a
    # make -j$(nproc) #根目录下构建; >> build.sh pcmanfm>> 生成静态文件ok
    # # bash-5.1# ls -lh ./gdk/.libs/libgdk-x11-2.0.a ./gtk/.libs/libgtk-x11-2.0.a
    # -rw-r--r--    1 root     root        1.2M Dec  1 18:56 ./gdk/.libs/libgdk-x11-2.0.a
    # -rw-r--r--    1 root     root        8.9M Dec  1 19:05 ./gtk/.libs/libgtk-x11-2.0.a

  log "Installing gtk..."
    # make[3]: *** [/usr/share/gobject-introspection-1.0/Makefile.introspection:156: Gdk-2.0.gir] Error 1
    # make install  #make, make install err:>> 不影响静态库的生成 及安装到/usr/local/lib/libgdk_pixbuf-2.0.a
    # find /usr/local/lib |egrep "g.*k-x11.*\.a$"
    # cp /usr/local/lib/libgdk-x11-2.0.a /usr/local/lib/libgtk-x11-2.0.a /usr/lib/

    # ./gdk/x11/.libs/libgdk-x11.a 
    \cp -a ./gdk/.libs/libgdk-x11-2.0.a ./gtk/.libs/libgtk-x11-2.0.a $XX_SYSROOT/usr/lib/
}


function apkdeps(){
  apk update; 
      # menu-cache-dev \
  apk add gtk-doc shared-mime-info \
    gobject-introspection-dev \
    \
    gtk-doc intltool vala \
      gtk+2.0-dev \
    \
    fontconfig-static libxcomposite-dev \
    gdk-pixbuf-dev pango-dev # librsvg configure 需 gdk-pixbuf-2.0/pangocairo/pangoft2 .pc；gtk+2.0-dev 未传递装这两个（实测 MISS）
  # 2026-11-28(4.3.3, 用户拍板): native apkdeps 补公共库(对齐 cross 清单 453-465)——xrdp/tinc/rofi/x11vnc 的 amd64 缺
  #   openssl/lzo/libxkbcommon 致 TODO2611 应用层临时补; 现统一公共库装, 免各组件各自 apk。
  #   libxtst 无 apk 静态包, 不进清单, 留组件兜底(x11vnc libxtst() 构建, v-clipit 复用——4.3.3 方案A)。
  apk add openssl-dev openssl-libs-static lzo-dev libxkbcommon-dev libxkbcommon-static
  # 2026-11-24 方案二交叉: gtk+2.0-dev 进交叉 sysroot——提供 gtk+-2.0.pc/gdk-x11-2.0.pc + gtk 头
  #   （murrine/下游 lxtask/pcmanfm/geany 的 configure/编译需要；.a 由本脚本源码构建，dev 包无 .a）。
  # 2026-11-25: libjpeg-turbo-static 一并装——Alpine 把 libjpeg.a 拆到 static 包(dev 只 .so+头),
  #   gdk-pixbuf builtin jpeg loader / gsm / gtkmm 静态链需 libjpeg.a(armv7 实测缺→gdkmm generate_extra_defs FAIL)。
  # 2026-11-25: libbsd-dev/libmd-dev/libxi-dev 补装——Alpine .a 拆包反复踩坑: bsd/md 的 .a 在 dev(无 -static,
  #   且 libmd-static 包名不存在, 误装会整笔回滚), xi 的 xi.pc 供 xfce4settings configure(libXi.a 链接不引用);
  #   thunar/ristretto 链接 -lbsd -lmd、xfce4settings configure 查 Xi 均需(arm64 实测缺→thunar link FAIL/configure FAIL)。
  # 2026-11-25 补: libwebp-static/curl-static——gdk-pixbuf webp loader + feh 链 -lcurl;
  #   Alpine 把 .a 拆到 -static 包(dev 只 .so+头), 缺则 "cannot find -lwebp/-lcurl"(arm64 实测)。
  # 2026-11-26 订正: 移除 libzstd-static——Alpine v3.15 无该包(实测 apk 报 "libzstd-static (no such package)"),
  #   且 zstd-dev 只含 .so+头(无 libzstd.a); native amd64 gtk2 静态链同样无 libzstd.a 也能过
  #   (tiff loader 为模块不builtin, Libs.private 的 -lzstd 实际不被拉), 故交叉同样不装。
  # if 形式: [ -n ] && cmd 作函数末句时, native(XX_CROSS_FILE 空) 返回 1 → apkdeps rc=1(b_deps || exit 1 中止)。
  #   2026-11-26: amd64 纳入 gtk224.xx 循环后 native apkdeps 首跑即踩; 原 gtk224-2 建于本行加入前, 未触发。
  if [ -n "$XX_CROSS_FILE" ]; then xx-apk --no-cache --no-scripts add gtk+2.0-dev libjpeg-turbo-static libbsd-dev libmd-dev libxi-dev libwebp-static curl-static; fi
  # 注: gtk-doc 提供 gtkdocize, 供 w-tint2 的 libcroco autogen.sh 用 (b_deps 组1 前已装)。
}

case "$1" in
cache)
    # down_catfile ${XRDP_URL} > /dev/null
    ;;
full)
    echo "emp";
    ;;
b_deps)
    # exit 0 #dbg: for quick return with ci-build
    doExec apkdeps || exit 1   # u-gtk 的 apkdeps 放最前: 含 gtk-doc(gtkdocize), 供组1 libcroco autogen.sh 用
    doExec /src/openbox/build.sh apkdeps || exit 1   # openbox 依赖(静态库链); 不动
    doExec_mark "group1: pango libxrandr Xdamage libcroco"   # 组边界: 留痕不清, check 只读本组
    doExec /src/openbox/build.sh pango & ##needed by gtk
    doExec /src/openbox/build.sh libxrandr & #same: x-xrdp/build.sh
    doExec /src/xcompmgr/build.sh Xdamage &
    doExec env STATIC=yes bash /src/w-tint2/build.sh libcroco & #librsvg 前置，复用 w-tint2 脚本
    wait
    doExec_check || exit 1   # 并发组1 错误码识别: 任一失败即退出
    doExec_mark "group2: librsvg atk"   # 组边界: 留痕不清, check 只读本组
    doExec env STATIC=yes bash /src/w-tint2/build.sh librsvg & #librsvg > libcroco；STATIC=yes 只出 .a
    doExec /src/u-gtk/build.sh atk & #needed by gtk
    wait
    doExec_check || exit 1   # 并发组2 错误码识别
    doExec /src/u-gtk/build.sh gdk_pixbuf || exit 1 #needs librsvg (svg loader)
    # 2026-12-18 A2: 先把 ibus 树建好（只建树不装），下面 gtk() 内部的 gtk_ibus_a2 直接取用
    ibus_a2_prep || exit 1
    doExec /src/u-gtk/build.sh gtk || exit 1
    
    # imlib2 框架级图片库: 5 个 w-* 应用(feh/scrot/hsetroot/tint2/xlunch)共用; 直接调 w-xlunch 定制构建(内置 PNG/SVG/JPEG loader 嵌入),
    # 避免各 w-* stage 重复下载+编译(~4次/镜像); 产物 /usr/local/lib/libImlib2.a
    doExec /src/w-xlunch/build.sh imlib2 || exit 1

    # 方案B(2026-11-27 1.4): 公共库统一装——u-gtk 一次性装共享静态库进 sysroot, 下游应用不再各自 xx-apk。
    #   1.4.1 公共库全清单(≥2 组件, 45 唯一包/展开约 62 apk 包): 本脚本 b_deps 尾部统一 xx-apk add
    #   (进 sysroot, 仅 is-cross); native(amd64) 由同脚本 apkdeps 的 apk add 进宿主(见下方 apkdeps)。
    #   注: openssl 静态包名实测为 openssl-libs-static(非 openssl-static, 1.4.1 手误);
    #   cairo/pango/gtk+2.0/librsvg 的 .a 由本脚本源码构建产出, 此处只装其 -dev(.pc+头);
    #   libxdamage/libxrandr 由本脚本源码构建(不补 apk); gpg-error 实测 lxtask+pcmanfm 都用(1.4.3 单次出入, 2026-11-27 验证)→归公共。
    if [ -n "$XX_CROSS_FILE" ]; then
      xx-apk --no-cache --no-scripts add \
        brotli-static bzip2-static cairo-dev cairo-static curl-static expat-static \
        fontconfig-dev fontconfig-static freetype-dev freetype-static fribidi-dev fribidi-static \
        glib-dev glib-static graphite2-static gtk+2.0-dev harfbuzz-dev harfbuzz-static \
        jpeg-dev libbsd-dev libffi-dev libjpeg-turbo-static libmd-dev libpng-dev libpng-static \
        librsvg-dev libwebp-static libx11-dev libx11-static libxau-dev libxcb-dev libxcb-static \
        libxcomposite-dev libxcursor-dev libxdamage-dev libxdmcp-dev libxext-dev libxfixes-dev \
        libxft-dev libxi-dev libxinerama-dev libxkbcommon-dev libxkbcommon-static libxml2-dev \
        libxrandr-dev libxrender-dev lzo-dev openssl-dev openssl-libs-static pango-dev pcre-dev \
        pixman-dev pixman-static util-linux-dev xorg-server-dev xz-dev zlib-dev zlib-static \
        libgpg-error-dev libgpg-error-static
    fi

    # view
    find /usr/lib |egrep "libpango|Xrandr|Xdamage|libatk|pixbuf|libgdk|libgtk" |grep "\.a$" |sort #|libfm|menu-cache
    ;;
*) #compile
    oneBuild $1   # 去嵌套 doExec: oneBuild 自处理日志+退出码, 失败由 set -e 捕获
    ;;          
esac
exit 0
