# packages/media/rk3588/rga —— RGA 2D 加速用户态

供 `MEDIA_STACK` 含 `rga` 且 `SOC=rk3588` 时安装。

| 文件 | 版本 | 大小 | sha256 | 说明 |
|---|---|---|---|---|
| `librga2_2.2.0-1_arm64.deb` | 2.2.0-1 | 77,300 B | `94e87780bafcde5c633e52f135f2ede22c7fc55a215aa0e8b52a5e3f237847ba` | 运行库 `librga.so.2.1.0` |
| `librga-dev_2.2.0-1_arm64.deb` | 2.2.0-1 | 24,144 B | `4d6a7384f3bda750fe6bce341a31095f171ffeb6ca6e2175030e9cf43375b5e8` | 头文件（`/usr/include/rga/im2d.h` 等）与 `librga.pc`；`check-media.sh` 的实测程序要编译，故一并装入 |

- 来源：LubanCat SDK `/home/dev/LubanCat_SDK/debian12/packages/arm64/rga2/`（2026-12-26 拷贝）。
  注意旧 `packages/arm64/` 里那份同名 `librga2_2.2.0-1` 与 SDK 这份**不是同一个文件**
  （sha256 不同），已按用户要求换成 SDK 版本。
- 上游：<https://github.com/rockchip-linux/linux-rga>；许可证 Apache-2.0（见包内 `copyright`）。
- 内核对应：`/dev/rga`（rk3588 内核 defconfig 里 `ROCKCHIP_MULTI_RGA=y` + `VIDEO_ROCKCHIP_RGA=y`，
  另有 `ROCKCHIP_RGA_PROC_FS=y`）。

## 验收

板上跑 `sudo bash scripts/check-media.sh --module rga`（会编译运行 `scripts/media-tests/rga_check.c`）：
L1 设备节点、L2 库与 `ldd`、L3 1080p RGBA 搬运、RGBA→NV12、1080p→720p 缩放、dma-heap dmabuf 路径与耗时。
