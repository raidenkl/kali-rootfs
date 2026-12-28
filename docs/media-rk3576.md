# rk3576 多媒体差异记录（相对 rk3588）

对应计划书 §7.7「阶段 5：rk3576」的差异页。验证板：LubanCat-3（cam0，imx415）；
内核：`6.1.99-rk3576`（SDK 12-28 编的 `6.1.99-rk3576-23`）；镜像：`SOC=rk3576 GPU_STACK=libmali MEDIA_STACK=all`。

## 包与能力对照

| 项 | rk3588 | rk3576 | 说明 |
|---|---|---|---|
| 内核 | `6.1.99-rk3588` | `6.1.99-rk3576` | `rockdev/` boot 三件套与 `linux-image.deb` 必须同一次编译 |
| RGA | `librga2` 2.2.0-1 + `librga-dev` | 同左（同一份 deb） | 内核 `ROCKCHIP_MULTI_RGA` + `VIDEO_ROCKCHIP_RGA`；rk3588 多 `ROCKCHIP_RGA_PROC_FS` |
| VPU / MPP | mpp 1.5.0 四个 deb + `gstreamer1.0-rockchip1` 1.14-4 | 同左（同一份 deb） | 内核均含 `RKVDEC2`/`RKVENC2`/`VDPU`/`JPGENC`/`AV1DEC`；**rk3576 另有 `VIDEO_ROCKCHIP_VPSS`**（视频后处理 IP） |
| NPU | `librknnrt` 2.3.0，模型 `RK3588/mobilenet_v1.rknn` | 同左，模型 `RK3576/mobilenet_v1.rknn` | 共用 `packages/media/rk356x/npu/rknpu2.tar` |
| 摄像头 3A | `camera_engine_rkaiq_rk3588` 6.9.0：14 个 IQ | `camera_engine_rkaiq_rk3576` 6.9.0：**12 个 IQ**，多 `/usr/bin/dumpcam` | imx415 IQ 同名：`imx415_CMK-OT2022-PX1_IR0147-50IRC-8M-F20.json` |
| ISP | `VIDEO_ROCKCHIP_ISP=y` | `VIDEO_ROCKCHIP_ISP=y`（`ISP_VERSION_V39`，另有 `ISPP`） | 节点/拓扑以板上 `media-ctl -p` 为准 |
| GPU（非多媒体） | `GPU_STACK=both`（libmali valhall + panfork） | 只能 `none|libmali`（bifrost-g52-g24p0，panfork 在 G52 上崩溃） | 见 [packages/gpu/README.md](../packages/gpu/README.md) |
| 摄像头 overlay | `rk3588-lubancat-5-cam0-imx415-3840x2160-30fps-overlay.dtbo` | `rk3576-lubancat-3-cam0-imx415-3840x2160-30fps-overlay.dtbo` | uEnv：`uEnvLubanCat5.txt` vs `uEnvLubanCat3.txt`（第 57 行附近），手工取消注释 |

## 待验证项（按计划书 §7.7）

- [ ] `check-media.sh --module rga`：L1 `/dev/rga` 权限、L3 搬运/转格式/缩放/dmabuf
- [ ] `check-media.sh --module vpu`：`mpp_info_test`、1080p H.264 编解码、gst `mppvideodec`
- [ ] `AV1` 硬解与 8K/高分辨率实测（确认 MPP 1.5.0 对 rk3576 新 VPU 的支持，计划书 §8 风险 5）
- [ ] `check-media.sh --module npu`：`iommu`/驱动版本、`rknn_common_test ... 10` 与实测 fps
- [ ] `check-media.sh --module camera`：imx415 overlay 启用、ISP 节点（`rkisp_mainpath`）、`v4l2-ctl` 抓 5 帧、`rkaiq_3A.service`
- [ ] `dumpcam` 是否可用 / 是否需要文档说明
- [ ] `VIDEO_ROCKCHIP_VPSS` 是否有用户态入口需要单独测（计划书 §7.7 差异项）

上板结果回填到本页（命令、版本、帧率/耗时、失败现象）。
