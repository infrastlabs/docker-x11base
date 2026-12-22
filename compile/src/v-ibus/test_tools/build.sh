#!/bin/bash
# ibus panel/tray 调试测试工具独立构建脚本（不接入 repo 构建流程/CI）
#
# 用法：
#   bash compile/src/v-ibus/test_tools/build.sh [输出目录]
#   OUT=/path bash compile/src/v-ibus/test_tools/build.sh
# 默认输出到本目录 bin/；建议在 builder 容器 ibus-dev2 内运行，产出静态可执行文件。
#
# 依赖：
#   - CC：xx-clang（builder 内存在则自动用）或 gcc，需支持 -static
#   - X11/xcb：libxcb.a、libxcb-xtest.a、libXau.a、libXdmcp.a（Alpine apk：xcb-dev 等）
#   - libibus：默认 IBUS_PREFIX=/usr/local/static/ibus（libibus-1.0.a + pkgconfig）
#   - rime_probe_static：IBUS_PREFIX/3rd/lib/librime.a 及 boost/icu 等静态闭包
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-${OUT:-$HERE/bin}}
mkdir -p "$OUT" || exit 1

if [ -n "${CC:-}" ]; then
    :
elif command -v xx-clang >/dev/null 2>&1; then
    CC=xx-clang
else
    CC=gcc
fi

IBUS_PREFIX=${IBUS_PREFIX:-/usr/local/static/ibus}
LIBROOT=${LIBROOT:-/usr/lib}
THIRD=${THIRD:-$IBUS_PREFIX/3rd}
export PKG_CONFIG_PATH="$IBUS_PREFIX/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

# 统一静态编译；可用 CFLAGS_COMMON 覆盖（如去掉 --strip-all 便于 gdb）
CFLAGS_COMMON=${CFLAGS_COMMON:-"-O2 -static -Wl,--strip-all"}

XCB_LIBS="-Wl,--start-group -lxcb -lXau -lXdmcp -Wl,--end-group"
XCB_XTEST_LIBS="-Wl,--start-group -lxcb-xtest -lxcb -lXau -lXdmcp -Wl,--end-group"
XCB_DRIVE_LIBS="-Wl,--start-group -lxcb -lXau -lXdmcp -lpcre -lffi -lmount -lblkid -luuid -lz -lpthread -Wl,--end-group"

FAIL=0
build() {
    local name=$1
    shift
    echo "[build] $name"
    # shellcheck disable=SC2086
    if ! $CC $CFLAGS_COMMON -o "$OUT/$name" "$@"; then
        echo "[FAIL] $name" >&2
        FAIL=1
    fi
}

# ---- 1) X11/xcb 小工具 ----
for t in xwinprobe winclick qp xfocus xsetfocus xraise kmap redwin; do
    # shellcheck disable=SC2086
    build "$t" "$HERE/$t.c" $XCB_LIBS
done
for t in xt xreset; do
    # shellcheck disable=SC2086
    build "$t" "$HERE/$t.c" $XCB_XTEST_LIBS
done
# 兼容旧调用：qp 静态版也复制成 qp2
if [ -x "$OUT/qp" ]; then
    cp -f "$OUT/qp" "$OUT/qp2"
fi

# ---- 2) libibus 测试客户端 ----
if pkg-config --exists ibus-1.0 2>/dev/null; then
    IBUS_CFLAGS=$(pkg-config --cflags ibus-1.0)
    IBUS_LIBS=$(pkg-config --libs --static ibus-1.0)

    # 不需要 xcb 的客户端
    while read -r out src; do
        [ -z "$out" ] && continue
        # shellcheck disable=SC2086
        build "$out" "$HERE/$src" $IBUS_CFLAGS $IBUS_LIBS
    done <<'EOF'
abc ibus-abc.c
arrow-test ibus-arrow.c
click-test click-test.c
click-test2 click-test2.c
enter-test enter-test.c
enter-test-kp enter-test-kp.c
focus-test ibus-focus.c
EOF

    # 需要 xcb/xcb.h 的客户端
    # shellcheck disable=SC2086
    build drive "$HERE/ibus-drive.c" $IBUS_CFLAGS $IBUS_LIBS $XCB_DRIVE_LIBS
    # shellcheck disable=SC2086
    build drive2 "$HERE/ibus-drive2.c" $IBUS_CFLAGS $IBUS_LIBS $XCB_DRIVE_LIBS
else
    echo "[skip] ibus-1.0.pc not found (PKG_CONFIG_PATH=$PKG_CONFIG_PATH)" >&2
    FAIL=1
fi

# ---- 3) librime 探针（静态） ----
if [ -f "$THIRD/lib/librime.a" ]; then
    # shellcheck disable=SC2086
    build rime_probe_static "$HERE/rime_probe.c" \
        -I"$THIRD/include" \
        -Wl,--start-group \
        "$THIRD/lib/librime.a" \
        "$LIBROOT/libicuuc.a" "$LIBROOT/libicui18n.a" \
        "$LIBROOT/libboost_filesystem.a" "$LIBROOT/libboost_locale.a" "$LIBROOT/libboost_regex.a" \
        "$LIBROOT/libboost_system.a" "$LIBROOT/libboost_thread.a" \
        "$THIRD/lib/libglog.a" "$THIRD/lib/libgflags.a" \
        "$THIRD/lib/libleveldb.a" "$THIRD/lib/libmarisa.a" \
        "$THIRD/lib/libopencc.a" "$THIRD/lib/libyaml-cpp.a" \
        -lstdc++ -lpthread -lm -lz -llzma -lbz2 \
        -Wl,--end-group
else
    echo "[skip] rime_probe_static: $THIRD/lib/librime.a not found" >&2
fi

# ---- 4) 首启调试 wrapper（脚本，非编译） ----
if [ -f "$HERE/panel-debug-wrapper.sh" ]; then
    cp -f "$HERE/panel-debug-wrapper.sh" "$OUT/panel-debug-wrapper.sh"
    chmod +x "$OUT/panel-debug-wrapper.sh"
fi

echo "输出目录: $OUT"
if [ "$FAIL" -ne 0 ]; then
    echo "有工具编译失败（见上方 [FAIL]）" >&2
    exit 1
fi
echo "全部编译完成（静态）"
