# Kali Linux rootfs（LubanCat）

用 `debootstrap` 做一套 Kali Linux arm64 rootfs，再打包成 RKDevTool 能直接烧的 `update.img`。日常编译直接用 `build/build-all.sh` 一条命令完成（Docker 入口也调用它），底层仍是三个脚本：

```
build/build-all.sh        →  一键：预检 → rootfs → rootfs.img → update.img
scripts/build-rootfs.sh   →  build/rootfs/      rootfs 目录树（约 5~10 GB）
build/mk-image.sh         →  build/rootfs.img   ext4 根分区镜像
build/mk-updateimg.sh     →  build/update.img   整包（loader + uboot + boot + rootfs）
```

---

## 0. 开工前先备两样东西

| 需要准备           | 放到哪里                                                                     | 说明                                                                                                                  |
| -------------- | ------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------- |
| 内核 deb         | `overlay/usr/local/linux-image.deb`（也可按 SoC 归档为 `linux-image-<SOC>.deb`） | 仓库里没有（`.gitignore` 忽略了），得自己放目标板内核的 `linux-image-*.deb`。换内核或换 SoC 时都要跟着换，否则镜像里 `/lib/modules` 是空的，`modprobe` 一个都加载不了 |
| Bootloader 三件套 | `build/firmware/`（也可按 SoC 归档到 `build/firmware/<SOC>/`）                   | `MiniLoaderAll.bin`、`uboot.img`、`boot.img`。仓库不带，体积大且跟板卡绑定，从 SDK 编译后拷进来                                              |

这两样东西如何获取，可以查看[build/firmware/README.md](build/firmware/README.md) 。

一键脚本不指定 SoC 时会从 `linux-image.deb` 和 `boot.img` 自动识别；指定 `SOC=...` 时会从对应的归档目录自动切换编译材料。

要加板卡的型号，阅读 [docs/native-build.md §5](docs/native-build.md#5-换内核--换-soc--换源)。

主机方面：Linux 就行，裸机一键脚本推荐 x86_64（arm64 建议走 Docker，或装好 qemu-user 模拟 x86_64 打包工具），WSL2 也能用，Windows 的 Git Bash 不行；磁盘建议留 40 GB 以上（打包阶段峰值约 30 GB 以上），宿主内核 5.10 起步、建议 5.14 以上。

---

## 1. 一键构建（推荐）

`build/build-all.sh` 把 rootfs 构建、`rootfs.img`、`update.img` 三步串起来一次跑完：默认增量构建 rootfs、自动识别 SoC；终端下未指定 `GPU_STACK` / `MEDIA_STACK` 时会弹出菜单选择；默认不做 `update.img` 尾部 MD5 校验（需要时加 `--verify-md5`）。

裸机（x86_64，首次使用先按下方折叠区里的依赖命令装好环境）：

```bash
sudo bash build/build-all.sh
```

Docker（x86_64 宿主机先注册一次 binfmt，arm64 宿主跳过这步）：

```bash
docker run --rm --privileged multiarch/qemu-user-static --reset -p yes
bash build/docker/build.sh
```

产物直接落在 `build/` 下：

```
build/rootfs/            rootfs 目录树
build/rootfs.img         ext4 根分区镜像
build/update.img         RKDevTool 可直接烧录的整包
build/build-report.txt   本次构建报告（参数、物料版本、耗时、产物大小）
build/logs/              各阶段完整日志
```

常用参数（以 `build/build-all.sh` 为例，环境变量写法同样可用；Docker 入口透传同名环境变量和参数）：

| 参数 / 环境变量                                                          | 作用                                                           |
| ------------------------------------------------------------------ | ------------------------------------------------------------ |
| `--gpu-stack <none\|panfork\|libmali\|both>` / `GPU_STACK`         | GPU 用户态驱动栈；不指定时终端交互选择（rk3576 / rk356x 只能 `none` 或 `libmali`） |
| `--media-stack <all\|rga\|vpu\|npu\|camera\|none>` / `MEDIA_STACK` | 多媒体组件，默认 `all`；可用引号分隔多个，`camera` 隐含 `rga`                    |
| `--soc <rk3588\|rk3576\|rk356x>` / `SOC`                           | 指定目标 SoC 并从归档目录自动切换物料；不指定时自动识别                               |
| `--incremental` / `INCREMENTAL=1`                                  | 默认就是增量构建 rootfs，只重跑变更的阶段                                     |
| `--force`、`--full` / `FORCE_REBUILD=1`                             | 忽略阶段状态，全量重建 rootfs                                           |
| `--apt-refresh` / `APT_REFRESH=1`                                  | 增量模式下也强制重跑 apt 阶段，拉最新包                                       |
| `--skip-rootfs`                                                    | 跳过 rootfs 构建，只用已有 `build/rootfs/` 重新打包镜像                     |
| `--verify-md5` / `VERIFY_MD5=1`                                    | 校验 `update.img` 尾部 MD5 并生成 `build/*.md5`（默认关闭）               |
| `--dry-run`                                                        | 只做预检和参数确认，不修改任何文件                                            |
| `-h`、`--help`                                                      | 查看完整帮助与退出码说明                                                 |

```bash
sudo SOC=rk3588 bash build/build-all.sh --gpu-stack both --media-stack all
sudo bash build/build-all.sh --soc rk3576 --gpu-stack libmali --media-stack all
sudo bash build/build-all.sh --skip-rootfs --gpu-stack libmali --media-stack all
sudo bash build/build-all.sh --dry-run --gpu-stack both --media-stack all
```

非交互环境（脚本、CI 等）必须显式传 `--gpu-stack` / `--media-stack` 或设环境变量，否则脚本会直接报错。第 4、5 节的示例用的是 Docker 写法，裸机把 `bash build/docker/build.sh` 换成 `sudo bash build/build-all.sh` 即可。

---

## 2. 分步构建与手动打包

<details>

<summary>展开查看分步编译（Docker / 裸机）与手动打包 update.img</summary>

两种方式任选，产物完全一样。首次全量构建大约40到90分钟，看网络和宿主架构；之后打包 `rootfs.img` 再花5到15分钟。

### 方式一：Docker（不用配置环境）

```bash
# x86_64 宿主机先注册一次 binfmt（arm64 宿主跳过这步）
docker run --rm --privileged multiarch/qemu-user-static --reset -p yes

# 构建（现在容器入口也会调用 build-all.sh，一次产出 rootfs.img 与 update.img）
bash build/docker/build.sh
```

产物直接落在宿主机的 `build/rootfs/`、`build/rootfs.img`（提供了固件与内核 deb 时还会生成 `build/update.img`），不用 `docker cp`。

常用参数：

```bash
SOC=rk3588 bash build/docker/build.sh       # 指定 SoC（不写则自动识别；rk3566/68 写 rk356x，可选 rk3576）
FORCE_REBUILD=1 bash build/docker/build.sh  # 忽略已有 rootfs.img，强制全量重建
GPU_STACK=both bash build/docker/build.sh   # 预装 GPU 用户态驱动（见第 4 节）
MEDIA_STACK=all bash build/docker/build.sh  # 预装多媒体组件（见第 5 节）
VERIFY_MD5=1 bash build/docker/build.sh     # 额外校验 update.img 尾部 MD5
```

构建期只按 SoC 分类（`rk3588` / `rk3576` / `rk356x`），不需要告诉它具体是哪块板子——5 还是 5IOB、3 还是 3IO，都是首启时按 ADC 读出来的。随 SoC 要一起换的只有三样：`build/firmware` 三件套、`overlay/usr/local/linux-image.deb`，以及打包时的 `chip` 参数；现在也可以按 SoC 归档，让脚本自动切换。

Docker 相关的问题可以看 [build/docker/README.md](build/docker/README.md)。

### 方式二：裸机（使用Kali Linux系统编译）

```bash
# 1) 依赖（x86_64 宿主要交叉构建 arm64，需要 qemu-user）
sudo apt-get install -y debootstrap util-linux mount e2fsprogs sudo \
  coreutils findutils tar gzip xz-utils zstd pigz \
  build-essential gcc-aarch64-linux-gnu bison flex bc libssl-dev libncurses-dev \
  u-boot-tools device-tree-compiler rsync kmod cpio fakeroot fakechroot \
  parted fdisk dosfstools mtools udev uuid-runtime git git-lfs \
  python3 python3-minimal python-is-python3 wget curl ca-certificates file procps bsdextrautils

# x86_64 宿主额外装 qemu，并补一条兼容软链（新版 Debian/Kali 不再提供 -static 后缀）
sudo apt-get install -y qemu-user qemu-user-binfmt
sudo ln -sf /usr/bin/qemu-aarch64 /usr/bin/qemu-aarch64-static

# 2) 构建 rootfs 目录树（必须 root）
sudo bash scripts/build-rootfs.sh

# 3) 打包成 ext4 根分区镜像
cd build && bash mk-image.sh rootfs
```

老教程里的 `python2` 别照抄，kali-rolling 早删了这个包，装只会报错；`qemu-user-static` 也别装，Debian 已删包、也不再建 `-static` 软链。每项依赖的作用、增量构建、换源、产物校验，都在 [docs/native-build.md](docs/native-build.md)。

常用参数（写环境变量或直接用命令行开关，两者等价）：

```bash
sudo INCREMENTAL=1 bash scripts/build-rootfs.sh                  # 增量：复用已完成的重型阶段
sudo FORCE_REBUILD=1 bash scripts/build-rootfs.sh                # 从零全量重建（连阶段状态一起清）
sudo APT_REFRESH=1 INCREMENTAL=1 bash scripts/build-rootfs.sh    # 增量模式下也重跑 apt，拉最新包
sudo SOC=rk3576 GPU_STACK=libmali bash scripts/build-rootfs.sh   # 换 SoC、预装 GPU 驱动
sudo bash scripts/build-rootfs.sh --incremental                  # 等价写法，另有 --force / --apt-refresh
```

增量模式只重跑定制阶段（overlay 拷贝、服务使能、配置覆写），所以改完 `overlay/` 里的东西，几十秒就能拿到新的 rootfs 目录树。阶段完成情况记在 `build/.build-state/`，删掉它会回到全量编译。

### 手动打包 update.img

```bash
cd build
bash mk-updateimg.sh rk3588 emmc      # 用法：mk-updateimg.sh <chip> <storage>
```

- `chip`：`rk3588` / `rk3576` / `rk356x`。脚本默认值是 rk3576
- `storage`：`emmc`（默认）/ `sd` / `spinor` / `sata` / `pcie`

产物是 `build/update.img`，中间目录会自动清理。

`tools/pack/` 下的 `afptool` 和 `rkImageMaker` 是 x86_64 静态二进制，所以打包这一步必须在 x86_64 机器上做；arm64 主机得另配 qemu-x86_64（板级内核若没开 binfmt_misc，`mk-updateimg.sh` 会自动用 `qemu-x86_64-static` 前缀跑）。分区布局、烧录细节、首启行为见 [docs/pack-and-flash.md](docs/pack-and-flash.md)。

</details>

---

## 3. 烧录与首次开机

1. 打开 RKDevTool，切到「升级固件」，`固件` 选 `build/update.img`
2. 板卡进 Loader / Maskrom 模式（按住 Recovery 上电，或短接 Maskrom）
3. 点「升级」，等它烧完自动重启

第一次开机会重启一次，这是设计好的两阶段，别当成卡死：

| 阶段    | 动作                                                       |
| ----- | -------------------------------------------------------- |
| 第一次启动 | 按 ADC 识别板卡型号 → 选对应 DTB/uEnv → 把 rootfs 分区扩到整块存储 → 自动重启一次 |
| 第二次启动 | 直接进登录界面                                                  |

默认账号如下，首次登录后记得改：

| 用户     | 密码        | 说明                                  |
| ------ | --------- | ----------------------------------- |
| `cat`  | `temppwd` | 普通用户，在 `sudo` / `video` / `audio` 组 |
| `root` | `root`    | 超级用户                                |

串口参数 `1500000 8N1`，控制台是 `ttyFIQ0`。

---

## 4. 可选：GPU 硬件加速

Kali 自带的 Mesa 驱动不了 Rockchip 的闭源 kbase，所以默认是 CPU 软渲染。想要加速就打开 `GPU_STACK`（具体装哪套包由 `SOC` 决定）：

```bash
# RK3588（Mali-G610）：桌面 GL 加速 + 闭源 GLES/OpenCL 都装
SOC=rk3588 GPU_STACK=both bash build/docker/build.sh

# RK3576（Mali-G52）：闭源 GLES/OpenCL（这颗的 blob 不含 Vulkan）
SOC=rk3576 GPU_STACK=libmali bash build/docker/build.sh

# RK3566 / RK3568（Mali-G52 2EE，与 rk3576 同族，共用同一份 blob）
SOC=rk356x GPU_STACK=libmali bash build/docker/build.sh
```

| GPU_STACK  | 得到什么                                          |
| ---------- | --------------------------------------------- |
| `none`（默认） | 无加速，GL 走 llvmpipe                             |
| `panfork`  | X11 桌面 GL / glamor 硬件加速，唯一能给桌面加速的路线（仅 rk3588） |
| `libmali`  | GLES / EGL / OpenCL / 无 X 的 GBM 直出；桌面仍软渲染     |
| `both`     | 桌面走 panfork，计算按需走 libmali（仅 rk3588）           |

rk3576和rk356x没有适配panfork。具体原因和排查过程在 [docs/troubleshooting.md](docs/troubleshooting.md)。

选型理由、验证方法、踩过的坑整理在 [packages/gpu/README.md](packages/gpu/README.md)。装完可以在板上跑这几条自检：

```bash
sudo bash scripts/check-gpu.sh --bench          # 分层体检
sudo bash scripts/panfork-verify.sh --verify    # 桌面 GL 验收
sudo bash scripts/libmali-verify.sh --nodisp    # 闭源计算通路验收（不需要显示器）
```

---


## 5. 可选：多媒体能力（RGA / VPU / NPU / 摄像头）

`MEDIA_STACK` 控制镜像里预装哪些 Rockchip 多媒体用户态组件，默认 `all`：

```bash
# 一次装全四个模块（rk3588 / rk356x）
SOC=rk3588 MEDIA_STACK=all bash build/docker/build.sh

# 只装 RGA（2D 加速）
SOC=rk3588 MEDIA_STACK=rga bash build/docker/build.sh
```

| MEDIA_STACK | 装什么                                             | 状态                 |
| ----------- | ----------------------------------------------- | ------------------ |
| `rga`       | librga2 + librga-dev（`/dev/rga`）                | rk3588 / rk356x    |
| `vpu`       | MPP 1.5.0 + mpp-demos + gstreamer1.0-rockchip1  | rk3588 / rk356x    |
| `npu`       | rknpu2（librknnrt 2.3.0 + rknn_common_test + 模型） | rk3588 / rk356x    |
| `camera`    | camera-engine-rkaiq 6.9.0 + IQ 文件（隐含 `rga`）     | rk3588 / rk356x    |
| `all`       | 上面四个                                            | rk3588 / rk356x 可用 |

`camera` 隐含 `rga`。包按 SoC 放在 `packages/media/<SOC>/<module>/`，构建在「阶段 2.6」处理并自证，
缺包会直接报错中止。板上自检：

```bash
sudo bash scripts/check-media.sh                    # 全部模块
sudo bash scripts/check-media.sh --module vpu       # rga / vpu / npu / camera 任选
```

---

## 6. 目录结构

```
kali-rootfs/
├── config/           板卡/打包参数、GPU/多媒体宏（gpu-stack.conf、media-stack.conf）
├── overlay/          装进 rootfs 的配置文件（逐文件拷贝）
├── overlay-firmware/ WiFi/BT 固件（构建期合并进 /usr/lib/firmware）
├── packages/         额外 deb：arm64/（无条件安装）、gpu/<SOC>/、media/<SOC>/<module>/
├── scripts/          build-rootfs.sh + 板卡侧自检脚本
├── build/            构建产物、build-all.sh 一键脚本、打包脚本、firmware/（三件套放这里）
├── docs/             细节文档
└── Dockerfile        Docker 构建环境
```

---

## 7. 文档索引

| 文档                                                         | 内容                                                           |
| ---------------------------------------------------------- | ------------------------------------------------------------ |
| [build/docker/README.md](build/docker/README.md)           | Docker 方案详解：前置条件、手动 build/run、`--privileged` 原因、容器适配、与裸机流程对照 |
| [docs/native-build.md](docs/native-build.md)               | 裸机编译：依赖逐项说明、增量构建、换内核/换 SoC、产物校验                              |
| [docs/build-and-pack-plan.md](docs/build-and-pack-plan.md) | 一键构建脚本方案：目标、参数、物料归档/切换、产物与校验、异常回退                            |
| [docs/pack-and-flash.md](docs/pack-and-flash.md)           | 打包 update.img、分区布局、烧录、首启流程、默认账号                              |
| [docs/troubleshooting.md](docs/troubleshooting.md)         | 常见问题汇总（构建 / Docker / 打包 / 首启）                                |
| [build/firmware/README.md](build/firmware/README.md)       | 三件套从哪来、boot.img 与内核 modules 的同源约定、按 SoC 归档                   |
| [packages/gpu/README.md](packages/gpu/README.md)           | GPU 闭源包：选型、版本方向、两个 SoC 的能力差异                                 |
| [docs/media.md](docs/media.md)                             | 多媒体能力：`MEDIA_STACK`、四个模块验收、摄像头 overlay 手工步骤、`check-media.sh` |

---

## 8. 高频问题

| 现象                                                                  | 处理                                                                                                                  |
| ------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------- |
| `mk-updateimg.sh` 报缺 `MiniLoaderAll.bin` / `uboot.img` / `boot.img` | 三件套没放，见 [build/firmware/README.md](build/firmware/README.md)                                                        |
| 改了脚本但构建「什么都没做」                                                      | `build/rootfs.img` 已存在会短路；用 `FORCE_REBUILD=1` 或 `INCREMENTAL=1`                                                     |
| 一键脚本提示缺 `GPU_STACK` / `MEDIA_STACK`                                 | 非交互环境需显式传 `--gpu-stack` / `--media-stack` 或设环境变量；交互终端直接回车可走默认值                                                      |
| 首次开机进桌面后又重启了一次                                                      | 正常，扩容后要应用新分区表/DTB，第二次开机就好                                                                                           |
| 第二次开机卡在登录界面之前 / 黑屏                                                  | 先确认 `boot.img` 和 `linux-image.deb` 是不是同一次内核编译（模块与内核对不上会卡在等设备）；再看 [docs/troubleshooting.md](docs/troubleshooting.md) |

其余问题（apt 403、`EUNATCH`、binfmt、磁盘不足、Git Bash 路径）都在 [docs/troubleshooting.md](docs/troubleshooting.md)。
