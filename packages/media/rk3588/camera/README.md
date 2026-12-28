# packages/media/rk3588/camera —— 摄像头 3A（RKAIQ，rk3588 / rk3588s）

供 `MEDIA_STACK` 含 `camera` 且 `SOC=rk3588` 时安装（`camera` 自动隐含 `rga`）。
来源：LubanCat SDK `/home/dev/LubanCat_SDK/debian12/packages/arm64/rkaiq/camera_engine_rkaiq_rk3588_arm64.deb`。

| 文件 | 包名 | 版本 | 大小 | sha256 |
|---|---|---|---|---|
| `camera_engine_rkaiq_rk3588_arm64.deb` | camera-engine-rkaiq | 6.9.0 | 2,750,310 B | `a40f56abd9c9cf08d11c29eb330abcb1295ac62a52885727cb1882cb293740f8` |

内容（与 rk3568 同版本，但 IQ 不同）：

- `/usr/bin/rkaiq_3A_server`、`rkaiq_tool_server`，`/usr/lib/librkaiq.so`（装在 `/usr/lib/`）
- `/etc/iqfiles/*.json`：**14 个**传感器 IQ 文件；**imx415 只有一份**：
  `imx415_CMK-OT2022-PX1_IR0147-50IRC-8M-F20.json`
  （注意与 rk3568 的 `imx415_CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU.json` 料号不同）
- `rkaiq_3A.service`（deb 自带 `sysinit.target.wants` 软链）

构建期（阶段 2.6）另外从 Kali 源装 `v4l-utils`、`psmisc`、`guvcview`（摄像头 GUI）。

**设备树 overlay 不在这个包里**：rk3588 的 uEnv 里 cam0 段目前是注释状态，imx415 需要启用
`rk3588-lubancat-5-cam0-imx415-3840x2160-30fps-overlay.dtbo`（LubanCat-5、cam0 为例），步骤见
`docs/media.md`「摄像头（imx415）首次使用前」的 rk3588 小节。

板上验收：`sudo bash scripts/check-media.sh --module camera`。
