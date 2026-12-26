# packages/media/rk356x/vpu —— 视频编解码（VPU / MPP，rk3566 / rk3568）

供 `MEDIA_STACK` 含 `vpu` 且 `SOC=rk356x` 时安装。来源：LubanCat SDK
`/home/dev/LubanCat_SDK/debian12/packages/arm64/` 下的 `mpp/` 与 `gst-rkmpp/`。

| 文件 | 包名 | 版本 | 大小 | sha256 |
|---|---|---|---|---|
| `librockchip-mpp1_1.5.0-1_arm64.deb` | librockchip-mpp1 | 1.5.0-1 | 785,608 B | `6a00cd23eb8ac59bc0e338ad0f88d61757a16c95d183b2983c86535e2a0fd378` |
| `librockchip-mpp-dev_1.5.0-1_arm64.deb` | librockchip-mpp-dev | 1.5.0-1 | 50,716 B | `f0edadc4a295cbf7e08fd9f46bea5954d4a129e0efe309ebb3e7f1f267c861c0` |
| `librockchip-vpu0_1.5.0-1_arm64.deb` | librockchip-vpu0 | 1.5.0-1 | 33,776 B | `6219b9b5ea93b8fc8d3fe473335cd5b44d658c152c28718c9728b33476f6bc88` |
| `rockchip-mpp-demos_1.5.0-1_arm64.deb` | rockchip-mpp-demos | 1.5.0-1 | 111,164 B | `6c4a93716a5746cebaa087d4c286f427950e34646a926f16d017552e2e09700b` |
| `gstreamer1.0-rockchip1_1.14-4_arm64.deb` | gstreamer1.0-rockchip1 | 1.14-4 | 64,880 B | `e0db29effa6643017295596cceb035d281822c72f99813b9338cf0357f9af16f` |

包含：

- `librockchip_mpp.so.0` / `librockchip_vpu.so.0`：MPP 用户态库
- `/usr/bin/mpp_info_test`、`mpi_dec_test`、`mpi_enc_test` 等 MPP 官方测试工具（demos）
- `librockchip-mpp-dev` 头文件（`/usr/include/rockchip/`），供板上编译 MPP 程序
- GStreamer 插件 `libgstrockchipmpp.so`（**只有解码元素**：`mppvideodec`、`mppjpegdec`、`mppvpxalphadecodebin`，没有 `mpph264enc` 等编码元素）、`libgstrkximage.so`、`libgstkmssrc.so`

依赖说明：

- `gstreamer1.0-rockchip1` 依赖 `librga2`、`librockchip-mpp1`、`libdrm2`、`libx11-6`（镜像都有；`librga2` 由 `rga` 模块或 `camera` 隐含提供）
- **Kali 的 GStreamer 是 1.28，插件是 Debian 12（1.22 时代）编译的**：可能加载失败（`gst-inspect-1.0 rockchipmpp` 报错）。构建期只告警不中止；真加载不上时用 `mpi_*_test` 或重新编译插件，见 docs/media.md
- 构建期会另从 Kali 源装 `gstreamer1.0-tools`（`gst-launch-1.0` / `gst-inspect-1.0`）

内核对应：`CONFIG_ROCKCHIP_MPP_SERVICE=y`（rk356x defconfig 已开），设备节点 `/dev/mpp_service`、`/dev/rkvdec`、`/dev/rkvenc`。

上游：<https://github.com/rockchip-linux/mpp>（Apache-2.0 / BSD）。
板上验收：`sudo bash scripts/check-media.sh --module vpu`。
