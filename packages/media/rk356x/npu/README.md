# packages/media/rk356x/npu —— NPU 推理（RKNN2 用户态，rk3566 / rk3568）

供 `MEDIA_STACK` 含 `npu` 且 `SOC=rk356x` 时安装。来源：LubanCat SDK
`/home/dev/LubanCat_SDK/debian12/packages/arm64/rknpu2/rknpu2.tar`。

| 文件 | 大小 | sha256 |
|---|---|---|
| `rknpu2.tar` | 33,239,040 B（约 32 MB） | `f017ec82cebe0c748a283ccd8ecc9cc6f0ea32a38d1d879e1d9f3497fb550250` |

tar 不是 deb，构建期（阶段 2.6）直接 `tar -xf` 解包到 rootfs 的 `/`：

| 路径 | 说明 |
|---|---|
| `/usr/lib/librknnrt.so` | RKNN runtime（版本 2.3.0），应用链接它做 NPU 推理 |
| `/usr/bin/rknn_common_test` | 官方测试程序（模型 + 图片 + 次数） |
| `/usr/bin/rknn_server`、`start_rknn.sh`、`restart_rknn.sh` | PC 端远程调试用的服务端（可选） |
| `/usr/share/model/{RK3588,RK3576,RK3566_RK3568,RK3562}/mobilenet_v1.rknn` | 四颗 SoC 各一份 mobilenet_v1 模型 |
| `/usr/share/model/{dog,cat}_224x224.jpg` | 测试图 |

- tar 里同时带四颗 SoC 的模型（32MB 里大部分是模型），按用户决定原样入库；`rk356x` 用的是 `RK3566_RK3568/mobilenet_v1.rknn`。
- 与内核 `CONFIG_ROCKCHIP_RKNPU=y`（rk356x defconfig 已开）配套；驱动版本可从 `/sys/kernel/debug/rknpu/version` 看。
- **librknnrt 与内核 rknpu 驱动有版本匹配要求**：板上一旦 `rknn_common_test` 报错（常见 `RKNN_ERR_API_FAILED` / "version mismatch" / ioctl 失败），先对比驱动版本再决定换 librknnrt 还是内核。

板上验收：`sudo bash scripts/check-media.sh --module npu`。
