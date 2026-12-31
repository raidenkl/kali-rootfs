#!/bin/bash
# =============================================================================
#  build/build-all.sh — 一键构建 rootfs 并打包 update.img（x86_64 裸机 / arm64 Docker 容器）
# =============================================================================
#  做三件事（依次调用现有脚本，不重复实现构建逻辑）：
#    1) scripts/build-rootfs.sh  -> build/rootfs/
#    2) build/mk-image.sh        -> build/rootfs.img
#    3) build/mk-updateimg.sh    -> build/update.img（storage 固定 emmc）
#
#  SoC 识别与物料归档：
#    - 不指定 SOC 时，自动从当前生效的 overlay/usr/local/linux-image.deb 与
#      build/firmware/boot.img 识别，并用 MiniLoaderAll.bin 芯片标识交叉校验。
#    - 指定 SOC=rk3588|rk3576|rk356x 时，从归档目录自动切换物料到固定路径：
#        build/firmware/<SOC>/{MiniLoaderAll.bin,uboot.img,boot.img}
#        overlay/usr/local/linux-image-<SOC>.deb
#      （兼容 build/firmware/3588、build/firmware/356x 及 boot-356x.img 等旧命名）
#    - 不指定 SOC 时，当前生效物料也会自动同步归档到 build/firmware/<SOC>/。
#
#  GPU_STACK / MEDIA_STACK：
#    优先级：命令行选项 > 环境变量 > 终端交互菜单 > config/*.conf 默认值。
#    非交互环境（如 CI、管道）下若未指定且未 --dry-run，会直接报错，避免静默选错。
#
#  默认增量构建 rootfs（INCREMENTAL=1），每次重新生成 rootfs.img 与 update.img。
#  FORCE_REBUILD=1（或 --force）才全量重建 rootfs。
# =============================================================================
set -Ee
set -o pipefail

SCRIPT_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(dirname -- "$SCRIPT_PATH")"
REPO_DIR="$(dirname -- "$SCRIPT_DIR")"

EXIT_USAGE=2
EXIT_PREFLIGHT=3
EXIT_ROOTFS=4
EXIT_IMAGE=5
EXIT_UPDATEIMG=6
EXIT_VERIFY=7

BUILD_DIR="$REPO_DIR/build"
FW_DIR="$BUILD_DIR/firmware"
LOCAL_DIR="$REPO_DIR/overlay/usr/local"
KERNEL_DEB="$LOCAL_DIR/linux-image.deb"
PARAM_DIR="$REPO_DIR/config/pack"
PACK_TOOL="$REPO_DIR/tools/pack"
LOG_DIR="$BUILD_DIR/logs"
REPORT="$BUILD_DIR/build-report.txt"
LOCK_FILE="/tmp/kali-rootfs-build-all-$(printf '%s' "$REPO_DIR" | md5sum | awk '{print $1}' | cut -c1-12).lock"

# 先保存调用者通过环境变量传入的值（后面的变量会重置为运行期状态）
ENV_SOC="${SOC:-}"
ENV_GPU_STACK="${GPU_STACK:-}"
ENV_MEDIA_STACK="${MEDIA_STACK:-}"
ENV_INCREMENTAL="${INCREMENTAL:-}"
ENV_FORCE_REBUILD="${FORCE_REBUILD:-}"
ENV_APT_REFRESH="${APT_REFRESH:-}"
ENV_KEEP_TEMP="${KEEP_TEMP:-}"
ENV_VERIFY_MD5="${VERIFY_MD5:-}"

# 运行期状态
SOC=""
GPU_STACK=""
MEDIA_STACK=""
CLI_GPU=""
CLI_MEDIA=""
ARG_GPU_SET=0
ARG_MEDIA_SET=0
ARG_SOC=""
DRY_RUN=0
SKIP_ROOTFS=0
CLI_INCREMENTAL=""
CLI_FORCE=""
CLI_APT_REFRESH=""
CLI_VERIFY_MD5=""
INCREMENTAL=""
FORCE_REBUILD=""
APT_REFRESH=""
VERIFY_MD5=""
LOG=""
TAG=""
DEB_PKG=""
DEB_VER=""
TARGET_SOC_SOURCE=""
ARCH_FW_DIR=""
ARCH_FW_LOADER=""
ARCH_FW_UBOOT=""
ARCH_FW_BOOT=""
ARCH_DEB=""
CHECK_LOADER=""
CHECK_UBOOT=""
CHECK_BOOT=""
CHECK_DEB=""
MAT_SOC=""
MAT_TAG=""
TIME_ROOTFS="-"
TIME_IMAGE="-"
TIME_UPDATEIMG="-"
TIME_VERIFY="-"
CURRENT_STAGE="preflight"
STAGE_T0=0
FINALIZED=0
INTERACTIVE=0

usage()
{
	cat <<'EOF'
Usage: sudo bash build/build-all.sh [选项]

一次完成：rootfs 构建 -> rootfs.img -> update.img（emmc）。
支持 x86_64 裸机/虚拟机，以及 arm64 Docker 容器（容器内用 qemu-x86_64 模拟打包工具）。

选项：
  -h, --help                 显示本帮助
      --dry-run              只做参数解析、物料识别与预检，不修改任何文件
      --soc <SOC>            指定目标 SoC 并从归档切换物料：rk3588 | rk3576 | rk356x
                             （不指定时自动从 linux-image.deb / boot.img 识别）
      --gpu-stack <VAL>      GPU 用户态驱动栈：none | panfork | libmali | both
      --media-stack <VAL>    多媒体能力栈：none | all | rga | vpu | npu | camera
                             （可用引号传多个，如 --media-stack "rga vpu"）
      --incremental          增量构建 rootfs（默认）
      --force, --full        忽略阶段状态，全量重建 rootfs
      --apt-refresh          增量模式下强制重跑 apt 阶段
      --skip-rootfs          跳过 rootfs 构建，只用已有 build/rootfs 重新打包镜像
      --verify-md5           校验 update.img 尾部 MD5 并生成 *.md5（默认关闭；7GB 读取较慢）

环境变量（与现有脚本一致，命令行选项优先于环境变量）：
  SOC, GPU_STACK, MEDIA_STACK, INCREMENTAL, FORCE_REBUILD, APT_REFRESH,
  VERIFY_MD5, KEEP_TEMP

交互选择：
  未通过命令行或环境变量指定 GPU_STACK / MEDIA_STACK 时，若当前是交互终端会列出菜单
  供选择；非交互环境请显式传参或设环境变量（--dry-run 使用配置默认值）。

物料目录：
  固定生效路径（现有脚本使用）：
    build/firmware/{MiniLoaderAll.bin,uboot.img,boot.img}
    overlay/usr/local/linux-image.deb
  按 SoC 归档（SOC=... 时自动切换）：
    build/firmware/<SOC>/{MiniLoaderAll.bin,uboot.img,boot.img}
    overlay/usr/local/linux-image-<SOC>.deb

退出码：
  0 成功；2 参数错误；3 预检失败；4 rootfs 构建失败；5 rootfs.img 生成失败；
  6 update.img 打包失败；7 产物校验失败；130 被中断。

示例：
  sudo bash build/build-all.sh
  sudo SOC=rk3588 bash build/build-all.sh --gpu-stack both --media-stack all
  sudo bash build/build-all.sh --gpu-stack libmali --media-stack all --dry-run
  sudo FORCE_REBUILD=1 bash build/build-all.sh --force
  sudo bash build/build-all.sh --gpu-stack libmali --media-stack all --verify-md5
EOF
}

say()
{
	if [ -n "${LOG:-}" ] && [ -e "$LOG" ]; then
		printf '%s\n' "$*" | tee -a "$LOG"
	else
		printf '%s\n' "$*"
	fi
}

die()
{
	local rc="$1"
	shift
	printf 'ERROR: %s\n' "$*" >&2
	if [ -n "${LOG:-}" ] && [ -e "$LOG" ]; then
		printf 'ERROR: %s\n' "$*" >> "$LOG"
	fi
	exit "$rc"
}

# ------------------------------- 参数解析 ------------------------------------
while [ $# -gt 0 ]; do
	case "$1" in
		-h|--help) usage; exit 0 ;;
		--dry-run) DRY_RUN=1 ;;
		--soc)
			[ $# -ge 2 ] || die "$EXIT_USAGE" "--soc 需要一个值"
			ARG_SOC="$2"; shift ;;
		--soc=*) ARG_SOC="${1#*=}" ;;
		--gpu-stack)
			[ $# -ge 2 ] || die "$EXIT_USAGE" "--gpu-stack 需要一个值"
			CLI_GPU="$2"; ARG_GPU_SET=1; shift ;;
		--gpu-stack=*) CLI_GPU="${1#*=}"; ARG_GPU_SET=1 ;;
		--media-stack)
			[ $# -ge 2 ] || die "$EXIT_USAGE" "--media-stack 需要一个值"
			CLI_MEDIA="$2"; ARG_MEDIA_SET=1; shift ;;
		--media-stack=*) CLI_MEDIA="${1#*=}"; ARG_MEDIA_SET=1 ;;
		--incremental) CLI_INCREMENTAL=1 ;;
		--force|--full) CLI_FORCE=1 ;;
		--apt-refresh) CLI_APT_REFRESH=1 ;;
		--skip-rootfs) SKIP_ROOTFS=1 ;;
		--verify-md5) CLI_VERIFY_MD5=1 ;;
		*) die "$EXIT_USAGE" "未知参数: $1（用 --help 查看）" ;;
	esac
	shift
done

INCREMENTAL="${CLI_INCREMENTAL:-${ENV_INCREMENTAL:-1}}"
FORCE_REBUILD="${CLI_FORCE:-${ENV_FORCE_REBUILD:-0}}"
APT_REFRESH="${CLI_APT_REFRESH:-${ENV_APT_REFRESH:-0}}"
VERIFY_MD5="${CLI_VERIFY_MD5:-${ENV_VERIFY_MD5:-0}}"
case "$INCREMENTAL" in 0|1) ;; *) die "$EXIT_USAGE" "INCREMENTAL=$INCREMENTAL 无效（0|1）" ;; esac
case "$FORCE_REBUILD" in 0|1) ;; *) die "$EXIT_USAGE" "FORCE_REBUILD=$FORCE_REBUILD 无效（0|1）" ;; esac
case "$APT_REFRESH" in 0|1) ;; *) die "$EXIT_USAGE" "APT_REFRESH=$APT_REFRESH 无效（0|1）" ;; esac
case "$VERIFY_MD5" in 0|1) ;; *) die "$EXIT_USAGE" "VERIFY_MD5=$VERIFY_MD5 无效（0|1）" ;; esac

# ------------------------------- root 权限 -----------------------------------
if [ "$(id -u)" -ne 0 ]; then
	command -v sudo >/dev/null 2>&1 || die "$EXIT_PREFLIGHT" "需要 root 权限（未找到 sudo）"
	ENVV=()
	[ -n "$ENV_SOC" ] && ENVV+=("SOC=$ENV_SOC")
	[ -n "$ENV_GPU_STACK" ] && ENVV+=("GPU_STACK=$ENV_GPU_STACK")
	[ -n "$ENV_MEDIA_STACK" ] && ENVV+=("MEDIA_STACK=$ENV_MEDIA_STACK")
	[ -n "$ENV_INCREMENTAL" ] && ENVV+=("INCREMENTAL=$ENV_INCREMENTAL")
	[ -n "$ENV_FORCE_REBUILD" ] && ENVV+=("FORCE_REBUILD=$ENV_FORCE_REBUILD")
	[ -n "$ENV_APT_REFRESH" ] && ENVV+=("APT_REFRESH=$ENV_APT_REFRESH")
	[ -n "$ENV_KEEP_TEMP" ] && ENVV+=("KEEP_TEMP=$ENV_KEEP_TEMP")
	[ -n "$ENV_VERIFY_MD5" ] && ENVV+=("VERIFY_MD5=$ENV_VERIFY_MD5")
	echo "需要 root 权限，使用 sudo 重新执行..."
	exec sudo env "${ENVV[@]}" bash "$SCRIPT_PATH" "$@"
fi

cd "$REPO_DIR"

# ------------------------------- 基础工具预检 --------------------------------
MISSING=()
need_cmd() { command -v "$1" >/dev/null 2>&1 || MISSING+=("$1"); }
for _c in dpkg-deb debugfs e2fsck resize2fs mkfs.ext4 debootstrap hexdump flock \
	md5sum tar awk sed grep findmnt mountpoint stat du find cp cmp rev tee \
	cut head tail dd od sudo; do
	need_cmd "$_c"
done
if [ "${#MISSING[@]}" -gt 0 ]; then
	die "$EXIT_PREFLIGHT" "缺少依赖命令: ${MISSING[*]}（Debian/Kali: apt install e2fsprogs util-linux bsdextrautils debootstrap dpkg）"
fi
HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
	x86_64) ;;
	aarch64|arm64) ;;
	*) die "$EXIT_PREFLIGHT" "仅支持 x86_64 或 aarch64 构建机（当前: $HOST_ARCH）" ;;
esac
[ -x "$PACK_TOOL/afptool" ] && [ -x "$PACK_TOOL/rkImageMaker" ] \
	|| die "$EXIT_PREFLIGHT" "缺少可执行的打包工具: $PACK_TOOL/{afptool,rkImageMaker}"
if [ "$HOST_ARCH" = "x86_64" ]; then
	if [ ! -f /usr/bin/qemu-aarch64-static ] && [ ! -f /proc/sys/fs/binfmt_misc/qemu-aarch64 ] \
		&& [ ! -x /usr/bin/qemu-aarch64 ]; then
		die "$EXIT_PREFLIGHT" "缺少 arm64 用户态执行能力：请安装 qemu-user 并启用 binfmt（/proc/sys/fs/binfmt_misc/qemu-aarch64）"
	fi
else
	# arm64：rootfs 原生构建；打包工具（afptool/rkImageMaker）是 x86_64 静态二进制，需 qemu-x86_64 模拟
	if ! command -v qemu-x86_64-static >/dev/null 2>&1 \
		&& ! command -v qemu-x86_64 >/dev/null 2>&1 \
		&& [ ! -f /proc/sys/fs/binfmt_misc/qemu-x86_64 ]; then
		die "$EXIT_PREFLIGHT" "arm64 主机缺少 x86_64 用户态模拟：请安装 qemu-user 并确保有 qemu-x86_64-static（或 /usr/bin/qemu-x86_64）"
	fi
fi

# ------------------------------- 并发锁 --------------------------------------
if [ "$DRY_RUN" != 1 ]; then
	exec 9>"$LOCK_FILE"
	flock -n 9 || die "$EXIT_PREFLIGHT" "另一个 build-all.sh 正在运行（锁文件: $LOCK_FILE）"
fi

# ------------------------------- 通用函数 ------------------------------------
soc_short()
{
	case "$1" in
		rk3588) echo "3588" ;;
		rk3576) echo "3576" ;;
		rk356x) echo "356x" ;;
		*) echo "$1" ;;
	esac
}

soc_alias()
{
	case "$1" in
		rk3588|3588) echo "rk3588" ;;
		rk3576|3576) echo "rk3576" ;;
		rk356x|356x|rk3566|rk3568|3566|3568) echo "rk356x" ;;
		*) echo "" ;;
	esac
}

soc_from_text()
{
	local t="$1"
	case "$t" in
		*rk3588*|*3588s*) echo "rk3588" ;;
		*rk3576*|*3576*) echo "rk3576" ;;
		*rk3566*|*rk3568*|*rk356x*|*356x*) echo "rk356x" ;;
		*) echo "" ;;
	esac
}

soc_from_tag()
{
	case "$1" in
		3588|3588s) echo "rk3588" ;;
		3576) echo "rk3576" ;;
		3566|3568|356x) echo "rk356x" ;;
		*) echo "" ;;
	esac
}

find_fw_file()
{
	local dir="$1" kind="$2" canon pat hit
	case "$kind" in
		loader) canon="MiniLoaderAll.bin"; pat="MiniLoaderAll*.bin" ;;
		uboot)  canon="uboot.img"; pat="uboot*.img" ;;
		boot)   canon="boot.img"; pat="boot*.img" ;;
	esac
	if [ -f "$dir/$canon" ]; then
		printf '%s\n' "$dir/$canon"
		return 0
	fi
	hit="$(find "$dir" -maxdepth 1 -type f -iname "$pat" 2>/dev/null | sort | head -1 || true)"
	if [ -n "$hit" ]; then
		printf '%s\n' "$hit"
		return 0
	fi
	return 1
}

active_complete()
{
	[ -s "$FW_DIR/MiniLoaderAll.bin" ] && [ -s "$FW_DIR/uboot.img" ] \
		&& [ -s "$FW_DIR/boot.img" ] && [ -s "$KERNEL_DEB" ]
}

active_soc_quiet()
{
	local s="" sb="" pkg="" listing="" img=""
	if [ -f "$KERNEL_DEB" ]; then
		pkg="$(dpkg-deb -f "$KERNEL_DEB" Package 2>/dev/null || true)"
		s="$(soc_from_text "$pkg")"
	fi
	if [ -f "$FW_DIR/boot.img" ]; then
		listing="$(debugfs -R "ls -l /" "$FW_DIR/boot.img" 2>/dev/null || true)"
		img="$(printf '%s\n' "$listing" | grep -oE 'Image-[^ ]+' | head -1 || true)"
		sb="$(soc_from_text "$img")"
		[ -n "$s" ] || s="$sb"
	fi
	printf '%s' "$s"
}

# 校验一组物料：deb / boot.img / loader 芯片标识必须一致
validate_set()
{
	local label="$1" loader="$2" boot="$3" deb="$4"
	local s_deb="" s_boot="" s_tag="" pkg="" listing="" img="" tag=""
	if [ -f "$deb" ]; then
		pkg="$(dpkg-deb -f "$deb" Package 2>/dev/null || true)"
		s_deb="$(soc_from_text "$pkg")"
	fi
	if [ -f "$boot" ]; then
		listing="$(debugfs -R "ls -l /" "$boot" 2>/dev/null || true)"
		img="$(printf '%s\n' "$listing" | grep -oE 'Image-[^ ]+' | head -1 || true)"
		s_boot="$(soc_from_text "$img")"
	fi
	if [ -f "$loader" ]; then
		tag="$(hexdump -s 21 -n 4 -e '4 "%c"' "$loader" 2>/dev/null | rev || true)"
		s_tag="$(soc_from_tag "$tag")"
	fi
	if [ -z "$s_deb" ]; then
		die "$EXIT_PREFLIGHT" "$label：无法从 linux-image.deb 识别 SoC（Package=${pkg:-取不到}）"
	fi
	if [ -z "$s_boot" ]; then
		die "$EXIT_PREFLIGHT" "$label：无法从 boot.img 识别 SoC（Image=${img:-取不到}）"
	fi
	if [ -z "$s_tag" ]; then
		die "$EXIT_PREFLIGHT" "$label：无法识别的 loader 芯片标识（tag=${tag:-取不到}）"
	fi
	if [ "$s_deb" != "$s_boot" ] || [ "$s_deb" != "$s_tag" ]; then
		die "$EXIT_PREFLIGHT" "$label：物料 SoC 不一致（deb=$s_deb，boot.img=$s_boot，loader_tag=$tag->$s_tag）"
	fi
	MAT_SOC="$s_deb"
	MAT_TAG="$tag"
}

resolve_archive()
{
	local soc="$1" short d l u b deb
	short="$(soc_short "$soc")"
	ARCH_FW_DIR=""
	ARCH_FW_LOADER=""
	ARCH_FW_UBOOT=""
	ARCH_FW_BOOT=""
	ARCH_DEB=""
	for d in "$FW_DIR/$soc" "$FW_DIR/$short"; do
		[ -d "$d" ] || continue
		l="$(find_fw_file "$d" loader || true)"
		u="$(find_fw_file "$d" uboot || true)"
		b="$(find_fw_file "$d" boot || true)"
		if [ -n "$l" ] && [ -n "$u" ] && [ -n "$b" ]; then
			ARCH_FW_DIR="$d"
			ARCH_FW_LOADER="$l"
			ARCH_FW_UBOOT="$u"
			ARCH_FW_BOOT="$b"
			break
		fi
	done
	[ -n "$ARCH_FW_DIR" ] || return 1
	for deb in "$LOCAL_DIR/linux-image-${soc}.deb" "$LOCAL_DIR/linux-image-${short}.deb"; do
		if [ -f "$deb" ]; then
			ARCH_DEB="$deb"
			break
		fi
	done
	[ -n "$ARCH_DEB" ]
}

sync_active_to_archive()
{
	local soc="$1" short d l u b f same
	short="$(soc_short "$soc")"
	same=0
	for d in "$FW_DIR/$soc" "$FW_DIR/$short"; do
		[ -d "$d" ] || continue
		l="$(find_fw_file "$d" loader || true)"
		u="$(find_fw_file "$d" uboot || true)"
		b="$(find_fw_file "$d" boot || true)"
		if [ -n "$l" ] && [ -n "$u" ] && [ -n "$b" ] \
			&& cmp -s "$FW_DIR/MiniLoaderAll.bin" "$l" \
			&& cmp -s "$FW_DIR/uboot.img" "$u" \
			&& cmp -s "$FW_DIR/boot.img" "$b"; then
			same=1
			break
		fi
	done
	if [ "$same" != 1 ]; then
		if [ "$DRY_RUN" = 1 ]; then
			say "  [dry-run] 将归档当前固件 -> $FW_DIR/$soc/"
		else
			mkdir -p "$FW_DIR/$soc"
			cp -p "$FW_DIR/MiniLoaderAll.bin" "$FW_DIR/$soc/MiniLoaderAll.bin"
			cp -p "$FW_DIR/uboot.img" "$FW_DIR/$soc/uboot.img"
			cp -p "$FW_DIR/boot.img" "$FW_DIR/$soc/boot.img"
			say "  已归档固件 -> $FW_DIR/$soc/"
		fi
	fi
	same=0
	for f in "$LOCAL_DIR/linux-image-${soc}.deb" "$LOCAL_DIR/linux-image-${short}.deb"; do
		if [ -f "$f" ] && cmp -s "$KERNEL_DEB" "$f"; then
			same=1
			break
		fi
	done
	if [ "$same" != 1 ]; then
		if [ "$DRY_RUN" = 1 ]; then
			say "  [dry-run] 将归档内核 deb -> $LOCAL_DIR/linux-image-${soc}.deb"
		else
			cp -p "$KERNEL_DEB" "$LOCAL_DIR/linux-image-${soc}.deb"
			say "  已归档内核 deb -> $LOCAL_DIR/linux-image-${soc}.deb"
		fi
	fi
}

switch_material()
{
	local soc="$1" old_soc=""
	resolve_archive "$soc" || die "$EXIT_PREFLIGHT" "找不到 SoC=$soc 的归档物料：需要 $FW_DIR/$soc/{MiniLoaderAll.bin,uboot.img,boot.img} 与 $LOCAL_DIR/linux-image-${soc}.deb（或短名 $(soc_short "$soc")，兼容旧目录名 3588/356x 与旧文件名）"
	validate_set "归档物料($soc)" "$ARCH_FW_LOADER" "$ARCH_FW_BOOT" "$ARCH_DEB"
	[ "$MAT_SOC" = "$soc" ] || die "$EXIT_PREFLIGHT" "归档物料($soc) 实际识别为 SoC=$MAT_SOC，请检查归档目录/文件名"
	if active_complete; then
		old_soc="$(active_soc_quiet)"
		if [ -n "$old_soc" ] && [ "$old_soc" != "$soc" ]; then
			validate_set "当前生效物料($old_soc)" "$FW_DIR/MiniLoaderAll.bin" "$FW_DIR/boot.img" "$KERNEL_DEB"
			sync_active_to_archive "$old_soc"
		fi
	fi
	if [ "$DRY_RUN" = 1 ]; then
		say "  [dry-run] 将切换物料 -> SoC=$soc："
		say "    $ARCH_FW_LOADER -> $FW_DIR/MiniLoaderAll.bin"
		say "    $ARCH_FW_UBOOT -> $FW_DIR/uboot.img"
		say "    $ARCH_FW_BOOT -> $FW_DIR/boot.img"
		say "    $ARCH_DEB -> $KERNEL_DEB"
	else
		cp -p "$ARCH_FW_LOADER" "$FW_DIR/MiniLoaderAll.bin"
		cp -p "$ARCH_FW_UBOOT" "$FW_DIR/uboot.img"
		cp -p "$ARCH_FW_BOOT" "$FW_DIR/boot.img"
		cp -p "$ARCH_DEB" "$KERNEL_DEB"
		say "  已切换物料 -> SoC=$soc（固件: $ARCH_FW_DIR，内核: $ARCH_DEB）"
	fi
}

conf_default()
{
	local var="$1" file="$2" fallback="$3" val=""
	if [ -f "$file" ]; then
		val="$( ( unset "$var"; . "$file" >/dev/null 2>&1; eval "printf '%s' \"\${$var:-$fallback}\"" ) 2>/dev/null || true )"
	fi
	printf '%s' "${val:-$fallback}"
}

media_stack_valid()
{
	local stack="$1" m trimmed
	trimmed="${stack//[[:space:]]/}"
	[ -n "$trimmed" ] || return 1
	for m in $stack; do
		case "$m" in
			none|all|rga|vpu|npu|camera) ;;
			*) return 1 ;;
		esac
	done
	return 0
}

choose_gpu_stack()
{
	local soc="$1" default="$2" ans val i
	local opts=() labels=()
	case "$soc" in
		rk3576|rk356x)
			opts=(none libmali)
			labels=("none    不装 GPU 用户态（Kali 官方 Mesa / llvmpipe）"
				"libmali Rockchip 闭源 libmali（SoC=$soc 仅支持 none|libmali）")
			;;
		*)
			opts=(none panfork libmali both)
			labels=("none    不装 GPU 用户态"
				"panfork panfork mesa（X11 桌面 GL / glamor 加速）"
				"libmali Rockchip 闭源 libmali（GLES/OpenCL/Vulkan/GBM）"
				"both    两者都装（推荐）")
			;;
	esac
	while true; do
		say "请选择 GPU_STACK（SoC=$soc）："
		for i in "${!opts[@]}"; do
			say "  $((i+1))) ${labels[$i]}"
		done
		say "  直接回车使用默认值: $default"
		printf '输入序号或值（默认 %s）: ' "$default" > /dev/tty
		if ! IFS= read -r ans < /dev/tty; then ans=""; fi
		printf '\n' > /dev/tty
		[ -n "$ans" ] || ans="$default"
		case "$ans" in
			*[!0-9]*) val="$ans" ;;
			*)
				if [ "$ans" -ge 1 ] && [ "$ans" -le "${#opts[@]}" ]; then
					val="${opts[$((ans-1))]}"
				else
					say "无效序号: $ans"
					continue
				fi
				;;
		esac
		for i in "${opts[@]}"; do
			if [ "$i" = "$val" ]; then
				GPU_STACK="$val"
				say "已选择 GPU_STACK=$GPU_STACK"
				return 0
			fi
		done
		say "无效选择: $val"
	done
}

choose_media_stack()
{
	local default="$1" ans val i
	local opts=(all rga vpu npu camera none custom)
	local labels=("all    全部（等价 rga vpu npu camera）"
		"rga    2D 加速（librga2）"
		"vpu    视频编解码（MPP + gstreamer1.0-rockchip1）"
		"npu    NPU 推理（librknnrt）"
		"camera 摄像头 3A（rkaiq，隐含 rga）"
		"none   不装"
		"custom 自定义（输入空格分隔的模块列表）")
	while true; do
		say "请选择 MEDIA_STACK："
		for i in "${!opts[@]}"; do
			say "  $((i+1))) ${labels[$i]}"
		done
		say "  直接回车使用默认值: $default"
		printf '输入序号或值（默认 %s）: ' "$default" > /dev/tty
		if ! IFS= read -r ans < /dev/tty; then ans=""; fi
		printf '\n' > /dev/tty
		[ -n "$ans" ] || ans="$default"
		case "$ans" in
			*[!0-9]*) val="$ans" ;;
			*)
				if [ "$ans" -ge 1 ] && [ "$ans" -le "${#opts[@]}" ]; then
					val="${opts[$((ans-1))]}"
				else
					say "无效序号: $ans"
					continue
				fi
				;;
		esac
		if [ "$val" = "custom" ]; then
			printf '输入模块（空格分隔，可选 rga vpu npu camera 或 all）: ' > /dev/tty
			if ! IFS= read -r val < /dev/tty; then val=""; fi
			printf '\n' > /dev/tty
		fi
		if media_stack_valid "$val"; then
			MEDIA_STACK="$val"
			say "已选择 MEDIA_STACK=$MEDIA_STACK"
			return 0
		fi
		say "无效 MEDIA_STACK: $val"
	done
}

cleanup_rootfs_mounts()
{
	local rootfs="$BUILD_DIR/rootfs" targets mp
	[ -d "$rootfs" ] || return 0
	targets="$(findmnt -Rrn -o TARGET "$rootfs" 2>/dev/null || true)"
	if [ -n "$targets" ]; then
		while IFS= read -r mp; do
			[ -n "$mp" ] || continue
			[ "$mp" = "$rootfs" ] && continue
			say "卸载残留挂载点: $mp"
			umount -lf "$mp" 2>/dev/null || umount -l "$mp" 2>/dev/null || true
		done <<< "$targets"
	fi
	targets="$(findmnt -Rrn -o TARGET "$rootfs" 2>/dev/null || true)"
	if [ -n "$targets" ]; then
		findmnt -Rr "$rootfs" 2>&1 | tee -a "${LOG:-/dev/null}" || true
		die "$EXIT_IMAGE" "build/rootfs 下仍有挂载点，拒绝打包以免污染镜像"
	fi
}

disk_check()
{
	local avail_mb old_img_mb=0 old_upd_mb=0 rootfs_mb img_est need_mb budget_mb
	avail_mb="$(df -Pm "$BUILD_DIR" 2>/dev/null | awk 'NR==2{print $4}')"
	[ -n "$avail_mb" ] || avail_mb=0
	if [ -f "$BUILD_DIR/rootfs.img" ]; then
		old_img_mb=$(( $(stat -c %s "$BUILD_DIR/rootfs.img") / 1048576 ))
	fi
	if [ -f "$BUILD_DIR/update.img" ]; then
		old_upd_mb=$(( $(stat -c %s "$BUILD_DIR/update.img") / 1048576 ))
	fi
	if [ -d "$BUILD_DIR/rootfs" ]; then
		rootfs_mb="$(du --apparent-size -sm "$BUILD_DIR/rootfs" 2>/dev/null | awk '{print $1}' || true)"
	else
		rootfs_mb=9000
	fi
	[ -n "$rootfs_mb" ] || rootfs_mb=9000
	img_est=$(( rootfs_mb * 11 / 10 + 200 ))
	need_mb=$(( img_est * 4 + 512 ))
	budget_mb=$(( avail_mb + old_img_mb + old_upd_mb ))
	say "磁盘预算: 可用 ${avail_mb}MB + 将被替换旧镜像 ${old_img_mb}+${old_upd_mb}MB = ${budget_mb}MB；预计峰值 ${need_mb}MB（rootfs ${rootfs_mb}MB，rootfs.img 估算 ${img_est}MB ×4）"
	if [ "$budget_mb" -lt "$need_mb" ]; then
		die "$EXIT_PREFLIGHT" "磁盘空间不足：需要约 ${need_mb}MB 可用预算，当前 ${budget_mb}MB。请清理旧产物或扩容后重试。"
	fi
}

# ------------------------------- SoC 识别/切换 --------------------------------
if [ -n "$ARG_SOC" ]; then
	SOC_REQ="$ARG_SOC"
elif [ -n "$ENV_SOC" ]; then
	SOC_REQ="$ENV_SOC"
else
	SOC_REQ=""
fi

if [ -n "$SOC_REQ" ]; then
	SOC_REQ="$(soc_alias "$SOC_REQ")"
	[ -n "$SOC_REQ" ] || die "$EXIT_USAGE" "SOC=$SOC_REQ 无效（可选 rk3588|rk3576|rk356x）"
fi

if [ -n "$SOC_REQ" ]; then
	if active_complete && [ "$(active_soc_quiet)" = "$SOC_REQ" ]; then
		validate_set "当前生效物料" "$FW_DIR/MiniLoaderAll.bin" "$FW_DIR/boot.img" "$KERNEL_DEB"
		SOC="$SOC_REQ"
		TARGET_SOC_SOURCE="当前生效物料"
		say "SoC=$SOC（当前生效物料，linux-image.deb / boot.img / loader 校验一致）"
		sync_active_to_archive "$SOC"
	else
		switch_material "$SOC_REQ"
		SOC="$SOC_REQ"
		TARGET_SOC_SOURCE="归档物料"
		if [ "$DRY_RUN" != 1 ]; then
			validate_set "切换后生效物料" "$FW_DIR/MiniLoaderAll.bin" "$FW_DIR/boot.img" "$KERNEL_DEB"
			[ "$MAT_SOC" = "$SOC" ] || die "$EXIT_PREFLIGHT" "切换后物料识别为 SoC=$MAT_SOC，与目标 SOC=$SOC 不一致"
		fi
		if [ "$DRY_RUN" = 1 ]; then
			say "SoC=$SOC（dry-run：将使用归档物料）"
		else
			say "SoC=$SOC（已从归档切换并校验）"
		fi
	fi
else
	active_complete || die "$EXIT_PREFLIGHT" "无法自动识别 SoC：当前生效物料不完整（需要 build/firmware/{MiniLoaderAll.bin,uboot.img,boot.img} 与 overlay/usr/local/linux-image.deb）。请放入物料，或用 SOC=<rk3588|rk3576|rk356x> 从归档切换。"
	validate_set "当前生效物料" "$FW_DIR/MiniLoaderAll.bin" "$FW_DIR/boot.img" "$KERNEL_DEB"
	SOC="$MAT_SOC"
	TARGET_SOC_SOURCE="自动识别（linux-image.deb / boot.img）"
	say "自动识别 SoC=$SOC（linux-image.deb / boot.img / loader 校验一致）"
	sync_active_to_archive "$SOC"
fi
TAG="$MAT_TAG"

# dry-run 且需要切换时，后续预检针对归档物料做只读检查
if [ "$DRY_RUN" = 1 ] && [ "$TARGET_SOC_SOURCE" = "归档物料" ]; then
	CHECK_LOADER="$ARCH_FW_LOADER"
	CHECK_UBOOT="$ARCH_FW_UBOOT"
	CHECK_BOOT="$ARCH_FW_BOOT"
	CHECK_DEB="$ARCH_DEB"
else
	CHECK_LOADER="$FW_DIR/MiniLoaderAll.bin"
	CHECK_UBOOT="$FW_DIR/uboot.img"
	CHECK_BOOT="$FW_DIR/boot.img"
	CHECK_DEB="$KERNEL_DEB"
fi
DEB_PKG="$(dpkg-deb -f "$CHECK_DEB" Package 2>/dev/null || true)"
DEB_VER="$(dpkg-deb -f "$CHECK_DEB" Version 2>/dev/null || true)"

# 日志（dry-run 不写任何文件）
if [ "$DRY_RUN" != 1 ]; then
	mkdir -p "$LOG_DIR"
	LOG="$LOG_DIR/build-${SOC}-$(date +%Y%m%d-%H%M%S).log"
	: > "$LOG"
fi

# ------------------------------- GPU/MEDIA 参数 -------------------------------
if [ -t 0 ] && [ -r /dev/tty ]; then
	INTERACTIVE=1
fi

if [ "$ARG_GPU_SET" = 1 ]; then
	GPU_STACK="$CLI_GPU"
elif [ -n "$ENV_GPU_STACK" ]; then
	GPU_STACK="$ENV_GPU_STACK"
elif [ "$DRY_RUN" != 1 ] && [ "$INTERACTIVE" = 1 ]; then
	choose_gpu_stack "$SOC" "$(conf_default GPU_STACK "$REPO_DIR/config/gpu-stack.conf" none)"
else
	GPU_STACK="$(conf_default GPU_STACK "$REPO_DIR/config/gpu-stack.conf" none)"
	if [ "$DRY_RUN" = 1 ]; then
		say "未指定 GPU_STACK，dry-run 按配置默认值: $GPU_STACK"
	else
		die "$EXIT_USAGE" "未指定 GPU_STACK 且当前不是交互终端：请用 --gpu-stack <none|panfork|libmali|both> 或环境变量 GPU_STACK=..."
	fi
fi

if [ "$ARG_MEDIA_SET" = 1 ]; then
	MEDIA_STACK="$CLI_MEDIA"
elif [ -n "$ENV_MEDIA_STACK" ]; then
	MEDIA_STACK="$ENV_MEDIA_STACK"
elif [ "$DRY_RUN" != 1 ] && [ "$INTERACTIVE" = 1 ]; then
	choose_media_stack "$(conf_default MEDIA_STACK "$REPO_DIR/config/media-stack.conf" all)"
else
	MEDIA_STACK="$(conf_default MEDIA_STACK "$REPO_DIR/config/media-stack.conf" all)"
	if [ "$DRY_RUN" = 1 ]; then
		say "未指定 MEDIA_STACK，dry-run 按配置默认值: $MEDIA_STACK"
	else
		die "$EXIT_USAGE" "未指定 MEDIA_STACK 且当前不是交互终端：请用 --media-stack <none|all|rga|vpu|npu|camera> 或环境变量 MEDIA_STACK=..."
	fi
fi

case "$GPU_STACK" in
	none|panfork|libmali|both) ;;
	*) die "$EXIT_USAGE" "GPU_STACK=$GPU_STACK 无效（可选 none|panfork|libmali|both）" ;;
esac
if ! media_stack_valid "$MEDIA_STACK"; then
	die "$EXIT_USAGE" "MEDIA_STACK=$MEDIA_STACK 无效（可选 none|all|rga|vpu|npu|camera，可空格分隔多个）"
fi

# ------------------------------- 预检 ----------------------------------------
preflight()
{
	local f p deb_list m mods gdir
	say ""
	say "=== 预检 ==="
	for f in "$CHECK_LOADER" "$CHECK_UBOOT" "$CHECK_BOOT" "$CHECK_DEB"; do
		[ -s "$f" ] || die "$EXIT_PREFLIGHT" "缺少物料文件或为空: $f（准备方式见 build/firmware/README.md）"
	done
	p="$PARAM_DIR/parameter-${SOC}.txt"
	[ -f "$p" ] || die "$EXIT_PREFLIGHT" "缺少分区参数文件: $p"
	if ! grep -q '(uboot)' "$p" || ! grep -q '(boot' "$p" || ! grep -q '(rootfs' "$p"; then
		die "$EXIT_PREFLIGHT" "$p 分区定义异常（应包含 uboot / boot / rootfs 分区）"
	fi
	deb_list="$(dpkg-deb -c "$CHECK_DEB" 2>/dev/null || true)"
	if ! printf '%s\n' "$deb_list" | grep -E 'lib/modules/.*/modules\.dep' >/dev/null 2>&1; then
		die "$EXIT_PREFLIGHT" "内核 deb 内没有 lib/modules/.../modules.dep: $CHECK_DEB"
	fi
	if [ "$SOC" = "rk3576" ] || [ "$SOC" = "rk356x" ]; then
		case "$GPU_STACK" in
			panfork|both)
				die "$EXIT_PREFLIGHT" "SoC=$SOC 不支持 GPU_STACK=$GPU_STACK：panfork 在 Bifrost/G52 上实测会崩溃（KBASE_IOCTL_MEM_JIT_INIT ENOMEM），只能选 none 或 libmali"
				;;
		esac
	fi
	mods=""
	for m in $MEDIA_STACK; do
		case "$m" in
			none) ;;
			all) mods="$mods rga vpu npu camera" ;;
			*) mods="$mods $m" ;;
		esac
	done
	for m in $mods; do
		if ls "$REPO_DIR/packages/media/$SOC/$m"/*.deb >/dev/null 2>&1 \
			|| ls "$REPO_DIR/packages/media/$SOC/$m"/*.tar >/dev/null 2>&1; then
			:
		elif [ "$m" = "npu" ] && ls "$REPO_DIR/packages/media/rk356x/npu"/*.tar >/dev/null 2>&1; then
			:
		else
			die "$EXIT_PREFLIGHT" "MEDIA_STACK 需要模块 '$m'，但 packages/media/$SOC/$m/ 下没有 deb/tar"
		fi
	done
	if [ "$GPU_STACK" = "libmali" ] || [ "$GPU_STACK" = "both" ]; then
		gdir="$REPO_DIR/packages/gpu/$SOC"
		if ! ls "$gdir"/*.deb >/dev/null 2>&1 && [ "$SOC" = "rk356x" ]; then
			gdir="$REPO_DIR/packages/gpu/rk3576"
		fi
		if ! ls "$gdir"/*.deb >/dev/null 2>&1; then
			die "$EXIT_PREFLIGHT" "GPU_STACK=$GPU_STACK 需要 $gdir/*.deb，但该目录为空（见 packages/gpu/README.md）"
		fi
	fi
	disk_check
	say "预检通过：SoC=$SOC（$TARGET_SOC_SOURCE），GPU_STACK=$GPU_STACK，MEDIA_STACK=$MEDIA_STACK，INCREMENTAL=$INCREMENTAL FORCE_REBUILD=$FORCE_REBUILD APT_REFRESH=$APT_REFRESH"
}

# ------------------------------- 阶段执行 ------------------------------------
run_stage_cmd()
{
	local rc
	set +e
	"$@" 2>&1 | tee -a "$LOG"
	rc=${PIPESTATUS[0]}
	set -e
	return "$rc"
}

stage_begin()
{
	CURRENT_STAGE="$1"
	STAGE_T0="$(date +%s)"
	say ""
	say ">>> [$1] 开始 $(date '+%F %T')"
}

stage_end()
{
	local name="$1" rc="$2" dt
	dt=$(( $(date +%s) - STAGE_T0 ))
	case "$name" in
		rootfs) TIME_ROOTFS="${dt}s (rc=$rc)" ;;
		image) TIME_IMAGE="${dt}s (rc=$rc)" ;;
		updateimg) TIME_UPDATEIMG="${dt}s (rc=$rc)" ;;
		verify) TIME_VERIFY="${dt}s (rc=$rc)" ;;
	esac
	say ">>> [$name] 结束 rc=$rc 用时 ${dt}s"
}

verify_artifacts()
{
	local img="$BUILD_DIR/update.img" rootfs="$BUILD_DIR/rootfs.img"
	local size body_size tail_hex body_md5 magic chip
	[ -s "$rootfs" ] || die "$EXIT_VERIFY" "rootfs.img 不存在或为空"
	[ -s "$img" ] || die "$EXIT_VERIFY" "update.img 不存在或为空"
	if ! e2fsck -fn "$rootfs" >> "$LOG" 2>&1; then
		die "$EXIT_VERIFY" "rootfs.img e2fsck -fn 校验未通过（见日志 $LOG）"
	fi
	magic="$(head -c 4 "$img" || true)"
	[ "$magic" = "RKFW" ] || die "$EXIT_VERIFY" "update.img 头部魔数不是 RKFW（实际: ${magic:-空}）"
	TAG="$(hexdump -s 21 -n 4 -e '4 "%c"' "$CHECK_LOADER" 2>/dev/null | rev || true)"
	chip="$(dd if="$img" bs=1 skip=21 count=4 status=none 2>/dev/null | rev || true)"
	[ -n "$TAG" ] && [ "$chip" = "$TAG" ] || die "$EXIT_VERIFY" "update.img 芯片标识(${chip:-空})与 loader 标签(${TAG:-空})不一致"
	size="$(stat -c %s "$img")"
	[ "$size" -gt 64 ] || die "$EXIT_VERIFY" "update.img 大小异常: $size"
	if [ "$VERIFY_MD5" = "1" ]; then
		body_size=$(( size - 32 ))
		tail_hex="$(tail -c 32 "$img")"
		case "$tail_hex" in
			""|*[!0-9a-fA-F]*) die "$EXIT_VERIFY" "update.img 尾部 32 字节不是十六进制 MD5: $tail_hex" ;;
		esac
		[ "${#tail_hex}" -eq 32 ] || die "$EXIT_VERIFY" "update.img 尾部 MD5 长度异常: ${#tail_hex}"
		say "校验 update.img 尾部 MD5（读取 $(( body_size / 1048576 ))MB，请稍候）..."
		body_md5="$(head -c "$body_size" "$img" | md5sum | awk '{print $1}')"
		[ "$body_md5" = "$tail_hex" ] || die "$EXIT_VERIFY" "update.img 尾部 MD5 校验失败：尾部=$tail_hex，实算=$body_md5"
		( cd "$BUILD_DIR" && md5sum rootfs.img > rootfs.img.md5 && md5sum update.img > update.img.md5 )
		say "update.img 校验通过：RKFW / chip=$chip / 尾部 MD5=$tail_hex"
	else
		rm -f "$BUILD_DIR/rootfs.img.md5" "$BUILD_DIR/update.img.md5"
		say "跳过 MD5 校验与 md5 文件生成（默认关闭；需要时加 --verify-md5 或 VERIFY_MD5=1）"
		say "基础校验通过：RKFW / chip=$chip / 大小 $size bytes"
	fi
}

write_report()
{
	local status="$1" note="${2:-}"
	[ "$DRY_RUN" = 1 ] && return 0
	{
		echo "Kali rootfs 一键构建报告"
		echo "状态: ${status}${note:+（$note）}"
		echo "时间: $(date '+%F %T %Z')"
		echo "主机: $(hostname 2>/dev/null || echo unknown) | $(uname -sr) | $(uname -m)"
		echo "仓库: $REPO_DIR"
		echo "Git: $(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
		echo "SoC: ${SOC:-?}（来源: ${TARGET_SOC_SOURCE:-?}）"
		echo "GPU_STACK: ${GPU_STACK:-?}"
		echo "MEDIA_STACK: ${MEDIA_STACK:-?}"
		echo "构建模式: INCREMENTAL=${INCREMENTAL:-?} FORCE_REBUILD=${FORCE_REBUILD:-?} APT_REFRESH=${APT_REFRESH:-?} VERIFY_MD5=${VERIFY_MD5:-?}"
		if [ -n "${CHECK_DEB:-}" ] && [ -f "$CHECK_DEB" ]; then
			echo "内核 deb: $(dpkg-deb -f "$CHECK_DEB" Package 2>/dev/null || echo '?') $(dpkg-deb -f "$CHECK_DEB" Version 2>/dev/null || true) [$CHECK_DEB]"
		fi
		echo "Loader tag: ${TAG:-?}"
		echo "阶段耗时: rootfs=${TIME_ROOTFS} image=${TIME_IMAGE} updateimg=${TIME_UPDATEIMG} verify=${TIME_VERIFY}"
		echo "日志: ${LOG:-（无）}"
		if [ -f "$BUILD_DIR/rootfs.img" ]; then
			echo "产物 rootfs.img: $(stat -c '%s bytes' "$BUILD_DIR/rootfs.img" 2>/dev/null) md5=$(awk '{print $1}' "$BUILD_DIR/rootfs.img.md5" 2>/dev/null || echo '未校验')"
		fi
		if [ -f "$BUILD_DIR/update.img" ]; then
			echo "产物 update.img: $(stat -c '%s bytes' "$BUILD_DIR/update.img" 2>/dev/null) md5=$(awk '{print $1}' "$BUILD_DIR/update.img.md5" 2>/dev/null || echo '未校验')"
		fi
	} > "$REPORT" 2>/dev/null || true
}

on_exit()
{
	local rc=$?
	set +e
	trap - EXIT
	if [ "$DRY_RUN" = 1 ]; then
		exit "$rc"
	fi
	if [ "$FINALIZED" != 1 ]; then
		say ""
		say "构建失败（退出码 $rc，阶段: ${CURRENT_STAGE:-preflight}）"
		if [ -d "$BUILD_DIR/update-img" ] && [ "${KEEP_TEMP:-0}" != "1" ]; then
			rm -rf "$BUILD_DIR/update-img"
			say "已清理临时目录 build/update-img（KEEP_TEMP=1 可保留用于排查）"
		fi
		write_report "FAILED" "rc=$rc stage=${CURRENT_STAGE:-preflight}"
	fi
	exit "$rc"
}
trap on_exit EXIT
trap 'exit 130' INT TERM

preflight

if [ "$DRY_RUN" = 1 ]; then
	say ""
	say "dry-run 完成：预检通过，未修改任何文件。"
	exit 0
fi

# 若上次构建的 SoC 与本次不同，提示可能需要全量
if [ -f "$REPORT" ]; then
	_prev_soc="$(sed -n 's/^SoC: \([^ （]*\).*/\1/p' "$REPORT" 2>/dev/null | head -1 || true)"
	if [ -n "$_prev_soc" ] && [ "$_prev_soc" != "$SOC" ] && [ "$FORCE_REBUILD" != 1 ]; then
		say "提示: 上次构建 SoC=$_prev_soc，本次 SoC=$SOC；当前为增量模式，如阶段状态异常可加 --force 全量重建"
	fi
fi

say "=== 一键构建开始: SoC=$SOC GPU_STACK=$GPU_STACK MEDIA_STACK=$MEDIA_STACK ==="

# 阶段 1：rootfs
if [ "$SKIP_ROOTFS" = 1 ]; then
	say "[跳过] rootfs 构建（--skip-rootfs）"
	[ -d "$BUILD_DIR/rootfs" ] || die "$EXIT_PREFLIGHT" "--skip-rootfs 但 $BUILD_DIR/rootfs 不存在"
	TIME_ROOTFS="skipped"
else
	stage_begin rootfs
	if run_stage_cmd env SOC="$SOC" GPU_STACK="$GPU_STACK" MEDIA_STACK="$MEDIA_STACK" \
		INCREMENTAL="$INCREMENTAL" FORCE_REBUILD="$FORCE_REBUILD" APT_REFRESH="$APT_REFRESH" \
		bash "$REPO_DIR/scripts/build-rootfs.sh"; then
		rc=0
	else
		rc=$?
	fi
	stage_end rootfs "$rc"
	[ "$rc" -eq 0 ] || die "$EXIT_ROOTFS" "rootfs 构建失败（scripts/build-rootfs.sh rc=$rc），见日志: $LOG"
fi

[ -d "$BUILD_DIR/rootfs" ] || die "$EXIT_ROOTFS" "build/rootfs 未生成，构建可能未完成"
if [ -f "$BUILD_DIR/rootfs/usr/bin/qemu-aarch64-static" ]; then
	rm -f "$BUILD_DIR/rootfs/usr/bin/qemu-aarch64-static"
	say "已删除构建期临时文件: build/rootfs/usr/bin/qemu-aarch64-static"
fi
cleanup_rootfs_mounts

# 阶段 2：rootfs.img
stage_begin image
cd "$BUILD_DIR"
if run_stage_cmd bash mk-image.sh rootfs; then
	rc=0
else
	rc=$?
fi
cd "$REPO_DIR"
if [ ! -f "$BUILD_DIR/rootfs.img" ]; then
	stage_end image "$rc"
	die "$EXIT_IMAGE" "mk-image.sh 失败（rc=$rc）且未生成 build/rootfs.img，见日志: $LOG"
fi
if [ "$rc" -ne 0 ]; then
	say "WARN: mk-image.sh 返回 $rc（常见于 e2fsck -p 的 1/2 返回），补做 e2fsck/resize2fs 收尾"
	e2fsck -pf "$BUILD_DIR/rootfs.img" >> "$LOG" 2>&1 || true
	resize2fs -M "$BUILD_DIR/rootfs.img" >> "$LOG" 2>&1 || true
	rc=0
fi
stage_end image "$rc"

# 阶段 3：update.img
stage_begin updateimg
if run_stage_cmd bash "$REPO_DIR/build/mk-updateimg.sh" "$SOC" emmc; then
	rc=0
else
	rc=$?
fi
stage_end updateimg "$rc"
[ "$rc" -eq 0 ] || die "$EXIT_UPDATEIMG" "update.img 打包失败（build/mk-updateimg.sh rc=$rc），见日志: $LOG"

# 阶段 4：校验
stage_begin verify
verify_artifacts
stage_end verify 0

FINALIZED=1
write_report "SUCCESS"
say ""
say "=== 构建完成 ==="
say "  SoC:         $SOC（$TARGET_SOC_SOURCE）"
say "  GPU_STACK:   $GPU_STACK"
say "  MEDIA_STACK: $MEDIA_STACK"
say "  rootfs.img:  $BUILD_DIR/rootfs.img（$(stat -c '%s' "$BUILD_DIR/rootfs.img") bytes）"
say "  update.img:  $BUILD_DIR/update.img（$(stat -c '%s' "$BUILD_DIR/update.img") bytes）"
if [ "$VERIFY_MD5" = "1" ]; then
	say "  update md5:  $(awk '{print $1}' "$BUILD_DIR/update.img.md5")"
else
	say "  MD5 校验:    未执行（默认关闭；--verify-md5 可开启）"
fi
say "  报告:        $REPORT"
say "  日志:        $LOG"
say ""
say "烧录: RKDevTool -> 升级固件 -> 选择 build/update.img -> 板卡进 Maskrom/Loader -> 升级"
exit 0
