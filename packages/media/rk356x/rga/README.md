# packages/media/rk356x/rga —— RGA 2D 加速用户态（rk3566 / rk3568）

供 `MEDIA_STACK` 含 `rga` 且 `SOC=rk356x` 时安装。文件与 `packages/media/rk3588/rga/` 完全相同：

| 文件 | 版本 | 大小 | sha256 |
|---|---|---|---|
| `librga2_2.2.0-1_arm64.deb` | 2.2.0-1 | 77,300 B | `94e87780bafcde5c633e52f135f2ede22c7fc55a215aa0e8b52a5e3f237847ba` |
| `librga-dev_2.2.0-1_arm64.deb` | 2.2.0-1 | 24,144 B | `4d6a7384f3bda750fe6bce341a31095f171ffeb6ca6e2175030e9cf43375b5e8` |

- 来源：LubanCat SDK `/home/dev/LubanCat_SDK/debian12/packages/arm64/rga2/`（2026-12-26）。
  librga 是按 arm64 通用发布的（不按 SoC 分包），SDK 对 rk356x/rk3576/rk3588 都装同一份 `rga2/*.deb`；
  这里按仓库"按 SoC 分目录"的约定各放一份，便于以后某颗 SoC 单独换版本。
- 上游：<https://github.com/rockchip-linux/linux-rga>；许可证 Apache-2.0。
- 内核对应：`/dev/rga`（rk356x defconfig 里 `ROCKCHIP_MULTI_RGA=y` + `VIDEO_ROCKCHIP_RGA=y`）。

板上验收：`sudo bash scripts/check-media.sh --module rga`。
