# syntax=docker/dockerfile:1.7
# =============================================================================
#  Kali Rootfs Builder — 薄容器（thin container）
# =============================================================================
#  设计原则：**镜像内不含任何构建逻辑**。
#
#  这个镜像只做一件事：提供一个装好全部依赖的 kali-rolling 环境。
#  真正的构建由仓库里的两个既有脚本完成，容器原封不动地调用它们：
#
#      scripts/build-rootfs.sh   ->  生成 build/rootfs/ 目录树
#      build/mk-image.sh         ->  打包成 build/rootfs.img
#
#  使用方法（详见 build/docker/README.md）：
#      bash build/docker/build.sh
#
#  仓库通过 -v 挂载进容器，所以：
#    * 改脚本不需要重建镜像；
#    * 产物（rootfs 5~10GB + rootfs.img 5~8GB）零拷贝直接落在宿主磁盘，
#      不经过 docker daemon，也不需要 docker cp。
# =============================================================================
FROM kalilinux/kali-rolling

# 构建期禁止一切交互式提问。
# debootstrap 与 chroot 内的 apt/dpkg 在缺少这两个变量时会挂起等待输入。
ENV DEBIAN_FRONTEND=noninteractive \
    DEBCONF_NONINTERACTIVE_SEEN=true \
    LC_ALL=C.UTF-8 \
    LANG=C.UTF-8 \
    APT_KEY_DONT_WARN_ON_DANGEROUS_USAGE=1

# -----------------------------------------------------------------------------
#  APT 镜像源（可用 --build-arg 覆盖）
# -----------------------------------------------------------------------------
#  基础镜像的源是 http.kali.org —— 一个 GeoIP 重定向服务，国内会被分到
#  清华/东软等教育网镜像。部分网络会被镜像站 403（IP 段屏蔽）或解析失败，
#  导致 docker build 阶段 apt-get install 直接挂掉。
#
#  固定用阿里云源，本地和 CI 一致（GitHub Actions 里也是它，实测可达）。
#  要换源用 --build-arg 覆盖，例如：
#      docker build --build-arg APT_MIRROR=<另一个具体镜像站> .
#
#  ★ 不要用 https://http.kali.org/kali —— 它是 GeoIP 重定向服务，apt 每个
#    请求会被 302 到不同的镜像站。2026-10-31 的 Actions 就是这样挂的：
#    一部分包被分到 kali.darklab.sh（104.161.46.133），那个站点的 TLS 证书
#    与 SNI 不匹配，apt 报
#        SSL connection failed: error:0A000458:SSL routines::tlsv1 unrecognized name
#    随后 E: Failed to fetch 若干个包，apt 退出码 100，docker build 直接失败。
#    阿里云是直连镜像、不做重定向，不会出现「同一次构建里一部分包走坏站点」。
#
#  ★★ 为什么不能只写 /etc/apt/sources.list（踩过两次的坑）
#
#    Kali 2026.2 起，APT 源改为 **deb822 格式**，存放在
#        /etc/apt/sources.list.d/kali.sources
#    而旧的 /etc/apt/sources.list 在官方镜像/新装系统里**根本不存在**。
#
#    如果只做 `echo ... > /etc/apt/sources.list`：
#      * 那只是**新增**了一个源文件；
#      * 基础镜像自带的 kali.sources（URIs: http://http.kali.org/kali/）
#        依然生效 —— apt 会把两个源都读进来；
#      * 国内的 GeoIP 会把它指到清华/东软，IP 段一旦被屏蔽就是
#        403 Forbidden，`apt-get update` 直接失败。
#    → 表现就是「明明改了阿里云源，构建还是去访问清华源」。
#
#    所以**必须先把 sources.list.d 里的既有定义删掉**，再写自己的。
#
#  换源的两个细节：
#    1) kali-rolling 底包里没有 ca-certificates，https 源在装上它之前用不了。
#       所以第一遍 update 用 **http** 保底（只装 ca-certificates，面极小），
#       第二遍再切到正式源（默认 ${APT_MIRROR}，https）。
#       http 传输不降低安全性 —— 源元数据仍有 Signed-By 签名校验。
#    2) Signed-By 指向镜像自带的 kali-archive-keyring；万一该 keyring 不存在，
#       退化为 Trusted: yes（仍然可用，但跳过签名校验）。
#
#  注意：这层镜像里的 apt 源**只影响 docker build 阶段装依赖**；
#  rootfs 内的源由 build-rootfs.sh 第 37 行的 mirror= 变量决定（也是阿里云），
#  debootstrap 生成的传统 sources.list 会被该脚本整份覆写，两者相互独立。
# -----------------------------------------------------------------------------
ARG APT_MIRROR=https://mirrors.aliyun.com/kali

RUN set -eux; \
    rm -f /etc/apt/sources.list /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list; \
    KEYRING=/usr/share/keyrings/kali-archive-keyring.gpg; \
    if [ -f "$KEYRING" ]; then SIGNED="Signed-By: $KEYRING"; else SIGNED="Trusted: yes"; fi; \
    printf 'Acquire::Retries "5";\nAcquire::http::Timeout "30";\nAcquire::https::Timeout "30";\n' \
        > /etc/apt/apt.conf.d/99-retries; \
    printf 'Types: deb\nURIs: http://mirrors.aliyun.com/kali\nSuites: kali-rolling\nComponents: main contrib non-free non-free-firmware\n%s\n' "$SIGNED" \
        > /etc/apt/sources.list.d/kali.sources; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates; \
    printf 'Types: deb\nURIs: %s\nSuites: kali-rolling\nComponents: main contrib non-free non-free-firmware\n%s\n' "$APT_MIRROR" "$SIGNED" \
        > /etc/apt/sources.list.d/kali.sources; \
    rm -rf /var/lib/apt/lists/*; \
    apt-get update; \
    echo ">>> 生效的 apt 源:"; \
    cat /etc/apt/sources.list.d/kali.sources

# -----------------------------------------------------------------------------
#  依赖清单
# -----------------------------------------------------------------------------
#  这份清单是从「既有的两个脚本实际调用了什么」反推出来的，
#  而不是照抄 README —— README 那份是从 Ubuntu 项目继承来的，有失效项。
#
#  按用途分组：
#    debootstrap              第 50/55 行：生成 kali-rolling 基础系统
#    qemu-user / qemu-user-binfmt   仅 x86_64 需要！见下方 ★★ 说明
#                            （注意：**不是** qemu-user-static，该包已被 Debian 删除）
#    util-linux / mount      第 67-70、290-291 行：mount / umount / findmnt
#    e2fsprogs               mk-image.sh 第 26/29/30 行：mkfs.ext4/e2fsck/resize2fs
#    sudo                    mk-image.sh 第 20/21/26/29/30 行共 5 处调用
#                            （容器内以 root 运行，sudo cmd 等价于直接执行）
#    coreutils/findutils     mk-image.sh 第 20/21 行：du / find / wc
#    tar/gzip/xz/zstd/pigz   归档与压缩
#    build-essential + gcc-aarch64-linux-gnu  交叉编译
#    bison/flex/bc/libssl-dev/libncurses-dev  内核与 u-boot 构建依赖
#    u-boot-tools            mkimage
#    device-tree-compiler    dtc
#    rsync/kmod/cpio/fakeroot/fakechroot      initramfs 与 rootfs 操作
#    parted/fdisk/dosfstools/mtools           分区与 FAT 操作
#    udev/uuid-runtime       uuidgen 等
#    python3/python-is-python3                部分工具脚本依赖
#
#  刻意不装的项：
#    * python2 —— README 里列了它，但 kali-rolling 早已移除该包，
#      照抄会让 apt-get install 直接失败。这是必须注意的差异。
#    * binfmt-support —— 靠 systemd 服务注册 binfmt，但 docker build 阶段
#      服务不会启动（日志里可见 policy-rc.d denied），在本方案里从未生效。
#
#  ★★ qemu 的安装：一个必须处理的上游变更（否则交叉构建静默走错分支）
#
#    build-rootfs.sh 第 50 行用 `[ -f /usr/bin/qemu-aarch64-static ]` 决定路径：
#        存在     → debootstrap --foreign + cp 进 chroot + second-stage（交叉）
#        不存在   → debootstrap --arch arm64（原生）
#
#    但这个文件名在现代 Debian/Kali 上**已经不存在了**，原因是两步上游变更：
#
#      ① Debian qemu 1:9.1.0（2024-09）把静态二进制从 qemu-user-static
#         搬到了 qemu-user（qemu-user 现在本身就是静态链接），
#         并且**去掉了 -static 后缀** —— 真正的二进制叫 /usr/bin/qemu-aarch64。
#         当时靠 qemu-user-static 这个 transitional 包提供 -static 兼容软链。
#      ② Debian bug #1124747（2026-01）**直接删除了 qemu-user-static 包**，
#         其职责由 qemu-user-binfmt 的 Provides: 承接 ——
#         于是 `apt-get install qemu-user-static` 仍能成功，却**不再创建任何
#         -static 软链**。
#
#    后果：若不处理，第 50 行判断恒为假，x86_64 上会**静默**改走原生分支，
#    与脚本作者设计的 --foreign 交叉流程不符（且 cp 那步永不执行）。
#
#    对策：装 qemu-user（现在它就是静态的），并补建 -static 别名。
#    因为是软链到**静态**二进制，语义上完全成立 —— 第 54 行 cp 进 chroot
#    也依然可用，脚本零改动。
#
#    架构差异：
#      x86_64 容器：需要 qemu-aarch64（交叉构建 arm64 rootfs）。
#      arm64 容器：rootfs 原生执行；但打包工具 afptool/rkImageMaker 是 x86_64
#                  静态二进制，仍需安装 qemu-user 并用 qemu-x86_64-static 模拟
#                  （板级内核常关闭 CONFIG_BINFMT_MISC，所以走显式前缀而非 binfmt）。
#    注意：arm64 容器绝不能创建 /usr/bin/qemu-aarch64-static 软链，否则
#          build-rootfs.sh 会误判成 x86_64 交叉流程。
# -----------------------------------------------------------------------------
RUN set -eux; \
    apt-get install -y --no-install-recommends \
        debootstrap \
        util-linux mount e2fsprogs sudo \
        coreutils findutils tar gzip xz-utils zstd pigz \
        build-essential gcc-aarch64-linux-gnu \
        bison flex bc libssl-dev libncurses-dev \
        u-boot-tools device-tree-compiler \
        rsync kmod cpio fakeroot fakechroot \
        parted fdisk dosfstools mtools \
        udev uuid-runtime git git-lfs \
        python3 python3-minimal python-is-python3 \
        wget curl ca-certificates file procps bsdextrautils; \
    echo ">>> 生效的 apt 源:"; \
    cat /etc/apt/sources.list.d/kali.sources; \
    if [ "$(uname -m)" = "x86_64" ] || [ "$(uname -m)" = "amd64" ]; then \
        echo ">>> x86_64 宿主：安装 qemu-user（静态，交叉构建 arm64 所需）"; \
        apt-get install -y --no-install-recommends qemu-user qemu-user-binfmt; \
        if [ ! -e /usr/bin/qemu-aarch64-static ]; then \
            echo ">>> 补建 /usr/bin/qemu-aarch64-static -> qemu-aarch64（见上方 ★★ 说明）"; \
            ln -sf /usr/bin/qemu-aarch64 /usr/bin/qemu-aarch64-static; \
        fi; \
        ls -l /usr/bin/qemu-aarch64 /usr/bin/qemu-aarch64-static || true; \
        test -x /usr/bin/qemu-aarch64-static; \
    elif [ "$(uname -m)" = "aarch64" ] || [ "$(uname -m)" = "arm64" ]; then \
        echo ">>> arm64 宿主：安装 qemu-user（用于模拟 x86_64 的 afptool/rkImageMaker）"; \
        apt-get install -y --no-install-recommends qemu-user; \
        if [ ! -e /usr/bin/qemu-x86_64-static ] && [ -x /usr/bin/qemu-x86_64 ]; then \
            echo ">>> 补建 /usr/bin/qemu-x86_64-static -> qemu-x86_64"; \
            ln -sf /usr/bin/qemu-x86_64 /usr/bin/qemu-x86_64-static; \
        fi; \
        ls -l /usr/bin/qemu-x86_64 /usr/bin/qemu-x86_64-static || true; \
        test -x /usr/bin/qemu-x86_64-static; \
        test ! -e /usr/bin/qemu-aarch64-static; \
    else \
        echo ">>> 不支持的架构: $(uname -m)"; exit 1; \
    fi; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb

# -----------------------------------------------------------------------------
#  入口脚本
# -----------------------------------------------------------------------------
#  入口只做容器环境自检（root / 仓库挂载），随后交给 build/build-all.sh：
#    1) rootfs 构建 -> build/rootfs.img -> build/update.img（emmc）
#    2) 预检、物料识别/切换、挂载清理、e2fsck 收尾、校验与报告均由 build-all.sh 负责
# -----------------------------------------------------------------------------
COPY build/docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

WORKDIR /work/kali-rootfs

# 用 ENTRYPOINT 而不是 CMD：运行容器时无需重复传参，
# 且入口脚本里的环境自检一定会执行。
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
