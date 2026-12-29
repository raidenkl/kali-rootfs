# rk3576 多媒体差异记录（相对 rk3588）

对应计划书 §7.7「阶段 5：rk3576」的差异页。

验证环境：LubanCat-3（cam1，imx415），内核 `6.1.99-rk3576 #24`（SDK 12-28 物料，boot.img 与
linux-image deb 分别为 #24 / #23，release 串一致，板上 253 个 ko 正常加载）；
镜像 `SOC=rk3576 GPU_STACK=libmali MEDIA_STACK=all`，`update.img` md5 `70a7d11cbac66a7af830dabc559e1df6`。
2026-12-29 上板运行 `scripts/check-media.sh`：**OK=52 WARN=1 FAIL=0**（唯一 WARN 为 `/dev/rknpu`
节点不存在，该内核不注册此节点，NPU 以 debugfs 与实测为准）。

## 包与能力对照

| 项 | rk3588 | rk3576 | 说明 |
|---|---|---|---|
| 内核 | `6.1.99-rk3588` | `6.1.99-rk3576` | `rockdev/` boot 三件套与 `linux-image.deb` 必须同一次编译 |
| RGA | `librga2` 2.2.0-1 + `librga-dev` | 同左（同一份 deb） | 内核 `ROCKCHIP_MULTI_RGA` + `VIDEO_ROCKCHIP_RGA`；rk3588 多 `ROCKCHIP_RGA_PROC_FS`；rk3576 实测 `RGA_2_PRO`（hw 3.e） |
| VPU / MPP | mpp 1.5.0 四个 deb + `gstreamer1.0-rockchip1` 1.14-4 | 同左（同一份 deb） | 内核均含 `RKVDEC2`/`RKVENC2`/`VDPU`/`JPGENC`/`AV1DEC`；**rk3576 另有 `VIDEO_ROCKCHIP_VPSS`** |
| NPU | `librknnrt` 2.3.0，模型 `RK3588/mobilenet_v1.rknn` | 同左，模型 `RK3576/mobilenet_v1.rknn` | 共用 `packages/media/rk356x/npu/rknpu2.tar`；rk3576 驱动 `rknpu 0.9.8` |
| 摄像头 3A | `camera_engine_rkaiq_rk3588` 6.9.0：14 个 IQ | `camera_engine_rkaiq_rk3576` 6.9.0：**12 个 IQ**，多 `/usr/bin/dumpcam` | imx415 IQ 同名：`imx415_CMK-OT2022-PX1_IR0147-50IRC-8M-F20.json` |
| ISP | `VIDEO_ROCKCHIP_ISP=y` | `VIDEO_ROCKCHIP_ISP=y`（`ISP_VERSION_V39`，另有 `ISPP`） | rk3576 实测 `rkisp-vir1`，`rkisp_mainpath` 为 `/dev/video11`（cam1） |
| GPU（非多媒体） | `GPU_STACK=both`（libmali valhall + panfork） | 只能 `none|libmali`（bifrost-g52-g24p0，panfork 在 G52 上崩溃） | 见 [packages/gpu/README.md](../packages/gpu/README.md) |
| 摄像头 overlay | `rk3588-lubancat-5-cam0-imx415-3840x2160-30fps-overlay.dtbo` | `rk3576-lubancat-3-cam1-imx415-3840x2160-15fps-overlay.dtbo`（本次验证用 cam1） | uEnv：`uEnvLubanCat5.txt` vs `uEnvLubanCat3.txt`（cam0 第 57 行 / cam1 第 65 行），手工取消注释 |

## 上板实测结果（LubanCat-3，2026-12-29）

| 模块 | 结果 | 关键数据 |
|---|---|---|
| RGA | 通过 | `rga_check` ALL PASS：1080p RGBA 搬运 9.05 ms/op（CPU 4.67）、RGBA→NV12、NV12 1080p→720p 缩放 3.90 ms/op（CPU 1.61）、dma-heap dmabuf 路径 |
| VPU | 通过 | 1080p H.264 硬编 30 帧 407,378 B → `mpi_dec_test` 硬解 30 帧；gst `mppvideodec` 硬解通过；4K H.264 10 帧：编 0.386 s / 解 0.104 s；4K H.265 10 帧：编 0.422 s / 解 0.111 s |
| VPU（AV1） | 通过（gst 路径） | `av1parse ! mppvideodec` 解 320×180 AV1 15 帧成功（45 ms，输出 15 帧）；**`mpi_dec_test -t 16777224` 多帧会挂起**（demo 工具对 AV1 原始流的限制，待查；不影响 gst/应用路径） |
| NPU | 通过 | `RKNPU driver v0.9.8`、`librknnrt 2.3.0`、模型 `RK3576/mobilenet_v1.rknn`；`rknn_common_test` 10 次：4.50~4.61 ms/帧（216.87~222.42 FPS），Top1 `0.935059 - 156`（dog） |
| 摄像头 | 通过 | imx415（i2c `4-001a`，cam1）→ `rkisp-vir1`；`rkisp_mainpath=/dev/video11`；`rkaiq_3A.service` active；12 个 IQ；`v4l2-ctl` 抓 640×480 NV12 × 5 帧 = 2,304,000 B；`guvcview` / `dumpcam` 在位 |
| VPSS | 仅确认节点 | V4L2 设备 `rkvpss-offline`（video20）、`rkvpss_scale0~3`（video21~24），dmesg `rkvpss driver version: v00.01.00`；未做功能实测 |
| GPU（附带） | 未重复测 | `GPU_STACK=libmali`（bifrost-g52-g24p0），安装与路径自证通过 |

已知提示（均不影响功能）：

- `rkvenc2` 的 `failed to init opp info / init_opp_table / failed to add venc devfreq`：该内核 rkvenc2
  不走 devfreq，编码实测正常；`rkcif_update_sensor_info: stream[0] get remote sensor_sd failed`：
  开机时未接 sensor 的 csi stream 提示，抓帧正常。两条已加入 `check-media.sh` 的 `dmesg_errs()` 白名单。
- `/dev/rknpu` 节点不存在：内核只注册 `27700000.npu` 的 DRM 卡（`/dev/dri/card1`），NPU 以
  `/sys/kernel/debug/rknpu/version` 与 `rknn_common_test` 为准（`check-media.sh` 仅 WARN）。
- `dmesg -C` 清空后重跑 `check-media.sh` 会多出 4 条「dmesg 里没看到 xxx 相关行」的 WARN，属预期。
- `linux-image.deb`（#23）与 `boot.img`（#24）非同一次编译（SDK 现有物料如此，release 串一致）；
  板上 modules 加载与各模块实测均正常。若后续换内核，保持两者同源即可消除构建期 WARN。

## 计划书 §7.7 待验证项回填

- [x] `check-media.sh --module rga`：L1 `/dev/rga` 权限、L3 搬运/转格式/缩放/dmabuf
- [x] `check-media.sh --module vpu`：`mpp_info_test`、1080p H.264 编解码、gst `mppvideodec`
- [x] AV1 硬解与高分辨率实测：AV1 经 gst `mppvideodec` 可解；4K H.264/H.265 编解码通过（MPP 1.5.0 可用）
- [x] `check-media.sh --module npu`：驱动版本、`rknn_common_test ... 10`（约 217~222 FPS）
- [x] `check-media.sh --module camera`：imx415（cam1）overlay 启用、ISP 节点 `/dev/video11`、`v4l2-ctl` 抓 5 帧、`rkaiq_3A.service`
- [x] `dumpcam`：`/usr/bin/dumpcam` 已随 rkaiq 安装（`--help` 可列出服务）
- [ ] `VIDEO_ROCKCHIP_VPSS`：节点与驱动已存在（video20~24），功能级测试留待后续（无现成测试工具）
