# packages/media/rk3588/vpu —— 视频编解码（VPU / MPP，rk3588 / rk3588s）

供 `MEDIA_STACK` 含 `vpu` 且 `SOC=rk3588` 时安装。**与 `packages/media/rk356x/vpu/` 是同一份文件**
（MPP 1.5.0 与 gstreamer1.0-rockchip1 1.14-4 按 arm64 通用发布，rk3588 也是这套）；来源：
LubanCat SDK `/home/dev/LubanCat_SDK/debian12/packages/arm64/` 的 `mpp/` 与 `gst-rkmpp/`。

| 文件 | 包名 | 版本 | 大小 | sha256（前 16 位） |
|---|---|---|---|---|
| `librockchip-mpp1_1.5.0-1_arm64.deb` | librockchip-mpp1 | 1.5.0-1 | 785,608 B | `6a00cd23eb8ac59b` |
| `librockchip-mpp-dev_1.5.0-1_arm64.deb` | librockchip-mpp-dev | 1.5.0-1 | 50,716 B | `f0edadc4a295cbf7` |
| `librockchip-vpu0_1.5.0-1_arm64.deb` | librockchip-vpu0 | 1.5.0-1 | 33,776 B | `6219b9b5ea93b8fc` |
| `rockchip-mpp-demos_1.5.0-1_arm64.deb` | rockchip-mpp-demos | 1.5.0-1 | 111,164 B | `6c4a93716a5746ce` |
| `gstreamer1.0-rockchip1_1.14-4_arm64.deb` | gstreamer1.0-rockchip1 | 1.14-4 | 64,880 B | `e0db29effa664301` |

说明与 rk356x 相同：GStreamer 插件**只有解码元素**（`mppvideodec`/`mppjpegdec`/`mppvpxalphadecodebin`，
没有 `mpph264enc`），硬编用 `mpi_enc_test`，硬解用 `mpi_dec_test` 或 gst `mppvideodec`。

rk3588 内核对应：`CONFIG_ROCKCHIP_MPP_SERVICE=y`（defconfig 已开，且多 `JPGENC`/`AV1DEC`/`IEP2` 等节点，
节点名与 rk356x 同为 `/dev/mpp_service` 等）。

板上验收：`sudo bash scripts/check-media.sh --module vpu`。
