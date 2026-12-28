# packages/media/rk3576/camera —— 摄像头 3A（RKAIQ，rk3576）

供 `MEDIA_STACK` 含 `camera` 且 `SOC=rk3576` 时安装（`camera` 自动隐含 `rga`）。
来源：LubanCat SDK `/home/dev/LubanCat_SDK/debian12/packages/arm64/rkaiq/camera_engine_rkaiq_rk3576_arm64.deb`。

| 文件 | 包名 | 版本 | 大小 | sha256 |
|---|---|---|---|---|
| `camera_engine_rkaiq_rk3576_arm64.deb` | camera-engine-rkaiq | 6.9.0 | 1,980,264 B | `bdad07ecfccaf889fc1d6542d6b51431796e73af5ec83c7651486f58f17bcb0e` |

内容（比 rk3588/rk3568 多一个 `dumpcam` 工具，IQ 为 12 个）：

- `/usr/bin/rkaiq_3A_server`、`rkaiq_tool_server`、**`dumpcam`**；`/usr/lib/librkaiq.so` 等
- `/etc/iqfiles/*.json`：**12 个**传感器 IQ 文件；**imx415 只有一份**：
  `imx415_CMK-OT2022-PX1_IR0147-50IRC-8M-F20.json`（与 rk3588 同料号，区别于 rk3568 的 `...FG3...` 那份）
- `rkaiq_3A.service`（deb 自带 `sysinit.target.wants` 软链）

构建期（阶段 2.6）另外从 Kali 源装 `v4l-utils`、`psmisc`、`guvcview`（摄像头 GUI）。

rk3576 内核对应：ISP 为 `VIDEO_ROCKCHIP_ISP_VERSION_V39`（ISP39，另有 `ISPP`、`VPSS` 节点），
与 rk356x/rk3588 的 ISP 代际不同；节点名与 rkaiq 适配情况以板上实测为准。

**设备树 overlay 不在这个包里**：LubanCat-3 的 uEnv 里 cam0 段目前是注释状态，imx415 需要启用
`rk3576-lubancat-3-cam0-imx415-3840x2160-30fps-overlay.dtbo`，步骤见 `docs/media.md`
「摄像头（imx415）首次使用前」的 rk3576 小节。

板上验收：`sudo bash scripts/check-media.sh --module camera`。
