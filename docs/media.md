# 多媒体能力（RGA / VPU / NPU / 摄像头 3A）

状态（2026-12-26）：**计划书阶段 1 —— 只实现了 RGA**（rk3588 与 rk356x；rk3576 阶段 5 补）。
VPU、NPU、摄像头 3A 在后续阶段（见 [multimedia-adaptation-plan.md](multimedia-adaptation-plan.md)）。

## 开关与构建

开关在 `config/media-stack.conf`，优先级：环境变量 > 文件 > `none`。

| `MEDIA_STACK` | 装什么 | 当前状态 |
|---|---|---|
| `none`（默认） | 不装 | 可用 |
| `rga` | `packages/media/<SOC>/rga/*.deb`（librga2 + librga-dev） | rk3588 / rk356x 已实现（rk3576 阶段 5） |
| `vpu` / `npu` / `camera` | — | 阶段 2–4 |
| `all` | 等价 `rga vpu npu camera` | 同上（当前会因缺包报错） |

`camera` 会隐含补上 `rga`。可以空格分隔多个模块，例如 `MEDIA_STACK="rga vpu"`。

```bash
# Docker
SOC=rk3588 MEDIA_STACK=rga bash build/docker/build.sh

# 裸机 / 增量
sudo SOC=rk3588 MEDIA_STACK=rga INCREMENTAL=1 bash scripts/build-rootfs.sh
```

构建脚本在「阶段 2.6（多媒体能力栈）」处理：把 `packages/media/<SOC>/<module>/*.deb`
拷进 chroot 用 `apt-get install` 安装（不吞失败），并做构建期自证：

- `librga2` 已安装且版本为 2.x；`ldconfig -p` 可见 `librga.so`；`ldd` 无 `not found`；
- 任一项不过 → `[media][FATAL]` 并中止构建。

改动过 `build-rootfs.sh` 的该段命令后需要清指纹才会重跑：

```bash
rm -f build/.build-state/stages/media.done build/.build-state/stages/media.fp
```

## 板上自检：`scripts/check-media.sh`

```bash
sudo bash scripts/check-media.sh                  # 全部模块（目前只有 rga）
sudo bash scripts/check-media.sh --module rga     # 只查 RGA
sudo bash scripts/check-media.sh --no-test        # 只做静态检查
```

脚本自带分层（与 `check-gpu.sh` 同思路）：

| 层 | 查什么 |
|---|---|
| L1 | dmesg 中 rga 行（有无 error）、`/dev/rga` 节点与权限（`660 root:video`）、`/boot/config-*` 里 RGA 配置 |
| L2 | `librga2` 版本、`ldconfig -p` 命中、`ldd` 无缺失 |
| L3 | 编译并运行 `scripts/media-tests/rga_check.c`：1080p RGBA 搬运逐字节比对、RGBA→NV12 转换（上白下黑验证 Y/UV）、NV12 1920×1080→1280×720 缩放、dma-heap dmabuf 导入（`wrapbuffer_fd`）、搬运/缩放耗时 |

跑 L3 需要板上有 `gcc` 与 `librga-dev`（镜像里已装 `gcc`；`librga-dev` 随 `MEDIA_STACK=rga` 装上）。
把 `scripts/check-media.sh` 与 `scripts/media-tests/rga_check.c` 两个文件拷到板卡（保持相对路径
`scripts/media-tests/` 不变），或直接在仓库里 `scp`。

## 预期输出

构建期：

```
[media][OK]   librga2 = 2.2.0-1
[media][OK]   ldconfig 可见 RGA 库: librga.so.2 -> /usr/lib/aarch64-linux-gnu/librga.so.2.1.0
[media][OK]   librga 依赖完整（ldd 无 not found）
```

板上：

```
== RGA — L1 内核与设备节点 ==
  [OK]   /dev/rga 存在: crw-rw---- root video
  [OK]   /dev/rga 权限 660 root:video
== RGA — L3 实测（rga_check） ==
    [PASS] copy 1080p RGBA8888 : memcmp ok
    [PASS] cvt RGBA8888 → NV12 : Y_top=235 Y_bot=16 UV=128
    [PASS] scale NV12 1080p → 720p : Y_top=235 Y_bot=16
    [PASS] dmabuf (dma-heap) RGBA → NV12 : heap=/dev/dma_heap/system Y_top=235 Y_bot=16
```

## 已知限制与注意

- `rga` 目前有 `packages/media/rk3588/rga/` 与 `packages/media/rk356x/rga/`（同一份 arm64 包）；
  `SOC=rk3576` 配 `MEDIA_STACK=rga` 会因缺包在构建期直接报错（阶段 5 补齐）。
- `librga-dev` 一起装是为了板上能编译 `rga_check.c`；不需要在板子上编译时可以只保留 `librga2`。
- `/dev/rga` 的权限由 `overlay/etc/udev/rules.d/99-rockchip-media.rules` 设为 `root:video 0660`
  （`cat` 用户已在 `video` 组）；后续 VPU/NPU/摄像头阶段会在同一文件追加对应规则。
- 旧 `packages/arm64/` 里的多媒体 deb（rkaiq 5.0x4.1、rkisp 2.2.0、老 mpp/demo 等）已按计划书移除；
  后续阶段会从 SDK 取新版（rkaiq 6.9.0 等）放进 `packages/media/`。
