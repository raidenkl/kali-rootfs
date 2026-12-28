# packages/media —— 多媒体用户态包（按 SoC / 模块分目录）

本目录**只被 `MEDIA_STACK` 启用时使用**（见仓库根 `config/media-stack.conf`）。
里面的 `*.deb` 在构建的「多媒体能力栈」阶段（2.6）装进 rootfs，装完即删、不进镜像；
`*.tar`（目前是 `rknpu2.tar`）解包到 rootfs 的 `/`。
`MEDIA_STACK=none` 时本目录完全不参与构建。

## 目录结构与当前状态

```
packages/media/
├── rk3588/
│   ├── rga/          librga2 + librga-dev（三颗 SoC 同一份 arm64 包）
│   ├── vpu/          mpp 1.5.0 四个 deb + gstreamer1.0-rockchip1（三颗 SoC 同一份）
│   ├── npu/          只有 README —— rknpu2.tar 复用 rk356x/npu（不重复入库，省 32MB）
│   └── camera/       camera_engine_rkaiq_rk3588（6.9.0，14 个 IQ）
├── rk3576/
│   ├── rga/          与 rk3588 同一份 arm64 包
│   ├── vpu/          与 rk3588 同一份 mpp/gst 包
│   ├── npu/          只有 README —— 同样复用 rk356x/npu 的 rknpu2.tar（模型取 RK3576/）
│   └── camera/       camera_engine_rkaiq_rk3576（6.9.0，12 个 IQ，多一个 dumpcam）
└── rk356x/
    ├── rga/          与 rk3588 同一份 arm64 包
    ├── vpu/          与 rk3588 同一份 mpp/gst 包
    ├── npu/          rknpu2.tar（32MB，四颗 SoC 模型共用；rk3588 / rk3576 也用它）
    └── camera/       camera_engine_rkaiq_rk3568（6.9.0，36 个 IQ）
```

| SoC | 模块 | 包 | 状态 |
|---|---|---|---|
| rk3588 | `rga` | `librga2` + `librga-dev` 2.2.0-1 | 已入库（待板上验收） |
| rk3588 | `vpu` | mpp 1.5.0 四个 deb + gstreamer1.0-rockchip1 1.14-4 | 已入库（待板上验收） |
| rk3588 | `npu` | 复用 `rk356x/npu/rknpu2.tar`（阶段 2.6 `media_src()` 回退） | 已入库（待板上验收） |
| rk3588 | `camera` | `camera_engine_rkaiq_rk3588_arm64.deb` 6.9.0 | 已入库（待板上验收） |
| rk356x | `rga` | 同 rk3588 | 已入库，板上已验证 |
| rk356x | `vpu` | 同 rk3588 | 已入库，板上已验证 |
| rk356x | `npu` | `rknpu2.tar`（32MB） | 已入库，板上已验证 |
| rk356x | `camera` | `camera_engine_rkaiq_rk3568_arm64.deb` 6.9.0 | 已入库，板上已验证 |
| rk3576 | `rga` | 同 rk3588 | 已入库（待板上验收） |
| rk3576 | `vpu` | 同 rk3588 | 已入库（待板上验收） |
| rk3576 | `npu` | 复用 `rk356x/npu/rknpu2.tar`（模型取 `RK3576/`） | 已入库（待板上验收） |
| rk3576 | `camera` | `camera_engine_rkaiq_rk3576_arm64.deb` 6.9.0（12 个 IQ + `dumpcam`） | 已入库（待板上验收） |

新增模块/SoC 时的约定（与 `packages/gpu/` 一致）：

- 只从 `packages/media/<SOC>/<module>/` 取包（`*.deb` 用 apt 安装，`*.tar` 解包到 `/`），不跨目录混放；
  唯一例外是 `npu`：如果 `<SOC>/npu/` 为空，阶段 2.6 会回退用 `rk356x/npu/` 的 `rknpu2.tar`（一个包带四颗 SoC 模型）；
- 每个子目录放一份 `README.md`，写清来源、版本、sha256、许可证、适用 SoC；
- 构建时 `MEDIA_STACK` 里列出的模块缺包会直接报错中止（不会产出"半套"镜像）。

## 来源

- 统一取自 LubanCat SDK 服务器：`/home/dev/LubanCat_SDK/debian12/packages/arm64/`
  （`rga2/`、`mpp/`、`gst-rkmpp/`、`rkaiq/`、`rknpu2/`，按计划书 §2.2 筛选）。

## 与旧 `packages/arm64/` 的关系

旧目录里 rk3588 时期的 `camera_engine_rkaiq_rk3588`（5.0x4.1）、`camera_engine_rkisp`
（2.2.0）、老的 mpp/demo 等多媒体 deb 已移除，改用 SDK 的 6.9.0 rkaiq 与新包放进本目录；
`packages/arm64/` 现在只保留非多媒体件（`rktoolkit`、`fire_config_special`）。
