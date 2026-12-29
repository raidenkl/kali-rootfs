#!/bin/bash
# ============================================================================
# check-media.sh —— 在【板卡上】运行，逐层确认 Rockchip 多媒体栈是否工作
#
# 用法：
#   sudo bash check-media.sh                      # 检查全部已实现的模块（未装的跳过）
#   sudo bash check-media.sh --module rga         # 只检查 RGA
#   sudo bash check-media.sh --module vpu         # 只检查 VPU（MPP + gst-rockchip）
#   sudo bash check-media.sh --module npu         # 只检查 NPU（librknnrt）
#   sudo bash check-media.sh --module camera      # 只检查摄像头 3A（rkaiq + v4l2）
#   sudo bash check-media.sh --no-test            # 只做静态检查，不跑实测程序
#
# 分层（与 check-gpu.sh 一致的思路：任何一层断了，后面都不用看）：
#   L1 内核/设备节点 -> L2 用户态库 -> L3 实测（耗时/正确性）
#
# 当前覆盖（计划书阶段 1~5，rk3588 / rk3576 / rk356x）：rga / vpu / npu / camera
#   rga L3 需要与脚本同目录的 media-tests/rga_check.c（编译后放到 /tmp 执行）
#   vpu/npu/camera L3 直接调用镜像里的测试工具（mpi_enc_test/mpi_dec_test/mppvideodec、
#   rknn_common_test、v4l2-ctl）
#   dmesg 的 error/fail/timeout 行只作 WARN 提示（过滤开机期良性提示见 dmesg_errs；
#   历史手动测试残留也会出现在里面，dmesg -C 清空后重跑即可排除）
# 只读脚本：不改配置、不装包、不写系统目录（只在 /tmp 放临时文件）。
# ============================================================================

MODULE="all"
RUN_TEST=1
while [[ $# -gt 0 ]]; do
	case "$1" in
		--module) MODULE="${2:-all}"; shift 2 ;;
		--no-test) RUN_TEST=0; shift ;;
		-h|--help)
			echo "Usage: $0 [--module rga|vpu|npu|camera|all] [--no-test]"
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

# MODULE=all 时对"未安装的模块"只告警跳过；显式 --module <某模块> 才报 FAIL
AUTO=0
[[ "$MODULE" == "all" ]] && AUTO=1

pkg_installed() {
	dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'installed'
}

# dmesg 里"真报错"行：与关键词相关、含 error/fail/timeout/abort，但排除开机期良性提示。
# 白名单依据 rk356x + 6.1.99 实测（这些行每台板开机都会出现，不代表故障）：
#   Looking up xxx-supply property in node ... failed  电源由固定 regulator 供，节点没写 supply
#   Failed to get leakage / Failed to get power-gpios  可选属性
#   Get hdr mode/capture_mode failed                   sensor 驱动读可选模式
#   IRQ ... not found                                  rknpu 的可选 irq（推理实测正常）
#   write reg array error                              imx415 首次 s_stream 写表偶发一次，驱动重试自愈
#   failed to init opp info / init_opp_table / add venc devfreq   rk3576 rkvenc2 无 devfreq（编码实测正常）
#   get remote sensor_sd failed                        rk3576 开机时未接 sensor 的 csi stream 提示（实测抓帧正常）
dmesg_errs() {
	dmesg 2>/dev/null | grep -iE "$1" | grep -iE 'error|fail|timeout|abort' \
		| grep -vE 'Looking up [a-z0-9-]*-supply property in node .* failed|Failed to get leakage|Failed to get power-gpios|Get (hdr mode|capture_mode) failed|IRQ .* not found|write reg array error|failed to init opp info|failed to init_opp_table|failed to add venc devfreq|get remote sensor_sd failed'
}

# 内核配置里是否有某项 =y（读不到 /boot/config-* 时返回 2）
kcfg_has() {
	local cfg="/boot/config-$(uname -r)"
	[[ -r "$cfg" ]] || return 2
	grep -qE "^${1}=y" "$cfg"
}

run_module() {
	case "$1" in
		rga)    check_rga ;;
		vpu)    check_vpu ;;
		npu)    check_npu ;;
		camera) check_camera ;;
		*) echo "未知模块: $1"; exit 1 ;;
	esac
}

# ── RGA ─────────────────────────────────────────────────────────────────────
check_rga() {
	if ! pkg_installed librga2; then
		if [[ "$AUTO" == "1" ]]; then warn "RGA（librga2）未安装，跳过"; return 0; fi
		bad "librga2 未安装（镜像不是 MEDIA_STACK 含 rga 构建的？）"
		return 0
	fi

	sec "RGA — L1 内核与设备节点"
	if dmesg 2>/dev/null | grep -qiE 'rga'; then
		echo "  dmesg: $(dmesg 2>/dev/null | grep -iE 'rga' | tail -3 | tr '\n' '|')"
	else
		warn "dmesg 里没看到 rga 相关行（驱动可能未加载或日志级别太低）"
	fi
	local derr
	derr="$(dmesg_errs 'rga')"
	if [[ -n "$derr" ]]; then
		warn "dmesg 中 RGA 有 error/fail/timeout 行（可能含之前手动测试残留；dmesg -C 清空后重跑可排除）："
		echo "$derr" | tail -3 | sed 's/^/    /'
	else
		ok "dmesg 未见 RGA 报错（已过滤开机期良性 failed 行）"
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
		return 0
	fi

	sec "RGA — L3 实测（rga_check）"
	if [[ ! -f "$TEST_SRC" ]]; then
		warn "找不到 ${TEST_SRC} —— 跳过实测（把整个 scripts/ 目录一起拷到板卡上）"
		return 0
	fi
	if ! command -v gcc >/dev/null 2>&1; then
		warn "板卡上没有 gcc，跳过实测（apt install gcc 或改用 prebuilt 测试程序）"
		return 0
	fi
	if [[ ! -f /usr/include/rga/im2d.h ]]; then
		warn "缺少 librga-dev 头文件 /usr/include/rga/im2d.h，跳过实测"
		return 0
	fi

	local bin=/tmp/rga_check
	if ! gcc -O2 -I/usr/include/rga "$TEST_SRC" -lrga -o "$bin" 2>/tmp/rga_check.build.log; then
		bad "编译 rga_check 失败: $(tail -3 /tmp/rga_check.build.log | tr '\n' ' ')"
		return 0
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

# ── VPU（MPP + gst-rockchip）────────────────────────────────────────────────
check_vpu() {
	if ! pkg_installed librockchip-mpp1; then
		if [[ "$AUTO" == "1" ]]; then warn "VPU（librockchip-mpp1）未安装，跳过"; return 0; fi
		bad "librockchip-mpp1 未安装（镜像不是 MEDIA_STACK 含 vpu 构建的？）"
		return 0
	fi

	sec "VPU — L1 内核与设备节点"
	if dmesg 2>/dev/null | grep -qiE 'mpp|rkvdec|rkvenc|vpu'; then
		echo "  dmesg: $(dmesg 2>/dev/null | grep -iE 'mpp|rkvdec|rkvenc|vpu' | tail -3 | tr '\n' '|')"
	else
		warn "dmesg 里没看到 mpp/rkvdec/rkvenc 相关行（驱动可能未加载或日志级别太低）"
	fi
	local derr
	derr="$(dmesg_errs 'mpp|rkvdec|rkvenc|vpu')"
	if [[ -n "$derr" ]]; then
		warn "dmesg 中 VPU 有 error/fail/timeout 行（可能含之前手动测试残留；dmesg -C 清空后重跑可排除）："
		echo "$derr" | tail -3 | sed 's/^/    /'
	else
		ok "dmesg 未见 VPU 报错（已过滤开机期良性 failed 行）"
	fi

	local devs=""
	local n
	for n in /dev/mpp_service /dev/rkvdec /dev/rkvenc /dev/rkvdec2 /dev/rkvenc2; do
		[[ -e "$n" ]] && devs="${devs} ${n}"
	done
	# 有些内核把节点命名为 vpu_service / hevc_service / avsd 等
	for n in /dev/vpu-service /dev/vpu_service /dev/hevc-service /dev/hevc_service /dev/avsd; do
		[[ -e "$n" ]] && devs="${devs} ${n}"
	done
	if [[ -n "$devs" ]]; then
		ok "VPU 设备节点:${devs}"
		# mpp_service 的权限：应 root:video 0660
		if [[ -e /dev/mpp_service ]]; then
			PERM="$(stat -c '%a %U:%G' /dev/mpp_service 2>/dev/null)"
			case "$PERM" in
				*root:video*) ok "/dev/mpp_service 权限 ${PERM}" ;;
				*) warn "/dev/mpp_service 权限 ${PERM}（期望 660 root:video；见 99-rockchip-media.rules）" ;;
			esac
		fi
	else
		bad "没有找到 VPU 设备节点（mpp_service/rkvdec/rkvenc）—— 内核 MPP 驱动未加载？"
	fi

	local c
	if c="$(grep -E '^CONFIG_ROCKCHIP_MPP_SERVICE=' /boot/config-$(uname -r) 2>/dev/null)" && [[ -n "$c" ]]; then
		ok "内核配置: ${c}"
	else
		warn "读不到 CONFIG_ROCKCHIP_MPP_SERVICE（/boot/config-$(uname -r) 不可读或未开）"
	fi

	sec "VPU — L2 用户态库与工具"
	local ver
	ver="$(dpkg-query -W -f='${Version}' librockchip-mpp1 2>/dev/null || true)"
	[[ -n "$ver" ]] && ok "librockchip-mpp1 已安装: ${ver}" || bad "librockchip-mpp1 未安装"

	local lib
	lib="$(ldconfig -p 2>/dev/null | awk '/librockchip_mpp\.so/{print $NF; exit}')"
	if [[ -n "$lib" ]]; then
		ok "ldconfig 命中: ${lib}"
		if ldd "$lib" 2>/dev/null | grep -q 'not found'; then
			bad "librockchip_mpp 依赖不完整：$(ldd "$lib" | grep 'not found' | tr '\n' ' ')"
		else
			ok "librockchip_mpp 依赖完整（ldd 无 not found）"
		fi
	else
		bad "ldconfig 找不到 librockchip_mpp.so"
	fi
	lib="$(ldconfig -p 2>/dev/null | awk '/librockchip_vpu\.so/{print $NF; exit}')"
	[[ -n "$lib" ]] && ok "ldconfig 命中: ${lib}" || warn "ldconfig 找不到 librockchip_vpu.so（librockchip-vpu0 未装？）"

	local t
	for t in mpp_info_test mpi_dec_test mpi_enc_test; do
		if [[ -x "/usr/bin/${t}" ]]; then
			ok "工具 /usr/bin/${t}"
		else
			bad "缺少 /usr/bin/${t}（rockchip-mpp-demos 未装？）"
		fi
	done

	local gstplug="/usr/lib/aarch64-linux-gnu/gstreamer-1.0/libgstrockchipmpp.so"
	if [[ -f "$gstplug" ]]; then
		ok "gst-rockchip 插件: ${gstplug}"
		if command -v gst-inspect-1.0 >/dev/null 2>&1; then
			if gst-inspect-1.0 rockchipmpp >/dev/null 2>&1; then
				ok "gst-inspect-1.0 rockchipmpp 可加载"
			else
				warn "gst-inspect-1.0 rockchipmpp 加载失败（Kali GStreamer 与 Debian 12 编译的插件可能 ABI 不兼容；mpi_*_test 仍可用）"
			fi
		else
			warn "没有 gst-inspect-1.0（gstreamer1.0-tools 未装？apt install gstreamer1.0-tools）"
		fi
	else
		warn "未装 gst-rockchip 插件（gstreamer1.0-rockchip1 未装？）—— 仅 mpp 库与 mpi_*_test 可用"
	fi

	if [[ "$RUN_TEST" != "1" ]]; then
		echo "  （--no-test：跳过 L3 实测）"
		return 0
	fi

	sec "VPU — L3 实测（硬编硬解）"
	# mpi_info_test 不需要参数，打印 MPP 版本与芯片能力；成功与否只看退出码
	if command -v mpp_info_test >/dev/null 2>&1; then
		local info_out info_rc
		info_out="$(mpp_info_test 2>&1)"; info_rc=$?
		if [[ $info_rc -eq 0 ]]; then
			ok "mpp_info_test 通过: $(echo "$info_out" | grep -iE 'mpp version|chip' | head -3 | tr '\n' ' ')"
		else
			warn "mpp_info_test 返回 ${info_rc}（输出: $(echo "$info_out" | tail -3 | tr '\n' ' ')）"
		fi
	else
		warn "没有 mpp_info_test，跳过"
	fi

	# 注意：gstreamer1.0-rockchip1 1.14-4（SDK 那份）只带 3 个 **解码** 元素
	# （mppvideodec / mppjpegdec / mppvpxalphadecodebin），没有 mpph264enc 之类的编码元素。
	# 所以编码用 MPP 自带 demo（mpi_enc_test），解码用 mpi_dec_test + gst 的 mppvideodec。
	export mpp_syslog_perror=1

	# 硬编：mpi_enc_test -t 7（H.264）1920x1080 × 30 帧 → 文件
	local h264=/tmp/vpu_test.h264
	rm -f "$h264"
	if ! command -v mpi_enc_test >/dev/null 2>&1; then
		warn "没有 mpi_enc_test（rockchip-mpp-demos 未装？），跳过 L3"
		return 0
	fi
	local enc_log enc_rc
	enc_log="$(mpi_enc_test -w 1920 -h 1080 -t 7 -n 30 -o "$h264" 2>&1)"; enc_rc=$?
	if [[ $enc_rc -eq 0 && -s "$h264" ]]; then
		ok "硬编 30 帧 1080p H.264 成功（$(stat -c %s "$h264") bytes）"
	else
		bad "mpi_enc_test 硬编失败（rc=${enc_rc}）: $(echo "$enc_log" | tail -3 | tr '\n' ' ')"
		return 0
	fi

	# 硬解：mpi_dec_test 解同一份码流
	if command -v mpi_dec_test >/dev/null 2>&1; then
		local dec_log dec_rc
		dec_log="$(mpi_dec_test -t 7 -i "$h264" -n 30 2>&1)"; dec_rc=$?
		if [[ $dec_rc -eq 0 ]]; then
			ok "mpi_dec_test 硬解 30 帧成功"
		else
			bad "mpi_dec_test 硬解失败（rc=${dec_rc}）: $(echo "$dec_log" | tail -3 | tr '\n' ' ')"
		fi
	else
		warn "没有 mpi_dec_test，跳过解码"
	fi

	# GStreamer 解码入口：mppvideodec 解到 fakesink（不需要显示器）
	if command -v gst-launch-1.0 >/dev/null 2>&1 && gst-inspect-1.0 mppvideodec >/dev/null 2>&1; then
		local glog grc
		glog="$(gst-launch-1.0 -q filesrc location="$h264" ! h264parse ! mppvideodec ! fakesink 2>&1)"; grc=$?
		if [[ $grc -eq 0 ]]; then
			ok "gst mppvideodec 硬解到 fakesink 成功"
		else
			warn "gst mppvideodec 失败（rc=${grc}）: $(echo "$glog" | tail -2 | tr '\n' ' ')"
		fi
	else
		warn "没有 gst-launch-1.0 或 mppvideodec，跳过 gst 解码入口"
	fi
	rm -f "$h264"
}

# ── NPU（librknnrt）─────────────────────────────────────────────────────────
check_npu() {
	if [[ ! -f /usr/lib/librknnrt.so ]]; then
		if [[ "$AUTO" == "1" ]]; then warn "NPU（librknnrt）未安装，跳过"; return 0; fi
		bad "librknnrt.so 未安装（镜像不是 MEDIA_STACK 含 npu 构建的？）"
		return 0
	fi

	sec "NPU — L1 内核与设备节点"
	if dmesg 2>/dev/null | grep -qiE 'rknpu'; then
		echo "  dmesg: $(dmesg 2>/dev/null | grep -iE 'rknpu' | tail -3 | tr '\n' '|')"
	else
		warn "dmesg 里没看到 rknpu 相关行（驱动可能未加载或日志级别太低）"
	fi
	local derr
	derr="$(dmesg_errs 'rknpu')"
	if [[ -n "$derr" ]]; then
		warn "dmesg 中 rknpu 有 error/fail/timeout 行（可能含之前手动测试残留；dmesg -C 清空后重跑可排除）："
		echo "$derr" | tail -3 | sed 's/^/    /'
	else
		ok "dmesg 未见 rknpu 报错（已过滤开机期良性 failed 行）"
	fi

	if [[ -r /sys/kernel/debug/rknpu/version ]]; then
		ok "NPU 驱动版本: $(cat /sys/kernel/debug/rknpu/version 2>/dev/null)"
	else
		warn "读不到 /sys/kernel/debug/rknpu/version（debugfs 未挂载？mount -t debugfs none /sys/kernel/debug）"
	fi
	if [[ -e /dev/rknpu ]]; then
		ok "/dev/rknpu 存在: $(ls -l /dev/rknpu | awk '{print $1,$3,$4}')"
	else
		warn "/dev/rknpu 不存在（有的内核版本不注册该节点；以 debugfs 与实测结果为准）"
	fi

	local c
	if c="$(grep -E '^CONFIG_ROCKCHIP_RKNPU=' /boot/config-$(uname -r) 2>/dev/null)" && [[ -n "$c" ]]; then
		ok "内核配置: ${c}"
	else
		warn "读不到 CONFIG_ROCKCHIP_RKNPU（/boot/config-$(uname -r) 不可读或未开）"
	fi

	sec "NPU — L2 用户态库与模型"
	local ver
	ver="$(strings /usr/lib/librknnrt.so 2>/dev/null | grep -m1 -iE 'librknnrt version' || true)"
	if [[ -n "$ver" ]]; then
		ok "librknnrt.so 版本: ${ver}"
	else
		ok "librknnrt.so 存在（版本串未识别）"
	fi
	if ldd /usr/lib/librknnrt.so 2>/dev/null | grep -q 'not found'; then
		bad "librknnrt.so 依赖不完整：$(ldd /usr/lib/librknnrt.so | grep 'not found' | tr '\n' ' ')"
	else
		ok "librknnrt.so 依赖完整（ldd 无 not found）"
	fi
	[[ -x /usr/bin/rknn_common_test ]] && ok "工具 /usr/bin/rknn_common_test" || bad "缺少 /usr/bin/rknn_common_test"

	# 按设备树 compatible 选模型目录（与 SDK 的 npu_stress_test.sh 一致）
	local compatible model=""
	compatible="$(tr -d '\0' < /proc/device-tree/compatible 2>/dev/null || true)"
	case "$compatible" in
		*rk3588*) model=RK3588 ;;
		*rk3576*) model=RK3576 ;;
		*rk3566*|*rk3568*) model=RK3566_RK3568 ;;
		*rk3562*) model=RK3562 ;;
	esac
	if [[ -z "$model" ]]; then
		warn "无法从 /proc/device-tree/compatible 判断 SoC（=${compatible}），跳过模型检查"
		return 0
	fi
	local rknn="/usr/share/model/${model}/mobilenet_v1.rknn"
	local jpg="/usr/share/model/dog_224x224.jpg"
	[[ -f "$rknn" ]] && ok "模型 ${rknn}" || bad "缺少模型 ${rknn}"
	[[ -f "$jpg" ]] && ok "测试图 ${jpg}" || bad "缺少测试图 ${jpg}"

	if [[ "$RUN_TEST" != "1" ]]; then
		echo "  （--no-test：跳过 L3 实测）"
		return 0
	fi

	sec "NPU — L3 实测（rknn_common_test）"
	if [[ ! -x /usr/bin/rknn_common_test || ! -f "$rknn" || ! -f "$jpg" ]]; then
		warn "缺少 rknn_common_test / 模型 / 测试图，跳过"
		return 0
	fi
	local out rc
	out="$(rknn_common_test "$rknn" "$jpg" 10 2>&1)"; rc=$?
	echo "$out" | tail -8 | sed 's/^/    /'
	if [[ $rc -eq 0 ]]; then
		ok "rknn_common_test 推理 10 次成功（模型 ${model}/mobilenet_v1.rknn）"
	else
		bad "rknn_common_test 失败（rc=${rc}）—— 看上面输出；常见原因：librknnrt 与内核 rknpu 驱动版本不匹配"
	fi
}

# ── 摄像头 3A（rkaiq + v4l2）──────────────────────────────────────────────
check_camera() {
	if ! pkg_installed camera-engine-rkaiq; then
		if [[ "$AUTO" == "1" ]]; then warn "摄像头 3A（camera-engine-rkaiq）未安装，跳过"; return 0; fi
		bad "camera-engine-rkaiq 未安装（镜像不是 MEDIA_STACK 含 camera 构建的？）"
		return 0
	fi

	sec "摄像头 — L1 内核与设备节点"
	if dmesg 2>/dev/null | grep -qiE 'imx415|rkisp|rkcif'; then
		echo "  dmesg: $(dmesg 2>/dev/null | grep -iE 'imx415|rkisp|rkcif' | tail -3 | tr '\n' '|')"
	else
		warn "dmesg 里没看到 imx415/rkisp/rkcif 行 —— 设备树 overlay 是否已启用？"
	fi
	local derr
	derr="$(dmesg_errs 'imx415|rkisp|rkcif')"
	if [[ -n "$derr" ]]; then
		warn "dmesg 中 camera 相关有 error/fail/timeout 行（可能含之前手动测试残留；dmesg -C 清空后重跑可排除）："
		echo "$derr" | tail -3 | sed 's/^/    /'
	else
		ok "dmesg 未见 camera 报错（已过滤开机期良性 failed 行）"
	fi

	local media_devs
	media_devs="$(ls -d /dev/media* 2>/dev/null | tr '\n' ' ' || true)"
	if [[ -n "$media_devs" ]]; then
		ok "media 设备: ${media_devs}"
	else
		bad "没有 /dev/media* —— ISP/CSI 设备不存在（uEnv 里的 imx415 dtoverlay 是否已启用？见 docs/media.md）"
	fi
	# ISP mainpath 节点（rkisp_mainpath）：rk356x 上是 /dev/video0；不写死编号，按 sysfs 的
	# v4l 名字找。按用户决定不使用 /dev/video-camera0 软链（88-rockchip-camera.rules 已去掉）。
	local MAINPATH=""
	local v
	for v in /sys/class/video4linux/video*; do
		[[ -e "$v" ]] || continue
		if [[ "$(cat "$v/name" 2>/dev/null)" == "rkisp_mainpath" ]]; then
			MAINPATH="/dev/$(basename "$v")"
			break
		fi
	done
	if [[ -n "$MAINPATH" ]]; then
		ok "ISP mainpath 节点: ${MAINPATH}（rkisp_mainpath）"
	else
		bad "找不到 rkisp_mainpath 节点 —— ISP/CSI 设备不存在（uEnv 里的 imx415 dtoverlay 是否已启用？见 docs/media.md）"
	fi
	if command -v media-ctl >/dev/null 2>&1 && [[ -e /dev/media0 ]]; then
		echo "  media0 拓扑（前 6 行）:"
		media-ctl -d /dev/media0 -p 2>&1 | head -6 | sed 's/^/    /'
	fi
	if c="$(grep -E '^CONFIG_VIDEO_ROCKCHIP_ISP=' /boot/config-$(uname -r) 2>/dev/null)" && [[ -n "$c" ]]; then
		ok "内核配置: ${c}"
	else
		warn "读不到 CONFIG_VIDEO_ROCKCHIP_ISP（/boot/config-$(uname -r) 不可读或未开）"
	fi

	sec "摄像头 — L2 用户态 3A 与工具"
	local ver
	ver="$(dpkg-query -W -f='${Version}' camera-engine-rkaiq 2>/dev/null || true)"
	[[ -n "$ver" ]] && ok "camera-engine-rkaiq 已安装: ${ver}" || bad "camera-engine-rkaiq 未安装"
	[[ -x /usr/bin/rkaiq_3A_server ]] && ok "守护进程 /usr/bin/rkaiq_3A_server" || bad "缺少 /usr/bin/rkaiq_3A_server"

	local svc_enabled svc_active
	svc_enabled="$(systemctl is-enabled rkaiq_3A.service 2>/dev/null || true)"
	svc_active="$(systemctl is-active rkaiq_3A.service 2>/dev/null || true)"
	[[ "$svc_enabled" == "enabled" ]] && ok "rkaiq_3A.service 已 enable" || warn "rkaiq_3A.service 未 enable（systemctl enable rkaiq_3A.service）"
	[[ "$svc_active" == "active" ]] && ok "rkaiq_3A.service 运行中" || warn "rkaiq_3A.service 当前 ${svc_active:-unknown}（如未启动：systemctl start rkaiq_3A.service）"

	local iqf
	iqf="$(ls /etc/iqfiles/imx415_*.json 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')"
	if [[ -n "$iqf" ]]; then
		ok "imx415 IQ 文件: ${iqf}"
	else
		warn "没有 /etc/iqfiles/imx415_*.json（imx415 模组无法配 3A）"
	fi
	echo "  全部 IQ 文件数: $(ls /etc/iqfiles/*.json 2>/dev/null | wc -l)"

	local lib
	lib="$(ldconfig -p 2>/dev/null | awk '/librkaiq\.so/{print $NF; exit}')"
	if [[ -n "$lib" ]]; then
		ok "ldconfig 命中: ${lib}"
		if ldd "$lib" 2>/dev/null | grep -q 'not found'; then
			bad "librkaiq 依赖不完整：$(ldd "$lib" | grep 'not found' | tr '\n' ' ')"
		else
			ok "librkaiq 依赖完整（ldd 无 not found）"
		fi
	else
		bad "ldconfig 找不到 librkaiq.so"
	fi
	local t
	for t in v4l2-ctl media-ctl; do
		[[ -x "/usr/bin/${t}" ]] && ok "工具 /usr/bin/${t}" || warn "缺少 /usr/bin/${t}（apt install v4l-utils）"
	done
	if [[ -x /usr/bin/guvcview ]]; then
		ok "摄像头 GUI /usr/bin/guvcview（$(dpkg-query -W -f='${Version}' guvcview 2>/dev/null || true)）"
	else
		warn "未装 guvcview（摄像头 GUI 不可用；apt install guvcview）"
	fi
	if [[ -x /usr/bin/dumpcam ]]; then
		ok "工具 /usr/bin/dumpcam（rk3576 rkaiq 附带）"
	fi

	if [[ "$RUN_TEST" != "1" ]]; then
		echo "  （--no-test：跳过 L3 实测）"
		return 0
	fi

	sec "摄像头 — L3 实测（抓帧）"
	if ! command -v v4l2-ctl >/dev/null 2>&1; then
		warn "没有 v4l2-ctl，跳过抓帧（apt install v4l-utils）"
		return 0
	fi

	# ISP mainpath 节点：L1 已在 sysfs 里找到（rk356x 上是 /dev/video0）；没找到再从 v4l2-ctl 列表兜底
	local vdev="$MAINPATH"
	if [[ -z "$vdev" ]]; then
		v4l2-ctl --list-devices > /tmp/.v4l2_list 2>/dev/null
		vdev="$(awk '/rkisp_mainpath/{getline; gsub(/^[ \t]+/,""); print; exit}' /tmp/.v4l2_list 2>/dev/null)"
	fi
	if [[ -z "$vdev" ]]; then
		bad "找不到 ISP mainpath 节点（sysfs 与 v4l2-ctl 列表里都没有 rkisp_mainpath）—— 硬件未识别或 overlay 未启用"
		echo "    v4l2-ctl --list-devices:"
		v4l2-ctl --list-devices 2>&1 | head -12 | sed 's/^/    /'
		return 0
	fi
	ok "用 ${vdev} 抓帧"

	# 抓 5 帧 640x480 NV12；期望大小 = 640*480*1.5*5 = 2304000 bytes
	local raw=/tmp/cam_test.nv12
	rm -f "$raw"
	local log rc
	log="$(v4l2-ctl -d "$vdev" --set-fmt-video=width=640,height=480,pixelformat=NV12 \
		--stream-mmap=3 --stream-count=5 --stream-poll --stream-to="$raw" 2>&1)"; rc=$?
	local sz=0
	[[ -f "$raw" ]] && sz="$(stat -c %s "$raw")"
	if [[ $rc -eq 0 && $sz -eq 2304000 ]]; then
		ok "v4l2 抓帧成功：640x480 NV12 × 5 帧 = ${sz} bytes"
	else
		warn "v4l2-ctl 抓帧未达预期（rc=${rc}, size=${sz}, 期望 2304000）: $(echo "$log" | tail -3 | tr '\n' ' ')"
		# 回退：gst v4l2src 跑 30 帧到 fakesink（不需要显示器）
		if command -v gst-launch-1.0 >/dev/null 2>&1; then
			export GST_V4L2_USE_LIBV4L2=1
			local glog grc
			glog="$(gst-launch-1.0 -q v4l2src device="$vdev" num-buffers=30 ! video/x-raw,format=NV12,width=640,height=480 ! fakesink 2>&1)"; grc=$?
			if [[ $grc -eq 0 ]]; then
				ok "gst v4l2src 抓 30 帧到 fakesink 成功"
			else
				bad "v4l2-ctl 与 gst 抓帧都失败 —— 检查 sensor probe（dmesg | grep imx415）、rkaiq_3A 服务、overlay 的 link 配置: $(echo "$glog" | tail -3 | tr '\n' ' ')"
			fi
		else
			bad "抓帧失败（且没有 gst-launch-1.0 可回退）"
		fi
	fi
	rm -f "$raw" /tmp/.v4l2_list
}

if [[ "$MODULE" == "all" ]]; then
	check_rga
	check_vpu
	check_npu
	check_camera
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
