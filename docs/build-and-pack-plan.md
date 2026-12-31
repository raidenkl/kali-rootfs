# x86_64 构建机一键构建与整包输出计划书

面向后续脚本开发。目标是在 x86_64 Linux 构建机上，用一个入口脚本串联现有的
rootfs 构建、rootfs.img 生成、update.img 打包三个步骤，一次执行产出可烧录的完整镜像。

> 状态：本文第 8 节的 12 项确认已完成（2026-12-31），入口脚本实现为 `build/build-all.sh`；
> 后续补充：update.img 尾部 MD5 校验改为可选（默认关闭，`--verify-md5` 开启）；Docker 容器入口
> （x86_64 / arm64）也改为调用同一脚本。本文保留方案、接口与交付要求，不展开具体代码实现。

## 1. 目标与范围

### 1.1 目标

- 在 x86_64 Linux 构建机（裸机或虚拟机）上直接以 root/sudo 运行入口脚本；arm64 构建机通过
  Docker 容器运行同一脚本（容器内用 qemu-x86_64 模拟 x86_64 打包工具）。
- 单条命令完成：rootfs 目录树构建 → `rootfs.img` 生成 → `update.img` 整包生成（storage 固定 `emmc`）。
- 复用仓库现有的三个脚本，不重写构建逻辑：
  `scripts/build-rootfs.sh`、`build/mk-image.sh`、`build/mk-updateimg.sh`。
- 支持 `rk3588` / `rk3576` / `rk356x` 三种 `SOC`：
  - 默认从当前生效的 `linux-image.deb` 与 `boot.img` 自动识别 SoC，并用 `MiniLoaderAll.bin` 芯片标识交叉校验；
  - 指定 `SOC` 时自动从按 SoC 归档的物料目录切换到固定生效路径。
- 默认增量构建 rootfs（复用 `build/.build-state`），每次重新生成 `rootfs.img` 与 `update.img`。
- 产出可追溯：阶段日志、产物大小与校验和、构建参数与物料版本记录。
- 失败可控：预检失败不触碰已有产物；中途失败可定位阶段、清理临时文件。

### 1.2 范围内

- 入口脚本的参数解析、帮助信息、环境与物料预检、并发保护。
- SoC 自动识别、物料按 SoC 归档与自动切换（兼容旧目录名与旧文件名）。
- GPU_STACK / MEDIA_STACK 的参数选择（命令行、环境变量、交互式菜单）。
- 调用现有 rootfs 构建脚本并透传环境变量，处理构建期挂载残留与临时 qemu 文件。
- 调用 `mk-image.sh` 生成 ext4 格式的 `rootfs.img`，处理其 `e2fsck` 返回码陷阱。
- 调用 `mk-updateimg.sh` 生成 `update.img`，校验头部魔数与芯片标识；尾部 MD5 校验为可选
  （`--verify-md5` / `VERIFY_MD5=1`，默认关闭以节省约 2 分钟读取时间）。
- 日志与构建报告输出、临时文件清理。

### 1.3 范围外

- 不编译内核、U-Boot、`boot.img`，不生成 `linux-image.deb`；这些由外部 SDK 准备并放入固定位置。
- 不修改 debootstrap 流程、包清单、overlay、GPU/多媒体适配逻辑，不新增软件源。
- 不做板卡烧录、上板测试、签名镜像、多存储合并（`-merge`）或安全启动。
- 不支持 `sd` / `spinor` 等其它 storage，只产出 `emmc` 的 `update.img`。
- 容器入口 `build/docker/entrypoint.sh` 已改为薄包装，直接调用 `build/build-all.sh`；
  GitHub Actions 的复用待后续再考虑。
- 不做旧产物备份（不保留 `build/backup/`，避免多占约 7~14GB 空间）。

## 2. 输入与输出

### 2.1 输入

| 类别 | 内容 | 要求 |
|---|---|---|
| 仓库内容 | `scripts/build-rootfs.sh`、`build/mk-image.sh`、`build/mk-updateimg.sh`、`tools/pack/{afptool,rkImageMaker}`、`config/`、`packages/`、`overlay/`、`overlay-firmware/` | 工作区完整；`tools/pack` 下两个 x86_64 静态二进制可执行 |
| 当前生效固件 | `build/firmware/MiniLoaderAll.bin`、`uboot.img`、`boot.img` | 三件齐全；loader 芯片标识与目标 SoC 一致 |
| 当前生效内核包 | `overlay/usr/local/linux-image.deb` | 内含 `lib/modules/<ver>/modules.dep`；Package 名与 `boot.img` 内 `Image-<ver>` 的 SoC 标识一致 |
| 按 SoC 归档 | `build/firmware/<SOC>/{MiniLoaderAll.bin,uboot.img,boot.img}`、`overlay/usr/local/linux-image-<SOC>.deb` | 指定 `SOC` 切换时使用；兼容旧目录名 `3588`/`356x`、旧文件名 `boot-356x.img`/`MiniLoaderAll-3566.bin` 等 |
| 分区参数 | `config/pack/parameter-<SOC>.txt` | 文件存在，包含 `uboot`/`boot`/`rootfs` 分区定义 |
| 构建参数 | `GPU_STACK`、`MEDIA_STACK`（命令行/环境变量/交互菜单）；`SOC`（可选，仅切换物料）；`INCREMENTAL`、`FORCE_REBUILD`、`APT_REFRESH` | 未指定 GPU/MEDIA 时交互终端弹菜单；非交互终端必须显式指定（`--dry-run` 用配置默认值） |
| 主机环境 | x86_64 Linux 或 arm64 Docker 容器、root/sudo、`debootstrap`、`e2fsprogs`、`util-linux`、`hexdump`（bsdextrautils）、足够磁盘空间、可访问 Kali 镜像源；x86_64 需 qemu-aarch64（或 binfmt），arm64 需 qemu-x86_64-static（模拟打包工具） | 预检逐项检查，缺失时给出安装或修复提示 |

### 2.2 输出

| 输出 | 位置 | 说明 |
|---|---|---|
| rootfs 目录树 | `build/rootfs/` | 阶段一产物，同时是 `mk-image.sh` 的输入和增量构建基础 |
| 构建状态 | `build/.build-state/` | 现有阶段指纹与完成标记，增量构建依据，不主动删除 |
| rootfs 镜像 | `build/rootfs.img` | ext4 文件系统镜像，可单独 `dd` 到 rootfs 分区 |
| 完整烧录镜像 | `build/update.img` | RKFW/RKAF 整包（storage=emmc），最终交付产物 |
| 校验文件 | `build/rootfs.img.md5`、`build/update.img.md5` | 仅在 `--verify-md5` / `VERIFY_MD5=1` 时生成；默认不校验并清理旧 md5 文件 |
| 构建日志 | `build/logs/build-<SOC>-<时间戳>.log` | 全流程日志，包含各阶段原始输出 |
| 构建报告 | `build/build-report.txt` | 纯文本（不做 JSON）；记录状态、参数、物料版本、阶段耗时、产物大小与校验和（未开启 MD5 时显示“未校验”） |

保持 `build/rootfs.img`、`build/update.img` 两个既有路径不变，方便与现有文档和烧录流程衔接。

## 3. 脚本职责与边界

### 3.1 入口脚本

`build/build-all.sh`，薄编排脚本，只做“识别/切换物料 → 预检 → 依次调用 → 校验 → 报告”，
不把现有脚本的逻辑复制进来。

常用命令：

```bash
sudo bash build/build-all.sh                                   # 自动识别 SoC，交互选择 GPU/MEDIA
sudo bash build/build-all.sh --gpu-stack libmali --media-stack all
sudo SOC=rk3588 bash build/build-all.sh --gpu-stack both --media-stack all
sudo bash build/build-all.sh --dry-run --gpu-stack both --media-stack all
sudo FORCE_REBUILD=1 bash build/build-all.sh --force --gpu-stack libmali --media-stack all
```

### 3.2 职责

1. 参数与帮助：支持命令行选项与环境变量；`--help` 列出所有开关、默认值和示例；
   `--dry-run` 只做只读预检，不修改任何文件。
2. SoC 识别与物料管理：
   - 不指定 `SOC` 时，从当前生效的 `linux-image.deb`、`boot.img` 读取 SoC，并用 `MiniLoaderAll.bin`
     芯片标识交叉校验；三者不一致直接拒绝。当前生效物料自动同步归档到 `build/firmware/<SOC>/`
     与 `overlay/usr/local/linux-image-<SOC>.deb`（内容相同则跳过）。
   - 指定 `SOC`（环境变量或 `--soc`）且当前生效物料不是该 SoC 时，先把当前生效物料归档到自己的
     SoC 目录，再从目标 SoC 归档复制到固定生效路径并重新校验。
3. GPU_STACK / MEDIA_STACK 选择：优先级为命令行选项 > 环境变量 > 交互菜单 > 配置默认值；
   交互菜单会按 SoC 过滤选项（`rk3576`/`rk356x` 只提供 `none`/`libmali`）。
4. 预检：校验 x86_64 架构、root 权限、依赖命令、打包工具、arm64 执行能力（qemu/binfmt）、
   物料完整性、内核 deb 的 `modules.dep`、`parameter` 分区、GPU 约束、多媒体包与 GPU 包存在性、
   磁盘余量；任一项不通过立即退出，不触碰已有产物。
5. 并发保护：同一仓库同时只允许一个构建实例（`/tmp` 下的 flock 锁，避免并发改写 `build/`）。
6. 阶段编排：依次调用 rootfs 构建、`rootfs.img` 生成、`update.img` 打包；透传
   `SOC`、`GPU_STACK`、`MEDIA_STACK`、`INCREMENTAL`、`FORCE_REBUILD`、`APT_REFRESH`；
   每个阶段记录起止时间与退出码。
7. 收尾处理：清理 `build/rootfs` 下可能残留的挂载点；删除构建期临时拷入的 `qemu-aarch64-static`；
   吸收 `mk-image.sh` 中 `e2fsck -p` 的非零返回并补做幂等收尾；失败时清理 `build/update-img/`
   （`KEEP_TEMP=1` 可保留排查）。
8. 产物校验：默认检查 `rootfs.img` 的 ext4 完整性、`update.img` 的 `RKFW` 魔数与芯片标识；
   可选（`--verify-md5` / `VERIFY_MD5=1`）再校验尾部 32 字节 MD5 并生成 `*.md5` 文件。
9. 报告输出：生成 `build/build-report.txt` 与 `build/*.md5`，打印摘要与烧录提示。

### 3.3 边界与约束

- 不直接执行 debootstrap/chroot/apt，不解析或改写 `package-file` 与镜像格式；
  镜像打包只通过 `tools/pack` 下的官方工具完成。
- 固定物料路径为 `build/firmware/` 与 `overlay/usr/local/linux-image.deb`，不提供
  `--firmware-dir` / `--kernel-deb` 参数；按 SoC 归档只是把物料复制进/复制出固定路径。
- 不修改现有三个脚本的内部行为（保持接口与输出兼容）。
- 默认非交互执行阶段；GPU/MEDIA 未指定且无 TTY 时直接报错，不静默采用默认值。
- 默认增量构建 rootfs；每次重新生成 `rootfs.img` 与 `update.img`。`FORCE_REBUILD=1` 或 `--force` 全量。
- 不备份旧产物：`mk-image.sh`/`mk-updateimg.sh` 会删除旧镜像后重新生成；失败后需重跑，旧镜像不保留。
- Docker 容器入口只做环境检查，随后交给 `build/build-all.sh`；容器内可通过环境变量或交互菜单选择
  `GPU_STACK`/`MEDIA_STACK`，`SOC` 默认自动识别。

## 4. 阶段性任务与交付物

| 阶段 | 任务 | 交付物 | 状态 |
|---|---|---|---|
| 0 需求确认 | 确认本文第 8 节的 12 项事项；梳理现有脚本接口与已知陷阱 | 确认后的参数约定与物料布局 | 已完成 |
| 1 脚本骨架与预检 | 参数解析、`--help`、`--dry-run`、并发锁、日志、环境/物料/磁盘预检 | 可独立运行的预检与帮助输出 | 已在 `build/build-all.sh` 落地 |
| 2 rootfs 构建集成 | 调用 `scripts/build-rootfs.sh`，透传开关，处理挂载清理与 qemu 临时文件；默认增量 | 能生成完整 `build/rootfs/` 并通过现有构建自证 | 已落地，构建机实测通过 |
| 3 rootfs.img 生成集成 | 调用 `build/mk-image.sh`，处理 `e2fsck` 返回码与 `resize2fs -M` 收尾；校验 ext4 | 可用的 `build/rootfs.img` 及校验结果 | 已落地，构建机实测通过 |
| 4 update.img 打包集成 | 物料校验、调用 `build/mk-updateimg.sh "$SOC" emmc`；校验头部/芯片/尾部 MD5 | 可烧录的 `build/update.img` | 已落地，构建机实测通过 |
| 5 报告、校验与清理 | 生成校验和、构建报告、清理临时目录、输出摘要 | `build/build-report.txt`、`build/*.md5`、日志 | 已落地 |
| 6 回归与验收 | 覆盖三种 SoC 识别/切换、全量与增量、缺失物料、磁盘不足、重复执行、上板烧录 | 验收记录与使用说明 | 构建机 dry-run/切换/全流程已验证；上板烧录待做 |

## 5. 关键产物清单

| 产物 | 生成者 | 类型 | 保留策略 | 备注 |
|---|---|---|---|---|
| `build/rootfs/` | `scripts/build-rootfs.sh` | 目录 | 保留（增量与排查依赖） | 可通过显式 clean 清理 |
| `build/.build-state/` | `scripts/build-rootfs.sh` | 状态目录 | 保留 | 增量构建依据；`FORCE_REBUILD=1` 触发重建 |
| `build/rootfs.img` | `build/mk-image.sh` | ext4 镜像 | 保留 | 中间产物，也是 rootfs 分区直写镜像 |
| `build/update.img` | `build/mk-updateimg.sh` | RKFW/RKAF 整包 | 最终交付，保留 | storage=emmc，约 7GB 量级 |
| `build/rootfs.img.md5`、`build/update.img.md5` | 入口脚本 | 文本 | 仅 `--verify-md5` 时生成 | 标准 `md5sum` 格式；默认关闭时删除旧文件 |
| `build/logs/*.log` | 入口脚本 | 日志 | 保留（不自动清理） | 含各阶段完整输出 |
| `build/build-report.txt` | 入口脚本 | 报告 | 每次覆盖 | 参数、物料版本、耗时、产物信息 |
| `build/update-img/` | `mk-updateimg.sh` | 临时目录 | 成功后删除；失败默认清理 | `KEEP_TEMP=1` 时失败保留 |

## 6. 验证标准

### 6.1 脚本功能

- 单条命令在 x86_64 构建机上完成全流程，返回码为 0，并打印清晰摘要。
- `--help` 完整列出参数、默认值、依赖与示例；`--dry-run` 不修改任何文件即可给出预检结论。
- 重复执行幂等；增量执行跳过已完成阶段；`FORCE_REBUILD=1` 能强制全量重建。
- 非法参数、缺物料、磁盘不足、非交互终端未指定 GPU/MEDIA 等场景在预检/参数阶段失败，
  且不覆盖已有成功产物。
- 交互菜单在 TTY 下能按 SoC 过滤 GPU_STACK 选项并回显选择结果。
- 构建报告与日志能定位每个阶段的耗时、退出码与失败原因。

### 6.2 rootfs 与 rootfs.img

- `scripts/build-rootfs.sh` 的构建期自证无 FATAL；`build/rootfs/` 内可见
  `/bin/bash`（或 `/usr/bin/bash`）、`/lib/modules/<ver>/modules.dep`、overlay 文件与已 enable 的服务。
- `build/rootfs/` 下无残留挂载点；构建期临时拷入的 `qemu-aarch64-static` 不出现在最终 rootfs。
- `e2fsck -fn build/rootfs.img` 通过；文件系统大小合理且小于目标分区容量。

### 6.3 update.img

- 文件头为 `RKFW`、芯片标识（偏移 21 字节）与 `MiniLoaderAll.bin` 的 loader 标签一致
  （例如 loader 标签 `3576` 对应头部反序 `6753`）。
- 开启 `--verify-md5` 时：尾部 32 字节 ASCII MD5 等于前面全部内容的 MD5，并生成 `*.md5` 文件；
  默认关闭时只做魔数与芯片标识检查（并打印跳过提示）。
- 内部 `package-file` 分区名与 `parameter-<SOC>.txt` 的 CMDLINE 一致（`bootloader`/`uboot`/`boot`/`rootfs`）。
- 文件大小合理，无截断或额外残留。

### 6.4 上板验收（最终验收，不属于每次脚本运行的必做项）

- RKDevTool 烧录 `update.img` 到 emmc 成功，串口正常启动进入系统。
- 既有板卡自检脚本按既有标准通过（`check-gpu.sh`、`check-media.sh` 等）。

### 6.5 资源与性能

- 记录 x86_64 原生构建各阶段耗时基线；打包阶段（复制、`afptool`、`rkImageMaker` 与 MD5）单独计时。
- 预检磁盘阈值按动态估算：`rootfs.img 估算 × 4 + 512MB` 作为峰值需求，预算为当前可用空间加上
  将被替换的旧 `rootfs.img` / `update.img` 大小；不足直接拒绝。

## 7. 异常处理与回退策略

### 7.1 失败分层与返回码

- `0` 成功；`2` 参数错误；`3` 预检失败；`4` rootfs 构建失败；`5` rootfs.img 生成失败；
  `6` update.img 打包失败；`7` 产物校验失败；`130` 被中断。
- 预检失败：只打印原因与修复建议，不写产物、不清理已有文件。
- 阶段失败：记录失败阶段与日志位置；清理本次临时目录；写失败报告；返回对应退出码。
- 中断：捕获 INT/TERM 退出；失败/中断时同样清理 `build/update-img/` 并写失败报告。

### 7.2 已知陷阱的防护

| 风险点 | 处理方式 |
|---|---|
| `mk-image.sh` 的 `e2fsck -p` 返回 1/2 触发脚本 `set -e` 提前退出 | 入口吸收返回码，以 `rootfs.img` 是否产出为准，补做 `e2fsck -pf` 与 `resize2fs -M` |
| `mk-updateimg.sh` 会先删除 `update-img/` 与旧 `update.img` | 接受该行为（不做备份）；失败时清理临时目录，重跑即可；`KEEP_TEMP=1` 可保留临时目录排查 |
| `build-rootfs.sh` 的 chroot 挂载残留污染镜像 | 调用后用 `findmnt` 检查并卸载 `build/rootfs` 下挂载点，发现残留拒绝继续打包 |
| debootstrap/apt 下载瞬时失败 | 依赖现有重试配置；失败后提示重跑（可增量）并保留日志；不自动无限重试 |
| 磁盘空间不足 | 预检按 rootfs 规模动态估算，低于阈值直接拒绝；不在中途自动清理用户文件 |
| 物料与 SoC 不匹配 | deb Package、`boot.img` 的 `Image-*`、`MiniLoaderAll.bin` 芯片标识三路校验，不一致拒绝 |
| 同一仓库并发执行 | `/tmp` 下的 flock 锁，已有实例运行时直接报错退出 |
| 构建中断留下半成品 | 失败/中断不更新校验文件；下次增量从阶段状态恢复，必要时 `FORCE_REBUILD=1` 全量重建 |
| 非交互终端未指定 GPU/MEDIA | 直接报错并提示传 `--gpu-stack`/`--media-stack` 或环境变量，不静默采用默认值 |

### 7.3 回退策略

- 不保留旧产物备份；失败后通过重跑脚本恢复（增量模式或 `FORCE_REBUILD=1` 全量）。
- 保留增量能力：默认不删除 `build/rootfs/` 与 `build/.build-state/`。
- 物料切换失败或需回切时，重新指定 `SOC=<原SoC>` 运行脚本即可从归档切回。
- 不自动烧录、不自动改动物料归档内容；所有回退动作只影响 `build/` 下由脚本管理的产物与状态。

## 8. 已确认事项（2026-12-31）

| 编号 | 事项 | 确认结论 |
|---|---|---|
| A1 | 运行环境 | 裸机走 x86_64 Linux 构建机（root/sudo 直接运行）；同时提供 Docker 容器路径：x86_64 或 arm64 容器内入口均调用 `build/build-all.sh`（arm64 容器用 qemu-x86_64 模拟打包工具） |
| A2 | 最终镜像格式 | 只产出 `emmc` 的 `update.img`（RKFW/RKAF，RKDevTool 烧录）；不支持 `sd`/`spinor` 等其它 storage |
| A3 | rootfs 内容来源 | 沿用 `scripts/build-rootfs.sh`：Kali rolling debootstrap（固定阿里云源）+ 仓库 overlay + `packages/`，不新增软件源 |
| A4 | SOC 与 GPU/MEDIA 参数 | `SOC` 通过读取 `linux-image.deb` 或 `boot.img` 获得（并用 loader 标识交叉校验）；`GPU_STACK` 与 `MEDIA_STACK` 由脚本提供参数选择（命令行/环境变量/交互菜单） |
| A5 | 物料准备方式 | 固定路径：`build/firmware/` 三件套与 `overlay/usr/local/linux-image.deb`；不提供 `--firmware-dir`/`--kernel-deb` 参数 |
| A6 | 增量策略 | 默认增量构建 rootfs（`INCREMENTAL=1`）；每次重新生成 `rootfs.img` 与 `update.img`；`FORCE_REBUILD=1`/`--force` 全量 |
| A7 | 入口与参数风格 | 入口为 `build/build-all.sh`；沿用现有环境变量（`SOC`、`GPU_STACK`、`MEDIA_STACK`、`INCREMENTAL`、`FORCE_REBUILD`、`APT_REFRESH`），并补充 `--help`/`--dry-run` 等命令行选项 |
| A8 | 日志与报告 | 日志写 `build/logs/`，报告写 `build/build-report.txt`；不需要 JSON 格式供 CI 消费 |
| A9 | 校验强度 | ext4 检查、`update.img` 头部魔数/芯片标识校验默认执行；尾部 MD5 校验与 `*.md5` 生成改为可选（默认关闭，`--verify-md5`/`VERIFY_MD5=1` 开启）；不默认整包解包校验 |
| A10 | 与现有流程关系 | 裸机脚本完成后，Docker 容器入口（`build/docker/entrypoint.sh` + `build.sh`）已改为复用 `build/build-all.sh`；GitHub Actions 复用待后续 |
| A11 | 备份与清理 | 不备份旧构建产物（避免多占约 7~14GB）；失败时默认清理 `build/update-img/`，`KEEP_TEMP=1` 可保留 |
| A12 | 多 SoC 切换 | 自动按 SoC 归档/切换物料：归档目录 `build/firmware/<SOC>/` 与 `overlay/usr/local/linux-image-<SOC>.deb`；兼容现有 `3588`/`356x` 目录及旧文件名；指定 `SOC=...` 时自动切换并校验 |

## 9. 后续可选项（未在本次范围）

- 让 GitHub Actions 复用 `build/build-all.sh` 的同一套参数（A10 后续；Docker 容器已完成接入）。
- 如需完整解包回归，可增加 `--verify-full` 可选开关（默认关闭，7GB 解包耗时与空间成本高）。
- 如需保留旧镜像，可自行在运行脚本前复制 `build/update.img`；脚本本身不提供备份目录。
