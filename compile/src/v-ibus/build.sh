#!/bin/sh
set -e
export DOEXEC_CALLER="${DOEXEC_CALLER:-v-ibus}"
source /src/common.sh

# v-ibus: IBus 输入法栈静态构建（方案 B panel + 方案 A2 im 模块源）
# 产物（全静态，xx-clang，musl）:
#   3rd (glog/leveldb/yaml/marisa/opencc/librime) -> /usr/local/static/ibus/3rd/{lib,include}
#   rime 数据            -> /usr/local/static/ibus/share/rime-data
#   ibus 1.5.35          -> /usr/local/static/ibus/{bin,libexec,lib,include,share}
#                           (bin/ibus-daemon ibus-setup; libexec/ibus-x11 ibus-memconf;
#                            lib/libibus-1.0.a; client/gtk2/im_ibus_la-*.o 供 u-gtk A2 合并)
#                           注: engine-simple/vala 绑定/gtk3 portal 需 GIR(--disable-introspection 下不可建)，已裁剪
#   panel (方案 B, 自定义) -> /usr/local/static/ibus/libexec/ibus-panel
#   ibus-rime 1.6.1      -> /usr/local/static/ibus/{libexec/ibus-rime,share/ibus/component/rime.xml,share/ibus-rime/icons}
#   rime plum (legacy)   -> /usr/local/static/ibus/{bin/rime-install,share/plum/}
# 依赖: x-dbus(静态 dbus/dbus-glib), u-gtk 基座 libgtk(供 panel 链), librime 数据。
# A2(把 ibus im 模块静态注册进 libgtk)由 u-gtk/build.sh 的 gtk_ibus_a2() 负责，本脚本只出 ibus 侧。

# ---- cross 编译支持（2026-12-18 参照 u-misc/w-tint2 方案二；native 零影响）----
# xx_cross_init 由 common.sh 末尾自动调用：is-cross 时导出 XX_CROSS_FILE/XX_SYSROOT/XX_TRIPLE/XX_MARCH。
#   ROOT="": native → 所有路径原样(/usr/local/static、/usr/lib)；cross → ROOT=$XX_SYSROOT，读写落 sysroot。
#   PREFIX/CMAKE_INSTALL_PREFIX/RIME_DATA_DIR 保持目标运行时路径(/usr/local/static)，install 用 DESTDIR=$XX_SYSROOT。
#   apk 一律改 xx-apk(同一行: native root=/、cross root=sysroot)；pkg-config 走 sysroot(LIBDIR+SYSROOT_DIR)。
ROOT="${XX_SYSROOT:-}"
CROSS_HOST=""; XX_DESTDIR=""; CMAKE_CROSS=""
if [ -n "$XX_CROSS_FILE" ]; then
  CROSS_HOST="--host=$(xx-info triple)"
  XX_DESTDIR="DESTDIR=$XX_SYSROOT"
  CMAKE_CROSS="-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=$XX_MARCH"
  export CC=xx-clang CXX=xx-clang++
  export PKG_CONFIG=/usr/bin/pkg-config
  export PKG_CONFIG_LIBDIR="$XX_SYSROOT/usr/local/static/ibus/3rd/lib/pkgconfig:$XX_SYSROOT/usr/local/static/ibus/lib/pkgconfig:$XX_SYSROOT/usr/local/static/dbus/lib/pkgconfig:$XX_SYSROOT/usr/local/lib/pkgconfig:$XX_SYSROOT/usr/lib/pkgconfig:$XX_SYSROOT/usr/share/pkgconfig"
  export PKG_CONFIG_SYSROOT_DIR="$XX_SYSROOT"
  unset PKG_CONFIG_PATH
  log "v-ibus: CROSS ($XX_TRIPLE, sysroot=$XX_SYSROOT)"
fi

# 2026-12-18: libtool 的 postdeps 会显式注入 -lgcc_s(autoconf 探测 gcc 默认库时捕获)，
#   而 Alpine 的 gcc 运行时只有 libgcc_s.so(动态)、无 libgcc_s.a → 静态链报 "cannot find -lgcc_s"。
#   静态 unwinder 符号在 libgcc_eh.a 里，复制为 libgcc_s.a 放 gcc 库目录(编译器默认搜索路径)即可。
#   native/cross 通用(手工直链 daemon/memconf 的 -lgcc_s 也依赖它)。
_GCCDIR=$(dirname "$(xx-clang -print-file-name=libgcc_eh.a 2>/dev/null)")
if [ -n "$_GCCDIR" ] && [ -f "$_GCCDIR/libgcc_eh.a" ] && [ ! -f "$_GCCDIR/libgcc_s.a" ]; then
  cp -f "$_GCCDIR/libgcc_eh.a" "$_GCCDIR/libgcc_s.a" && log "补 libgcc_s.a(=$_GCCDIR/libgcc_eh.a 复制，静态 -lgcc_s 用)"
fi

# apk 装包（native 走 common.sh 的 apk() 锁包装器；cross 走 xx-apk 自带锁），并行构建时重试。
function apk_add_retry(){
  if [ -n "$XX_CROSS_FILE" ]; then _apk_cmd=xx-apk; else _apk_cmd=apk; fi
  _i=0
  _out=$SRCROOT/.apk_retry.log
  until $_apk_cmd add "$@" >$_out 2>&1; do
    # apk 在 sysroot(--root) 下常"装完文件却返回 1"（1 error 无明细）；以包是否已注册为准
    if $_apk_cmd info -e "$1" >/dev/null 2>&1; then
      log "apk add $* rc!=0 但已安装，忽略"; break
    fi
    _i=$((_i+1))
    if [ $_i -ge 40 ]; then
      log "apk add $* FAILED (重试 40 次)"; tail -5 $_out; rm -f $_out; exit 1
    fi
    sleep 3
  done
  [ $_i -gt 0 ] && log "apk add $* OK (retry=$_i)"
  rm -f $_out
}

# ---- librime 依赖（源码构建到 /usr/local/static/ibus/3rd）----
# librime 需要 glog/leveldb/yaml-cpp/marisa/opencc 静态库 + Boost(apk boost1.77-static)。
# 这些库原为手工源码构建（无仓库脚本），此处固化以保证可复现。
# libnotify：ibus-rime 通知用真实静态库（复用 v-pasystray 的 libnotify() 构建 → /usr/lib/libnotify.a）。
# gflags：glog/ibus-rime 静态链需要 libgflags.a（Alpine 只有 gflags-dev 的 .so，无 .a）→ 源码静态构建
function deps_gflags(){
  log "Downloading gflags 2.2.2..."
  if [ ! -d $SRCROOT/gflags-2.2.2 ]; then
    gitclone $GITHUB/gflags/gflags $SRCROOT/gflags-2.2.2 --branch=v2.2.2
  fi
  cd $SRCROOT/gflags-2.2.2
  log "CMake gflags (static)..."
  mkdir -p build && cd build
  cmake -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr/local/static/ibus/3rd \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DGFLAGS_BUILD_TESTING=OFF \
    -DCMAKE_C_COMPILER=xx-clang -DCMAKE_CXX_COMPILER=xx-clang++ \
    $CMAKE_CROSS ..
  make -j$(nproc)
  make install $XX_DESTDIR
  [ -f $ROOT/usr/local/static/ibus/3rd/lib/libgflags.a ] || { log "libgflags.a MISSING"; exit 1; }
}

function deps_glog(){
  log "Downloading glog 0.6.0..."
  if [ ! -d $SRCROOT/glog-0.6.0 ]; then
    gitclone $GITHUB/google/glog $SRCROOT/glog-0.6.0 --branch=v0.6.0
  fi
  cd $SRCROOT/glog-0.6.0
  log "CMake glog (static)..."
  mkdir -p build && cd build
  cmake -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr/local/static/ibus/3rd \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF \
    -DCMAKE_C_COMPILER=xx-clang -DCMAKE_CXX_COMPILER=xx-clang++ \
    $CMAKE_CROSS ..
  make -j$(nproc)
  make install $XX_DESTDIR
  [ -f $ROOT/usr/local/static/ibus/3rd/lib/libglog.a ] || { log "libglog.a MISSING"; exit 1; }
}

function deps_leveldb(){
  log "Downloading leveldb 1.20..."
  if [ ! -d $SRCROOT/leveldb-1.20 ]; then
    gitclone $GITHUB/google/leveldb $SRCROOT/leveldb-1.20 --branch=v1.20
  fi
  cd $SRCROOT/leveldb-1.20
  # 2026-12-18 cross: build_detect_platform 的 SSE 探测用 `int main(){}` + -msse4.2，aarch64 的 xx-clang
  #   对 -msse4.2 只警告不报错(rc=0) → 误判支持 SSE → 编 port_posix_sse.cc 用 x86 intrinsic 失败。
  #   改探测为真实 SSE intrinsic（aarch64 编译必失败→不启用 SSE；native x86 仍成功→行为不变）。幂等。
  if ! grep -q "_mm_crc32_u8(0,0)" build_detect_platform 2>/dev/null; then
    sed -i 's|^      int main() {}$|      #include <nmmintrin.h>\n      int main(){return _mm_crc32_u8(0,0);}|' build_detect_platform
    rm -f build_config.mk
  fi
  log "Make leveldb (static archive, xx-clang++)..."
  # 仅构建静态归档 out-static/libleveldb.a；默认 all 会链共享库+db_bench，被容器全局 -static LDFLAGS 打断
  make out-static/libleveldb.a CC=xx-clang CXX=xx-clang++ OPT="-O2 -DNDEBUG"
  mkdir -p $ROOT/usr/local/static/ibus/3rd/lib $ROOT/usr/local/static/ibus/3rd/include/leveldb
  cp out-static/libleveldb.a $ROOT/usr/local/static/ibus/3rd/lib/
  cp include/leveldb/*.h $ROOT/usr/local/static/ibus/3rd/include/leveldb/
  [ -f $ROOT/usr/local/static/ibus/3rd/lib/libleveldb.a ] || { log "libleveldb.a MISSING"; exit 1; }
}

function deps_yaml(){
  log "Downloading yaml-cpp 0.8.0..."
  if [ ! -d $SRCROOT/yaml-cpp-0.8.0 ]; then
    gitclone $GITHUB/jbeder/yaml-cpp $SRCROOT/yaml-cpp-0.8.0 --branch=0.8.0
  fi
  cd $SRCROOT/yaml-cpp-0.8.0
  log "CMake yaml-cpp (static)..."
  mkdir -p build && cd build
  cmake -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr/local/static/ibus/3rd \
    -DYAML_CPP_BUILD_CONTRIB=OFF -DYAML_CPP_BUILD_TESTS=OFF -DYAML_CPP_BUILD_TOOLS=OFF \
    -DCMAKE_CXX_COMPILER=xx-clang++ \
    $CMAKE_CROSS ..
  make -j$(nproc)
  make install $XX_DESTDIR
  [ -f $ROOT/usr/local/static/ibus/3rd/lib/libyaml-cpp.a ] || { log "libyaml-cpp.a MISSING"; exit 1; }
}

function deps_marisa(){
  log "Downloading marisa-trie 0.2.6..."
  if [ ! -d $SRCROOT/marisa-trie-0.2.6 ]; then
    gitclone $GITHUB/s-yata/marisa-trie $SRCROOT/marisa-trie-0.2.6 --branch=v0.2.6
  fi
  cd $SRCROOT/marisa-trie-0.2.6
  log "Autoreconf + configure marisa..."
  autoreconf -i || true
  ./configure CC=xx-clang --prefix=/usr/local/static/ibus/3rd $CROSS_HOST
  make -j$(nproc)
  make install $XX_DESTDIR
  [ -f $ROOT/usr/local/static/ibus/3rd/lib/libmarisa.a ] || { log "libmarisa.a MISSING"; exit 1; }
}

function deps_opencc(){
  log "Downloading OpenCC 1.1.9..."
  if [ ! -d $SRCROOT/OpenCC-ver.1.1.9 ]; then
    gitclone $GITHUB/BYVoid/OpenCC $SRCROOT/OpenCC-ver.1.1.9 --branch=ver.1.1.9
  fi
  cd $SRCROOT/OpenCC-ver.1.1.9
  log "CMake OpenCC (static, 内含 marisa)..."
  mkdir -p build && cd build
  # 2026-12-18 cross: OpenCC 构建期要运行 opencc_dict(aarch64 二进制)生成 .ocd2 词典，x64 宿主跑不了
  #   (Error 127)。cross 时加 CMAKE_CROSSCOMPILING_EMULATOR=qemu-aarch64 -L <sysroot> 让其经 qemu 执行。
  #   qemu-aarch64 由 deps() 里 native apk 装(宿主工具)。native 时不设 emulator(CMake 直接跑本机二进制)。
  local OPENCC_EMU=""
  if [ -n "$XX_CROSS_FILE" ]; then
    OPENCC_EMU="-DCMAKE_CROSSCOMPILING_EMULATOR=/usr/bin/qemu-${XX_MARCH};-L;$XX_SYSROOT"
  fi
  cmake -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr/local/static/ibus/3rd \
    -DBUILD_DOCUMENTATION=OFF -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_CXX_COMPILER=xx-clang++ \
    "$OPENCC_EMU" \
    $CMAKE_CROSS ..
  make -j$(nproc)
  make install $XX_DESTDIR
  [ -f $ROOT/usr/local/static/ibus/3rd/lib/libopencc.a ] || { log "libopencc.a MISSING"; exit 1; }
}

function deps_apk(){
  # Boost 静态库为 librime 所需（filesystem/regex/system），apk boost1.77-static 已装
  # boost1.77-static(librime 需要) + iso-codes/-dev(ibus configure 无条件必需, ibusA L230)。
  # xx-apk 同一行兼容 native(root=/)与 cross(root=sysroot)。
  # boost: boost1.77-static 提供 .a(filesystem/regex/system)；boost-dev 提供头文件(Boost_INCLUDE_DIR,
  #   librime cmake find_package(Boost) 需要, ibusA L282「头文件需装 boost-dev」)。缺一 cmake 即报
  #   "Could NOT find Boost (missing: Boost_INCLUDE_DIR ...)"。
  [ -f $ROOT/usr/lib/libboost_filesystem.a ] || apk_add_retry boost1.77-static
  [ -f $ROOT/usr/include/boost/version.hpp ] || apk_add_retry boost-dev
  [ -f $ROOT/usr/lib/pkgconfig/iso-codes.pc ] || [ -f $ROOT/usr/share/pkgconfig/iso-codes.pc ] || apk_add_retry iso-codes iso-codes-dev
  # icu-static：ibus-rime 静态链 /usr/lib/libicu{uc,i18n,data}.a（镜像默认只有 .so）
  [ -f $ROOT/usr/lib/libicuuc.a ] || apk_add_retry icu-static icu-dev
  # cross: OpenCC 构建期要运行 aarch64 opencc_dict 生成词典 → 装 qemu-user 在 x64 宿主模拟执行。
  #   qemu 是「宿主工具」(要跑在 build 机 x64 上)，必须用 native apk(装根文件系统)，不能用 xx-apk
  #   (xx-apk cross 会把包装进 sysroot=aarch64 版，x64 宿主无法执行)。
  if [ -n "$XX_CROSS_FILE" ]; then
    apk info -e qemu-${XX_MARCH} >/dev/null 2>&1 || apk add qemu-${XX_MARCH}
  fi
}

# ---- librime 1.9.0（rime 引擎核心，C++；含 rime-data）----
function librime(){
  # 2026-12-18 cross: cmake find_package(Boost) 在 cross 下不搜 sysroot → 需 CMAKE_FIND_ROOT_PATH=sysroot
  #   + BOOST_ROOT(syroot/usr) + Boost_NO_SYSTEM_PATHS。native 留空(直接找根文件系统 /usr)。
  local CMAKE_LIBRIME_EXTRA=""
  if [ -n "$XX_CROSS_FILE" ]; then
    # CMAKE_FIND_ROOT_PATH 会让 cmake 在 sysroot 找到 aarch64 的 ar/ranlib（x64 宿主无法执行 →
    #   "Exec format error"），须显式指定宿主 x64 的 ar/ranlib。
    CMAKE_LIBRIME_EXTRA="-DCMAKE_FIND_ROOT_PATH=$XX_SYSROOT -DBOOST_ROOT=$XX_SYSROOT/usr -DBoost_NO_SYSTEM_PATHS=ON -DCMAKE_AR=/usr/bin/ar -DCMAKE_RANLIB=/usr/bin/ranlib"
  fi
  log "Downloading librime 1.9.0..."
  if [ ! -d $SRCROOT/librime-1.9.0 ]; then
    gitclone $GITHUB/rime/librime $SRCROOT/librime-1.9.0 --branch=1.9.0
  fi
  cd $SRCROOT/librime-1.9.0
  # 2026-12-20: librime #1282 marisa string table 未 8 字节对齐 → 候选文本全为 *（静态构建 bug）。
  # 上游修复 668b2df（align MARISA images to 8 bytes）按 1.9.0 适配为 librime-1282-marisa-align.patch。
  if ! grep -q "kImageAlignment" src/rime/dict/string_table.h; then
    patch -p1 < /src/v-ibus/librime-1282-marisa-align.patch || { log "LIBRIME MARISA ALIGN PATCH FAILED"; exit 1; }
  else
    log "librime marisa-align already patched, skip"
  fi
  # 2026-12-21: 候选翻页键位——默认 Horizontal|Linear 是左右选候选/上下翻页；改为上下选候选/左右翻页
  if ! grep -q "librime-arrow-keys" src/rime/gear/selector.cc; then
    log "Patching librime selector arrow keys (Up/Down=candidate, Left/Right=page)..."
    patch -p1 < /src/v-ibus/librime-selector-arrows.patch || { log "LIBRIME ARROW KEYS PATCH FAILED"; exit 1; }
  else
    log "librime arrow-keys already patched, skip"
  fi
  log "CMake librime (static, xx-clang)..."
  mkdir -p build && cd build
  cmake -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr/local/static/ibus/3rd \
    -DRIME_DATA_DIR=/usr/local/static/ibus/share/rime-data \
    -DBUILD_TEST=OFF -DENABLE_ASAN=OFF -DENABLE_LOGGING=ON \
    -DENABLE_THREADING=ON -DENABLE_EXTERNAL_PLUGINS=OFF \
    -DBUILD_STATIC=ON -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_PREFIX_PATH=$ROOT/usr/local/static/ibus/3rd \
    -DCMAKE_C_COMPILER=xx-clang -DCMAKE_CXX_COMPILER=xx-clang++ \
    $CMAKE_LIBRIME_EXTRA \
    $CMAKE_CROSS ..
  make -j$(nproc)
  make install $XX_DESTDIR
  # 数据归位：librime 的 share/rime-data 随 3rd 前缀装，实际应落组件 share/rime-data（RIME_DATA_DIR 常量指向此处）
  if [ -d $ROOT/usr/local/static/ibus/3rd/share/rime-data ]; then
    mkdir -p $ROOT/usr/local/static/ibus/share
    mv $ROOT/usr/local/static/ibus/3rd/share/rime-data $ROOT/usr/local/static/ibus/share/rime-data
    log "rime-data -> /usr/local/static/ibus/share/rime-data"
  fi
  [ -f $ROOT/usr/local/static/ibus/3rd/lib/librime.a ] || { log "librime.a MISSING"; exit 1; }
  log "librime done: $(ls -la $ROOT/usr/local/static/ibus/3rd/lib/librime.a | awk '{print $5}') bytes"
}

# ---- 校验现有 libdbus-1.a 架构是否匹配当前目标（builder base 镜像 native /usr/local/static/dbus 常残留 armv7）----
function dbus_lib_matches(){
  local f="$ROOT/usr/local/static/dbus/lib/libdbus-1.a"
  [ -f "$f" ] || return 1
  local want
  if [ -n "$XX_CROSS_FILE" ]; then
    case "$XX_MARCH" in
      aarch64) want="AArch64" ;;
      armv7l|arm) want="ARM" ;;
      x86_64|amd64) want="X86-64" ;;
      *) return 0 ;;
    esac
  else
    case "$(uname -m)" in
      x86_64|amd64) want="X86-64" ;;
      aarch64) want="AArch64" ;;
      armv7l|arm) want="ARM" ;;
      *) return 0 ;;
    esac
  fi
  readelf -h "$f" 2>/dev/null | grep -q "$want"
}

# ---- A2 前置（轻量）：dbus 静态 + iso-codes；不跑 deps()（不建 glog/leveldb/yaml/marisa/opencc）----
function a2_prereq(){
  # x-dbus 的安装前缀取 TARGETPATH（调用方常把它设成 ibus 前缀）→ 显式指定，避免 dbus 装进错目录
  local _dbus_lib="$ROOT/usr/local/static/dbus/lib/libdbus-1.a"
  if ! dbus_lib_matches; then
    if [ -f "$_dbus_lib" ]; then
      log "A2: existing libdbus-1.a arch mismatch for $(uname -m)/${XX_MARCH:-native}, rebuilding dbus..."
    fi
    ( export TARGETPATH=/usr/local/static/dbus; doExec /src/x-dbus/build.sh lib_dbus ) \
      || { log "A2: dbus static MISSING"; exit 1; }
    dbus_lib_matches || { log "A2: libdbus-1.a arch still mismatch after rebuild"; exit 1; }
  fi
  # iso-codes：先看 .pc 文件，避免无谓调用 apk（并行构建时 apk 数据库常被其它架构进程锁住，
  #   `apk` 会报 "Unable to lock database: temporary error (try again later)"）。
  if [ ! -f "$ROOT/usr/share/pkgconfig/iso-codes.pc" ] && [ ! -f "$ROOT/usr/lib/pkgconfig/iso-codes.pc" ]; then
    # native 走 common.sh 的 apk() 包装器（并行时 flock /tmp/apk-parallel.lock，与各架构 apkdeps 同一把锁）；
    #   cross 走 xx-apk（自带 /var/lock/xx-apk flock）。此前一律用 xx-apk → 与 native apk 两把不同的锁，撞 DB 锁。
    if [ -n "$XX_CROSS_FILE" ]; then _apk_cmd=xx-apk; else _apk_cmd=apk; fi
    _i=0
    until $_apk_cmd add iso-codes iso-codes-dev >/dev/null 2>&1; do
      _i=$((_i+1))
      [ $_i -ge 40 ] && { log "A2: iso-codes MISSING (apk add 重试 40 次仍失败，多为 apk 锁冲突)"; exit 1; }
      sleep 3
    done
    log "A2: iso-codes installed (apk retry=$_i)"
  fi
}

# ---- ibus 构建树（2026-12-18 A2 复用点：只出树，不链 daemon/memconf、不 install）----
# 产物契约（u-gtk 的 gtk_ibus_a2 依赖）：src/.libs/libibus-1.0.a + client/gtk2/im_ibus_la-ibusim.o + 可 make -n 的 Makefile
function ibus_tree(){
  a2_prereq
  log "Preparing ibus 1.5.35 build tree..."
  if [ ! -f $SRCROOT/ibus/configure.ac ]; then
    if [ -f /src/v-ibus/ibus-1.5.35.tar.gz ]; then
      rm -rf $SRCROOT/ibus; mkdir -p $SRCROOT/ibus
      tar xzf /src/v-ibus/ibus-1.5.35.tar.gz -C $SRCROOT/ibus --strip-components=1
    else
      gitclone $GITHUB/ibus/ibus $SRCROOT/ibus --branch=1.5.35
    fi
  fi
  cd $SRCROOT/ibus
  # main.c 自定义补丁（仅 per-IC set_engine；方案 D 进程内 GTK2 面板已于 2026-12-21 彻底移除）；幂等：已打则跳过
  if ! grep -q 'Force the rime engine on every XIM IC' client/x11/main.c; then
    log "Patching ibus client/x11/main.c (per-IC set_engine)..."
    patch -p1 < /src/v-ibus/ibus-1.5.35-main-c.patch || { log "IBUS MAIN.C PATCH FAILED"; exit 1; }
  else
    log "main.c already patched, skip"
  fi
  # ibusim.c A2 守卫（防止 libgtk 合并 im 模块后 g_module_check_init 重复定义）；幂等
  # 注：仓库里的 .patch 上下文对 1.5.35 tarball 不匹配（上游已含该函数），改用 sed 就地包裹
  if ! grep -q '#ifndef INCLUDE_IM_ibus' client/gtk2/ibusim.c; then
    log "Patching ibus client/gtk2/ibusim.c (INCLUDE_IM_ibus 守卫, sed 包裹上游 g_module_check_init)..."
    sed -i '/^G_MODULE_EXPORT const gchar\*$/i #ifndef INCLUDE_IM_ibus' client/gtk2/ibusim.c
    sed -i '/^g_module_check_init (GModule \*module)$/,/^}$/ s/^}$/}\n#endif/' client/gtk2/ibusim.c
  else
    log "ibusim.c already patched, skip"
  fi
  # memconf 落盘：静态/容器部署下 memconf 原本只在内存，daemon 重启配置即丢 → 落 ~/.config/ibus/memconf.ini
  if ! grep -q '_memconf_persist_save' conf/memconf/config.c; then
    log "Patching ibus conf/memconf/config.c (memconf 落盘)..."
    patch -p1 < /src/v-ibus/ibus-memconf-persist.patch || { log "IBUS MEMCONF PERSIST PATCH FAILED"; exit 1; }
  else
    log "memconf persist already patched, skip"
  fi
  # memconf 内嵌 ibus-daemon（方案 A：daemon 内置 org.freedesktop.IBus.Config 服务，默认不再起独立 ibus-memconf 进程）
  if ! grep -q 'ibusconfig-builtin' bus/main.c; then
    log "Patching ibus daemon (builtin memconf config service)..."
    patch -p1 < /src/v-ibus/ibus-memconf-builtin.patch || { log "IBUS BUILTIN MEMCONF PATCH FAILED"; exit 1; }
  else
    log "builtin memconf already patched, skip"
  fi
  log "Configuring ibus (gtk2 开, 其余关)..."
  # gtk2 必须开(client/gtk2 出 A2 用 im_ibus_la-*.o); gtk3/4/wayland/emoji-dict/unicode-dict 关。
  # --disable-dconf 时配置服务只能由 memconf(内存后端)提供 → --enable-memconf，否则 daemon 无 IBusConfigService。
  export PKG_CONFIG_PATH="$ROOT/usr/local/static/dbus/lib/pkgconfig:$ROOT/usr/local/lib/pkgconfig"
  # autogen.sh 默认会跑一次 ./configure --enable-gtk-doc（无 --disable-gtk3），须 NOCONFIGURE 跳过
  NOCONFIGURE=1 ./autogen.sh
  ./configure --enable-gtk2 \
    --disable-gtk3 --disable-gtk4 --disable-libnotify --disable-introspection \
    --disable-vala --disable-appindicator --disable-systemd-services --disable-dconf \
    --enable-memconf \
    --disable-wayland --disable-emoji-dict --disable-unicode-dict --enable-xim \
    --enable-static --disable-shared --disable-tests \
    --prefix=/usr/local/static/ibus $CROSS_HOST
  log "Compiling ibus..."
  # emoji/unicode-dict 关闭时 Makefile 仍引用 ibusemojigen.h/ibusunicodegen.h（生成规则被注释），建空占位
  [ -f src/ibusemojigen.h ] || echo '/* empty (emoji-dict disabled) */' > src/ibusemojigen.h
  [ -f src/ibusunicodegen.h ] || echo '/* empty (unicode-dict disabled) */' > src/ibusunicodegen.h
  # 静态链接需全部传递依赖；ibus 的 make 只捕获了非 --static 的 pkg-config 输出，且 libtool/.la+--as-needed
  # 会漏静态闭包。故用与 panel 相同的已验证静态 GTK2 全链路（start-group 处理循环依赖）+ xcb 注入 LIBS。
  # ⚠️已知限制: libtool 会吞 --start-group 且静态依赖闭包不全，导致 ibus-x11 的静态链不能由 make
  #   复现（此前误判为 libgdk 缺 gdk_drag_context_*；实测 libgdk 含全部拖拽符号）。
  #   daemon/memconf 的静态链同样受 libtool 吞 group 影响 → 手工直链补齐；ibus-x11 见下方 x11() 函数。
  # cross: 补 sysroot 库搜索路径（librsvg/croco 等装在 sysroot/usr/local/lib，子目录 make 链接需 -L 才找得到）
  IBUS_LIBS="-L$ROOT/usr/local/lib -L$ROOT/usr/lib -Wl,--start-group -lXinerama -lXfixes -lXrandr -lgdk-x11-2.0 -lgtk-x11-2.0 -latk-1.0 -lgdk_pixbuf-2.0 -lrsvg-2 -lcroco-0.6 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig -lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lfreetype -lpng -lXrender -lXcursor -lexpat -lxml2 -lz -lbz2 -llzma -lbrotlidec -lbrotlicommon -lintl -lfribidi -lharfbuzz -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lpcre -lgraphite2 -lffi -lgmodule-2.0 -lgpg-error -lpixman-1 -ljpeg -luuid -lmount -lblkid -lXcomposite -lcairo -lXdamage -Wl,--end-group"
  # 2026-12-18: gen-internal-compose-table 等 noinst_PROGRAMS 是「构建期宿主工具」（生成 C 源码，非产品），
  #   被容器全局 -static LDFLAGS 波及 → 静态链缺 glib 传递闭包(g_scanner/libintl/inflate)。改走动态 gcc
  #   （Makefile 内建 CC_FOR_BUILD 机制，原被注释）。native/cross 通用：host tool 永远跑在 build 机。
  sed -i 's|^#\$(noinst_PROGRAMS): CC=\$(CC_FOR_BUILD)|$(noinst_PROGRAMS): CC=$(CC_FOR_BUILD)|; s|^#\$(noinst_PROGRAMS): CCLD=\$(CC_FOR_BUILD)|$(noinst_PROGRAMS): CCLD=$(CC_FOR_BUILD)|; s|^#\$(noinst_PROGRAMS): CFLAGS=\$(CFLAGS_FOR_BUILD)|$(noinst_PROGRAMS): CFLAGS=$(CFLAGS_FOR_BUILD)|; s|^#\$(noinst_PROGRAMS): CPPFLAGS=\$(CPPFLAGS_FOR_BUILD)|$(noinst_PROGRAMS): CPPFLAGS=$(CPPFLAGS_FOR_BUILD)|; s|^#\$(noinst_PROGRAMS): LDFLAGS=\$(LDFLAGS_FOR_BUILD)|$(noinst_PROGRAMS): LDFLAGS=$(LDFLAGS_FOR_BUILD)|' src/Makefile
  # 2026-12-18 cross: glib 构建期工具(glib-compile-resources/genmarshal/mkenums)在 sysroot 里是 target(aarch64)
  #   版，x64 宿主无法执行 → 指宿主 /usr/bin 版(生成 C 源码的工具永远跑在 build 机)。native 用本机版，无需处理。
  #   同时 _FOR_BUILD 库路径去掉 sysroot -L(host gcc 要链宿主 glib，不能链 target 库)。
  if [ -n "$XX_CROSS_FILE" ]; then
    local _SR="${XX_SYSROOT%/}"   # 去尾斜杠，否则 -L 模式双斜杠不匹配 Makefile 单斜杠
    sed -i \
      -e 's|^GLIB_COMPILE_RESOURCES = .*|GLIB_COMPILE_RESOURCES = /usr/bin/glib-compile-resources|' \
      -e 's|^GLIB_GENMARSHAL = .*|GLIB_GENMARSHAL = /usr/bin/glib-genmarshal|' \
      -e 's|^GLIB_MKENUMS = .*|GLIB_MKENUMS = /usr/bin/glib-mkenums|' \
      -e "s|-L${_SR}/usr/lib ||g" -e "s|-L${_SR}/usr/local/lib ||g" \
      src/Makefile
    # 2026-12-19 armv7: 宿主工具(gen-internal-compose-table)用 $(glib_cflags)，cross 下含 sysroot -I；
    #   x86_64 宿主 gcc 用 armv7(32 位 musl) 头文件编译会引 __stat_time64/__lstat_time64（target 符号）→ 宿主链接必失败。
    #   arm64/x86_64 头文件无该重定向，故只在 armv7 暴露。给 noinst_PROGRAMS 覆盖成宿主 glib cflags。
    _HGLIBC=$(env -u PKG_CONFIG_LIBDIR -u PKG_CONFIG_SYSROOT_DIR -u PKG_CONFIG_PATH pkg-config --cflags glib-2.0 2>/dev/null)
    [ -n "$_HGLIBC" ] && sed -i "/^\$(noinst_PROGRAMS): LDFLAGS=\$(LDFLAGS_FOR_BUILD)/a \$(noinst_PROGRAMS): glib_cflags=$_HGLIBC" src/Makefile
  fi
  # 去 LDFLAGS 里的 --as-needed（与 --start-group 冲突，会丢弃 -lz/-lintl/-lffi 等传递静态依赖，ibusA L242）。
  # ⚠️用 export 而非 `make LDFLAGS=...`：命令行变量会覆盖 target-specific 的
  #   `$(noinst_PROGRAMS): LDFLAGS=$(LDFLAGS_FOR_BUILD)`，把构建期宿主工具(gen-internal-compose-table)
  #   也静态化→缺 glib 传递闭包失败。export 让 host tool 仍走空 LDFLAGS_FOR_BUILD(动态 host gcc)、
  #   主库对象走静态 LDFLAGS。native/cross 通用。
  export LDFLAGS="${LDFLAGS//--as-needed /}"
  # 2026-12-18: Vala 侧(engine-simple 引擎 / bindings/vala 绑定 / tools 的 Vala CLI)与 gtk3 门户模块
  #   (portal)在 --disable-introspection 下必然失败(valac 找不到 ibus-1.0.vapi / ibus-immodule-1.0.vapi)；
  #   ibus-x11 由 x11() 手工直链、不依赖 client/x11 的 make。摘出 SUBDIRS，避免无关目标中断构建。
  sed -i '/^[[:space:]]*bindings[[:space:]]*\\$/d; /^[[:space:]]*portal[[:space:]]*\\$/d; /^[[:space:]]*tools[[:space:]]*\\$/d' Makefile
  sed -i 's|^ENGINE_DIR = .*|ENGINE_DIR =|' Makefile
  sed -i 's|^X11 = .*|X11 =|' client/Makefile
  # 静态闭包: libtool 会剥离 --start-group，bus/ibus-daemon 与 conf/memconf/ibus-memconf 的静态链
  #   (gmodule↔glib↔pcre↔intl 循环) 无法由 make 复现 → make -k 只建对象，随后手工直链这两个程序。
  make -k -j$(nproc) LIBS="$IBUS_LIBS" || log "ibus: make -k 有目标链接失败(预期: daemon/memconf 由手工直链补齐)"
  # 产物契约自检（A2 从这里取；缺一即失败，避免静默 SKIP）
  [ -f src/.libs/libibus-1.0.a ] || { log "ibus tree: libibus-1.0.a MISSING"; exit 1; }
  [ -f client/gtk2/im_ibus_la-ibusim.o ] || [ -f client/gtk2/.libs/im_ibus_la-ibusim.o ] \
    || { log "ibus tree: gtk2 im module object MISSING"; exit 1; }
  log "ibus tree ready: $SRCROOT/ibus (libibus-1.0.a + gtk2 im module objects)"
}

# ---- ibus 1.5.35 产品（daemon + libibus + gtk2 im 模块）----
function ibus_daemon(){
  ibus_tree
  cd $SRCROOT/ibus
  log "Direct-linking ibus-daemon / ibus-memconf (single --start-group)..."
  IBUS_DL_LIBS="-L$ROOT/usr/local/static/dbus/lib $IBUS_LIBS -ldbus-1 -lgcc_s -lgcc"
  xx-clang $LDFLAGS -o bus/ibus-daemon bus/*.o \
    -Wl,--start-group src/.libs/libibus-1.0.a $IBUS_DL_LIBS -Wl,--end-group \
    || { log "IBUS-DAEMON link FAILED"; exit 1; }
  xx-clang $LDFLAGS -o conf/memconf/ibus-memconf conf/memconf/*.o \
    -Wl,--start-group src/.libs/libibus-1.0.a $IBUS_DL_LIBS -Wl,--end-group \
    || { log "IBUS-MEMCONF link FAILED"; exit 1; }
  log "Installing ibus..."
  # 手工直链产物已就位(时间戳新于 .o)，make install 不会再触发 libtool 重链
  make -k install $XX_DESTDIR || log "ibus: make -k install 有目标失败(已由手工直链产物补齐)"
  # panel 组件注册：写 share/ibus/component/panel.xml，使 `ibus-daemon -p default`（零参数）可用。
  #   上游 panel 组件名固定 org.freedesktop.IBus.Panel；exec 用最终运行路径（非 sysroot）。
  mkdir -p $ROOT/usr/local/static/ibus/share/ibus/component
  cat > $ROOT/usr/local/static/ibus/share/ibus/component/panel.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<component>
    <name>org.freedesktop.IBus.Panel</name>
    <description>IBus Panel (static GTK2, plan B)</description>
    <exec>/usr/local/static/ibus/libexec/ibus-panel</exec>
    <version>1.5.35</version>
    <author>infrastlabs</author>
    <license>GPL</license>
    <homepage>https://github.com/ibus/ibus</homepage>
    <textdomain>ibus</textdomain>
</component>
XML
  [ -f $ROOT/usr/local/static/ibus/lib/libibus-1.0.a ] || { log "libibus-1.0.a MISSING"; exit 1; }
  [ -x $ROOT/usr/local/static/ibus/bin/ibus-daemon ] || { log "ibus-daemon MISSING"; exit 1; }
  [ -x $ROOT/usr/local/static/ibus/libexec/ibus-memconf ] || { log "ibus-memconf MISSING"; exit 1; }
  # gtk2 im 模块对象: --enable-static --disable-shared 时 libtool 把 .o 放 build 目录(非 .libs/)；
  #   .libs/ 只剩合并的 im-ibus.a。两处都认，供 u-gtk A2 合并。
  [ -f $SRCROOT/ibus/client/gtk2/im_ibus_la-ibusim.o ] || [ -f $SRCROOT/ibus/client/gtk2/.libs/im_ibus_la-ibusim.o ] \
    || { log "ibus gtk2 im module MISSING"; exit 1; }
  log "ibus done (libibus + daemon + memconf + gtk2 im module objects; engine-simple/vala/portal 按需裁剪)"
}

# ---- ibus-x11（XIM 模块，全静态直链：libtool 吞 --start-group 故绕开 make 手工链）----
function ibus_x11(){
  log "Building ibus-x11 (XIM, static direct-link)..."
  local SRC BUILD OUT
  SRC=$SRCROOT/ibus
  if [ ! -f "$SRC/client/x11/main.c" ]; then
    log "ibus source missing at $SRC; unpacking pristine..."
    mkdir -p $SRCROOT/ibx11
    tar xzf $SRCROOT/ibus-pristine.tar.gz -C $SRCROOT/ibx11
    SRC=$SRCROOT/ibx11/ibus-1.5.35
  fi
  BUILD=$SRCROOT/ibus-x11-build
  OUT=$ROOT/usr/local/static/ibus/libexec/ibus-x11
  [ -f "$SRC/client/x11/main.c" ] || { log "NO ibus x11 source"; exit 1; }
  if ! grep -q "Force the rime engine on every XIM IC" "$SRC/client/x11/main.c"; then
    patch -p1 -d "$SRC" < /src/v-ibus/ibus-1.5.35-main-c.patch \
      || { log "IBUS X11 MAIN.C PATCH FAILED"; exit 1; }
  fi
  rm -rf "$BUILD"; mkdir -p "$BUILD"
  cd "$SRC/util/IMdkit"
  for f in FrameMgr i18nAttr i18nClbk i18nIc i18nIMProto i18nMethod i18nOffsetCache \
           i18nPtHdr i18nUtil i18nX IMConn IMMethod IMValues; do
    xx-clang -c "$f.c" -o "$BUILD/$f.o" -I. -I"$SRC"
  done
  (cd "$BUILD" && ar rcs libIMdkit.a *.o)
  cat > "$BUILD/config.h" <<CFG
#define HAVE_XFIXES 1
#define HAVE_XKB 1
#define HAVE_X11_XKBLIB_H 1
#define ENABLE_SYNC_MODE 1
#define GETTEXT_PACKAGE "ibus"
#define PACKAGE "ibus"
#define PACKAGE_NAME "ibus"
#define PACKAGE_VERSION "1.5.35"
#define PACKAGE_STRING "ibus 1.5.35"
#define VERSION "1.5.35"
CFG
  GCFLAGS="-I$BUILD $(pkg-config --cflags gtk+-2.0) \
    $(PKG_CONFIG_PATH=$ROOT/usr/local/static/ibus/lib/pkgconfig pkg-config --cflags ibus-1.0) \
    -I$ROOT/usr/local/static/dbus/include/dbus-1.0 -I$ROOT/usr/local/static/dbus/lib/dbus-1.0/include \
    -DDBUS_STATIC_BUILD -I$SRC/util/IMdkit -I$SRC/src -pthread"
  cd "$SRC/client/x11"
  xx-clang -c main.c -o "$BUILD/main.o" $GCFLAGS
  xx-clang -c gdk-private.c -o "$BUILD/gdk-private.o" $GCFLAGS
  xx-clang -static -Wl,--strip-all -L$ROOT/usr/local/lib -L$ROOT/usr/lib -o "$BUILD/ibus-x11" \
    "$BUILD/main.o" "$BUILD/gdk-private.o" "$BUILD/libIMdkit.a" \
    $ROOT/usr/local/static/ibus/lib/libibus-1.0.a \
    -Wl,--start-group -lXinerama -lXfixes -lXrandr -lgdk-x11-2.0 -lgtk-x11-2.0 -latk-1.0 \
    -lgdk_pixbuf-2.0 -lrsvg-2 -lcroco-0.6 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig \
    -lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lfreetype -lpng -lXrender -lXcursor -lexpat -lxml2 -lz \
    -lbz2 -llzma -lbrotlidec -lbrotlicommon -lintl -lfribidi -lharfbuzz -lgio-2.0 -lgobject-2.0 \
    -lglib-2.0 -lpcre -lgraphite2 -lffi -lgmodule-2.0 -lgpg-error -lpixman-1 -ljpeg -luuid -lmount \
    -lblkid -lXcomposite -lcairo -lXdamage -Wl,--end-group \
    || { log "IBUS-X11 link FAILED"; exit 1; }
  cp "$BUILD/ibus-x11" "$OUT"
  file "$OUT" | head -1
}

# ---- gettext 译文安装：panel 与 ibus-setup 共用 domain "ibus" 的同一份 ibus.mo ----
function ibus_locale(){
  log "Install IBUS zh_CN locale (.mo via msgfmt, domain ibus)..."
  _LDIR=$ROOT/usr/local/static/ibus/share/locale/zh_CN/LC_MESSAGES
  mkdir -p "$_LDIR"
  msgfmt -c -o "$_LDIR/ibus.mo" /src/v-ibus/zh_CN.po \
    || { log "IBUS msgfmt FAILED"; exit 1; }
  ls -lh "$_LDIR/ibus.mo"
}

# ---- ibus-setup（GTK2 静态重写：引擎管理，原版 Python->C）----
function ibus_setup(){
  log "Building ibus-setup (GTK2 static)..."
  cd /tmp
  rm -rf $SRCROOT/ibus-setup-build && mkdir -p $SRCROOT/ibus-setup-build
  GCFLAGS="$(pkg-config --cflags gtk+-2.0) \
    $(PKG_CONFIG_PATH=$ROOT/usr/local/static/ibus/lib/pkgconfig pkg-config --cflags ibus-1.0) \
    -I$ROOT/usr/local/static/dbus/include/dbus-1.0 -I$ROOT/usr/local/static/dbus/lib/dbus-1.0/include \
    -DDBUS_STATIC_BUILD -pthread"
  xx-clang -c /src/v-ibus/ibus-setup-gtk2.c -o $SRCROOT/ibus-setup-build/setup.o $GCFLAGS \
    || { log "SETUP compile FAILED"; exit 1; }
  xx-clang -static -Wl,--strip-all -L$ROOT/usr/local/lib -L$ROOT/usr/lib -o $ROOT/usr/local/static/ibus/bin/ibus-setup \
    $SRCROOT/ibus-setup-build/setup.o $ROOT/usr/local/static/ibus/lib/libibus-1.0.a \
    -Wl,--start-group -lXinerama -lXfixes -lXrandr -lgdk-x11-2.0 -lgtk-x11-2.0 -latk-1.0 \
    -lgdk_pixbuf-2.0 -lrsvg-2 -lcroco-0.6 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig \
    -lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lfreetype -lpng -lXrender -lXcursor -lexpat -lxml2 -lz \
    -lbz2 -llzma -lbrotlidec -lbrotlicommon -lintl -lfribidi -lharfbuzz -lgio-2.0 -lgobject-2.0 \
    -lglib-2.0 -lpcre -lgraphite2 -lffi -lgmodule-2.0 -lgpg-error -lpixman-1 -ljpeg -luuid -lmount \
    -lblkid -lXcomposite -lcairo -lXdamage -Wl,--end-group \
    || { log "SETUP link FAILED"; exit 1; }
  file $ROOT/usr/local/static/ibus/bin/ibus-setup | head -1
  ibus_locale
}

# ---- 方案 B panel（GTK2 候选窗，保留作 fallback；产物 ibus-panel-gtk2）----
function ibus_panel(){
  log "Building ibus panel (custom GTK2, static -> ibus-panel-gtk2)..."
  cd /tmp
  rm -rf $SRCROOT/ibus-panel-build && mkdir -p $SRCROOT/ibus-panel-build
  # CFLAGS: gtk2 + dbus 静态 + ibus 头（用安装产物 pkg-config，不依赖构建树）
  GCFLAGS="$(pkg-config --cflags gtk+-2.0) \
    $(PKG_CONFIG_PATH=$ROOT/usr/local/static/ibus/lib/pkgconfig pkg-config --cflags ibus-1.0) \
    -I$ROOT/usr/local/static/dbus/include/dbus-1.0 -I$ROOT/usr/local/static/dbus/lib/dbus-1.0/include \
    -DDBUS_STATIC_BUILD -pthread"
  xx-clang -c /src/v-ibus/ibus-panel-gtk2.c -o $SRCROOT/ibus-panel-build/panel.o $GCFLAGS \
    || { log "PANEL compile FAILED"; exit 1; }
  # 链: libibus-1.0.a + u-gtk 静态库集（与 gtkibustest 同套路）
  xx-clang -static -Wl,--strip-all -L$ROOT/usr/local/lib -L$ROOT/usr/lib -o $ROOT/usr/local/static/ibus/libexec/ibus-panel-gtk2 \
    $SRCROOT/ibus-panel-build/panel.o $ROOT/usr/local/static/ibus/lib/libibus-1.0.a \
    -Wl,--start-group -lXinerama -lXfixes -lXrandr -lgdk-x11-2.0 -lgtk-x11-2.0 -latk-1.0 \
    -lgdk_pixbuf-2.0 -lrsvg-2 -lcroco-0.6 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig \
    -lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lfreetype -lpng -lXrender -lXcursor -lexpat -lxml2 -lz \
    -lbz2 -llzma -lbrotlidec -lbrotlicommon -lintl -lfribidi -lharfbuzz -lgio-2.0 -lgobject-2.0 \
    -lglib-2.0 -lpcre -lgraphite2 -lffi -lgmodule-2.0 -lgpg-error -lpixman-1 -ljpeg -luuid -lmount \
    -lblkid -lXcomposite -lcairo -lXdamage -Wl,--end-group \
    || { log "PANEL link FAILED"; exit 1; }
  file $ROOT/usr/local/static/ibus/libexec/ibus-panel-gtk2 | head -1
}

# ---- 方案 C panel（xcb+cairo+pango，无 GTK 候选窗；产物 ibus-panel）----
function ibus_panel_xcb(){
  log "Building ibus panel (xcb+cairo+pango, static -> ibus-panel)..."
  cd /tmp
  rm -rf $SRCROOT/ibus-panel-xcb-build && mkdir -p $SRCROOT/ibus-panel-xcb-build
  # CFLAGS: xcb + cairo-xcb + pangocairo + ibus 头（用安装产物 pkg-config）
  GCFLAGS="$(pkg-config --cflags xcb cairo-xcb pangocairo) \
    $(PKG_CONFIG_PATH=$ROOT/usr/local/static/ibus/lib/pkgconfig pkg-config --cflags ibus-1.0) \
    -D_GNU_SOURCE -pthread"
  # 2026-12-22: 补 $CFLAGS(-Os/-fomit-frame-pointer) + function/data sections + --gc-sections 缩小代码页
  # （a1 内存优化，见 panel 文档 2.3；之前 compile 没带 CFLAGS）
  xx-clang -c /src/v-ibus/ibus-panel-xcb.c -o $SRCROOT/ibus-panel-xcb-build/panel-xcb.o \
    $GCFLAGS $CFLAGS -ffunction-sections -fdata-sections \
    || { log "PANEL-XCB compile FAILED"; exit 1; }
  # 链: libibus-1.0.a + cairo/pango/xcb 静态闭包（无 GTK；不用 xcb-util/icccm/ewmh，见 panel 文档 2.10.1#4）
  xx-clang -static -Wl,--strip-all -Wl,--gc-sections -L$ROOT/usr/local/lib -L$ROOT/usr/lib -o $ROOT/usr/local/static/ibus/libexec/ibus-panel \
    $SRCROOT/ibus-panel-xcb-build/panel-xcb.o $ROOT/usr/local/static/ibus/lib/libibus-1.0.a \
    -Wl,--start-group -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig -lcairo -lxcb \
    -lxcb-shm -lxcb-render -lX11 -lXau -lXdmcp -lXext -lXrender -lXft -lfreetype -lpng \
    -lpixman-1 -lexpat -lz -lbz2 -llzma -lmount -lblkid -luuid \
    -lbrotlidec -lbrotlicommon -lintl -lfribidi -lharfbuzz -lgraphite2 -lm -lpthread \
    -lgio-2.0 -lgobject-2.0 -lglib-2.0 -lpcre -lffi -lgmodule-2.0 -lgpg-error -Wl,--end-group \
    || { log "PANEL-XCB link FAILED"; exit 1; }
  file $ROOT/usr/local/static/ibus/libexec/ibus-panel | head -1
  ibus_locale
}

# ---- ibus-rime 1.6.1（rime 引擎接入 ibus，静态链 librime+libibus）----
function ibus_rime(){
  log "Downloading ibus-rime 1.6.1..."
  if [ ! -d $SRCROOT/ibus-rime-1.6.1 ]; then
    gitclone $GITHUB/rime/ibus-rime $SRCROOT/ibus-rime-1.6.1 --branch=1.6.1
  fi
  cd $SRCROOT/ibus-rime-1.6.1

  # 2026-12-21: 小键盘/ISO Enter -> Return（librime 仅绑 XK_Return；否则选词回车透传、F4 选单回车无反应）
  if ! grep -q "IBUS_KEY_KP_Enter" rime_engine.c; then
    log "Patching ibus-rime rime_engine.c (KP_Enter/ISO_Enter -> Return)..."
    patch -p1 < /src/v-ibus/ibus-rime-keyval-enter.patch || { log "IBUS-RIME KEYVAL PATCH FAILED"; exit 1; }
  else
    log "ibus-rime keyval-enter already patched, skip"
  fi

  # 2026-12-21: 维护/部署/同步结束后刷新 InputMode 属性——notification_handler 在 deploy
  #   start/success/failure 时 g_idle_add 调 ibus_rime_refresh_engines()（deploy 后重建 session），
  #   否则面板托盘图标停在 disabled.png→reload.png（进行中）直到下次按键。
  if ! grep -q "ibus_rime_refresh_engines" rime_engine.c; then
    log "Patching ibus-rime deploy-refresh (InputMode status after maintenance)..."
    patch -p1 < /src/v-ibus/ibus-rime-deploy-refresh.patch || { log "IBUS-RIME DEPLOY-REFRESH PATCH FAILED"; exit 1; }
  else
    log "ibus-rime deploy-refresh already patched, skip"
  fi

  # ---- 条件2: boost_signals 空桩（构建前注入）----
  # librime 1.9.0 用 boost::signals2（header-only，不需真实符号），Alpine 3.15 boost1.77
  # 无 libboost_signals.a；但 ibus-rime CMakeLists 原 RIME_DEPS 引用 libboost_signals.a →
  # 注入空桩归档，防链接时找不到该库/未定义。桩放 /tmp（不进源目录，避免 aux_source_directory 误编）。
  local STUBDIR=$SRCROOT/ibus-rime-build
  rm -rf "$STUBDIR"; mkdir -p "$STUBDIR/lib"
  cat > "$STUBDIR/boost_signals_stub.c" <<'EOF'
/* boost_signals 空桩：Alpine 3.15 boost1.77 无此库（signals2 为 header-only）。
 * 哨兵符号仅保证归档非空可链；librime 不引用真实 boost::signals 符号。
 * 适用前提：仅当 librime 仍用 header-only signals2（无真实 boost::signals 依赖）时有效；
 * 若将来改用真实 boost::signals，此空桩会掩盖缺失符号导致运行时未定义行为，须移除或改真实库。 */
int rime_boost_signals_stub(void){ return 0; }
EOF
  xx-clang -c "$STUBDIR/boost_signals_stub.c" -o "$STUBDIR/boost_signals_stub.o" \
    || { log "BOOST_SIGNALS stub compile FAILED"; exit 1; }
  ar rcs "$STUBDIR/lib/libboost_signals.a" "$STUBDIR/boost_signals_stub.o" \
    || { log "BOOST_SIGNALS stub archive FAILED"; exit 1; }

  # ---- 条件4: glib 静态闭包 + 全 .a 绝对路径（与 x11()/panel() 同套路 start-group）----
  # ibus-rime CMakeLists 的 target_link_libraries 走 pkg-config -l 名（会解析到 .so），且
  # RIME_DEPS 引相对名 .a（link_directories 指向不存在的 lib/）→ 链接失败/漏闭包。用已验证的
  # 全 .a 绝对路径闭包替换该行，单处 --start-group 处理 boost/icu/glib 循环依赖（对应 §6.2/§6.3）。
  local STATIC_LIBS="\
$ROOT/usr/local/static/ibus/lib/libibus-1.0.a \
$ROOT/usr/local/static/ibus/3rd/lib/librime.a \
$STUBDIR/lib/libboost_signals.a \
$ROOT/usr/lib/libicuuc.a $ROOT/usr/lib/libicui18n.a \
$ROOT/usr/lib/libboost_filesystem.a $ROOT/usr/lib/libboost_locale.a $ROOT/usr/lib/libboost_regex.a \
$ROOT/usr/lib/libboost_system.a $ROOT/usr/lib/libboost_thread.a \
$ROOT/usr/local/static/ibus/3rd/lib/libglog.a $ROOT/usr/local/static/ibus/3rd/lib/libgflags.a \
$ROOT/usr/lib/libnotify.a $ROOT/usr/local/static/ibus/3rd/lib/libleveldb.a \
$ROOT/usr/local/static/ibus/3rd/lib/libmarisa.a $ROOT/usr/local/static/ibus/3rd/lib/libopencc.a \
$ROOT/usr/local/static/ibus/3rd/lib/libyaml-cpp.a \
$ROOT/usr/lib/libglib-2.0.a $ROOT/usr/lib/libgobject-2.0.a $ROOT/usr/lib/libgio-2.0.a \
$ROOT/usr/lib/libgdk_pixbuf-2.0.a $ROOT/usr/lib/libintl.a \
$ROOT/usr/lib/libgmodule-2.0.a $ROOT/usr/lib/libpcre.a $ROOT/lib/libz.a $ROOT/usr/lib/libmount.a \
$ROOT/usr/lib/libblkid.a $ROOT/usr/lib/libffi.a \
-lm -lstdc++ -lpthread \
-L$ROOT/usr/local/lib -L$ROOT/usr/lib \
-lrsvg-2 -lcroco-0.6 -lpangocairo-1.0 -lpangoft2-1.0 -lpango-1.0 -lfontconfig -lcairo \
-lX11 -lxcb -lXdmcp -lXau -lXext -lXft -lfreetype -lpng -lXrender -lXcursor -lexpat -lxml2 \
-lz -lbz2 -llzma -lbrotlidec -lbrotlicommon -lfribidi -lharfbuzz -lgraphite2 -lgmodule-2.0 \
-lgpg-error -lpixman-1 -ljpeg -luuid -lmount -lblkid -lXcomposite -lXdamage"
  _TLIB="target_link_libraries(ibus-engine-rime -Wl,--start-group ${STATIC_LIBS} -Wl,--end-group)"
  if ! grep -qF "$_TLIB" CMakeLists.txt; then
    sed -i "s|^target_link_libraries(ibus-engine-rime .*|${_TLIB}|" CMakeLists.txt
    log "ibus-rime CMakeLists: target_link_libraries 替换为全 .a 静态闭包（--start-group）"
  fi

  # libnotify（真实静态库）：上游 CMakeLists `pkg_check_modules(LIBNOTIFY REQUIRED libnotify)`，rime_main.c 的
  #   notification_handler 在 Rime deploy start/success/failure 时调 notify_init/new/show，经
  #   org.freedesktop.Notifications（dunst D-Bus 激活）弹 toast。早期用空桩可编但不发通知；现改用真实
  #   libnotify.a（复用 v-pasystray 的 libnotify() 构建 → /usr/lib/libnotify.a + /usr/include + .pc），
  #   并清掉旧 3rd 下的 stub 产物（否则 pc/header 抢占）。
  _nld=$ROOT/usr/local/static/ibus/3rd
  rm -f $_nld/lib/libnotify.a $_nld/lib/pkgconfig/libnotify.pc
  rm -rf $_nld/include/libnotify
  if [ ! -f $ROOT/usr/lib/libnotify.a ]; then
    log "Building real libnotify (v-pasystray libnotify)..."
    ( export DOEXEC_CALLER=v-ibus; bash /src/v-pasystray/build.sh libnotify ) \
      || { log "LIBNOTIFY real build FAILED"; exit 1; }
  fi
  [ -f $ROOT/usr/lib/libnotify.a ] || { log "LIBNOTIFY /usr/lib/libnotify.a MISSING"; exit 1; }

  # ICU 静态库（STATIC_LIBS 显式引用 $ROOT/usr/lib/libicu*.a）；镜像默认只有 .so → 缺则装 icu-static
  [ -f $ROOT/usr/lib/libicuuc.a ] || apk_add_retry icu-static icu-dev

  log "CMake ibus-rime (static librime + libibus)..."
  rm -rf build && mkdir build && cd build
  export PKG_CONFIG_PATH="$ROOT/usr/local/static/ibus/lib/pkgconfig:$ROOT/usr/local/static/ibus/3rd/lib/pkgconfig:$ROOT/usr/local/static/dbus/lib/pkgconfig"
  # 条件1: Rime_DIR 指向 librime 安装前缀 /usr/local/static/ibus/3rd 下的 cmake 包目录（RimeConfig.cmake）
  # 条件3: ICU 强制 .a（禁用动态，指定静态 .a 路径）；-static 全静态链（§6.3 LINK_FLAGS）
  cmake -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr/local/static/ibus \
    -DRIME_DATA_DIR=/usr/local/static/ibus/share/rime-data \
    -DBUILD_STATIC=ON \
    -DRime_DIR=$ROOT/usr/local/static/ibus/3rd/share/cmake/rime \
    -DCMAKE_PREFIX_PATH=$ROOT/usr/local/static/ibus/3rd \
    -DICU_ROOT=/usr -DICU_INCLUDE_DIR=/usr/include \
    -DICU_UC_LIBRARY=$ROOT/usr/lib/libicuuc.a \
    -DICU_I18N_LIBRARY=$ROOT/usr/lib/libicui18n.a \
    -DICU_DATA_LIBRARY=$ROOT/usr/lib/libicudata.a \
    -DCMAKE_EXE_LINKER_FLAGS="-static -static-libstdc++ -static-libgcc" \
    -DCMAKE_C_COMPILER=xx-clang -DCMAKE_CXX_COMPILER=xx-clang++ \
    $CMAKE_CROSS .. || { log "IBUS-RIME cmake FAILED"; exit 1; }
  make -j$(nproc) || { log "IBUS-RIME make FAILED"; exit 1; }
  make install $XX_DESTDIR || { log "IBUS-RIME install FAILED"; exit 1; }
  [ -f $ROOT/usr/local/static/ibus/libexec/ibus-rime/ibus-engine-rime ] || { log "ibus-engine-rime MISSING"; exit 1; }
  log "ibus-rime done: $(file $ROOT/usr/local/static/ibus/libexec/ibus-rime/ibus-engine-rime | head -1)"
}

# ---- rime 数据：系统级 RIME_DATA_DIR（librime data/minimal + wubi/pinyin-simp 方案）----
function rime_data(){
  log "Deploy rime data (minimal + wubi + pinyin-simp)..."
  local RD=$ROOT/usr/local/static/ibus/share/rime-data
  mkdir -p $RD
  if [ ! -d $SRCROOT/librime-1.9.0/data/minimal ]; then
    [ -d $SRCROOT/librime-1.9.0 ] || gitclone $GITHUB/rime/librime $SRCROOT/librime-1.9.0 --branch=1.9.0
  fi
  cp -a $SRCROOT/librime-1.9.0/data/minimal/. $RD/ 2>/dev/null || true
  for r in rime-wubi rime-pinyin-simp; do
    [ -d $SRCROOT/$r ] || gitclone $GITHUB/rime/$r $SRCROOT/$r
    cp -a $SRCROOT/$r/*.yaml $RD/ 2>/dev/null || true
    cp -a $SRCROOT/$r/*.txt  $RD/ 2>/dev/null || true
  done
  # 2026-12-24: default.yaml 的 ascii_composer/switch_key 缺 Caps_Lock → librime ProcessCapsLock
  #   不执行 → caps 开大写字母不直出（落 pinyin 组词、BackSpace 失效）。构建侧兜底注入 clear。
  if [ -f "$RD/default.yaml" ] && ! grep -q "Caps_Lock: clear" "$RD/default.yaml"; then
    sed -i "/^    Shift_L: inline_ascii$/i\\    Caps_Lock: clear" "$RD/default.yaml" \
      && log "rime-data: injected ascii_composer/switch_key/Caps_Lock: clear"
  fi
  # 2026-12-24 订正: good_old_caps_lock=true（不忽略 Caps Lock）——caps 开时 X 层 keysym 已是
  #   大写 'A'，true → ProcessCapsLock 返回 kRejected 透传引擎 → 原样 commit 'A'（大写）；
  #   false 会把 'A' tolower 成 'a'（小写，即"忽略 caps"）。
  if [ -f "$RD/default.yaml" ] && ! grep -q "good_old_caps_lock" "$RD/default.yaml"; then
    sed -i "/^  switch_key:$/i\\  good_old_caps_lock: true" "$RD/default.yaml" \
      && log "rime-data: injected ascii_composer/good_old_caps_lock: true"
  fi
  log "rime-data files: $(ls $RD | wc -l) ($RD)"
}

# ---- rime plum（legacy shell，vendor tarball；运行期依赖系统 git+curl）----
# tarball 来源: rime/plum master commit 61abe56cfe22dd1735af46be6bb6ef87315bc3db
#   （仅 rime-install/scripts/*.sh/*-packages.conf/LICENSE/catalog.toml/community.toml；
#    补丁: legacy "plum" target 在非 git 目录下跳过 git pull）
function ibus_plum(){
  log "Installing rime plum (legacy shell; runtime requires git+curl)..."
  _plumdst=$ROOT/usr/local/static/ibus/share/plum
  rm -rf "$_plumdst"; mkdir -p "$_plumdst"
  tar xzf /src/v-ibus/plum-legacy.tar.gz -C "$_plumdst" \
    || { log "PLUM extract FAILED"; exit 1; }
  chmod +x "$_plumdst/rime-install" "$_plumdst/scripts/"*.sh \
    || { log "PLUM chmod FAILED"; exit 1; }
  mkdir -p "$ROOT/usr/local/static/ibus/bin"
  cp -f /src/v-ibus/rime-install.sh "$ROOT/usr/local/static/ibus/bin/rime-install" \
    || { log "PLUM wrapper copy FAILED"; exit 1; }
  chmod +x "$ROOT/usr/local/static/ibus/bin/rime-install"
  [ -x "$ROOT/usr/local/static/ibus/bin/rime-install" ] || { log "PLUM wrapper MISSING"; exit 1; }
  [ -f "$_plumdst/scripts/install-packages.sh" ] || { log "PLUM scripts MISSING"; exit 1; }
  log "plum done: $_plumdst ($(ls "$_plumdst/scripts" | wc -l) scripts)"
}

# ---- 组件总装：daemon 先产出 libibus，其余模块并行 ----
function ibus(){
  ibus_daemon
  rime_data
  doExec_mark "v-ibus grp2: panel/x11/setup/ibus_rime"
  doExec ibus_panel & doExec ibus_panel_xcb & doExec ibus_x11 & doExec ibus_setup & doExec ibus_rime &
  wait
  doExec_check || exit 1
  ibus_plum || exit 1
  # cross: 产物落 sysroot → 回拷最终路径（oneBuild 之后按 TARGETPATH 写 .buildinfo.txt）
  if [ -n "$XX_CROSS_FILE" ]; then
    mkdir -p /usr/local/static/ibus
    cp -a $ROOT/usr/local/static/ibus/. /usr/local/static/ibus/ 2>/dev/null || true
  fi
}

case "$1" in
cache)
  # 离线源：host 预下载 ibus 源到 .ibus-deps -> 拷入容器 /src/v-ibus/
  ;;
b_deps)
  deps_apk
  doExec_mark "v-ibus b_deps grp1"
  doExec deps_gflags & doExec deps_glog & doExec deps_leveldb & doExec deps_yaml &
  doExec deps_marisa & doExec deps_opencc &
  wait
  doExec_check || exit 1
  doExec_mark "v-ibus b_deps grp2"
  # librime 的 cmake FindOpencc 需要 opencc 已装 → 必须在 grp1 之后单独跑
  doExec librime || exit 1
  ;;
a2prep)
  # 例外入口：u-gtk 的 ibus_a2_prep 调用，只建 ibus 源码树（不装）
  ibus_tree
  ;;
*) #compile：ibus（总装）/ ibus_daemon / ibus_panel / ibus_panel_xcb / ibus_x11 / ibus_setup / ibus_rime / ibus_plum
  oneBuild $1
  ;;
esac
exit 0
