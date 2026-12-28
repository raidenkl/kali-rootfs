# 常见问题

按出问题的阶段分类。先定位属于哪一段，再查对应表。

- [1. 环境与依赖](#1-环境与依赖)
- [2. 构建 rootfs（裸机 / Docker 公共）](#2-构建-rootfs裸机--docker-公共)
- [3. Docker 专属](#3-docker-专属)
- [4. 打包 update.img](#4-打包-updateimg)
- [5. 首次开机与运行](#5-首次开机与运行)

---

## 1. 环境与依赖

| 现象 | 原因 | 处理 |
|---|---|---|
| `apt-get install` 报 `python2` 找不到 | kali-rolling 已删除 `python2` 包 | 不要装它；按 [native-build.md](native-build.md#2-安装依赖) 的清单来 |
| `E: Unable to locate package qemu-user-static`，或装了却没有 `-static` 软链 | Debian #1124747（2026-01）删除了该包 | 装 `qemu-user qemu-user-binfmt`，并 `ln -sf /usr/bin/qemu-aarch64 /usr/bin/qemu-aarch64-static` |
| `Please run as root` | `build-rootfs.sh` 需要 root | `sudo bash scripts/build-rootfs.sh` |
| 磁盘告警 / `No space left on device` | 空间不足 | 至少留 20 GB（目录树 5~10 GB + img 5~8 GB + swap 2 GB） |

---

## 2. 构建 rootfs（裸机 / Docker 公共）

| 现象 | 原因 | 处理 |
|---|---|---|
| 脚本"秒退"，提示 `rootfs.img already exists, skipping build` | 断点续传：`build/rootfs.img` 存在时默认整套跳过 | 要更新：`INCREMENTAL=1`；要从零：`FORCE_REBUILD=1`（或 `rm -f build/rootfs.img`） |
| 改了 `overlay/` 但镜像没变 | 同上，或用了全量模式但被 img 短路 | 用 `INCREMENTAL=1`；确认产物时间戳 |
| 改了 `overlay-firmware/` 或 firmware 阶段命令却没生效 | 该阶段指纹只覆盖文件清单，不覆盖脚本正文 | `rm -f build/.build-state/stages/firmware.done build/.build-state/stages/firmware.fp` 后重跑 |
| `apt-get` 报 `403 Forbidden` / `No address associated with hostname` | Kali 官方源 `http.kali.org` 是 GeoIP 重定向，可能被分到屏蔽了 IP 段的镜像 | 换阿里云/中科大源。**注意 Kali 2026.2 起是 deb822**：要改 `/etc/apt/sources.list.d/kali.sources`，只写 `sources.list` 不生效 |
| `dpkg` 返回 100，日志有 `EUNATCH` / `Protocol driver not attached` | 宿主内核 < 5.10，Kali-rolling 的 systemd 260+ 不兼容 | 升级宿主内核到 ≥ 5.10（推荐 ≥ 5.14）；`SKIP_KERNEL_CHECK=1` 只能跳过预检，不能解决 |
| chroot 内 `Exec format error` | x86_64 宿主没有 binfmt / 没有 `qemu-aarch64-static` | 见 [native-build.md §2.2](native-build.md#22-x86_64-主机额外qemu--binfmt) |
| `mount: permission denied` / `mknod` 失败 | 缺少特权（Docker 场景） | 加 `--privileged`，或见 [docker/README §三](../build/docker/README.md) |
| 构建特别慢 | x86_64 上做 arm64 交叉构建（正常 90~180 分钟）；或 arm64 误用了 `PLATFORM=linux/amd64` | 确认平台参数；arm64 宿主不要强制 amd64 |
| `modprobe` 找不到任何模块 | `overlay/usr/local/linux-image.deb` 不是有效内核 deb，`/lib/modules` 为空 | 换正确的 deb（见 [firmware/README](../build/firmware/README.md)） |

---

## 3. Docker 专属

| 现象 | 原因 | 处理 |
|---|---|---|
| `ERROR: 宿主机未注册 qemu-aarch64 binfmt` | x86_64 宿主没注册 | `docker run --rm --privileged multiarch/qemu-user-static --reset -p yes` |
| `Exec format error`（容器内） | binfmt 注册没带 `F` 标志 | 用上面那条命令重注册（`-p yes` 就是加 `F`） |
| `docker: invalid reference format` / 挂载路径报错 | 在 Windows Git Bash 里跑了，`F:\` 被路径转换 | 改用 WSL2；或手动把 `$PWD` 写成 `//f/work/kali-rootfs` |
| `mkdir ... permission denied` / mount 失败 | 少了 `--privileged`（或对应 cap） | 加 `--privileged`；收紧方案见 [docker/README §三](../build/docker/README.md) |
| 容器内看不到 `/proc/sys/fs/binfmt_misc` | 它是伪文件系统，内容不跨 namespace 传播 | **正常**：执行不受影响，判定以宿主机为准 |
| `docker build` 卡在 apt / 403 | 基础镜像默认源是 `http.kali.org`（GeoIP） | 已固定阿里云；要换源用 `--build-arg APT_MIRROR=<具体镜像站>` |
| `docker build` 报 `SSL connection failed: ... tlsv1 unrecognized name`，随后 `E: Failed to fetch`、退出码 100 | 用的是 `http.kali.org` 这种 GeoIP 重定向源，apt 被 302 到证书/SNI 有问题的镜像站（2026-10-31 实测分到 `kali.darklab.sh`） | 固定到直接镜像：`--build-arg APT_MIRROR=https://mirrors.aliyun.com/kali`（workflow 与 Dockerfile 默认值都已是它）；Dockerfile 另配了 `Acquire::Retries=5` |
| 想跳过构建只重打包 img | `rootfs.img` 存在时 `build-rootfs.sh` 会短路 | 只跑 `cd build && bash mk-image.sh rootfs` |

Docker 方案的设计细节、`--privileged` 的逐项原因、与裸机流程的差异，见
[build/docker/README.md](../build/docker/README.md)。

---

## 4. 打包 update.img

| 现象 | 原因 | 处理 |
|---|---|---|
| `Error: build/firmware/MiniLoaderAll.bin not found`（或 uboot.img / boot.img） | 三件套没准备 | 见 [build/firmware/README.md](../build/firmware/README.md) |
| `Error: build/rootfs.img not found` | 还没打包 rootfs，或不在 `build/` 下执行 | 先生成 `build/rootfs.img`；命令要在 `build/` 目录里跑 |
| `unknown chip` | `chip` 参数写错 | 只能是 `rk356x` / `rk3576` / `rk3588` |
| `afptool: cannot execute binary file` | 在 arm64 主机上打包，而工具是 x86_64 静态二进制 | 换 x86_64 主机打包 |
| 打包出来烧录失败 / 校验错 | `chip` 与 `MiniLoaderAll.bin` 不匹配 | loader 必须是目标 SoC 的；`chip` 参数同步改对 |

---

## 5. 首次开机与运行

| 现象 | 原因 | 处理 |
|---|---|---|
| 第一次开机进桌面后又自动重启 | **设计行为**：扩容 p3 + 应用新 DTB 后 `--no-block reboot` | 不用处理，第二次启动正常 |
| 第二次开机卡在登录界面之前 | 内核 / modules / DTB 不同源，或某个 systemd 单元卡住 | 串口看 `[boot_init]` 与最后停在哪个单元；确认 `boot.img` 与 `linux-image.deb` 是**同一次内核编译** |
| HDMI 黑屏，串口一直刷 `dwhdmi-rockchip ... use tmds mode` | X 崩溃 → lightdm 反复重启（每次重启重新 modeset HDMI） | 先看 `/var/log/Xorg.0.log` 的 `(EE)`：<br>• 报 `GLSL compile failure` / `GL_EXT_blend_func_extended` → libmali 的全局库注入没摘干净，见 [packages/gpu/README.md](../packages/gpu/README.md)<br>• 报 `Cannot run in framebuffer mode` → 见下一行 |
| `lightdm` 起不来（`start-limit-hit`），Xorg 报 `Cannot run in framebuffer mode. Please specify busIDs` | rk3576/rk3588 的 **rknpu 也注册了一张 DRM 卡**（`/sys/devices/platform/27700000.npu/drm/cardN`）。Xorg 找不到 primary 平台设备时会退回第一张，modesetting 驱动不了 NPU 那张 → 退到 fbdev → fatal | 镜像已带 `etc/X11/xorg.conf.d/20-rockchip-display.conf` 把 modesetting 钉在 `display-subsystem` 上。旧镜像手工放进同一路径后 `systemctl restart lightdm`；自检：`grep "using /dev/dri" /var/log/Xorg.0.log` 应指向 `platform-display-subsystem-card` |
| 桌面能起但非常卡（`glamor initialization failed` / `Refusing to try glamor on llvmpipe`） | `GPU_STACK=libmali` 或 `none` 的镜像没有可用的硬件 GL：libmali 不提供 GLX 且缺 `GL_EXT_blend_func_extended`，Debian 的 xserver 又拒绝用 llvmpipe 跑 glamor | 这是预期行为。要桌面硬件加速用 `GPU_STACK=both`（panfork 负责 X11/glamor，libmali 负责 GLES/OpenCL/Vulkan） |
| 装了 panfork、重启 lightdm 后直接黑屏，Xorg 日志 `Caught signal 6 (Aborted)` | **panfork 的 pan_base UAPI 与内核 kbase DDK 不匹配**：`ioctl(KBASE_IOCTL_MEM_JIT_INIT): Cannot allocate memory` → 驱动 `double free` → abort。Bifrost/JM（rk3576 G52）上实测必现；rk3588 的 CSF/Valhall 路径不受影响 | `sudo bash panfork-verify.sh --rollback` 后 `systemctl restart lightdm`。**回滚必须显式给版本号**（PPA 带 epoch，apt 认为 panfork 版"更新"，`--allow-downgrades` 也会静默跳过）。G52 上就别折腾 panfork 了，GPU 走 libmali 的 GLES/EGL |
| 桌面里跑 `LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu/mali glmark2-es2` 帧数只有个位数~几十，`dmesg` 刷 `GPU Fault ... GPU_SHAREABILITY_FAULT`（可能伴随 `KCPU fence signal timeout` / `CS_FATAL ... INVALID_INSTRUCTION`） | 该命令把 libmali 的 GLES 强行用于 **X11 窗口呈现**。GPU_STACK=both 镜像的 Xorg 跑 panfork/glamor，libmali（g24p0 blob + 内核 DDK g25p0）的 X11 窗口 surface 与之配合不稳定，会间歇触发 GPU 故障、帧数暴跌；GPU/内核本身正常（panfork 桌面 GL 约 1400~1500 FPS，libmali 离屏约 3300 FPS 且 0 故障） | 不要这样测。桌面 GL：直接 `glmark2-es2`（不带 LD_LIBRARY_PATH，走 panfork）；测 libmali 的 GLES：`DISPLAY=:0 XAUTHORITY=/home/<user>/.Xauthority LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu/mali glmark2-es2 --off-screen`；无 X 的 GBM 直出：停 lightdm 后跑 `kmscube`。详见 [packages/gpu/README.md](../packages/gpu/README.md) |
| `dmesg` / `journalctl -k` 被 `Ctx <pid>_0 ... CS_FAULT.EXCEPTION_TYPE: 0x4b (CS_INHERIT_FAULT)` 持续刷屏（每秒几条，journal 很快涨到几十 MB） | Xorg 的 panfork/glamor 上下文先发生过一次 GPU 故障（实测在两个 glmark2 窗口重叠/多 GPU 客户端并发渲染后首次出现），之后该上下文的每次提交都继承故障状态被 kbase 打印；桌面仍可正常使用 | `sudo reboot` 即恢复（干净启动 0 故障）。属 panfork(mesa 23) 与 kbase g25p0 的兼容性问题，与硬件无关；出现时先重启，不要反复用窗口模式压测 libmali |
| 没有 WiFi / 蓝牙 | `/usr/lib/firmware` 被多嵌了一层（`firmware/firmware/aic8800/...`） | 检查镜像里有没有 `/usr/lib/firmware/firmware`；旧版本构建问题，重建即可 |
| 根分区没扩到整块盘（`df -h /` 只有镜像的 6 G 左右，SD 卡启动时尤其明显） | 旧版脚本把根分区写死成 `/dev/mmcblk0p3`、磁盘写死成 `/dev/mmcblk0`：从 SD 卡启动时根其实是 `/dev/mmcblk1p3`（`mmcblk0` 是板载 eMMC），于是拿 eMMC 的数字做判断、甚至去扩 eMMC，正在用的 SD 卡永远不扩 | 当前脚本已按 `findmnt -no SOURCE /` + `lsblk` 推出真实的磁盘与分区号。旧镜像临时补救：`sudo rm -f /boot/boot_dilatation_init && sudo reboot`，或直接 `sudo resize2fs $(findmnt -no SOURCE /)`（分区本身已占满整盘时这一条就够） |
| 登录后没有网络 | NetworkManager 未托管 / 未配置 | `nmcli device status`；`nmtui` 配置 |
| `MEDIA_STACK=rga` 构建报 `[media][FATAL] librga2 未安装或版本异常` | 包没装进去（apt 解依赖失败 / packages/media/<SOC>/rga/ 缺 deb） | 看上方 `[media]` 输出与 apt 报错；确认 `packages/media/rk3588/rga/` 有两个 deb、`SOURCES` 里没被换掉；改过构建脚本该段后记得 `rm -f build/.build-state/stages/media.{done,fp}` |
| 板上 `check-media.sh` 报 `/dev/rga` 不存在或权限不对 | 内核未加载 rga 驱动，或 udev 规则没生效 | 看 `dmesg | grep -i rga` 与 `/boot/config-$(uname -r)` 里 `CONFIG_ROCKCHIP_MULTI_RGA`；权限期望 `660 root:video`（`overlay/etc/udev/rules.d/99-rockchip-media.rules`），可在板子上 `udevadm control --reload-rules && udevadm trigger` 后复查 |

| `MEDIA_STACK` 含 `vpu`/`npu`/`camera` 构建报「packages/media/<SOC>/<module>/ 下没有 deb/tar」 | 对应 SoC/模块的包没放进 `packages/media/<SOC>/<module>/`（rk3588 / rk3576 / rk356x 四模块均已入库，rk3576 待板上验收） | 按目标 `SOC` 放入对应包目录（见 packages/media/README.md 与 docs/media.md） |
| 构建期 `[media][WARN] gst-inspect-1.0 rockchipmpp 加载失败或 gstreamer1.0-tools 缺失` | 镜像里是 Kali GStreamer 1.28，`gstreamer1.0-rockchip1` 是 Debian 12（1.22 时代）编译的，可能 ABI 不兼容 | 不影响 `mpi_dec_test`/`mpi_enc_test`/`librockchip_mpp.so`；要用 `gst-launch` 走 mpph264enc 需在 Kali 上重编插件 |
| 板上摄像头：没有 `/dev/media*`、`/dev/video0` 不是 `rkisp_mainpath`，`dmesg` 无 imx415 | uEnv 里的 imx415 设备树 overlay 未启用（默认全是注释，镜像不会改 uEnv） | 按 [docs/media.md](media.md) 「手工启用设备树 overlay」取消注释 `rk356x-lubancat-csi0-imx415-3840x2160-15fps-overlay.dtbo` 后重启，确认 `dmesg \| grep imx415` |
| 板上 `check-media.sh --module npu` 的 `rknn_common_test` 失败 | `librknnrt` 2.3.0 与内核 rknpu 驱动版本不匹配 | 先看 `cat /sys/kernel/debug/rknpu/version`，按版本换 librknnrt 或内核 |
| 板上 `rga_check` 段错误（rc=139），dmesg 出现 `rga: ID[n]: job hardware has timeout ... reset core` | rk3566 上 librga 2.2.0 的 `imresize()`/`imresize_t()` 坏的：1080p 缩放硬件 timeout 后进程 segfault，小尺寸返回成功但只写部分输出 | 改用 `improcess(src, dst, pat, sr, dr, prect, 0)`（`rga_check.c` 已改）；自己写 RGA 代码也避开 `imresize` |
| `gst-launch ... ! mpph264enc` 报 `no element "mpph264enc"` | `gstreamer1.0-rockchip1` 1.14-4 只有解码元素（`mppvideodec`/`mppjpegdec`/`mppvpxalphadecodebin`），没有编码元素 | 硬编用 `mpi_enc_test -w 1920 -h 1080 -t 7 -n 30 -o out.h264`；硬解用 `mpi_dec_test -t 7 -i out.h264 -n 30` 或 `gst-launch ... ! h264parse ! mppvideodec ! fakesink` |
| `check-media.sh` 把一堆 `Looking up *-supply ... failed` / `Get hdr mode failed` / `write reg array error` 当 FAIL | 开机期良性提示（regulator 固定供电、sensor 可选属性、imx415 首次 s_stream 写表重试自愈） | 新版 `check-media.sh` 用 `dmesg_errs()` 过滤，且 dmesg 可疑行只作 WARN；历史手动测试残留可 `dmesg -C` 后重跑 |
串口是排查首启问题最有效的手段：`1500000 8N1`，控制台 `ttyFIQ0`。
