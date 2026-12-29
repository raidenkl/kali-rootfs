# Kali rootfs 多媒体能力适配计划书

- 版本：草案 v2（2026-12-26；补充 SDK 物料盘点与三颗 SoC defconfig 结论）
- 适用仓库：`kali-rootfs`（LubanCat 系列）
- 目标范围：rk3588（首选）、rk3576、rk356x（rk3566 / rk3568）
- 覆盖模块：RGA（2D 加速）、VPU（视频编解码）、NPU（RKNN 推理）、摄像头 3A（CIF + ISP + AIQ）
- 现有基础：GPU（Mali 用户态 / kbase）已完成适配
- 本次新增一手资料：
  - SDK 包目录：`/home/dev/LubanCat_SDK/debian12/packages/arm64/`
  - 三颗 SoC 内核配置：`/home/dev/LubanCat_SDK/kernel-6.1/arch/arm64/configs/lubancat_linux_{rk356x,rk3576,rk3588}_defconfig`
  - SDK 参考实现：`debian12/mk-bookworm-rootfs.sh`、`debian12/overlay/`、`debian12/overlay-debug/rockchip-test/`、`debian12/packages-patches/`

---

## 实施进度

| 日期 | 内容 |
|---|---|
| 2026-12-26 | **阶段 0 + 阶段 1（RGA）落地**：新增 `config/media-stack.conf`、`scripts/build-rootfs.sh` 阶段 2.6、`packages/media/{rk3588,rk356x}/rga/`（SDK 的 `librga2`/`librga-dev` 2.2.0-1，sha256 见各目录 README）、`overlay/etc/udev/rules.d/99-rockchip-media.rules`、`scripts/check-media.sh` + `scripts/media-tests/rga_check.c`、`docs/media.md`；移除 `packages/arm64` 里旧多媒体 deb（rkaiq 5.0x4.1、rkisp 2.2.0、librga、mpp/demos、build-ffmpeg.sh）。构建机（rk356x）增量构建通过：`[media][OK] librga2 = 2.2.0-1` / `ldconfig 可见 librga.so.2` / `ldd 无 not found`，chroot 内 `gcc -lrga` 编译 `rga_check.c` 成功。**待办**：rk356x 板上跑 `check-media.sh --module rga`；rk3588 需要其 boot 三件套 + linux-image.deb 后才能构建验证；rk3576 的 rga 包在阶段 5 补。 |
| 2026-12-26 | **阶段 2–4（VPU / NPU / 摄像头 3A）在 rk356x 落地**：`packages/media/rk356x/` 新增 `vpu/`（SDK mpp 1.5.0 四个 deb + gstreamer1.0-rockchip1 1.14-4）、`npu/`（rknpu2.tar 原样入库，阶段 2.6 解包到 `/`）、`camera/`（camera_engine_rkaiq_rk3568 6.9.0，36 个 IQ 文件，imx415 一份 `imx415_CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU.json`）；阶段 2.6 支持 deb/tar、camera 装 v4l-utils+psmisc、vpu 装 gstreamer1.0-tools、enable rkaiq_3A.service，并新增 vpu/npu/camera 自证；overlay 补 `99-rockchip-media.rules` 扩展（VPU/dma-heap）、`profile.d/gst.sh`（原计划的 `88-rockchip-camera.rules` 后按用户决定移除）；`check-media.sh` 扩到 rga/vpu/npu/camera 四模块。uEnv 里 imx415 overlay 按用户决定**不自动改**，文档给出手工步骤（LubanCat-1 CSI0 取消注释 `rk356x-lubancat-csi0-imx415-3840x2160-15fps-overlay.dtbo`）。rk356x 全量重建并由 `MEDIA_STACK=all` 出 update.img。 |
| 2026-12-26 | **板上实测修正（LubanCat-1 / rk3566）**：`rga_check.c` 缩放改用 `improcess`（librga 2.2.0 的 `imresize` 在 rk3566 上 1080p 会硬件 timeout + segfault）；`check-media.sh` 的 VPU L3 改为 `mpi_enc_test`/`mpi_dec_test`/gst `mppvideodec`（gst-rockchip 1.14-4 只有解码元素，无 `mpph264enc`），dmesg 判定加 `dmesg_errs()` 白名单且只作 WARN；按用户决定**不使用 88-rockchip-camera.rules（/dev/video-camera0 软链）**，改用 `/dev/video0`（rkisp_mainpath）。板卡实跑 `check-media.sh`：OK=51 WARN=1 FAIL=0。 |
| 2026-12-26 | **camera 模块预装摄像头 GUI**：SDK 的 `cheese 43.0-1` 依赖的 clutter 栈（libclutter-gtk/clutter-gst/gnome-desktop-3-20/gnome-video-effects/gstreamer1.0-clutter）已被 Kali rolling 移除、源里也没有 cheese → 按用户决定改用 Kali 源的 `guvcview 2.2.2`（随 `MEDIA_STACK` 的 camera 模块装；阶段 2.6 apt install + 自证 WARN 级、`check-media.sh` L2 检查）。同时去掉 88 udev 规则，摄像头设备直接用 `/dev/video0`（rkisp_mainpath）。增量构建 + 重打 rootfs.img/update.img。 |
| 2026-12-28 | **阶段 5（rk3576）包与文档入库**：`packages/media/rk3576/{rga,vpu,npu,camera}/`（rga/vpu 与 rk3588 同一份 arm64 包；npu 只放 README、复用 `rk356x/npu/rknpu2.tar`，模型取 `RK3576/mobilenet_v1.rknn`；camera 为 `camera_engine_rkaiq_rk3576` 6.9.0，12 个 IQ、imx415 为 `imx415_CMK-OT2022-PX1_IR0147-50IRC-8M-F20.json`，多一个 `dumpcam`）；新增 [media-rk3576.md](media-rk3576.md) 差异记录；`check-media.sh` 增 `dumpcam` 提示。物料用 SDK 12-28 编的 `6.1.99-rk3576-23`（boot 三件套 + linux-image）；验证板 LubanCat-3（实际用 cam1，imx415）。2026-12-29 上板 `check-media.sh` 通过（OK=52 WARN=1 FAIL=0，唯一 WARN 为无 `/dev/rknpu` 节点）：RGA/VPU/NPU/摄像头全部通过，AV1 经 gst `mppvideodec` 可解、4K H.264/H.265 编解码通过、NPU 约 217~222 FPS，详见 [media-rk3576.md](media-rk3576.md)。 |
| 2026-12-28 | **rk3588 阶段 2–4 落地**：`packages/media/rk3588/` 补 `vpu/`（与 rk356x 同一份 mpp 1.5.0 + gstreamer1.0-rockchip1）、`camera/`（`camera_engine_rkaiq_rk3588_arm64.deb` 6.9.0，14 个 IQ，imx415 为 `imx415_CMK-OT2022-PX1_IR0147-50IRC-8M-F20.json`）、`npu/` 只放 README（`rknpu2.tar` 按用户决定复用 `rk356x/npu`，`build-rootfs.sh` 阶段 2.6 加 `media_src()` 回退，省 32MB）。验证板 LubanCat-5 / cam0，`MEDIA_STACK=all` + `GPU_STACK=both` 全量重建 rk3588 镜像；uEnv 的 cam0 imx415 overlay 仍手工取消注释（`#dtoverlay=/dtb/overlay/rk3588-lubancat-5-cam0-imx415-3840x2160-30fps-overlay.dtbo`），文档已补步骤。 |

---

## 0. 本次核对得到的三个结论

1. **内核侧不用重编（就 defconfig 而言）**：三份 defconfig 里 RKNpu、MPP（含解码/编码/AV1）、RGA、ISP、CIF、ISPP、dma-heap、IOMMU 全部为 `=y`，6 个 sensor 驱动也是 `=y`。阶段 0 只需拿实机 `/boot/config-6.1.99-<SOC>` 对一次即可闭环。
2. **SDK 已备齐用户态核心包**：MPP 1.5.0、RGA 2.2.0、按 SoC 区分的 rkaiq 6.9.0（rk3588 / rk3576 / rk3568）、librknnrt 2.3.0 + 测试程序与模型、gstreamer-rockchip 插件 1.14、v4l-utils 1.22.1。仓库 `packages/arm64/` 里只有其中一小部分，而且是旧版（rkaiq 5.0x4.1、rkisp 2.2.0）。
3. **真正的工作量在「移植到 Kali」而不是「找包」**：SDK 那批是 Debian 12（bookworm）配套，配了 gstreamer 1.22.9、xserver 21.1.7、libdrm 2.4.114 及一批补丁；Kali 是 rolling，版本更高。哪些能直装、哪些要重编/改补丁，是前三阶段的主要工作量。

---

## 1. 目标与边界

目标：在 rk3588 上把 NPU、VPU、RGA、摄像头 3A 四条链路做到「镜像里带、开机可用、可自检、可复现构建」，再把同一套方法按模块顺序复制到 rk3576 和 rk356x。

每颗 SoC、每个模块的完成标准一致：有构建开关宏、有按 SoC 分目录的包与来源记录、有构建期校验、有分层自检脚本、有板上验收记录和文档。

不在本期范围：GPU（已完成）；ISP 画质调优（IQ tuning，依赖厂商 IQ 文件与 FAE 工具）；主线内核迁移；Android 侧；AI 模型训练；桌面/音频/蓝牙/无线（SDK 那批 blueman、pipewire、wayland、weston、rkwifibt 不属本计划）。

约束：内核使用现有 `6.1.99-<SOC>` vendor 内核；如阶段 0 实测发现运行内核与 defconfig 不一致缺项，按仓库既有规矩单独处理（`boot.img` 与 `linux-image.deb` 同一次编译，见 `docs/native-build.md` §5）。

---

## 2. 现状

### 2.1 仓库已有资产

| 资产 | 位置 | 现状 |
|---|---|---|
| GPU 适配范式 | `config/gpu-stack.conf`、`scripts/build-rootfs.sh` 阶段 2.5、`packages/gpu/<SOC>/`、`scripts/check-gpu.sh`、`panfork-verify.sh`、`libmali-verify.sh`、`overlay/etc/X11/xorg.conf.d/20-rockchip-display.conf` | 完整可用：宏开关、阶段指纹、构建期 FATAL/WARN 自证、分层自检 |
| 旧多媒体 deb | `packages/arm64/`（10 个 deb，5.8 MB） | rk3588 时期产物：librga2 2.2.0、librockchip-mpp1/vpu0 1.5.0、mpp-demos、`camera_engine_rkaiq_rk3588` 5.0x4.1、`camera_engine_rkisp` 2.2.0、rktoolkit、fire_config_special、build-ffmpeg.sh |
| 安装方式 | `scripts/build-rootfs.sh` 阶段 4（617–626 行） | 对所有 SoC 无条件 `dpkg -i /tmp/*.deb \|\| true`，无 SoC 过滤、无依赖求解 |
| 摄像头 overlay | `config/uEnv/lubancat-{4,4io,5,5-v2,5io}.uEnv` | 全部注释；5 个 sensor：imx415、ov8858、gc08a8、gc2053、gc4653；只有 rk3588 这 5 块板 |
| 旧 PPA 痕迹 | `overlay/etc/apt/preferences.d/rockchip-multimedia-ppa` | 多媒体包 pin 1（等同禁用），对应 `build-rootfs.sh` 的 add-apt-repository 已注释 |

### 2.2 SDK 物料盘点：哪些需要、哪些不需要

> 结论依据：SDK 的 `mk-bookworm-rootfs.sh` 实际安装清单 + `overlay/etc/init.d/rockchip.sh` + 逐个包内容核对。
> 所有 `*-dbgsym` 调试符号包一律不要。

#### A. 需要（按模块）

| 模块 | SDK 目录 / 包 | 版本 | 内容 | 说明 |
|---|---|---|---|---|
| **RGA** | `rga2/librga2_2.2.0-1`、`librga-dev_2.2.0-1` | 2.2.0 | `librga.so.2.1.0` | SDK 安装的是 `rga2/`（2.2.0）；仓库现有一份也同为 2.2.0。dev 可按需 |
| **VPU** | `mpp/librockchip-mpp1`、`librockchip-vpu0`、`librockchip-mpp-dev`、`rockchip-mpp-demos` | 1.5.0-1 | `librockchip_mpp.so.0`、`librockchip_vpu.so.0`、`mpi_dec_test`/`mpi_enc_test`/`mpp_info_test` 等 8 个 | 三颗 SoC 共用这一版（SDK 对三颗 SoC 都是 `/packages/mpp/*`） |
| **VPU 接入** | `gst-rkmpp/gstreamer1.0-rockchip1_1.14-4` | 1.14-4 | `libgstrockchipmpp.so`（mpp 编解码）、`libgstrkximage.so`（X11 显示）、`libgstkmssrc.so` | 依赖 `librga2`、`librockchip-mpp1`、`libdrm2`、`libx11`；**要注意它与 Kali 自带 GStreamer 版本的匹配**（见 §2.4） |
| **NPU** | `rknpu2/rknpu2.tar` | librknnrt 2.3.0 / rknn_server 2.3.0 | `usr/lib/librknnrt.so`、`usr/bin/rknn_common_test`、`rknn_server`、`start_rknn.sh`、`restart_rknn.sh`、`usr/share/model/{RK3588,RK3576,RK3566_RK3568,RK3562}/mobilenet_v1.rknn`、`dog/cat_224x224.jpg` | **不是 deb**；SDK 首次启动时 `tar xf /rknpu2.tar -C /`。模型与测试图按 SoC 分目录 |
| **摄像头 3A** | `rkaiq/camera_engine_rkaiq_rk3588_arm64.deb` | 6.9.0 | `librkaiq.so`、`librkrawstream.so`、`libIspFec.so`、`rkaiq_3A_server`、`rkaiq_tool_server`、`/etc/iqfiles/*.json`（14 个）、`/etc/init.d/rkaiq_3A.sh`、`rkaiq_3A.service`（sysinit.target.wants 已 enable） | rk3588 首选 |
| | `rkaiq/camera_engine_rkaiq_rk3576_arm64.deb` | 6.9.0 | 同上 + `dumpcam`；iqfile 12 个 | rk3576 用 |
| | `rkaiq/camera_engine_rkaiq_rk3568_arm64.deb` | 6.9.0 | 同上；iqfile 37 个 | **rk356x（rk3566/rk3568）用**，不是 rk3562 |
| **V4L2 工具** | `libv4l/v4l-utils`、`libv4l-0`、`libv4lconvert0`、`libv4l2rds0` | 1.22.1-5 | `v4l2-ctl`、`media-ctl` | 来自 Debian 12 且带 SDK 补丁（dmabuf 支持）；Kali 自带的可能版本更新，先确认 `media-ctl` 是否已装 |

#### B. 可选 / 参考（先不动，或后续按需）

| 项 | SDK 位置 | 是否采纳入计划 | 原因 |
|---|---|---|---|
| `libv4l/libv4l-rkmpp_1.7.0-1` | libv4l | 可选 | 给 chromium 之类浏览器做 V4L2 硬解；需要配 `rockchip.sh` 里 `echo dec/enc > /dev/video-dec0|enc0` 的假节点，不是基础 4 模块必需 |
| `cheese/` | cheese/（43.0-1 + 补丁） | 可选 | 相机 GUI，补丁把默认编码改 mppvp8enc/H.264；3A 验收可只靠 v4l2-ctl/gst/rkaiq，不依赖它 |
| `chromium/` | chromium/（126-x11） | 可选 | 浏览器硬解验证；出问题也只在浏览器，不影响核心验收 |
| `glmark2/` | glmark2/ | 否 | GPU 验证已有自己的方式 |
| `gstreamer/`、`gst-plugins-{base1.0,good1.0,bad1.0,ugly1.0}/` | 各目录 | **只做参考，不直装** | Kali 自带 GStreamer 更新，覆盖装 Debian 12 版有降级/依赖风险；但有价值的是 `debian12/packages-patches/gstreamer1/` 里那批补丁（v4l2src 默认设备、v4l2 dmabuf 共享、xvimagesink dmabuf、videoconvert 走 RGA 等） |
| `libdrm/`、`xserver/`、`libdrm-cursor/` | 各目录 | 否（参考） | 都是 Debian 12 配套的 rockchip 补丁版；Kali 的 Xorg/libdrm 已在 GPU 阶段验证可用，不替换。补丁只作查阅 |
| `wayland/`、`weston/`、`pipewire/`、`wireplumber/` | 各目录 | 否 | 桌面/Wayland/音频，不属本计划 |
| `openbox/`、`pcmanfm/`、`blueman/`、`rkwifibt/`、`rktoolkit/` | 各目录 | 否 | 桌面环境、蓝牙、Wi-Fi/BT 固件、厂商工具，与 4 模块无关（`rktoolkit` 里的 `modetest`/`multivideoplayer` 仅作备用排查工具） |
| `libmali/` 里其它变体 | `g31`、`midgard-t86x`、`utgard-450`、`bifrost-g52-g13p0` | 否 | GPU 已适配：仓库用 `valhall-g610-g24p0`（rk3588）与 `bifrost-g52-g24p0`（rk3576/rk356x）。注意 SDK `mk-bookworm-rootfs.sh` 对 rk3576 写的是 `g13p0`，而 `rockchip.sh` 与我们的仓库用 `g24p0`——以我们板上已验过 60fps 的 g24p0 为准，但记下这条分歧（见 §8） |

#### C. 明确不需要

| 项 | 原因 |
|---|---|
| `rga/`（2.1.0） | 旧版；SDK 自己装 `rga2/`（2.2.0） |
| `rkisp/camera_engine_rkisp_v2.3.0` | SDK 仅给 rk3399/rk3528/rk3128 这类老 SoC；我们的三颗统一用 `rkaiq`（6.9.0） |
| `rkaiq/camera_engine_rkaiq_rk3562` | 目标 SoC 不含 rk3562 |
| 所有 `*-dbgsym` | 调试符号 |
| `fire_config_special`（仓库里的） | 厂商 usbdevice/配网，非多媒体 |

### 2.3 SDK 侧与多媒体有关的系统集成（要一并参考的，不只是包）

| SDK 位置 | 做了什么 | 对我们的含义 |
|---|---|---|
| ~~`overlay/etc/udev/rules.d/88-rockchip-camera.rules`~~ | 计划里的 `/dev/video-camera0` 软链；**实际按用户决定不使用（已移除）** | rk356x 上 `rkisp_mainpath` 固定是 `/dev/video0`，脚本与文档直接用它 |
| `overlay/etc/udev/rules.d/99-rockchip-permissions.rules` | `/dev/{rga,mpp_service,rkvdec,rkvenc,cma,system,...}` 归 `root:video 0660` | Kali 里 `cat` 在 video 组即可用；比 0666 的 GPU 更严格 |
| `overlay/etc/profile.d/gst.sh` | `GST_V4L2SRC_DEFAULT_DEVICE=/dev/video0`、`GST_V4L2_USE_LIBV4L2=1`、`AUTOVIDEOSINK_PREFERRED=xvimagesink` 等 | GStreamer 走哪个 sink/设备由这些 env 决定；Kali 接入时要照搬（或写进账号 profile） |
| `overlay/etc/init.d/rockchip.sh` | 首次启动按 SoC 解压 `rknpu2.tar`；`echo dec/enc > /dev/video-dec0|enc0`；`chown root:video /dev/video-*`；给 `gst-launch-1.0` 加 `CAP_SYS_ADMIN` | 说明 rknpu2 是按 SoC 一次性解包、gst 需要能力位、V4L2 节点权限要统一处理 |
| `mk-bookworm-rootfs.sh` | `apt-get install -fy --allow-downgrades` 安装 + `apt-mark hold`；按 SoC 选 `libmali` 与 `rkaiq_<soc>`；`rknpu2` 移到根 | 官方也是用 `apt` 装本地 deb 解依赖；我们的阶段 2.6 应照此而非 `dpkg -i \|\| true` |
| `overlay-debug/rockchip-test/{camera,video,npu2}` | 现成的验证方法：`camera_rkisp_test.sh` 用 `gst-launch v4l2src device=/dev/video-camera0 ! NV12 ! xvimagesink`；`npu_stress_test.sh` 用 `rknn_common_test /usr/share/model/<SoC>/mobilenet_v1.rknn dog_224x224.jpg 10`；video 用 `gst-launch uridecodebin uri=... ! rkximagesink/xvimagesink` | 直接作为我们 `check-media.sh` 各层验收命令的参考，并复用其模型/图片素材（`rknpu2.tar` 已带） |
| `packages-patches/gstreamer1/` | 23 个补丁（v4l2src 默认设备、RGA videoconvert、dmabuf 共享、xvimagesink dmabuf 等） | 纯 Kali 官方 GStreamer 可能没有这些能力；要么挑必要的回移，要么改用 ffmpeg-rockchip 路线（§8 决策） |
| `packages-patches/{mpv,cheese,v4l-utils}` | mpv 的 dmabuf vo_xv、cheese 强制 mpp 编码、v4l-utils 的 dmabuf memory 支持 | 说明「纯靠 apt 版 Debian 软件不够，要带补丁」是厂商常态；Kali 上要逐项决定是否跟 |

### 2.4 现有物料的问题（相对 SDK 核对后更新）

1. **仓库只有一小撮旧包**：仅 rk3588 的 rkaiq 5.0x4.1（旧）、rkisp 2.2.0（SDK 现在已不给这三颗 SoC 用了）、mpp 1.5.0、librga2 2.2.0；**缺 rkaiq rk3576/rk3568、缺 NPU 全套、缺 gst-rockchip、缺 v4l、缺测试模型**。
2. **装包方式不对**：阶段 4 无 SoC 过滤（rk3588 的 rkaiq 会装进 rk3576/rk356x 镜像）、无依赖求解（用 `dpkg -i || true`，缺库也静默通过，而这些 deb 的 `Depends` 往往只写 `systemd`）。
3. **版本/来源未登记**：仓库 `packages/arm64` 无 README、无 sha256、无上游来源；SDK 的包虽在服务器上有版本目录，但缺少与我们仓库的对应说明。
4. **Debian 12 二进制 vs Kali rolling**：SDK 的 gstreamer 1.22.9 / xserver 21.1.7 / libdrm 2.4.114 带补丁、与 Kali 自带版本不同；直接装 SDK 的 deb 可能降级或冲突，而 rkaiq/mpp/rga/librknnrt 这类**独立顶层库**（仅依赖 libc/libstdc++/libdrm/libx11）可先直装试用。
5. **旧 PPA 路线已死**（pin 1 + 源已注释），但文件仍在，容易误导。
6. **NPU 和 rkaiq 是「tar / deb 混合」**：rknpu2 不是 deb（解包方式需适配成可追踪的包），rkaiq 自启靠 deb 里的 systemd 单元 + 旧的 `/etc/init.d/rkaiq_3A.sh`。

---

## 3. 技术架构与模块依赖（含实测组件）

### 3.1 分层（已对应到 SDK 包）

```
应用/框架   gst-launch-1.0（gst-rockchip 插件）/ ffmpeg / rknn_common_test / rkaiq_3A_server
工具        mpi_dec_test、mpi_enc_test、mpp_info_test、v4l2-ctl、media-ctl、dumpcam（rk3576）
用户态库    librga2 2.2.0
            librockchip_mpp1+vpu0 1.5.0 + gstreamer1.0-rockchip1 1.14
            librknnrt 2.3.0 + rknn_common_test
            rkaiq 6.9.0（每 SoC 一份）+ /etc/iqfiles/*.json
内核接口    /dev/rga  /dev/mpp_service  /dev/dri/renderD*（rknpu）  /dev/video*/media*（cif+isp+sensor）
内核       rga3/rga2 | mpp_service+rkvdec/rkvenc+vdpu/vepu | rknpu | rkcif + rkisp + sensor 驱动
硬件        RGA       | VPU                      | NPU     | MIPI CSI + ISP
```

### 3.2 依赖关系与顺序

| 模块 | 依赖什么 | 被谁依赖 | SDK 对应 |
|---|---|---|---|
| RGA | 内核 `/dev/rga` + dmabuf | gst-rkmpp（`gstreamer1.0-rockchip1` 硬依赖 `librga2`）、VPU 后处理、NPU 前处理、摄像头缩放 | `librga2 2.2.0` |
| VPU | 内核 `mpp_service` + dma-heap；后处理常用 RGA | 摄像头录像、播放器、转码 | `librockchip-mpp1` + `gstreamer1.0-rockchip1` |
| NPU | 内核 `rknpu` + dma-heap；前处理可选 RGA | AI 相机 | `librknnrt` + `rknn_common_test` |
| 摄像头 3A | 内核 `rkcif`+`rkisp`+sensor 驱动 + dts overlay + `rkaiq` + iqfile + RGA；录像再依赖 VPU | 相机应用 | `rkaiq 6.9.0`（每 SoC） |

顺序不变：**RGA（先）→ VPU → NPU → 摄像头 3A（后）**。

### 3.3 共享资源与相互影响

- 设备树：`dtoverlay` 启用 sensor；overlay 文件在 `boot.img` 的 `/boot/dtb/overlay/`，仓库 `config/uEnv/` 只有 rk3588 的 5 份。
- 设备节点权限：SDK 统一 `root:video 0660`（`/dev/rga,mpp_service,rkvdec,rkvenc,cma,system,...`）；`video-camera0` 由 udev 建软链。
- dma-heap / IOMMU / 内存带宽：NPU、VPU、ISP 都吃 CMA 与 dmabuf；4 GB 板并发要验证。
- rknpu 注册 DRM 节点：Xorg 抢 primary 的老问题已有 `20-rockchip-display.conf` 兜底。
- gst 与系统：`gst-launch-1.0` 需要 `CAP_SYS_ADMIN`（SDK 用 setcap）；`GST_V4L2_USE_LIBV4L2=1` 让 v4l2 插件走 `libv4l2`（dmabuf/格式转换）。

---

## 4. 内核配置核对（defconfig 结论）

来源：`kernel-6.1/arch/arm64/configs/lubancat_linux_{rk356x,rk3576,rk3588}_defconfig`（均为 `=y`，内置）。

| 配置项 | rk356x | rk3576 | rk3588 |
|---|---|---|---|
| `CONFIG_ROCKCHIP_RKNPU` | y | y | y |
| `CONFIG_ROCKCHIP_MPP_SERVICE` | y | y | y |
| `ROCKCHIP_MPP_RKVDEC` / `RKVDEC2` / `RKVENC` / `RKVENC2` | y / y / y / y | y / y / y / y | y / y / y / y |
| `ROCKCHIP_MPP_VDPU1/2`、`VEPU1/2`、`AV1DEC`、`IEP2`、`JPGDEC` | y | y | y |
| `ROCKCHIP_MPP_JPGENC` | 无 | y | y |
| `CONFIG_ROCKCHIP_MULTI_RGA` / `VIDEO_ROCKCHIP_RGA` | y / y | y / y | y / y |
| `ROCKCHIP_RGA_PROC_FS` | — | — | y |
| `VIDEO_ROCKCHIP_CIF` / `VIDEO_ROCKCHIP_ISP` / `ISPP` / `HDMIRX` | y | y | y |
| `VIDEO_ROCKCHIP_VPSS` | — | y | — |
| `DMABUF_HEAPS`（CMA + SYSTEM） / `ROCKCHIP_IOMMU` | y | y | y |
| `MALI_BIFROST`（CSF） | y（—） | y（—） | y + `MALI_CSF_SUPPORT=y` |
| Sensor：`VIDEO_GC08A8/GC2053/GC4653/GC8034/IMX415/OV8858` | y | y | y |
| Sensor：`VIDEO_SC4336` | — | y | y |

要点：

- **外设驱动全开**：四模块的内核部分在 defconfig 里齐备，**没有先要改内核的理由**。
- 配置里 `MPP_AV1DEC=y` 三颗都有，但硬件能力不同：需要以 MPP 支持矩阵/实测为准（rk356x 无 AV1 硬解）。
- `VIDEO_ROCKCHIP_VPSS` 仅 rk3576（rk3576 多一个视频后处理 IP），`ROCKCHIP_RGA_PROC_FS` 仅 rk3588；排障工具路径会略有差异。
- 上板核对实机 `/boot/config-6.1.99-<SOC>` 与 defconfig 的差异，尤其确认没有发行版把某项改 `=m` 或关闭。

---

## 5. 芯片差异（按模块）

| 模块 | rk3588（首选） | rk3576 | rk356x（rk3566 / rk3568） |
|---|---|---|---|
| 内核基线 | `6.1.99-rk3588` | `6.1.99-rk3576` | `6.1.99-rk356x` |
| GPU（已完成） | Mali-G610 / libmali valhall-g610-g24p0 | Mali-G52 / libmali bifrost-g52-g24p0（SDK 另有 g13p0 提法） | 同 rk3576，复用其包 |
| NPU | 6 TOPS / librknnrt 2.3.0 | 6 TOPS / 同名包，模型用 `RK3576/` 子目录 | 0.8 TOPS；模型目录 `RK3566_RK3568/`；**能力需用实际跑分判定** |
| VPU | 支持 AV1 解码；MPP 1.5.0 | 支持 AV1 解码、有 VPSS | 无 AV1 硬解（硬件层面）；VPU 能力偏老；无 JPGENC |
| RGA | librga2 2.2.0 + RGA3（procfs 可看） | librga2 2.2.0 | librga2 2.2.0（RGA2） |
| 摄像头引擎 | `camera_engine_rkaiq_rk3588` **6.9.0**，14 个 JSON iqfile | `camera_engine_rkaiq_rk3576` **6.9.0**，12 个 JSON iqfile，多一个 `dumpcam` 工具 | `camera_engine_rkaiq_rk3568` **6.9.0**，36 个 JSON iqfile |
| 相机模组匹配要点 | imx415 对应 `imx415_CMK-OT2022-PX1_IR0147-50IRC-8M-F20`；其余 4 个与板载丝印/模组同名 | 同 rk3588（imx415 也是 CMK-OT2022-PX1） | **imx415 的 iqfile 是 `imx415_CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU`**，与 3588/3576 不同模组；其余 4 个同系列名 |
| 传感器 defconfig | gc08a8/gc2053/gc4653/gc8034/imx415/ov8858 + sc4336 | 同左 | gc08a8/gc2053/gc4653/gc8034/imx415/ov8858（无 sc4336） |
| 内核侧已启用 | 全部 =y | 同左 | 同左 |

### 5.1 各芯片适配难点

- **rk3588**：包基本齐（SDK 有），难点在迁移到 Kali：新旧版本替换（仓库旧 rkaiq → SDK 6.9.0）、GStreamer 插件与 Kali 版本匹配、IQ 模组匹配；以及原来 `packages/arm64` 该退役/改名。
- **rk3576**：rkaiq 6.9.0、librknnrt 2.3.0 已有；需要**确认 MPP 1.5.0 是否覆盖 rk3576 的新 VPU**（SDK 对三颗都装同一份 1.5.0，但最终要实测 8K/AV1）；另有 `VPSS`/`dumpcam` 等新路径。
- **rk356x**：能力最小（无 AV1、无 JPGENC、NPU 0.8 TOPS）；**imx415 模组料号与另外两颗不同**；验证素材要用 `RK3566_RK3568/` 模型；不能直接照搬 rk3588 的验收值（帧率/分辨率上限按硬件下调）。

### 5.2 跨芯片共性难点

1. **Debian 12 二进制 vs Kali rolling**：SDK 的 rkaiq/mpp/rga/librknnrt 只依赖通用库，通常能直接用；但 gstreamer 插件、v4l-utils、xserver 补丁依赖 Debian 12 版本，需逐个评估（§8 决策）。
2. **摄像头是唯一强硬件依赖**：需要传感器模组+排线+正确的 iqfile 名+正确的 overlay；三颗 SoC 的模组/模块名不完全相同。
3. **只看「装成功」不可靠**：`dpkg -i` 成功不等于驱动可用；必须有分层实测（沿用 GPU 的 L1–L7 思路 + SDK 的 rockchip-test 命令）。
4. **rknn 版本匹配**：librknnrt 2.3.0 需与内核 rknpu 版本、模型版本一致，比 GPU 的 DDK↔mali-so 更要精确。
5. **构建可复现**：SDK 是「现场 apt/解包」，我们要固化成可重复的构建阶段，并登记每个二进制的来源与校验和。

---

## 6. 缺口清单（相对 v1 更新）

### 6.1 能力缺口

| 缺口 | 现状（v2） | 补齐方式 | 阶段 |
|---|---|---|---|
| 多媒体宏开关与阶段 | 无；SDK 靠 `mk-bookworm-rootfs.sh` 脚本堆 | 新 `MEDIA_STACK` + 构建阶段 2.6（§10） | 0–1 |
| 按 SoC 的包与装包依赖 | 仓库旧包扁平放 `packages/arm64`，无依赖求解 | 改 `packages/media/<SOC>/<module>/`；安装走 `apt-get install ./deb` 一类可解依赖方式 | 0–1 |
| rk3576/rk356x 专用 rkaiq | 仓库没有；SDK 有（rk3576、rk3568） | 从 SDK 取并登记（sha256/来源） | 0/5/6 |
| NPU 全套 | 仓库没有；SDK `rknpu2.tar` 有 | 打成 deb 放 `packages/media/<SOC>/npu/` | 0–3 |
| GStreamer 插件接入 | 无；SDK 有 `gstreamer1.0-rockchip1` 1.14-4 | 先在 Kali 上装并验证 ABI；失败则自建 | 2 |
| 摄像头服务/权限/设备名 | 无 | 照 SDK：udev `video-camera0`、`99-rockchip-permissions.rules`、`rkaiq_3A.service` | 4 |
| 验证脚本与基线 | 无 | `scripts/check-media.sh` 分层 + 基线表 | 1 起 |
| 文档 | 无 | `docs/media.md` 等 | 1 起 |
| 旧物料清理 | `packages/arm64` 混合了多维/非媒体/旧版 | 退役或分层迁移 | 0 |

### 6.2 资料/依赖环境缺口（更新）

| 项 | 状态 |
|---|---|
| 三颗 SoC 内核 defconfig | **已拿到**（结论见 §4） |
| 三颗 SoC 实机 `/boot/config-6.1.99-*` 与 defconfig 差异、`/dev` 节点清单 | 待阶段 0 上板 |
| SDK 用户态包 | **已盘点**（§2.2）：RGA/MPP/rkaiq/NPU/gst/v4l 都在；仍需逐包看依赖与运行库版本是否满足 Kali |
| 摄像头模组 | 仍缺硬件（选 imx415 或 ov8858 一块先验） |
| 验证素材 | 已有 `rknpu2.tar` 里模型+图片，`rockchip-test/npu2/model/*`；仍缺 H.264/H.265/VP9/AV1 视频样本 |
| 测试板 | 三颗 SoC 板子已有；rk3588 板与 rk3576/rk356x 板型号需锁定并记录 |
| 3A 调优资料 | 需 Rockchip/FAE 得（仅当 iqfile 不能直接工作时）；首版以「用 SDK 默认 iqfile 能出图」为目标 |
| CI | 无硬件；仅能静态检查 rootfs 内 `.so`、`ldd` 与版本字符串 |

---

## 7. 分阶段计划

### 7.1 总览

| 阶段 | 芯片 | 模块 | 优先级 | 前置 | 粗估人日 |
|---|---|---|---|---|---|
| 0 | 三颗 | 盘点 + 骨架 + 包整理 | P0 | — | 2–3 |
| 1 | rk3588 | RGA | P0 | 0 | 2–3 |
| 2 | rk3588 | VPU（MPP + gst 插件或 ffmpeg） | P0 | 1 | 3–5 |
| 3 | rk3588 | NPU（librknnrt + rknn_common_test） | P1 | 0（RGA 可选） | 2–4 |
| 4 | rk3588 | 摄像头 3A（rkaiq 6.9.0 + iqfile + overlay） | P1 | 1、2（录像） | 4–8（含模组到位） |
| 5 | rk3576 | 四模块 | P1 | 0、1–4 的方法 | 4–8 |
| 6 | rk356x | 四模块 | P2 | 5 | 3–6 |

### 7.2 阶段 0：盘点与工程骨架

目标：把「SDK 能直接用的 / 需重编的 / 需改的」分清楚，建立仓库侧目录与宏（本阶段只整理，不上新功能）。

提前准备：

- 板：rk3588、rk3576、rk356x 各一块；串口、ssh、存储卡。
- 资料：本计划 §2.2 的 SDK 包清单与 §4 的 defconfig；各板实机 `/boot/config-6.1.99-*`、`/boot/uEnv/uEnv.txt`、`/boot/dtb/overlay`。
- 从 SDK 拷贝要纳入的包到本地（不含 dbgsym）：
  - `rga2/librga2_2.2.0-1`、`librga-dev_2.2.0-1`
  - `mpp/{librockchip-mpp1,librockchip-vpu0,librockchip-mpp-dev,rockchip-mpp-demos}_1.5.0-1`
  - `gst-rkmpp/gstreamer1.0-rockchip1_1.14-4`
  - `rkaiq/camera_engine_rkaiq_{rk3588,rk3576,rk3568}_arm64.deb`（6.9.0）
  - `libv4l/{v4l-utils,libv4l-0,libv4lconvert0,libv4l2rds0}_1.22.1-5`（或确认 Kali 自带）
  - `rknpu2/rknpu2.tar`（后打包）
  - 参考：`packages-patches/gstreamer1/`、`overlay` 的 udev/gst.sh/rockchip.sh、`overlay-debug/rockchip-test/{camera,video,npu2}`

事项：

1. 上板只读采集（每 SoC）：`dmesg` 中 npu/rga/mpp/isp/cif/sensor；`/sys/kernel/debug/{rknpu,rga,mpp_service}`（若存在）、`/dev/{rga,mpp_service,dma_heap/*,video*,media*,dri/render*}`、`lsmod`、`/boot/config-*` 与 defconfig 差异。
2. 源码/版本登记：给上面每个包记录 `包名 + 版本 + 来源路径 + sha256 + 适用 SoC + 依赖`；`rknpu2.tar` 记录内容清单与 librknnrt/rknn_server 版本（2.3.0）。
3. 决定并落地目录结构：`packages/media/<SOC>/{rga,vpu,npu,camera}/`；`packages/arm64` 旧包（rkaiq 5.0x4.1、rkisp 2.2.0、rktoolkit、fire_config_special、build-ffmpeg.sh）的去向标注。
4. 拟好 `config/media-stack.conf`（`MEDIA_STACK` 取值）与 `check-media.sh` 的分层草案（§10）。
5. 确定 Kali 移植策略：
   - rkaiq / mpp / rga / librknnrt：直接装 SDK 的 deb（库只依赖 libc/libstdc++/libdrm/libx11），不重编。
   - `gstreamer1.0-rockchip1`：先直装做加载测试；若与 Kali 的 GStreamer 不兼容，再选「用 Kali gstreamer 源码重编该插件」或「改走 ffmpeg-rockchip」。
   - 视频样本：准备 4 种 codec 短片。
   - 摄像头模组：先确认手上/将到的模组丝印料号是否与 rkaiq iqfile 名字对得上（imx415 在 rk3568 的料号不同）。

验收标准：

- 《能力矩阵》每格（SoC×模块）有「驱动/配置/节点/版本/内核是否需改」的证据；**明确写出无需重编内核**（若个别项缺，列清项）。
- 《用户态包清单》覆盖上表 6 组包，含 sha256 与适用 SoC；旧 `packages/arm64` 的处理结论确定。
- 三颗 SoC 现有构建与启动不回归。
- `MEDIA_STACK` 宏与目录方案经评审定稿。

### 7.3 阶段 1：rk3588 RGA

目标：`/dev/rga` + `librga2 2.2.0` 通路可用；dmabuf 导入/导出正常。

提前准备：`librga2`/`librga-dev` 2.2.0；RGA 测试程序（可自写）；测试图片（RGBA8888/RGB565/NV12，1920×1080）。

事项：建 `packages/media/rk3588/rga/`；接 `MEDIA_STACK=rga` 构建阶段；`check-media.sh` 的 RGA 层；udev 权限（`/dev/rga` root:video 0660 或在 video 组）。

验收标准：

- `/dev/rga` 存在；`dmesg | grep -i rga` 无 error。
- 1080p RGBA8888→NV12 与缩放样例返回成功、输出与软件路径一致（像素/哈希）。
- 记录 1080p 搬运/缩放耗时与 CPU 占用（相对纯 CPU 有明显优势）。
- dmabuf fd 导入/导出往返成功。
- 镜像 `ldd` 无缺失；`MEDIA_STACK` 关闭时不安装。

### 7.4 阶段 2：rk3588 VPU

目标：`mpp 1.5.0` + 内核 `mpp_service` 打通；硬解（H.264/H.265/VP9/AV1）与硬编（H.264/H.265）可用；选定并固化一条命令行验证路径。

提前准备：

- 包：`mpp/*`（1.5.0）+ `gstreamer1.0-rockchip1`（1.14-4）；准备 ffmpeg-rockchip 方案作备选。
- 素材：H.264/H.265/VP9/AV1 测试片（1080p/4K），`ffprobe`、软解基线数据。
- 决策：gst-rockchip 插件能否在 Kali 的 GStreamer 上加载；若不行选 ffmpeg-rockchip 并定版本。

事项：建 `packages/media/rk3588/vpu/`；`MEDIA_STACK=vpu`（建议隐含 `rga`）；`check-media.sh` VPU 层；定义硬解/软解对比指标。

验收标准：

- `mpp_info_test` 正常输出 VPU 硬件信息。
- `mpi_dec_test`（H.265/H.264 各一）、`mpi_enc_test` 成功；编码产物 `ffprobe` 校验正常可播。
- `gst-launch-1.0` 播放测试片（`uridecodebin ... ! xvimagesink` 或 `... ! mppvideodec`）无报错、画面正确；ffmpeg 路线则 `ffmpeg -hwaccel rkmpp -i ... -f null -` 通过。
- 对比软解：帧数正确、CPU 明显更低（记录数值基线）。
- 连续 5 分钟解码/编码循环无 dmesg 报错、无内存持续增长。
- 与 `libmali`（GPU）同机共存不乱。

### 7.5 阶段 3：rk3588 NPU

目标：`librknnrt 2.3.0` + 内核 `rknpu` + `rknn_common_test` 跑通 SDK 自带 `RK3588/mobilenet_v1.rknn`，并记录版本匹配规则。

提前准备：`rknpu2.tar` 内容（librknnrt.so、rknn_common_test、`RK3588/mobilenet_v1.rknn`、`dog_224x224.jpg`/`cat_224x224.jpg`）；4 GB 与 8 GB 板各一（若可用）。

事项：

- 将 rknpu2 打成可追踪的 deb（或由构建阶段固定规则解到 `/usr/lib`、`/usr/bin`、`/usr/share/model`），放 `packages/media/rk3588/npu/`。
- 建 `MEDIA_STACK=npu`；`check-media.sh` NPU 层。
- 记录 `dmesg` 的 rknpu 驱动版本、`librknnrt.so` 版本、`rknn_common_test` 版本一致性判定。

验收标准：

- `librknnrt.so` / `rknn_common_test` 可运行；`rknn_common_test RK3588/mobilenet_v1.rknn dog_224x224.jpg 10` 成功并给出稳定结果。
- 记录单次推理耗时 / 10 次循环时间与 4 GB 板内存占用（不 OOM）。
- `dmesg` 无 rknpu 报错；`/dev/dri/renderD*` 出现 NPU 节点且不影响 Xorg（显示正常）。
- 并发跑 VPU 硬解或 GPU 负载时 NPU 仍工作不崩。
- 关闭宏时镜像不含 NPU 文件。

### 7.6 阶段 4：rk3588 摄像头 3A

目标：至少一种 MIPI CSI 模组出图，`rkaiq_3A_server` 正常工作；能预览与录像（联 VPU），重启自恢复。

提前准备：

- 模组：从 imx415 / ov8858 / gc08a8 / gc2053 / gc4653 里选一块到货且丝印料号与 iqfile 一致的。
- 设备树：在 `uEnv.txt` 启用对应 `dtoverlay`（如 `rk3588-lubancat-5-cam0-imx415-overlay.dtbo`），确认 `/boot/dtb/overlay/` 有该文件。
- 包：`camera_engine_rkaiq_rk3588` 6.9.0（含 iqfile）+ 可选 `v4l-utils`；确认 `/etc/init.d/rkaiq_3A.sh` 可被 systemd 单元拉起。
- udev：`99-rockchip-permissions.rules`（不再用 `88-rockchip-camera.rules`）；确认 `cat` 在 `video` 组。
- 排障工具：`v4l2-ctl`、`media-ctl`、`gst-launch-1.0`（xvimagesink/rkximagesink）。

事项：建 `packages/media/rk3588/camera/`；`MEDIA_STACK=camera`（建议隐含 `rga`）；`check-media.sh` Camera 层；按 ①枚举与裸采 → ②rkaiq 出图与 AE/AWB → ③录像 三步验收。

验收标准：

- `v4l2-ctl --list-devices` 出现 rkcif/rkisp 与 sensor 子设备；`media-ctl -p` 拓扑完整；`/dev/video0` 即 `rkisp_mainpath`（不使用 video-camera0 软链）。
- `rkaiq_3A_server` 启动后出图（`gst-launch v4l2src device=/dev/video0 ! video/x-raw,format=NV12,width=640,height=480 ! xvimagesink` 或抓帧），画面非全黑/全绿。
- AE：遮挡/换光照后 2–5 秒内亮度均值回到正常区间并稳定；AWB 随色温变化合理；模组带 AF 时对焦有效（不带则注明）。
- 录像：H.264 或 H.265 硬编出 mp4，`ffprobe` 正常；连续 5 分钟无花屏/崩溃。
- 重启后 `rkaiq_3A.service` 自启，摄像头可用；`dmesg` 无持续 isp/cif/sensor 报错。
- 关闭宏时不装 rkaiq/iqfile，不影响其它模块。

### 7.7 阶段 5：rk3576

目标：四模块在 rk3576 复现阶段 1–4 的验收标准。

提前准备：

- 包：`camera_engine_rkaiq_rk3576` 6.9.0（12 个 iqfile，含 `dumpcam`）、同版本 mpp/rga/librknnrt；模型 `RK3576/mobilenet_v1.rknn`。
- 验证差异项：AV1 硬解、`VIDEO_ROCKCHIP_VPSS` 是否要专门测、`MALI` 版本分歧（g13p0 vs g24p0）核对。
- 摄像头模组（接口与 rk3588 不同，要确认排线与模组可复用）。

事项：建 `packages/media/rk3576/{rga,vpu,npu,camera}/`；把 rk3588 阶段的 `check-media.sh` 逐层跑一遍，只对差异项加分支。

验收标准：阶段 1–4 的逐项验收在 rk3576 全部通过；新增一页「rk3576 与 rk3588 差异记录」（codec 支持、NPU 实测 fps、rkaiq/iqfile 清单、VPSS 等）。

### 7.8 阶段 6：rk356x

目标：四模块在 rk3566/rk3568 复现验收标准（能力预期按硬件下调）。

提前准备：

- 包：`camera_engine_rkaiq_rk3568` 6.9.0（36 个 iqfile；注意 imx415 的模组名是 `CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU`）；mpp/rga/librknnrt 同上；模型 `RK3566_RK3568/mobilenet_v1.rknn`。
- 控制器差异：无 AV1、无 JPGENC、NPU 仅 0.8 TOPS、VPU 能力较弱——验收阈值相应调整。

验收标准：四模块逐项通过（阈值按能力表）；文档列出 rk356x「不支持/受限」清单（AV1、高分辨率编码、NPU 模型范围）。

### 7.9 优先级矩阵

| 模块 | rk3588 | rk3576 | rk356x | 说明 |
|---|---|---|---|---|
| RGA | P0 | P1 | P2 | 其它模块的地基，风险最低 |
| VPU | P0 | P1 | P2 | 播放/录像依赖；gst 与 ffmpeg 路线要先定 |
| NPU | P1 | P2 | P3 | 依赖链短；SDK 物料已齐 |
| 摄像头 3A | P1 | P2 | P3 | 依赖最多，受模组与料号匹配影响 |

---

## 8. 风险与待决策项（v2 更新）

| # | 事项 | 现状/影响 | 建议 |
|---|---|---|---|
| 1 | 是否需要重编内核 | defconfig 三项全开，预计**无需**；仅当实机 `config` 与 defconfig 不符时才需要 | 阶段 0 上板对一次后即可关闭该项 |
| 2 | **GStreamer 插件能否在 Kali 上直接跑** | `gstreamer1.0-rockchip1` 1.14-4 是针对 Debian 12（1.22.9）构建；Kali 的 GStreamer 版本更高。GStreamer 1.x 插件 ABI 通常兼容，但补丁能力（v4l2src/dmabuf/RGA）没有 | 阶段 2 先直装试加载；不行则用 Kali 源码重编该插件，或转 ffmpeg-rockchip 路线。SDK 的 `packages-patches/gstreamer1/` 作回移参考 |
| 3 | **Debian 12 的 v4l-utils/libdrm/xserver 不装** | 这些带补丁但会降级 Kali 组件 | 只用 Kali 自带版本；需要 dmabuf 能力时只补 v4l-utils 相关补丁或使用 libv4l-rkmpp 单独件 |
| 4 | **rkaiq 6.9.0 与 iqfile 模组名** | rk3588/3576 的 imx415 为 `CMK-OT2022-PX1_IR0147-50IRC-8M-F20`，rk3568 为 `CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU`；另 4 个 sensor 三颗基本同名 | 到货模组先看丝印料号，与 `/etc/iqfiles/` 文件名核对；不一致需向厂商要对应 iqfile |
| 5 | **MPP 1.5.0 对 rk3576 新 VPU 的支持** | SDK 三颗都装同一版 mpp 1.5.0，且 defconfig 三颗驱动都开 | 阶段 5 以 AV1/高分辨率实测为准；不达标再取新版 MPP 重编 |
| 6 | **libmali g13p0 vs g24p0（rk3576）** | SDK `mk-bookworm-rootfs.sh` 写 g13p0，`rockchip.sh` 写 g24p0；仓库现用 g24p0 并实测 60fps | 维持仓库现有 g24p0（已验），把这条分歧记入 GPU 文档，避免以后照 SDK 换错 |
| 7 | **仓库旧包清理** | `packages/arm64/` 旧 rkaiq 5.0x4.1、rkisp 2.2.0、rktoolkit、fire_config_special、build-ffmpeg.sh；当前会被全部 SoC 装入 | 用户定：是否保留 rktoolkit/fire_config_special；多媒体旧包以 SDK 版本替换或删；`build-ffmpeg.sh` 改造成固定版本的构建脚本或废弃 |
| 8 | NPU 模型与版本匹配 | librknnrt 2.3.0 对应模型由同一代 toolkit 生成；模型升级需同步升级 runtime | 阶段 3 锁版本；`check-media.sh` 里判定 runtime 版本串 |
| 9 | 摄像头硬件与模组到货 | 阶段 4/5/6 都依赖 | 先定一块模组（建议 imx415 或 ov8858），确认排线与料号 |
| 10 | 4 GB 板内存压力 | NPU + VPU + 相机并发 | 验收加并发场景；文档标注建议 8 GB 或按需 |
| 11 | 开源合规 | SDK 的 librkaiq、librknnrt、gst-rockchip 等都可能为闭源/带限制；ffmpeg-rockchip 若带 GPL 也要留意 | 用户定：仅自用 / 随镜像分发并注明许可；把许可证填入包 README |
| 12 | CI 无硬件 | 只能安装、ldd、版本串等静态检查 | 板上执行 `check-media.sh` 并回填 |

---

## 9. 每模块完成定义（DoD）

- [ ] 宏开关可设（`MEDIA_STACK`），有默认值；与 SoC 不兼容/取值非法在构建期报错
- [ ] 包在 `packages/media/<SOC>/<module>/`，带 README（来源、上游/版本、sha256、许可证、适用 SoC）
- [ ] `build-rootfs.sh` 阶段 2.6 可正确安装并自证；**使用可解依赖的安装方式，失败可见**
- [ ] `scripts/check-media.sh` 有对应层（驱动/节点/库/实测/基线）
- [ ] 关闭宏时镜像不含对应文件、系统与其它模块正常
- [ ] 板上有验收记录（版本、命令输出、性能基线）
- [ ] 文档：`docs/media.md`（或 `packages/media/README.md`）+ `docs/troubleshooting.md` 有对应条目
- [ ] 已知限制写明（如 rk356x 无 AV1）

---

## 10. 仓库落地约定（草案）

- 新宏配置 `config/media-stack.conf`：`MEDIA_STACK="none"` 默认；取空格分隔模块（`rga`、`vpu`、`npu`、`camera`，`all` 等价四项）；`camera` 隐含 `rga`；同 GPU 优先级：环境变量 > 文件 > 默认。
- 包目录：`packages/media/{rk3588,rk3576,rk356x}/{rga,vpu,npu,camera}/`，各带 README（含 sha256、来源、适用 SoC、许可证）。
  - rga：`librga2_2.2.0-1`（dev 可按需）
  - vpu：`librockchip-mpp1`、`librockchip-vpu0`、`rockchip-mpp-demos`、`gstreamer1.0-rockchip1`
  - npu：`librknnrt 2.3.0` 打成的 deb（或由阶段解包目录固定）
  - camera：`camera_engine_rkaiq_<soc>_arm64.deb`（rk356x 用 rk3568 包）
- 构建阶段：「阶段 2.6 多媒体栈」（在 apt 阶段后，独立阶段标记与指纹）。安装不要再用 `dpkg -i || true`，改为可返回失败的 apt 安装并在构建期自证（缺库/版本不符 → 至少 WARN，导致启动失败的 → FATAL）。
- 系统集成（照 SDK 最小化落地）：udev `99-rockchip-permissions.rules`（`88-rockchip-camera.rules` 按决定不用）、`/etc/profile.d/gst.sh`、可选 `setcap` 给 gst-launch；rkaiq 的 `rkaiq_3A.service` 已由 deb 提供（`sysinit.target.wants`），需要时在 `build-rootfs.sh` 里 `systemctl enable`，与 `bluetooth` 同法。
- 退役/迁移 `packages/arm64/`：多媒体件按 SoC 迁入新目录（用 SDK 6.9.0 rkaiq 替代 5.0x4.1，去掉 rkisp 2.2.0），非多媒体件（rktoolkit/fire_config_special）按决定保留或移除；`build-ffmpeg.sh` 若保留则固定版本与构建依赖。
- 自检脚本 `scripts/check-media.sh`（可带 `--module rga|vpu|npu|camera --soc ...`），分层对应：
  - L1 内核与设备节点（`/dev/rga`、`/dev/mpp_service`、`/dev/dri/renderD*`、`/dev/video*`、`/dev/dma_heap/*`、`dmesg` 无错）
  - L2 用户态库与版本（`librga.so.2`、`librockchip_mpp.so.0`、`librknnrt.so`、`librkaiq.so`、`ldd` 完整）
  - L3 工具（`mpp_info_test`、`v4l2-ctl --list-devices`、`media-ctl -p`）
  - L4 功能实测（mpi_dec/enc、rknn_common_test、rkaiq_3A 进程）+ 基线（CPU/帧率）
- 文档：`docs/media.md` 总览与验收命令；`packages/media/README.md` 目录/版本/来源；根 README §4 扩展；`docs/troubleshooting.md` 加条目。
