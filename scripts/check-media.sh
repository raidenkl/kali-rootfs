#!/bin/bash
# ============================================================================
# check-media.sh —— 在【板卡上】运行，逐层确认 Rockchip 多媒体栈是否工作
#
# 用法：
#   sudo bash check-media.sh                 # 检查全部已实现的模块
#   sudo bash check-media.sh --module rga    # 只检查 RGA
#   sudo bash check-media.sh --no-test       # 只做静态检查，不编译/跑实测程序
#
# 分层（与 check-gpu.sh 一致的思路：任何一层断了，后面都不用看）：
#   L1 内核/设备节点 -> L2 用户态库 -> L3 实测（耗时/正确性）
#
# 当前实现（计划书阶段 1）：rga
#   需要与脚本同目录的 media-tests/rga_check.c（编译后放到 /tmp 执行）
# 只读脚本：不改配置、不装包、不写系统目录（只在 /tmp 放临时文件）。
# ============================================================================

MODULE="all"
RUN_TEST=1
while [[ $# -gt 0 ]]; do
	case "$1" in
		--module) MODULE="${2:-all}"; shift 2 ;;
		--no-test) RUN_TEST=0; shift ;;
		-h|--help)
			echo "Usage: $0 [--module rga|all] [--no-test]"
			exit 0 ;;
		*) echo "Unknown option: $1 (try --help)"; exit 1 ;;
	esac
done

PASS=0; WARN=0; FAIL=0
ok()   { echo -e "  \e[32m[OK]\e[0m   $*"; PASS=$((PASS+1)); }
warn() { echo -e "  \e[33m[WARN]\e[0m $*"; WARN=$((WARN+1)); }
bad()  { echo -e "  \e[31m[FAIL]\e[0m $*"; FAIL=$((FAIL+1)); }
sec()  { echo; echo -e "\e[1;36m== $* ==\e[0m"; }

SCRIPT_DIR="$(cd "$(dirname -- "$0")" && pwd)"
TEST_SRC="${SCRIPT_DIR}/media-tests/rga_check.c"

run_module() {
	case "$1" in
		rga) check_rga ;;
		*) echo "未知模块: $1"; exit 1 ;;
	esac
}

# ── RGA ─────────────────────────────────────────────────────────────────────
check_rga() {
	sec "RGA — L1 内核与设备节点"
	if dmesg 2>/dev/null | grep -qiE 'rga'; then
		echo "  dmesg: $(dmesg 2>/dev/null | grep -iE 'rga' | tail -3 | tr '\n' '|')"
	else
		warn "dmesg 里没看到 rga 相关行（驱动可能未加载或日志级别太低）"
	fi
	if dmesg 2>/dev/null | grep -iE 'rga' | grep -qiE 'error|fail|timeout'; then
		bad "dmesg 中 RGA 有 error/fail/timeout 行，见上"
	else
		ok "dmesg 未见 RGA 报错"
	fi

	if [[ -e /dev/rga ]]; then
		NODE="$(ls -l /dev/rga)"
		ok "/dev/rga 存在: ${NODE#* }"
		PERM="$(stat -c '%a %U:%G' /dev/rga 2>/dev/null)"
		case "$PERM" in
			*root:video*) ok "/dev/rga 权限 ${PERM}（video 组可读写）" ;;
			*) warn "/dev/rga 权限 ${PERM}（期望 660 root:video；见 overlay 的 99-rockchip-media.rules）" ;;
		esac
	else
		bad "/dev/rga 不存在 —— 内核 rga 驱动未加载？检查 /boot/config-* 的 CONFIG_ROCKCHIP_RGA 与 dmesg"
	fi

	if [[ -r /boot/config-$(uname -r) ]]; then
		if grep -qE '^CONFIG_(ROCKCHIP_MULTI_RGA|VIDEO_ROCKCHIP_RGA)=y' /boot/config-$(uname -r); then
			ok "内核配置: $(grep -E '^CONFIG_(ROCKCHIP_MULTI_RGA|VIDEO_ROCKCHIP_RGA)=' /boot/config-$(uname -r) | tr '\n' ' ')"
		else
			warn "内核配置里未见 CONFIG_ROCKCHIP_MULTI_RGA/VIDEO_ROCKCHIP_RGA=y（如实际能用可忽略）"
		fi
	fi

	sec "RGA — L2 用户态库"
	VER="$(dpkg-query -W -f='${Version}' librga2 2>/dev/null || true)"
	if [[ -n "$VER" ]]; then
		ok "librga2 已安装: ${VER}"
	else
		bad "librga2 未安装（镜像不是 MEDIA_STACK=rga 构建的？）"
	fi

	LIB="$(ldconfig -p 2>/dev/null | awk '/librga\.so/{print $NF; exit}')"
	if [[ -n "$LIB" ]]; then
		ok "ldconfig 命中: ${LIB}"
		if ldd "$LIB" 2>/dev/null | grep -q 'not found'; then
			bad "librga 依赖不完整：$(ldd "$LIB" | grep 'not found' | tr '\n' ' ')"
		else
			ok "librga 依赖完整（ldd 无 not found）"
		fi
	else
		bad "ldconfig 找不到 librga.so（ldconfig 未刷新？）"
	fi

	if [[ "$RUN_TEST" != "1" ]]; then
		echo "  （--no-test：跳过 L3 实测）"
		return
	fi

	sec "RGA — L3 实测（rga_check）"
	if [[ ! -f "$TEST_SRC" ]]; then
		warn "找不到 ${TEST_SRC} —— 跳过实测（把整个 scripts/ 目录一起拷到板卡上）"
		return
	fi
	if ! command -v gcc >/dev/null 2>&1; then
		warn "板卡上没有 gcc，跳过实测（apt install gcc 或改用 prebuilt 测试程序）"
		return
	fi
	if [[ ! -f /usr/include/rga/im2d.h ]]; then
		warn "缺少 librga-dev 头文件 /usr/include/rga/im2d.h，跳过实测"
		return
	fi

	local bin=/tmp/rga_check
	if ! gcc -O2 -I/usr/include/rga "$TEST_SRC" -lrga -o "$bin" 2>/tmp/rga_check.build.log; then
		bad "编译 rga_check 失败: $(tail -3 /tmp/rga_check.build.log | tr '\n' ' ')"
		return
	fi
	ok "rga_check 编译成功"

	local out
	out="$("$bin" 2>&1)"
	local rc=$?
	echo "$out" | sed 's/^/    /'
	if [[ $rc -eq 0 ]]; then
		ok "rga_check 全部通过（copy / cvt / scale / dmabuf）"
	else
		bad "rga_check 有失败项（见上方 [FAIL] 行）"
	fi
}

if [[ "$MODULE" == "all" ]]; then
	check_rga
else
	run_module "$MODULE"
fi

echo
echo "== 结论 =="
echo "  OK=${PASS}  WARN=${WARN}  FAIL=${FAIL}"
if [[ $FAIL -gt 0 ]]; then
	echo "  有 FAIL 项：先看 L1（内核/设备节点），再看 L2/L3。"
	exit 1
elif [[ $WARN -gt 0 ]]; then
	echo "  有 WARN 项，见上。"
else
	echo "  全部通过。"
fi
