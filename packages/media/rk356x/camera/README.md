# packages/media/rk356x/camera —— 摄像头 3A（RKAIQ，rk3566 / rk3568）

供 `MEDIA_STACK` 含 `camera` 且 `SOC=rk356x` 时安装（`camera` 自动隐含 `rga`）。
来源：LubanCat SDK `/home/dev/LubanCat_SDK/debian12/packages/arm64/rkaiq/camera_engine_rkaiq_rk3568_arm64.deb`。

| 文件 | 包名 | 版本 | 大小 | sha256 |
|---|---|---|---|---|
| `camera_engine_rkaiq_rk3568_arm64.deb` | camera-engine-rkaiq | 6.9.0 | 3,585,698 B | `9726ec920317b89163243d4572ddcaed51faf774f541e06715fcd3325923d1a4` |

内容：

- `/usr/bin/rkaiq_3A_server`、`rkaiq_tool_server`，`/usr/lib/librkaiq.so`（注意装在 `/usr/lib/` 而不是 `aarch64-linux-gnu/`）
- `/etc/iqfiles/*.json`：37 个传感器 IQ 文件；**imx415 只有一份**：
  `imx415_CMK-OT1522-FG3_CS-P1150-IRC-8M-FAU.json`
- `rkaiq_3A.service`（`/lib/systemd/system/`），且 deb 已带 `sysinit.target.wants` 软链（开机随 sysinit 启动）
- `/etc/init.d/rkaiq_3A.sh`（service 的启动脚本，stop 分支用 `killall`，故构建期补装 `psmisc`）

构建期（阶段 2.6）另外从 Kali 源装 `v4l-utils`（`v4l2-ctl`/`media-ctl`，Kali 1.32，与镜像里的 `libv4l-0t64` 匹配）。

**设备树 overlay 不在这个包里**：imx415 需要启用 `boot.img` 里的
`/dtb/overlay/rk356x-lubancat-csi0-imx415-overlay.dtbo`（uEnv 里手工加一行 `dtoverlay=`），
步骤见 `docs/media.md`。

板上验收：`sudo bash scripts/check-media.sh --module camera`。
