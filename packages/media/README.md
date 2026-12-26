# packages/media —— 多媒体用户态包（按 SoC / 模块分目录）

本目录**只被 `MEDIA_STACK` 启用时使用**（见仓库根 `config/media-stack.conf`）。
里面的 `*.deb` 在构建的「多媒体能力栈」阶段（2.6）装进 rootfs，装完即删、不进镜像；
`*.tar`（目前是 `rknpu2.tar`）解包到 rootfs 的 `/`。
`MEDIA_STACK=none` 时本目录完全不参与构建。

## 目录结构与当前状态

```
packages/media/
├── rk3588/rga/       librga2 + librga-dev（librga.so.2.1.0）
├── rk356x/
│   ├── rga/          与 rk3588 同一份 arm64 包
│   ├── vpu/          librockchip-mpp1/-dev/vpu0 + rockchip-mpp-demos + gstreamer1.0-rockchip1
│   ├── npu/          rknpu2.tar（librknnrt 2.3.0 + rknn_common_test + 四颗 SoC 模型）
│   └── camera/       camera_engine_rkaiq_rk3568（6.9.0，含 37 个 IQ 文件）
```

| SoC | 模块 | 包 | 状态 |
|---|---|---|---|
| rk3588 | `rga` | `librga2_2.2.0-1_arm64.deb`、`librga-dev_2.2.0-1_arm64.deb` | 已入库 |
| rk356x | `rga` | 同上（同一份 arm64 包） | 已入库 |
| rk356x | `vpu` | `librockchip-mpp1` 等 5 个 deb | 已入库（计划书阶段 2） |
| rk356x | `npu` | `rknpu2.tar`（32 MB） | 已入库（计划书阶段 3） |
| rk356x | `camera` | `camera_engine_rkaiq_rk3568_arm64.deb` | 已入库（计划书阶段 4） |
| rk3588 | `vpu` / `npu` / `camera` | — | 待补（阶段 2–4 的 rk3588 物料） |
| rk3576 | 全部 | — | 待补（阶段 5） |

新增模块/SoC 时的约定（与 `packages/gpu/` 一致）：

- 只从 `packages/media/<SOC>/<module>/` 取包（`*.deb` 用 apt 安装，`*.tar` 解包到 `/`），不跨目录混放；
- 每个子目录放一份 `README.md`，写清来源、版本、sha256、许可证、适用 SoC；
- 构建时 `MEDIA_STACK` 里列出的模块缺包会直接报错中止（不会产出"半套"镜像）。

## 来源

- 统一取自 LubanCat SDK 服务器：`/home/dev/LubanCat_SDK/debian12/packages/arm64/`
  （`rga2/`、`mpp/`、`gst-rkmpp/`、`rkaiq/`、`rknpu2/`，按计划书 §2.2 筛选）。

## 与旧 `packages/arm64/` 的关系

旧目录里 rk3588 时期的 `camera_engine_rkaiq_rk3588`（5.0x4.1）、`camera_engine_rkisp`
（2.2.0）、老的 mpp/demo 等多媒体 deb 已移除，改用 SDK 的 6.9.0 rkaiq 与新包放进本目录；
`packages/arm64/` 现在只保留非多媒体件（`rktoolkit`、`fire_config_special`）。
