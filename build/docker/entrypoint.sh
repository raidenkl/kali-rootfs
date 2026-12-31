#!/bin/bash
# =============================================================================
#  entrypoint.sh — 容器入口（薄包装）
# =============================================================================
#  容器内只做最基本的环境检查，然后把构建流程交给仓库统一的
#  build/build-all.sh：rootfs 构建 -> rootfs.img -> update.img（emmc）。
#  这样裸机 x86_64 与 Docker 容器（x86_64 / arm64）走同一套编排与校验逻辑。
# =============================================================================
set -Ee
trap 'echo "Error: in $0 on line $LINENO" >&2' ERR

REPO="${REPO:-/work/kali-rootfs}"

die() { printf '\033[31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "必须以 root 运行容器（请在 docker run 时加 --privileged）"
[ -d "$REPO" ] || die "仓库未挂载到 $REPO（请用 -v <仓库根>:$REPO）"
[ -f "$REPO/build/build-all.sh" ] || die "$REPO/build/build-all.sh 不存在"

cd "$REPO"
echo ">>> 容器入口: $(uname -m) | 仓库 $REPO | 交给 build/build-all.sh"
exec bash "$REPO/build/build-all.sh" "$@"
