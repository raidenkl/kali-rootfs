# packages/media/rk3588/npu —— NPU 推理（RKNN2，rk3588）

供 `MEDIA_STACK` 含 `npu` 且 `SOC=rk3588` 时安装。

**本目录不重复放 `rknpu2.tar`**：一个 `rknpu2.tar` 里就带四颗 SoC 的模型
（`/usr/share/model/{RK3588,RK3576,RK3566_RK3568,RK3562}/mobilenet_v1.rknn`），
rk3568 与 rk3588 用的是同一份包（librknnrt 2.3.0 / rknn_common_test / rknn_server）。
按用户决定（2026-12-28，省 32MB）直接复用 `packages/media/rk356x/npu/rknpu2.tar`
（sha256 `f017ec82…`，33,239,040 B）；`scripts/build-rootfs.sh` 阶段 2.6 的 `media_src()`
在 `rk3588/npu/` 没有包时自动回退到 `rk356x/npu/`。

rk3588 用 tar 里的 `RK3588/mobilenet_v1.rknn` 模型；内核对应 `CONFIG_ROCKCHIP_RKNPU=y`。
板上验收：`sudo bash scripts/check-media.sh --module npu`。
