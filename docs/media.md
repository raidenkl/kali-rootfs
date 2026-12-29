# 多媒体能力（RGA / VPU / NPU / 摄像头 3A）

状态（2026-12-28）：**计划书阶段 1–5 已在 rk3588、rk356x、rk3576 上落地**——RGA、VPU、NPU、摄像头 3A
四个模块都有用户态包、构建期自证和板卡分层自检（rk356x 已在 LubanCat-1 上实测通过；
rk3576 已在 LubanCat-3（cam1，imx415）上实测通过，见 [rk3576 与 rk3588 差异记录](media-rk3576.md)）。路线图见
[multimedia-adaptation-plan.md](multimedia-adaptation-plan.md)；rk3576 的差异项见
[rk3576 与 rk3588 差异记录](media-rk3576.md)。

## 开关与构建

开关在 `config/media-stack.conf`，优先级：环境变量 > 文件 > `all`。

| `MEDIA_STACK` | 装什么 | 当前状态 |
|---|---|---|
| `none` | 不装 | 可用 |
| `rga` | `librga2` + `librga-dev` | rk3588 / rk3576 / rk356x 已实现 |
| `vpu` | `librockchip-mpp1/-dev/vpu0` + `rockchip-mpp-demos` + `gstreamer1.0-rockchip1` | rk3588 / rk3576 / rk356x 已实现 |
| `npu` | `rknpu2.tar`（`librknnrt` + `rknn_common_test` + 模型） | rk3588 / rk3576 / rk356x 已实现（共用 rk356x/npu 的 tar，模型按 SoC 取 `RK3588/`、`RK3576/`、`RK3566_RK3568/`） |
| `camera` | `camera-engine-rkaiq`（6.9.0）+ IQ 文件；隐含 `rga` | rk3588 / rk3576 / rk356x 已实现（rk3576 的 rkaiq 另带 `dumpcam`） |
| `all`（默认） | 等价 `rga vpu npu camera` | rk3588 / rk3576 / rk356x 可用 |

```bash
# 一次装全四个模块（rk3588 / rk3576 / rk356x）
SOC=rk3588 MEDIA_STACK=all bash build/docker/build.sh
SOC=rk3576 MEDIA_STACK=all INCREMENTAL=1 bash scripts/build-rootfs.sh

# 只装某几个
SOC=rk3588 MEDIA_STACK="rga vpu" bash build/docker/build.sh
```

## 阶段 2.6 做了什么

`scripts/build-rootfs.sh` 的「阶段 2.6」按 `MEDIA_STACK` 从 `packages/media/<SOC>/<module>/` 取包：

- `*.deb`：拷进 chroot，用 `apt-get install` 安装（解依赖，失败会报出来，不再 `dpkg -i || true` 吞错）
- `*.tar`：解包到 rootfs 的 `/`（`rknpu2.tar` → `/usr/lib/librknnrt.so`、`/usr/bin/rknn_common_test`、`/usr/share/model/*`）
- `camera` 模块：从 Kali 源装 `v4l-utils`（`v4l2-ctl`/`media-ctl`）、`psmisc`（`rkaiq_3A.sh` 的 `killall`）
  与 `guvcview`（摄像头 GUI，见下），`systemctl enable rkaiq_3A.service`（deb 已带 `sysinit.target.wants` 软链，这步是兜底）
- `vpu` 模块：从 Kali 源装 `gstreamer1.0-tools`（`gst-launch-1.0` / `gst-inspect-1.0`，Kali 基础镜像没预装）

构建期自证（任一 FATAL 项不过就中止，不产出"半套"镜像）：

| 模块 | 检查 |
|---|---|
| rga | `librga2` 版本 2.x；`ldconfig -p` 有 `librga.so`；`ldd` 无 `not found` |
| vpu | `librockchip-mpp1` 1.x；`ldconfig` 有 `librockchip_mpp.so`；`ldd` 无缺失；`mpp_info_test`/`mpi_dec_test`/`mpi_enc_test` 在位；`libgstrockchipmpp.so` 在位；`gst-inspect-1.0 rockchipmpp` 可加载（失败只 WARN） |
| npu | `/usr/lib/librknnrt.so` 在位且 `ldd` 无缺失；`rknn_common_test` 可执行；`/usr/share/model/<SoC>/mobilenet_v1.rknn` 在位 |
| camera | `camera-engine-rkaiq` 已装；`rkaiq_3A_server` 可执行；`/etc/iqfiles/*.json` 数量 > 0（且有 `imx415_*.json`）；`ldconfig` 有 `librkaiq.so`；`ldd` 无缺失；`rkaiq_3A.service` 已 enable；`v4l2-ctl`/`media-ctl` 在位（缺只 WARN） |

改了 `build-rootfs.sh` 该段命令后要清指纹才会重跑：

```bash
rm -f build/.build-state/stages/media.done build/.build-state/stages/media.fp
```

## 板上自检：`scripts/check-media.sh`

```bash
sudo bash scripts/check-media.sh                    # 全部模块（未装的只告警跳过）
sudo bash scripts/check-media.sh --module rga       # 只查 RGA
sudo bash scripts/check-media.sh --module vpu       # 只查 VPU
sudo bash scripts/check-media.sh --module npu       # 只查 NPU
sudo bash scripts/check-media.sh --module camera    # 只查摄像头 3A
sudo bash scripts/check-media.sh --no-test          # 只做静态检查
```

每个模块仍是 L1（内核/设备节点）→ L2（用户态库/工具）→ L3（实测）：

| 模块 | L1 | L2 | L3 |
|---|---|---|---|
| rga | `/dev/rga`、权限 `660 root:video`、内核配置 | `librga2`、`ldconfig`、`ldd` | 编译运行 `scripts/media-tests/rga_check.c`（搬运/转格式/缩放/dmabuf） |
| vpu | `/dev/mpp_service` 等节点、dmesg、`CONFIG_ROCKCHIP_MPP_SERVICE` | `librockchip-mpp1`、`ldconfig`、`ldd`、`mpi_*_test`、gst-rockchip 插件 | `mpp_info_test`；`mpi_enc_test -t 7` 1080p×30 帧 H.264 → `mpi_dec_test` 硬解 → gst `mppvideodec` 解到 `fakesink` |
| npu | dmesg rknpu、`/sys/kernel/debug/rknpu/version`、`CONFIG_ROCKCHIP_RKNPU` | `librknnrt.so` 版本、`ldd`、`rknn_common_test`、模型（按 `compatible` 选 RK3566_RK3568 等） | `rknn_common_test <model> dog_224x224.jpg 10` |
| camera | dmesg imx415/rkisp/rkcif、`/dev/media*`、rkisp_mainpath 节点（本板 `/dev/video0`）、`media-ctl -p` 拓扑、`CONFIG_VIDEO_ROCKCHIP_ISP` | `camera-engine-rkaiq` 版本、`rkaiq_3A_server`、服务 enabled/active、`/etc/iqfiles/imx415_*.json`、`librkaiq.so`、`v4l2-ctl`/`media-ctl`、`guvcview`（缺只 WARN） | `v4l2-ctl` 抓 5 帧 640×480 NV12（期望 2,304,000 字节）；失败回退 `gst-launch v4l2src num-buffers=30 ! fakesink` |

`rga` 的 L3 需要板上有 `gcc` 与 `librga-dev`（随 `rga` 模块装入）；把 `scripts/check-media.sh` 与
`scripts/media-tests/rga_check.c` 按原相对路径拷到板卡即可（例如整个 `scripts/` 目录 scp 过去）。

## 摄像头（imx415）首次使用前：手工启用设备树 overlay

按用户决定，**镜像只装软件、不改 uEnv**。`boot.img` 里摄像头 overlay 是注释状态，
首次使用 imx415 前需要手动打开。

**rk356x（LubanCat-1、CSI0）**：

```bash
# 1) 确认当前 uEnv（首启后 /boot/uEnv/uEnv.txt 是指向 uEnvLubanCat1.txt 的软链）
ls -l /boot/uEnv/uEnv.txt
# 2) 取消注释 imx415 的 csi0 overlay（LubanCat-1 的 uEnv 第 55 行附近）
sudo sed -i 's|^#dtoverlay=/dtb/overlay/rk356x-lubancat-csi0-imx415-3840x2160-15fps-overlay.dtbo|dtoverlay=/dtb/overlay/rk356x-lubancat-csi0-imx415-3840x2160-15fps-overlay.dtbo|' /boot/uEnv/uEnv.txt
grep -n 'csi0-imx415' /boot/uEnv/uEnv.txt     # 应看到一行没有 # 开头
sudo reboot
```

> 也可以手写通用版 `rk356x-lubancat-csi0-imx415-overlay.dtbo`（boot.img 的 `dtb/overlay/` 里也有）；
> SDK 的 uEnv 注释行给的是固定 4K@15fps 版本，建议先用它。
> 若板卡是 LubanCat-2，uEnv 是 `uEnvLubanCat2.txt`；文件位置相同（都通过 `/boot/uEnv/uEnv.txt` 软链）。

**rk3576（LubanCat-3、cam0）**：

```bash
ls -l /boot/uEnv/uEnv.txt                     # 首启后应指向 uEnvLubanCat3.txt
# cam0（uEnvLubanCat3.txt 第 57 行附近）；本次验证板用的是 cam1（第 65 行附近，4K@15fps）
sudo sed -i 's|^#dtoverlay=/dtb/overlay/rk3576-lubancat-3-cam1-imx415-3840x2160-15fps-overlay.dtbo|dtoverlay=/dtb/overlay/rk3576-lubancat-3-cam1-imx415-3840x2160-15fps-overlay.dtbo|' /boot/uEnv/uEnv.txt
grep -n 'cam[01]-imx415' /boot/uEnv/uEnv.txt   # 应看到对应那一行没有 # 开头
sudo reboot
```

> rk3576 的 `dtb/overlay/` 里还有 `rk3576-lubancat-3-cam0-imx415-1080p-overlay.dtbo`、
> `...-1920x1080-60fps-overlay.dtbo` 和通用版 `...-cam0-imx415-overlay.dtbo`；
> uEnv 注释行给的是 4K@30fps 版本，建议先用它。LubanCat-3IO 的 uEnv 是 `uEnvLubanCat3IO.txt`，
> overlay 同系列（按实际文件替换）。rk3576 的 imx415 IQ **与 rk3588 相同**（`CMK-OT2022-PX1...`）。

**rk3588（LubanCat-5、cam0）**：

```bash
ls -l /boot/uEnv/uEnv.txt                     # 首启后应指向 uEnvLubanCat5.txt
# 取消注释 cam0 的 imx415 overlay（uEnvLubanCat5.txt 第 57 行附近）
sudo sed -i 's|^#dtoverlay=/dtb/overlay/rk3588-lubancat-5-cam0-imx415-3840x2160-30fps-overlay.dtbo|dtoverlay=/dtb/overlay/rk3588-lubancat-5-cam0-imx415-3840x2160-30fps-overlay.dtbo|' /boot/uEnv/uEnv.txt
grep -n 'cam0-imx415' /boot/uEnv/uEnv.txt      # 应看到一行没有 # 开头
sudo reboot
```

> rk3588 的 uEnv 里 cam0 段有两行 imx415：`...-imx415-3840x2160-30fps-overlay.dtbo`（推荐先用）
> 和 `...-imx415-1920x1080-60fps-overlay.dtbo`；boot.img 的 `dtb/overlay/` 里还有通用版
> `rk3588-lubancat-5-cam0-imx415-overlay.dtbo`。其他板型/口（LubanCat-4、5IO、cam1~cam5）按名字对应替换。
> 注意 rk3588 的 imx415 IQ 文件名与 rk3568 不同（见下方「已知限制」）。

重启后确认 sensor 被识别、摄像头设备出现：

```bash
dmesg | grep -iE 'imx415|rkisp|rkcif'
ls /dev/media*
# mainpath 节点按 sysfs 名字找（不同 SoC/口编号不同）：rk356x 是 /dev/video0，rk3576 cam1 实测是 /dev/video11
for v in /sys/class/video4linux/video*; do [ "$(cat $v/name)" = rkisp_mainpath ] && echo /dev/$(basename $v); done
```

## 预期输出

构建期（`MEDIA_STACK=all`）：

```
[media][OK]   librga2 = 2.2.0-1
[media][OK]   ldconfig 可见 RGA 库: librga.so.2 -> /usr/lib/aarch64-linux-gnu/librga.so.2.1.0
[media][OK]   librga 依赖完整（ldd 无 not found）
[media][OK]   librockchip-mpp1 = 1.5.0-1
[media][OK]   ldconfig 可见 MPP 库: librockchip_mpp.so.0 -> /usr/lib/aarch64-linux-gnu/librockchip_mpp.so.0
[media][OK]   librockchip_mpp 依赖完整（ldd 无 not found）
[media][OK]   测试工具 /usr/bin/mpp_info_test
[media][OK]   测试工具 /usr/bin/mpi_dec_test
[media][OK]   测试工具 /usr/bin/mpi_enc_test
[media][OK]   gst-rockchip 插件 libgstrockchipmpp.so 已安装
[media][OK]   gst-inspect-1.0 rockchipmpp 可加载
[media][OK]   librknnrt.so 已安装（librknnrt version: 2.3.0 ...）
[media][OK]   librknnrt.so 依赖完整（ldd 无 not found）
[media][OK]   测试工具 /usr/bin/rknn_common_test
[media][OK]   模型 /usr/share/model/RK3566_RK3568/mobilenet_v1.rknn
[media][OK]   camera-engine-rkaiq = 6.9.0
[media][OK]   /usr/bin/rkaiq_3A_server
[media][OK]   IQ 文件 /etc/iqfiles/*.json: 36 个
[media][OK]   imx415 的 IQ 文件: imx415_CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU.json
[media][OK]   ldconfig 可见 librkaiq.so
[media][OK]   librkaiq.so 依赖完整（ldd 无 not found）
[media][OK]   rkaiq_3A.service 已 enable（sysinit.target.wants）
[media][OK]   工具 /usr/bin/v4l2-ctl
[media][OK]   工具 /usr/bin/media-ctl
```

## 已知限制与注意

- **包覆盖范围**：rk3588、rk3576、rk356x 的 `rga` / `vpu` / `npu` / `camera` 都已入库（rk3576 已在 LubanCat-3 上验证，见 [media-rk3576.md](media-rk3576.md)）。
  其中 NPU 的 `rknpu2.tar`（32MB，一个包带四颗 SoC 的模型）只在 `packages/media/rk356x/npu/` 放一份，
  rk3588 / rk3576 不重复入库，阶段 2.6 的 `media_src()` 在 `<SOC>/npu` 缺包时回退到 `rk356x/npu`。
- **imx415 的 IQ 文件**：rk3588 与 rk3576 同为 `imx415_CMK-OT2022-PX1_IR0147-50IRC-8M-F20.json`
  （rk3568 是 `imx415_CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU.json`，料号不同）。rk3588 的 rkaiq 包共 14 个 IQ，
  rk3576 是 12 个（另带 `dumpcam`）。
- **GStreamer 插件只有解码元素**：`gstreamer1.0-rockchip1` 1.14-4 实际只提供 3 个元素 ——
  `mppvideodec`（H.264/H.265/VP9 等解码）、`mppjpegdec`、`mppvpxalphadecodebin`，**没有 `mpph264enc`
  之类的编码元素**（SDK 测试脚本里 `mpph264enc` 的命令在这个包上跑不起来：`no element "mpph264enc"`）。
  硬编用 MPP demo：`mpi_enc_test -w 1920 -h 1080 -t 7 -n 30 -o out.h264`；硬解用 `mpi_dec_test` 或
  `gst-launch filesrc ... ! h264parse ! mppvideodec ! fakesink`。
  镜像里是 Kali 的 GStreamer 1.28，插件是 Debian 12 编译的，但在 rk356x 上实测 `gst-inspect-1.0 rockchipmpp`
  与 `mppvideodec` 均可正常加载/解码（构建期仍对 `gst-inspect` 失败只告警）。
- **RGA 的 `imresize()` 在 rk3566 上不可用**：librga 2.2.0 的 `imresize()`/`imresize_t()` 对 1920×1080
  缩放会触发 RGA 硬件 timeout（dmesg `ID[n]: job hardware has timeout ... reset core`）随后进程 SIGSEGV
  （rc=139）；小尺寸（1280×720→640×360、640×480→320×240）虽返回成功，但只写了部分输出（dst 其余为 0）。
  用底层 `improcess(src, dst, pat, sr, dr, prect, 0)` 带 `sr`/`dr` 显式框则 1080p 缩放与全幅输出都正常。
  `scripts/media-tests/rga_check.c` 已改用 `improcess`；自己写 RGA 代码时同样别用 `imresize`。
- **摄像头设备节点直接用 `/dev/video0`**：rk356x 上 `rkisp_mainpath` 就是 `/dev/video0`
  （`/sys/class/video4linux/video0/name` 可核对）。按用户决定**不使用** SDK 的
  `88-rockchip-camera.rules`（`/dev/video-camera0` 软链），镜像里已去掉该规则；
  `profile.d/gst.sh` 的 `GST_V4L2SRC_DEFAULT_DEVICE` 也改为 `/dev/video0`。
  `check-media.sh` 按 sysfs 里的 `rkisp_mainpath` 找节点（不写死编号，失败再退 v4l2-ctl 列表）。
- **dmesg 里的 `failed` 行大多是开机正常提示**：`Looking up *-supply property ... failed`、
  `Failed to get leakage`、`Get hdr mode/capture_mode failed`、`IRQ npu_irq not found`、imx415 首次
  `s_stream` 的 `write reg array error`（驱动 sleep 30ms 重试自愈）等。`check-media.sh` 用 `dmesg_errs()`
  过滤这些行，剩下的只作 WARN（历史手动测试残留也会在里面，`dmesg -C` 后重跑可排除）。
- **imx415 的 IQ 文件只有一份**（`imx415_CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU.json`）。模组料号不同可能
  导致 rkaiq 匹配不到（AE/AWB 异常）；换模组时从 SDK 的 rk3568 rkaiq 包里找对应 json 补进
  `packages/media/rk356x/camera/` 所在 deb（或板上临时拷到 `/etc/iqfiles/`）。
- **摄像头 GUI 用 `guvcview`（不是 SDK 的 cheese）**：Kali 源里没有 cheese，而 SDK 的 `cheese 43.0-1`
  依赖 Debian 12 的 clutter 栈（`libclutter-gtk-1.0-0`、`libclutter-gst-3.0-0`、`libgnome-desktop-3-20`、
  `gnome-video-effects`、`gstreamer1.0-clutter-3.0`），Kali rolling 已把这些移除/改名，装不上，
  所以按用户决定改用 Kali 源的 `guvcview 2.2.2`（随 `camera` 模块装）。桌面里以 `cat` 运行
  `guvcview -d /dev/video0`（或从菜单「摄像头」打开）；若画面格式不对，在 guvcview 的
  Video 选项里把 pixel format 选 NV12。它不带 SDK 的 MPP 硬编补丁，录像走软件编码。
- **摄像头 overlay 不在镜像里**：见上面「手工启用设备树 overlay」。
- **NPU 版本匹配**：`librknnrt` 2.3.0 与内核 rknpu 驱动版本必须匹配；`check-media.sh --module npu`
  失败时先看 `/sys/kernel/debug/rknpu/version`。
- **udev 权限**：`overlay/etc/udev/rules.d/99-rockchip-media.rules` 把 RGA/VPU/dma-heap 节点设为
  `root:video 0660`；
  `overlay/etc/profile.d/gst.sh` 提供 RK 的 GStreamer 环境变量（登录 shell 生效）。
- 旧的 `packages/arm64/` 多媒体 deb 已按计划书移除；`packages/arm64/` 只留 `rktoolkit` 与 `fire_config_special`。
