/*
 * rga_check.c —— 板卡上的 RGA 冒烟测试（由 scripts/check-media.sh 编译运行）
 *
 * 覆盖（计划书阶段 1 的验收项）：
 *   1) virtualaddr：1080p RGBA8888 搬运（imcopy），逐字节比对
 *   2) 格式转换：RGBA8888 → NV12(YCbCr_420_SP)（imcvtcolor），验证 Y/UV 值
 *   3) 缩放：NV12 1920x1080 → 1280x720（improcess；imresize 在 rk3566 上不可用），验证亮度分布
 *   4) dmabuf：dma-heap 分配 → wrapbuffer_fd 导入 → 转换（验证 fd 路径可用）
 *   5) 耗时：搬运 / 缩放的 ms/次 与 CPU 时间
 *
 * 退出码：0 全部通过；1 有失败项。
 * 编译：gcc -O2 -I/usr/include/rga rga_check.c -lrga -o rga_check
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <sys/resource.h>

#if defined(__has_include)
# if __has_include(<linux/dma-heap.h>)
#  include <linux/dma-heap.h>
#  define HAVE_DMA_HEAP_H 1
# endif
#endif
#ifndef HAVE_DMA_HEAP_H
struct dma_heap_allocation_data {
    uint64_t len;
    uint32_t fd;
    uint32_t fd_flags;
    uint64_t heap_flags;
};
#define DMA_HEAP_IOC_MAGIC 'H'
#define DMA_HEAP_IOCTL_ALLOC _IOWR(DMA_HEAP_IOC_MAGIC, 0x0, struct dma_heap_allocation_data)
#endif

#include "im2d.h"

static int fails = 0;

static double now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1e6;
}

static double cpu_ms(void)
{
    struct rusage ru;
    getrusage(RUSAGE_SELF, &ru);
    return (ru.ru_utime.tv_sec + ru.ru_stime.tv_sec) * 1000.0 +
           (ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1000.0;
}

static void report(const char *name, int pass, const char *detail)
{
    printf("  [%s] %s%s%s\n", pass ? "PASS" : "FAIL", name,
           detail && *detail ? " : " : "", detail ? detail : "");
    if (!pass)
        fails++;
}

/* 1) 1080p RGBA8888 搬运 + 耗时 */
static void test_copy(void)
{
    const int W = 1920, H = 1080;
    const size_t sz = (size_t)W * H * 4;
    const int ITER = 30;
    uint32_t *src = malloc(sz), *dst = malloc(sz);

    if (!src || !dst) {
        report("copy 1080p RGBA8888", 0, "malloc failed");
        free(src); free(dst);
        return;
    }

    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            uint32_t r = (uint32_t)(x * 255 / W);
            uint32_t g = (uint32_t)(y * 255 / H);
            uint32_t b = (uint32_t)((x + y) * 255 / (W + H));
            src[y * W + x] = 0xFF000000u | (b << 16) | (g << 8) | r;
        }
    }
    memset(dst, 0, sz);

    rga_buffer_t s = wrapbuffer_virtualaddr(src, W, H, RK_FORMAT_RGBA_8888);
    rga_buffer_t d = wrapbuffer_virtualaddr(dst, W, H, RK_FORMAT_RGBA_8888);
    im_rect sr = { 0, 0, W, H };
    im_rect dr = { 0, 0, W, H };

    IM_STATUS ret = imcheck(s, d, sr, dr);
    if (ret != IM_STATUS_NOERROR) {
        report("copy 1080p RGBA8888", 0, imStrError_t(ret));
        free(src); free(dst);
        return;
    }

    ret = imcopy(s, d);
    if (ret != IM_STATUS_SUCCESS) {
        report("copy 1080p RGBA8888", 0, imStrError_t(ret));
        free(src); free(dst);
        return;
    }

    int eq = (memcmp(src, dst, sz) == 0);
    report("copy 1080p RGBA8888", eq, eq ? "memcmp ok" : "输出与输入不一致");

    /* 耗时：连续 ITER 次 */
    double t0 = now_ms(), c0 = cpu_ms();
    for (int i = 0; i < ITER; i++)
        imcopy(s, d);
    double t1 = now_ms(), c1 = cpu_ms();
    printf("  [INFO] copy 1080p RGBA: %.2f ms/op (wall), CPU %.2f ms/op\n",
           (t1 - t0) / ITER, (c1 - c0) / ITER);

    free(src);
    free(dst);
}

/* 2) RGBA8888 → NV12（上白下黑），并把它留给缩放测试 */
static uint8_t *test_cvt(int W, int H)
{
    const size_t nvsz = (size_t)W * H * 3 / 2;
    uint32_t *rgba = malloc((size_t)W * H * 4);
    uint8_t *nv12 = malloc(nvsz);

    if (!rgba || !nv12) {
        report("cvt RGBA8888 → NV12", 0, "malloc failed");
        free(rgba); free(nv12);
        return NULL;
    }

    for (int y = 0; y < H; y++) {
        uint32_t c = (y < H / 2) ? 0xFFFFFFFFu : 0xFF000000u;
        for (int x = 0; x < W; x++)
            rgba[y * W + x] = c;
    }
    memset(nv12, 0, nvsz);

    rga_buffer_t s = wrapbuffer_virtualaddr(rgba, W, H, RK_FORMAT_RGBA_8888);
    rga_buffer_t d = wrapbuffer_virtualaddr(nv12, W, H, RK_FORMAT_YCbCr_420_SP);
    im_rect sr = { 0, 0, W, H };
    im_rect dr = { 0, 0, W, H };

    IM_STATUS ret = imcheck(s, d, sr, dr);
    if (ret != IM_STATUS_NOERROR) {
        report("cvt RGBA8888 → NV12", 0, imStrError_t(ret));
        free(rgba); free(nv12);
        return NULL;
    }
    ret = imcvtcolor(s, d, RK_FORMAT_RGBA_8888, RK_FORMAT_YCbCr_420_SP);
    free(rgba);
    if (ret != IM_STATUS_SUCCESS) {
        report("cvt RGBA8888 → NV12", 0, imStrError_t(ret));
        free(nv12);
        return NULL;
    }

    int y_top = nv12[(size_t)(H / 4) * W + W / 2];
    int y_bot = nv12[(size_t)(H * 3 / 4) * W + W / 2];
    int uv = nv12[(size_t)W * H + W / 2];
    char detail[128];
    snprintf(detail, sizeof(detail), "Y_top=%d Y_bot=%d UV=%d", y_top, y_bot, uv);
    int pass = (y_top > 180) && (y_bot < 80) && (uv > 90) && (uv < 170);
    report("cvt RGBA8888 → NV12", pass, detail);
    return nv12;
}

/* 3) NV12 1920x1080 → 1280x720 缩放 */
static void test_scale(uint8_t *nv12, int SW, int SH)
{
    const int DW = 1280, DH = 720;
    const int ITER = 30;

    if (!nv12) {
        report("scale NV12 1080p → 720p", 0, "前置 cvt 测试失败，跳过");
        return;
    }

    uint8_t *out = malloc((size_t)DW * DH * 3 / 2);
    if (!out) {
        report("scale NV12 1080p → 720p", 0, "malloc failed");
        return;
    }
    memset(out, 0, (size_t)DW * DH * 3 / 2);

    rga_buffer_t s = wrapbuffer_virtualaddr(nv12, SW, SH, RK_FORMAT_YCbCr_420_SP);
    rga_buffer_t d = wrapbuffer_virtualaddr(out, DW, DH, RK_FORMAT_YCbCr_420_SP);
    im_rect sr = { 0, 0, SW, SH };
    im_rect dr = { 0, 0, DW, DH };
    rga_buffer_t pat;
    im_rect prect;
    memset(&pat, 0, sizeof(pat));
    memset(&prect, 0, sizeof(prect));

    IM_STATUS ret = imcheck(s, d, sr, dr);
    if (ret != IM_STATUS_NOERROR) {
        report("scale NV12 1080p → 720p", 0, imStrError_t(ret));
        free(out);
        return;
    }
    /*
     * 这里必须用 improcess(s, d, pat, sr, dr, prect, 0) 而不是 imresize(s, d)：
     * rk3566 上 librga 2.2.0 的 imresize()/imresize_t() 是坏的 ——
     *   1920x1080 -> 1280x720（NV12/RGBA 都一样）会触发 RGA 硬件 timeout
     *   （dmesg: "ID[n]: job hardware has timeout ... reset core"）随后进程 SIGSEGV；
     *   小尺寸（640x480->320x240、1280x720->640x360）虽返回成功，但只写了部分输出
     *   （dst 其余仍是 0）。
     * 用底层 improcess 带 sr/dr 显式框则 1080p 缩放、全幅输出都正常。
     */
    ret = improcess(s, d, pat, sr, dr, prect, 0);
    if (ret != IM_STATUS_SUCCESS) {
        report("scale NV12 1080p → 720p", 0, imStrError_t(ret));
        free(out);
        return;
    }

    int y_top = out[(size_t)(DH / 4) * DW + DW / 2];
    int y_bot = out[(size_t)(DH * 3 / 4) * DW + DW / 2];
    char detail[128];
    snprintf(detail, sizeof(detail), "Y_top=%d Y_bot=%d", y_top, y_bot);
    report("scale NV12 1080p → 720p", (y_top > 180) && (y_bot < 80), detail);

    double t0 = now_ms(), c0 = cpu_ms();
    for (int i = 0; i < ITER; i++)
        improcess(s, d, pat, sr, dr, prect, 0);
    double t1 = now_ms(), c1 = cpu_ms();
    printf("  [INFO] scale NV12 1080p->720p: %.2f ms/op (wall), CPU %.2f ms/op\n",
           (t1 - t0) / ITER, (c1 - c0) / ITER);

    free(out);
}

/* 4) dmabuf：dma-heap 分配 → wrapbuffer_fd → imcvtcolor */
static int heap_alloc(const char *path, uint64_t len)
{
    int heap = open(path, O_RDWR);
    if (heap < 0)
        return -1;

    struct dma_heap_allocation_data d;
    memset(&d, 0, sizeof(d));
    d.len = len;
    d.fd_flags = O_RDWR | O_CLOEXEC;
    d.heap_flags = 0;

    if (ioctl(heap, DMA_HEAP_IOCTL_ALLOC, &d) != 0) {
        close(heap);
        return -1;
    }
    close(heap);
    return (int)d.fd;
}

static void test_dmabuf(void)
{
    const int W = 640, H = 480;
    const char *heaps[] = {
        "/dev/dma_heap/system-uncached",
        "/dev/dma_heap/system-dma32",
        "/dev/dma_heap/system",
    };
    const char *heap_used = NULL;
    int sfd = -1, dfd = -1;

    for (size_t i = 0; i < sizeof(heaps) / sizeof(heaps[0]); i++) {
        int fd = heap_alloc(heaps[i], (uint64_t)W * H * 4);
        if (fd >= 0) {
            heap_used = heaps[i];
            sfd = fd;
            dfd = heap_alloc(heaps[i], (uint64_t)W * H * 3 / 2);
            if (dfd < 0) {
                close(sfd);
                sfd = -1;
                heap_used = NULL;
                continue;
            }
            break;
        }
    }

    if (sfd < 0 || dfd < 0) {
        report("dmabuf (dma-heap) RGBA → NV12", 0, "没有可用的 /dev/dma_heap/* 或分配失败（属环境限制）");
        return;
    }

    uint32_t *sm = mmap(NULL, (size_t)W * H * 4, PROT_READ | PROT_WRITE,
                        MAP_SHARED, sfd, 0);
    uint8_t *dm = mmap(NULL, (size_t)W * H * 3 / 2, PROT_READ | PROT_WRITE,
                       MAP_SHARED, dfd, 0);
    if (sm == MAP_FAILED || dm == MAP_FAILED) {
        report("dmabuf (dma-heap) RGBA → NV12", 0, "mmap failed");
        goto out;
    }

    for (int y = 0; y < H; y++) {
        uint32_t c = (y < H / 2) ? 0xFFFFFFFFu : 0xFF000000u;
        for (int x = 0; x < W; x++)
            sm[y * W + x] = c;
    }
    memset(dm, 0, (size_t)W * H * 3 / 2);

    rga_buffer_t s = wrapbuffer_fd(sfd, W, H, RK_FORMAT_RGBA_8888);
    rga_buffer_t d = wrapbuffer_fd(dfd, W, H, RK_FORMAT_YCbCr_420_SP);
    im_rect sr = { 0, 0, W, H };
    im_rect dr = { 0, 0, W, H };

    IM_STATUS ret = imcheck(s, d, sr, dr);
    if (ret != IM_STATUS_NOERROR) {
        report("dmabuf (dma-heap) RGBA → NV12", 0, imStrError_t(ret));
        goto out;
    }
    ret = imcvtcolor(s, d, RK_FORMAT_RGBA_8888, RK_FORMAT_YCbCr_420_SP);
    if (ret != IM_STATUS_SUCCESS) {
        report("dmabuf (dma-heap) RGBA → NV12", 0, imStrError_t(ret));
        goto out;
    }

    int y_top = dm[(size_t)(H / 4) * W + W / 2];
    int y_bot = dm[(size_t)(H * 3 / 4) * W + W / 2];
    char detail[160];
    snprintf(detail, sizeof(detail), "heap=%s Y_top=%d Y_bot=%d", heap_used, y_top, y_bot);
    report("dmabuf (dma-heap) RGBA → NV12", (y_top > 180) && (y_bot < 80), detail);

out:
    if (sm != MAP_FAILED && sm)
        munmap(sm, (size_t)W * H * 4);
    if (dm != MAP_FAILED && dm)
        munmap(dm, (size_t)W * H * 3 / 2);
    if (sfd >= 0) close(sfd);
    if (dfd >= 0) close(dfd);
}

int main(void)
{
    printf("== rga_check ==\n");
    printf("  RGA: %s\n", querystring(RGA_VERSION));

    test_copy();

    uint8_t *nv = test_cvt(1920, 1080);
    test_scale(nv, 1920, 1080);
    free(nv);

    test_dmabuf();

    printf("== rga_check done: %s ==\n", fails ? "FAILED" : "ALL PASS");
    return fails ? 1 : 0;
}
