#!/usr/bin/env bash
# rime plum (legacy shell) wrapper for docker-x11base static ibus
# - plum 脚本本体装 /usr/local/static/ibus/share/plum（legacy v1，无 librime 依赖）
# - 需要系统有 git + curl（git 拉 GitHub 配方仓库，curl 处理 recipe 下载/配置）
# - 默认安装到 ibus 用户目录 ~/.config/ibus/rime；装完需重启 ibus-daemon -drx 或托盘「部署」
set -euo pipefail

PREFIX="/usr/local/static/ibus"
PLUM_DIR="${PREFIX}/share/plum"

case "${1:-}" in
  -h|--help)
    cat <<'HELP'
rime-install - Rime plum (legacy) package installer (static ibus)

Usage:
  rime-install <package>...            Install packages into ~/.config/ibus/rime
  rime-install :preset                 Install preset package set
  rime-install --select [package...]   Interactive package selector
  rime-install <user>/<repo>[:recipe]  Install from custom GitHub repo/recipe

Examples:
  rime-install wubi pinyin-simp
  rime-install luna-pinyin
  rime-install iDvel/rime-ice

Environment:
  RIME_DIR   Target Rime user directory (default: $HOME/.config/ibus/rime)

Requirements: git, curl (network access to GitHub; use git config url.<mirror>.insteadOf for mirrors).
After installing, redeploy Rime: restart `ibus-daemon -drx` or click tray menu "Deploy".
HELP
    exit 0
    ;;
esac

export rime_dir="${RIME_DIR:-${HOME}/.config/ibus/rime}"
export plum_legacy=1

# plum 运行期把 package/ 缓存与脚本环境放 root_dir（原版=plum 自身目录，即用户 $rime_dir/plum）。
# 静态版 plum 脚本在只读 /usr/local/static/ibus/share/plum，不能写；这里在用户 rime 目录建
# 工作区 $rime_dir/plum，symlink 静态 scripts/conf，package/ 落用户目录（headless 可写）。
PLUM_WORKDIR="${rime_dir}/plum"
mkdir -p "${PLUM_WORKDIR}" || { echo "rime-install: cannot create ${PLUM_WORKDIR}" >&2; exit 1; }
rm -rf "${PLUM_WORKDIR}/scripts"
ln -s "${PLUM_DIR}/scripts" "${PLUM_WORKDIR}/scripts" \
  || { echo "rime-install: cannot link plum scripts" >&2; exit 1; }
for _conf in preset-packages.conf extra-packages.conf all-packages.conf; do
  ln -sfn "${PLUM_DIR}/${_conf}" "${PLUM_WORKDIR}/${_conf}" \
    || { echo "rime-install: cannot link ${_conf}" >&2; exit 1; }
done
export plum_dir="${PLUM_WORKDIR}"
export root_dir="${PLUM_WORKDIR}"

for tool in git curl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "rime-install: missing required command '$tool' (install it first, e.g. apk add $tool)" >&2
    exit 1
  fi
done

if [ ! -f "${PLUM_DIR}/rime-install" ] || [ ! -f "${PLUM_DIR}/scripts/install-packages.sh" ]; then
  echo "rime-install: bundled plum not found under ${PLUM_DIR}" >&2
  exit 1
fi

exec bash "${PLUM_DIR}/rime-install" "$@"
