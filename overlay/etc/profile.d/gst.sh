# RK 平台的 GStreamer 环境变量（照 SDK debian12/overlay/etc/profile.d/gst.sh 精简）
# 登录 shell 生效；check-media.sh 自己也会 export 关键几项，不依赖本文件。

export GST_GL_API=gles2
export GST_GL_PLATFORM=egl
export GST_DEBUG_NO_COLOR=1
export GST_INSPECT_NO_COLORS=1

# 关掉 videodecoder 的 QoS（硬解更稳）
export GST_VIDEO_DECODER_QOS=0

# v4l2 首选像素格式 / videoconvert 首选格式
export GST_V4L2_PREFERRED_FOURCC=NV12:YU12:NV16:YUY2
export GST_VIDEO_CONVERT_PREFERRED_FORMAT=NV12:NV16:I420:YUY2

# v4l2src 默认设备与识别规则（摄像头走 /dev/video0 = rkisp_mainpath；不用 udev 软链）
export GST_V4L2_USE_LIBV4L2=1
export GST_V4L2SRC_DEFAULT_DEVICE=/dev/video0
export GST_V4L2SRC_RK_DEVICES=_mainpath:_selfpath:_bypass:_scale
export GST_V4L2SRC_MAX_RESOLUTION=3840x2160

# 默认视频输出
export AUTOVIDEOSINK_PREFERRED=xvimagesink
export PLAYBIN2_PREFERRED_VIDEOSINK=xvimagesink
