#!/bin/sh
# report-app.sh — 集成后各应用产物分析 + 报告（全 stdout, 不存文件）
# 位于 compile/src/ 根（与 report-lib.sh 同目录，2026-11-30 新增）。
# 给 compile/src/Dockerfile 集成段（view02 RUN）调用，判定各组件产物成败。
#
# 用法:
#   report-app.sh <arch> [app_root]
#     arch:      amd64 | arm64 | arm/v7     # 期望 e_machine: 62 | 183 | 40
#     app_root:  产物根目录，默认 $APP_ROOT / $STATIC / /usr/local/static
#                集成段传 /rootfs/usr/local/static（COPY 目标）；本机构建镜像传 /usr/local/static
#
# 设计（2026-11-30, cross-check01 2.1；拍板见该节 1.5）:
#   - 判据 = 产物唯一真相（不看中途 rc）；失败才回溯 .logs/ 错误链路。
#   - 格式校验三项：① ELF magic ② e_machine 架构匹配 ③ 静态（ldd 报 "Not a valid dynamic program"）。
#     本仓库该目录下产物必须全部静态；e_machine 不匹配 = FAIL（串架构污染是潜伏雷）。
#   - 零依赖：集成段为裸 Alpine 3.13，无 file/xx-verify；用 busybox head/od/ldd/du/find/grep 即可。
#   - 容错：set +e，单组件失败不中断；脚本恒 exit 0，只报告不拦构建（同 report-lib.sh）。
#   - EX_REPORT_APP：逗号列表，列表内组件跳过分析（默认空）。点开头目录(.logs/.cache/.dotfiles)恒跳过。
#   - 日志目录名 = build.sh 源目录名（v-/w-/x- 前缀），与产物目录名（TARGETPATH 尾段）不同 →
#     前缀变体 + 子串兜底 + TARGETPATH 反查三级匹配（见 find_logdir）。

arch=${1:?usage: report-app.sh <arch> [app_root]}
APP_ROOT=${2:-${APP_ROOT:-${STATIC:-/usr/local/static}}}
EX_REPORT_APP="${EX_REPORT_APP:-}"

case "$arch" in
  amd64)  want=62   ;;
  arm64)  want=183  ;;
  arm/v7) want=40   ;;
  *) echo "usage: report-app.sh <amd64|arm64|arm/v7> [app_root]" >&2; exit 1 ;;
esac

[ -d "$APP_ROOT" ] || { echo "APP_ROOT 不存在: $APP_ROOT" >&2; exit 1; }
LOGSROOT="$APP_ROOT/.logs"
have_od=0;   command -v od  >/dev/null 2>&1 && have_od=1
have_ldd=0;  command -v ldd >/dev/null 2>&1 && have_ldd=1

set +e   # 分析容错：单组件失败不中断

echo "=== 应用产物分析 ($arch) ==="
echo "date: $(date '+%Y-%m-%d %H:%M')   root: $APP_ROOT   want: e_machine=$want"
echo "EX_REPORT_APP: ${EX_REPORT_APP:-（空=不排除）}"
[ "$have_od" = 1 ] || echo "WARN: od 缺失，跳过 ELF 头解析"
[ "$have_ldd" = 1 ] || echo "WARN: ldd 缺失，跳过静态校验"
echo

# elf_desc <file>：解析 ELF 头（head -c20 | od -An -v -tu1，busybox 兼容）
#   输出 em=<n>(ELF64) / em32=<n>(ELF32) / SCRIPT(#! shebang 包装脚本, 合法) / NOT-ELF / READERR / NOOD
#   注意：>9 的位置参数必须写 ${19} —— busybox ash 把 $19 解析成 $1 加字面 9（POSIX 如此）。
elf_desc() {
  [ "$have_od" = 1 ] || { echo NOOD; return; }
  d=$(head -c 20 "$1" 2>/dev/null | od -An -v -tu1 2>/dev/null)
  [ -z "$d" ] && { echo READERR; return; }
  set -- $d
  [ "$#" -lt 20 ] && { echo "READERR(n=$#)"; return; }
  if [ "$1" = 35 ] && [ "$2" = 33 ]; then      # '#!' → shebang 脚本
    echo SCRIPT
  elif [ "$1" = 127 ] && [ "$2" = 69 ] && [ "$3" = 76 ] && [ "$4" = 70 ]; then
    lo=${19}; hi=${20}
    if [ "$5" = 2 ]; then echo "em=$((lo + hi * 256))"; else echo "em32=$((lo + hi * 256))"; fi
  else
    echo NOT-ELF
  fi
}

# is_static <file>：返回 0=静态
is_static() {
  [ "$have_ldd" = 1 ] || return 2
  ldd "$1" 2>&1 | grep -qi "not a valid dynamic program"
}

# has_build_log <comp>：构建日志存在（strong evidence）——oneBuild-<comp>.log 或 doExec/*/<comp>.log 以组件名命名
#   注意: 不能靠 grep 路径反查（temp1 只是被别的日志 TARGETPATH 默认值提了一嘴, 并非真构建过）。
has_build_log() {
  comp=$1
  for pre in "" v- w- x-; do
    ls "$LOGSROOT"/*/oneBuild-$pre$comp.log >/dev/null 2>&1 && return 0
    ls "$LOGSROOT"/*/doExec/*/$pre$comp.log  >/dev/null 2>&1 && return 0
  done
  return 1
}

# find_logdir <comp>：产物目录名 -> .logs/<ns>/doExec/<源目录名>/
#   源目录名带 v-/w-/x- 前缀；个别组件名无关（gsm <- v-sysmonitor）→ 子串兜底。
#   输出首个匹配的日志目录；无匹配输出空。
find_logdir() {
  comp=$1
  for pre in "" v- w- x-; do
    for lg in "$LOGSROOT"/*/doExec/$pre$comp; do
      [ -d "$lg" ] && { echo "$lg"; return; }
    done
  done
  for lg in "$LOGSROOT"/*/doExec/*/; do
    [ -d "$lg" ] || continue
    case "$(basename "$lg")" in *"$comp"*) echo "$lg"; return ;; esac
  done
  # 末级兜底：按 TARGETPATH 反查（gsm <- v-sysmonitor 无命名规律）——oneBuild 日志首行即 TARGETPATH=/usr/local/static/<产物名>
  for lg in "$LOGSROOT"/*/doExec/*/; do
    [ -d "$lg" ] || continue
    grep -lq "static/$comp" "$lg"*.log 2>/dev/null && { echo "${lg%/}"; return; }
  done
}

# dump_error_chain <comp> <dir>：回溯构建错误链路（_exec_result.txt 末条 rc!=0 + 高信号行）
dump_error_chain() {
  comp=$1; d=$2
  echo "   ERROR_CHAIN:"
  lg=$(find_logdir "$comp")
  if [ -z "$lg" ] || [ ! -d "$lg" ]; then
    echo "     (无 doExec 日志目录: $comp)"
    return
  fi
  lg=${lg%/}
  echo "     LOGDIR       $lg"
  erf="$lg/_exec_result.txt"
  if [ -f "$erf" ]; then
    lastbad=$(grep -nE '^[1-9][0-9]*\|' "$erf" | tail -1)
    if [ -n "$lastbad" ]; then
      rest=${lastbad#*:}; rc=${rest%%|*}; cmd=${rest#*|}
      # 同 common.sh doExec 的 sanitize 规则推 doExec 日志名
      slog=$(printf '%s' "$cmd" | sed 's/[^A-Za-z0-9_.-]/_/g; s/__*/_/g; s/^_//; s/_$//' | cut -c1-120).log
      echo "     FAIL_MODULE  $cmd (rc=$rc)"
      if [ -f "$lg/$slog" ]; then
        echo "     FAIL_LOG     $lg/$slog"
        grep -nE "ERROR:|fatal|error:|Error ?[0-9]|undefined reference|No such file|No rule|can't stat|MISSING|FAILED|configure: error|not found|err [0-9]+, (pass|fail)" \
          "$lg/$slog" 2>/dev/null | head -8 | sed 's/^/       /'
      else
        echo "     FAIL_LOG     (缺失: $lg/$slog)"
      fi
    else
      echo "     (无 rc!=0 记录; 见 oneBuild 日志)"
    fi
  else
    echo "     (无 _exec_result.txt: $erf)"
  fi
  # oneBuild 日志兜底（同前缀变体）
  for pre in "" v- w- x-; do
    ob=$(ls "$LOGSROOT"/*/oneBuild-$pre$comp.log 2>/dev/null | head -1)
    [ -n "$ob" ] && { echo "     ONEBUILD     $ob"; tail -3 "$ob" 2>/dev/null | sed 's/^/       /'; break; }
  done
}

fail=0; n_app=0; n_bin=0; n_bad=0
failed_list=""

echo "--- 组件逐个分析 ---"
for d in "$APP_ROOT"/*/; do
  [ -d "$d" ] || continue
  d=${d%/}; c=$(basename "$d")
  case "$c" in .*) continue ;; esac                    # .logs/.cache/.dotfiles
  case ",$EX_REPORT_APP," in *",$c,"*) echo "-- SKIP     $c   (EX_REPORT_APP)"; continue ;; esac
  n_app=$((n_app+1))

  # bin/sbin 清单
  bins=$(find "$d/bin" "$d/sbin" -type f 2>/dev/null | sort)

  if [ -z "$bins" ]; then
    if find "$d/lib" -maxdepth 2 -name '*.a' 2>/dev/null | grep -q . || [ -d "$d/include" ]; then
      # 库目录（有 lib/*.a 或 include/）非应用，跳过
      echo "-- LIB-SKIP  $c   ($(du -sh "$d" 2>/dev/null | cut -f1))   (lib/include, 非应用)"
      echo
      continue
    fi
    # 空目录且无构建日志 = common.sh:17 默认 TARGETPATH 的垃圾产物（如 temp1，从未经构建），跳过；
    # 有构建日志则是真失败组件（空目录类故障，见 11241320 文档 4.3.x），必须 FAIL
    if [ "$(find "$d" -type f 2>/dev/null | wc -l)" = 0 ] && ! has_build_log "$c"; then
      echo "-- SKIP-JUNK  $c   (空目录且无构建日志, 如 temp1)"
      echo
      continue
    fi
    echo "-- FAIL-NOBIN $c   ($d)"
    fail=1; failed_list="$failed_list,$c"
    dump_error_chain "$c" "$d"
    echo
    continue
  fi

  bad=0; nfile=0
  echo "-- $c  $(du -sh "$d" 2>/dev/null | cut -f1)   bin/sbin: $(printf '%s\n' "$bins" | wc -l) 文件"
  for b in $bins; do
    nfile=$((nfile+1)); n_bin=$((n_bin+1))
    h=$(elf_desc "$b")
    flag=""
    case "$h" in
      em=$want)
        if is_static "$b"; then s=static; else s=DYNAMIC; bad=1; flag="DYN"; fi ;;
      SCRIPT) s=script ;;                  # shebang 包装脚本（如 dunstctl），合法
      *) bad=1; flag="FORMATBAD"; s=n/a ;; # em32/NOT-ELF/READERR 等
    esac
    [ -n "$flag" ] && n_bad=$((n_bad+1))
    printf "       %-42s %8s  %-9s %-7s%s\n" "${b#$APP_ROOT/}" "$(du -h "$b" 2>/dev/null | cut -f1)" "$h" "$s" \
      "$([ -n "$flag" ] && echo "   << $flag")"
  done

  # 非 bin/sbin 文件计数（防刷屏，不逐列）
  other=$(find "$d" -type f \( -path "$d/bin/*" -o -path "$d/sbin/*" \) -prune -o -type f -print 2>/dev/null | wc -l)
  echo "       other files: $other"

  if [ "$bad" != 0 ]; then
    fail=1; failed_list="$failed_list,$c"
    dump_error_chain "$c" "$d"
  fi
  echo
done

echo "---"
echo "APPS $n_app   BIN $n_bin   BAD $n_bad   EXCLUDED ${EX_REPORT_APP:-（空）}"
echo "FAILED_LIST: ${failed_list#,}"
echo "CONCLUSION: $([ "$fail" = 0 ] && echo SUCCESS || echo FAILED)"
exit 0