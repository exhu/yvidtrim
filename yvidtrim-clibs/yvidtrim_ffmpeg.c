#include "yvidtrim_ffmpeg.h"

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/avutil.h>
#include <libavutil/channel_layout.h>
#include <libavutil/dict.h>
#include <libavutil/display.h>
#include <libavutil/error.h>
#include <libavutil/frame.h>
#include <libavutil/hwcontext.h>
#include <libavutil/pixdesc.h>
#include <libavutil/samplefmt.h>
#include <libavutil/time.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const AVRational US_TIME_BASE = {1, 1000000};

struct yvidtrim_ffmpeg_Probe {
  AVFormatContext *fmt_ctx;
  int64_t start_time_us;
  int64_t duration_us;
  int primary_video_index;
  int primary_audio_index;
};

struct yvidtrim_ffmpeg_FrameHandle {
  AVFrame *frame;
};

struct yvidtrim_ffmpeg_Player {
  AVFormatContext *fmt_ctx;
  AVCodecContext *v_ctx;
  AVCodecContext *a_ctx;
  struct SwsContext *sws_ctx;
  struct SwrContext *swr_ctx;
  int swr_in_rate;
  enum AVSampleFormat swr_in_fmt;
  int swr_in_channels;
  AVPacket *tmp_pkt;
  AVFrame *tmp_frame;
  AVFrame *held_before;
  int64_t held_before_pts_us;
  AVFrame *held_after;
  int64_t held_after_pts_us;
  float *audio_buf;
  int audio_buf_cap;
  int video_idx;
  int audio_idx;
  int64_t start_time_us;
  int64_t drop_before_us;
  int audio_enabled;
  int keyframe_only;
  int demux_eof;
  int video_eof;
  int audio_eof;
  AVBufferRef *hw_device_ctx;
  enum AVPixelFormat hw_pix_fmt;
  AVFrame *hw_sw_frame;
  yvidtrim_ffmpeg_HwStatus hw_status;
  char hw_detail[128];
  int hw_alt_dec;   /* VAAPI-only decoder chosen over the default one */
  int hw_reopen;    /* alt decoder rejected by driver: reopen in sw   */
  int64_t last_seek_us;
  int audio_skips;  /* invalid audio packets skipped since last take  */
  char audio_skip_err[128];
};

static void write_err(
  char *buf,
  size_t cap,
  const char *prefix,
  int errnum
) {
  if (!buf || cap == 0) {
    return;
  }
  if (errnum < 0) {
    char av_err[128];
    av_strerror(errnum, av_err, sizeof(av_err));
    snprintf(buf, cap, "%s: %s", prefix, av_err);
  } else {
    snprintf(buf, cap, "%s", prefix);
  }
  buf[cap - 1] = '\0';
}

static void copy_str(char *dst, size_t cap, const char *src) {
  if (!dst || cap == 0) {
    return;
  }
  if (!src) {
    dst[0] = '\0';
    return;
  }
  snprintf(dst, cap, "%s", src);
  dst[cap - 1] = '\0';
}

static int64_t compute_start_time_us(const AVFormatContext *fmt_ctx) {
  if (fmt_ctx->start_time != AV_NOPTS_VALUE) {
    return av_rescale_q(fmt_ctx->start_time, AV_TIME_BASE_Q, US_TIME_BASE);
  }
  int64_t min_start = INT64_MAX;
  for (unsigned int i = 0; i < fmt_ctx->nb_streams; i++) {
    const AVStream *st = fmt_ctx->streams[i];
    if (st->start_time != AV_NOPTS_VALUE) {
      const int64_t us = av_rescale_q(
        st->start_time, st->time_base, US_TIME_BASE
      );
      if (us < min_start) {
        min_start = us;
      }
    }
  }
  return min_start == INT64_MAX ? 0 : min_start;
}

static int64_t compute_duration_us(const AVFormatContext *fmt_ctx) {
  if (fmt_ctx->duration != AV_NOPTS_VALUE && fmt_ctx->duration > 0) {
    return av_rescale_q(fmt_ctx->duration, AV_TIME_BASE_Q, US_TIME_BASE);
  }
  int64_t max_dur = 0;
  for (unsigned int i = 0; i < fmt_ctx->nb_streams; i++) {
    const AVStream *st = fmt_ctx->streams[i];
    if (st->duration != AV_NOPTS_VALUE && st->duration > 0) {
      const int64_t us = av_rescale_q(
        st->duration, st->time_base, US_TIME_BASE
      );
      if (us > max_dur) {
        max_dur = us;
      }
    }
  }
  return max_dur;
}

static int64_t normalize_pts_us(
  int64_t raw_pts,
  AVRational tb,
  int64_t start_us
) {
  if (raw_pts == AV_NOPTS_VALUE) {
    return 0;
  }
  const int64_t us = av_rescale_q(raw_pts, tb, US_TIME_BASE);
  const int64_t rel = us - start_us;
  return rel < 0 ? 0 : rel;
}

static yvidtrim_ffmpeg_ColorSpace map_color_space(enum AVColorSpace spc) {
  switch (spc) {
    case AVCOL_SPC_BT709:
      return YVIDTRIM_FFMPEG_COLOR_SPACE_BT709;
    case AVCOL_SPC_BT470BG:
    case AVCOL_SPC_SMPTE170M:
    case AVCOL_SPC_SMPTE240M:
      return YVIDTRIM_FFMPEG_COLOR_SPACE_BT601;
    case AVCOL_SPC_BT2020_NCL:
    case AVCOL_SPC_BT2020_CL:
      return YVIDTRIM_FFMPEG_COLOR_SPACE_BT2020;
    default:
      return YVIDTRIM_FFMPEG_COLOR_SPACE_UNKNOWN;
  }
}

static yvidtrim_ffmpeg_ColorRange map_color_range(
  enum AVColorRange rng,
  enum AVPixelFormat fmt
) {
  if (fmt == AV_PIX_FMT_YUVJ420P || fmt == AV_PIX_FMT_YUVJ422P
      || fmt == AV_PIX_FMT_YUVJ444P) {
    return YVIDTRIM_FFMPEG_COLOR_RANGE_FULL;
  }
  if (rng == AVCOL_RANGE_MPEG) {
    return YVIDTRIM_FFMPEG_COLOR_RANGE_LIMITED;
  }
  if (rng == AVCOL_RANGE_JPEG) {
    return YVIDTRIM_FFMPEG_COLOR_RANGE_FULL;
  }
  return YVIDTRIM_FFMPEG_COLOR_RANGE_UNKNOWN;
}

static int open_format(
  const char *path,
  AVFormatContext **ctx_out,
  char *err_buf,
  size_t err_cap
) {
  AVFormatContext *ctx = NULL;
  int rc = avformat_open_input(&ctx, path, NULL, NULL);
  if (rc < 0) {
    write_err(err_buf, err_cap, "Failed to open media", rc);
    return -1;
  }
  rc = avformat_find_stream_info(ctx, NULL);
  if (rc < 0) {
    write_err(err_buf, err_cap, "Failed to read stream info", rc);
    avformat_close_input(&ctx);
    return -1;
  }
  *ctx_out = ctx;
  return 0;
}

yvidtrim_ffmpeg_Probe *yvidtrim_ffmpeg_probe_open(
  const char *path,
  char *err_buf,
  size_t err_cap
) {
  if (!path || path[0] == '\0') {
    write_err(err_buf, err_cap, "Invalid empty path", 0);
    return NULL;
  }
  AVFormatContext *fmt_ctx = NULL;
  if (open_format(path, &fmt_ctx, err_buf, err_cap) != 0) {
    return NULL;
  }
  yvidtrim_ffmpeg_Probe *p =
    (yvidtrim_ffmpeg_Probe *)calloc(1, sizeof(*p));
  if (!p) {
    write_err(err_buf, err_cap, "Out of memory", 0);
    avformat_close_input(&fmt_ctx);
    return NULL;
  }
  p->fmt_ctx = fmt_ctx;
  p->start_time_us = compute_start_time_us(fmt_ctx);
  p->duration_us = compute_duration_us(fmt_ctx);
  const int v_idx = av_find_best_stream(
    fmt_ctx, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0
  );
  const int a_idx = av_find_best_stream(
    fmt_ctx, AVMEDIA_TYPE_AUDIO, -1, v_idx, NULL, 0
  );
  p->primary_video_index = v_idx >= 0 ? v_idx : -1;
  p->primary_audio_index = a_idx >= 0 ? a_idx : -1;
  return p;
}

int yvidtrim_ffmpeg_probe_container(
  const yvidtrim_ffmpeg_Probe *probe,
  yvidtrim_ffmpeg_ContainerInfo *out
) {
  if (!probe || !probe->fmt_ctx || !out) {
    return -1;
  }
  memset(out, 0, sizeof(*out));
  const char *fmt_name = probe->fmt_ctx->iformat
    ? probe->fmt_ctx->iformat->name
    : "";
  copy_str(out->format_name, sizeof(out->format_name), fmt_name);
  out->duration_us = probe->duration_us;
  out->start_time_us = probe->start_time_us;
  out->bit_rate = probe->fmt_ctx->bit_rate;
  out->stream_count = (int)probe->fmt_ctx->nb_streams;
  out->primary_video_index = probe->primary_video_index;
  out->primary_audio_index = probe->primary_audio_index;
  return 0;
}

static const int32_t *display_matrix(const AVStream *st) {
  const size_t min_size = 9 * sizeof(int32_t);
#if LIBAVCODEC_VERSION_INT >= AV_VERSION_INT(60, 31, 102)
  const AVPacketSideData *sd = av_packet_side_data_get(
    st->codecpar->coded_side_data,
    st->codecpar->nb_coded_side_data,
    AV_PKT_DATA_DISPLAYMATRIX
  );
  if (!sd || sd->size < min_size) {
    return NULL;
  }
  return (const int32_t *)sd->data;
#else
  size_t size = 0;
  const uint8_t *data = av_stream_get_side_data(
    st, AV_PKT_DATA_DISPLAYMATRIX, &size
  );
  return data && size >= min_size ? (const int32_t *)data : NULL;
#endif
}

/* Clockwise quarter turn of the display matrix; 0 when there is none or
 * its angle is not a quarter turn. */
static int stream_rotation(const AVStream *st) {
  const int32_t *matrix = display_matrix(st);
  if (!matrix) {
    return 0;
  }
  /* av_display_rotation_get is counter-clockwise, NaN when degenerate. */
  const double ccw = av_display_rotation_get(matrix);
  if (ccw != ccw) {
    return 0;
  }
  const double cw = ccw > 0 ? 360.0 - ccw : -ccw;
  const int quarter = (int)(cw / 90.0 + 0.5);
  const double off = cw - quarter * 90.0;
  return off > -1.0 && off < 1.0 ? (quarter % 4) * 90 : 0;
}

static void fill_video_geometry(
  AVFormatContext *fmt_ctx,
  AVStream *st,
  yvidtrim_ffmpeg_StreamInfo *out
) {
  const AVRational sar = av_guess_sample_aspect_ratio(fmt_ctx, st, NULL);
  const int known = sar.num > 0 && sar.den > 0;
  out->sar_num = known ? sar.num : 1;
  out->sar_den = known ? sar.den : 1;
  out->rotation = stream_rotation(st);
}

static void fill_video_stream_info(
  AVFormatContext *fmt_ctx,
  AVStream *st,
  yvidtrim_ffmpeg_StreamInfo *out
) {
  const AVCodecParameters *par = st->codecpar;
  const AVRational fps = av_guess_frame_rate(fmt_ctx, st, NULL);
  const enum AVPixelFormat pix_fmt = (enum AVPixelFormat)par->format;
  out->width = par->width;
  out->height = par->height;
  out->fps_num = fps.num;
  out->fps_den = fps.den;
  out->avg_fps_num = st->avg_frame_rate.num;
  out->avg_fps_den = st->avg_frame_rate.den;
  copy_str(
    out->pix_fmt_name,
    sizeof(out->pix_fmt_name),
    av_get_pix_fmt_name(pix_fmt)
  );
  out->color_space = map_color_space(par->color_space);
  out->color_range = map_color_range(par->color_range, pix_fmt);
  copy_str(
    out->color_primaries,
    sizeof(out->color_primaries),
    av_color_primaries_name(par->color_primaries)
  );
  copy_str(
    out->color_trc,
    sizeof(out->color_trc),
    av_color_transfer_name(par->color_trc)
  );
  copy_str(
    out->color_matrix,
    sizeof(out->color_matrix),
    av_color_space_name(par->color_space)
  );
  fill_video_geometry(fmt_ctx, st, out);
}

static void fill_audio_stream_info(
  const AVCodecParameters *par,
  yvidtrim_ffmpeg_StreamInfo *out
) {
  out->sample_rate = par->sample_rate;
  out->channels = par->ch_layout.nb_channels;
  if (av_channel_layout_describe(
        &par->ch_layout,
        out->channel_layout,
        sizeof(out->channel_layout)
      ) < 0) {
    out->channel_layout[0] = '\0';
  }
  copy_str(
    out->sample_fmt_name,
    sizeof(out->sample_fmt_name),
    av_get_sample_fmt_name((enum AVSampleFormat)par->format)
  );
}

static yvidtrim_ffmpeg_StreamKind map_stream_kind(enum AVMediaType type) {
  switch (type) {
    case AVMEDIA_TYPE_VIDEO:
      return YVIDTRIM_FFMPEG_STREAM_VIDEO;
    case AVMEDIA_TYPE_AUDIO:
      return YVIDTRIM_FFMPEG_STREAM_AUDIO;
    case AVMEDIA_TYPE_SUBTITLE:
      return YVIDTRIM_FFMPEG_STREAM_SUBTITLE;
    default:
      return YVIDTRIM_FFMPEG_STREAM_OTHER;
  }
}

int yvidtrim_ffmpeg_probe_stream(
  const yvidtrim_ffmpeg_Probe *probe,
  int idx,
  yvidtrim_ffmpeg_StreamInfo *out
) {
  if (!probe || !probe->fmt_ctx || !out) {
    return -1;
  }
  if (idx < 0 || (unsigned int)idx >= probe->fmt_ctx->nb_streams) {
    return -1;
  }
  memset(out, 0, sizeof(*out));
  AVStream *st = probe->fmt_ctx->streams[idx];
  const AVCodecParameters *par = st->codecpar;
  out->stream_index = idx;
  out->kind = map_stream_kind(par->codec_type);
  copy_str(
    out->codec_name,
    sizeof(out->codec_name),
    avcodec_get_name(par->codec_id)
  );
  copy_str(
    out->profile_name,
    sizeof(out->profile_name),
    avcodec_profile_name(par->codec_id, par->profile)
  );
  out->level = par->level;
  out->bit_rate = par->bit_rate;
  if (par->codec_type == AVMEDIA_TYPE_VIDEO) {
    fill_video_stream_info(probe->fmt_ctx, st, out);
  } else if (par->codec_type == AVMEDIA_TYPE_AUDIO) {
    fill_audio_stream_info(par, out);
  }
  const AVDictionaryEntry *lang = av_dict_get(
    st->metadata, "language", NULL, 0
  );
  copy_str(out->language, sizeof(out->language), lang ? lang->value : "");
  out->is_default = (st->disposition & AV_DISPOSITION_DEFAULT) != 0 ? 1 : 0;
  return 0;
}

static int cmp_keyframe_pts(const void *a, const void *b) {
  const int64_t va = ((const yvidtrim_ffmpeg_Keyframe *)a)->pts_us;
  const int64_t vb = ((const yvidtrim_ffmpeg_Keyframe *)b)->pts_us;
  if (va < vb) {
    return -1;
  }
  return va > vb ? 1 : 0;
}

/* Keeps the first of keyframes sharing a PTS; arr is sorted by PTS. */
static size_t dedup_sorted_keyframes(
  yvidtrim_ffmpeg_Keyframe *arr,
  size_t count
) {
  if (count == 0) {
    return 0;
  }
  size_t write = 1;
  for (size_t i = 1; i < count; i++) {
    if (arr[i].pts_us != arr[write - 1].pts_us) {
      arr[write++] = arr[i];
    }
  }
  return write;
}

typedef struct KeyframeScan {
  yvidtrim_ffmpeg_Keyframe *arr;
  size_t len;
  size_t cap;
  int64_t packet_count;
  /* Raw PTS of the last keyframe in decode order, or AV_NOPTS_VALUE. */
  int64_t last_key_raw_pts;
} KeyframeScan;

static int append_keyframe(KeyframeScan *scan, yvidtrim_ffmpeg_Keyframe kf) {
  if (scan->len == scan->cap) {
    const size_t new_cap = scan->cap == 0 ? 64 : (scan->cap * 2);
    yvidtrim_ffmpeg_Keyframe *next = (yvidtrim_ffmpeg_Keyframe *)realloc(
      scan->arr, new_cap * sizeof(yvidtrim_ffmpeg_Keyframe)
    );
    if (!next) {
      return -1;
    }
    scan->arr = next;
    scan->cap = new_cap;
  }
  scan->arr[scan->len++] = kf;
  return 0;
}

/* Records one video packet in decode order; returns 0 or -1 on OOM. */
static int scan_video_packet(
  KeyframeScan *scan,
  const AVPacket *pkt,
  AVRational tb,
  int64_t start_us
) {
  const int64_t index = scan->packet_count++;
  if (pkt->flags & AV_PKT_FLAG_KEY) {
    const int64_t raw = pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts;
    scan->last_key_raw_pts = pkt->pts;
    if (raw == AV_NOPTS_VALUE) {
      return 0;
    }
    const int64_t norm = normalize_pts_us(raw, tb, start_us);
    const yvidtrim_ffmpeg_Keyframe kf = { norm, index, 0, norm };
    return append_keyframe(scan, kf);
  }
  if (scan->len == 0 || scan->last_key_raw_pts == AV_NOPTS_VALUE
      || pkt->pts == AV_NOPTS_VALUE || pkt->pts >= scan->last_key_raw_pts) {
    return 0;
  }
  yvidtrim_ffmpeg_Keyframe *kf = &scan->arr[scan->len - 1];
  const int64_t norm = normalize_pts_us(pkt->pts, tb, start_us);
  kf->leading_count++;
  if (norm < kf->leading_start_us) {
    kf->leading_start_us = norm;
  }
  return 0;
}

static int scan_keyframe_packets(
  AVFormatContext *fmt_ctx,
  int vid_idx,
  int64_t start_us,
  KeyframeScan *scan
) {
  AVPacket *pkt = av_packet_alloc();
  if (!pkt) {
    return -1;
  }
  const AVStream *st = fmt_ctx->streams[vid_idx];
  int rc = 0;
  while ((rc = av_read_frame(fmt_ctx, pkt)) >= 0) {
    if (pkt->stream_index == vid_idx
        && scan_video_packet(scan, pkt, st->time_base, start_us) != 0) {
      rc = AVERROR(ENOMEM);
      av_packet_unref(pkt);
      break;
    }
    av_packet_unref(pkt);
  }
  av_packet_free(&pkt);
  return rc == AVERROR_EOF ? 0 : -1;
}

int yvidtrim_ffmpeg_probe_keyframes(
  yvidtrim_ffmpeg_Probe *probe,
  int vid_idx,
  yvidtrim_ffmpeg_Keyframe **keys_out,
  size_t *count_out,
  int64_t *packet_count_out
) {
  if (!probe || !probe->fmt_ctx || !keys_out || !count_out
      || !packet_count_out) {
    return -1;
  }
  *keys_out = NULL;
  *count_out = 0;
  *packet_count_out = 0;
  if (vid_idx < 0 || (unsigned int)vid_idx >= probe->fmt_ctx->nb_streams) {
    return -1;
  }
  if (probe->fmt_ctx->streams[vid_idx]->codecpar->codec_type
      != AVMEDIA_TYPE_VIDEO) {
    return -1;
  }
  av_seek_frame(probe->fmt_ctx, -1, 0, AVSEEK_FLAG_BACKWARD);
  KeyframeScan scan = { NULL, 0, 0, 0, AV_NOPTS_VALUE };
  if (scan_keyframe_packets(
        probe->fmt_ctx, vid_idx, probe->start_time_us, &scan
      ) != 0) {
    free(scan.arr);
    return -1;
  }
  size_t len = scan.len;
  if (len > 0) {
    qsort(scan.arr, len, sizeof(yvidtrim_ffmpeg_Keyframe), cmp_keyframe_pts);
    len = dedup_sorted_keyframes(scan.arr, len);
  }
  *keys_out = scan.arr;
  *count_out = len;
  *packet_count_out = scan.packet_count;
  return 0;
}

void yvidtrim_ffmpeg_free_keyframes(yvidtrim_ffmpeg_Keyframe *keys) {
  free(keys);
}

void yvidtrim_ffmpeg_probe_close(yvidtrim_ffmpeg_Probe *probe) {
  if (!probe) {
    return;
  }
  avformat_close_input(&probe->fmt_ctx);
  free(probe);
}

static void set_hw_status(
  yvidtrim_ffmpeg_Player *p,
  yvidtrim_ffmpeg_HwStatus status,
  const char *detail
) {
  p->hw_status = status;
  copy_str(p->hw_detail, sizeof(p->hw_detail), detail);
}

static void set_hw_format_fallback(
  yvidtrim_ffmpeg_Player *p,
  const AVCodecContext *ctx
) {
  const char *profile = avcodec_profile_name(ctx->codec_id, ctx->profile);
  char detail[sizeof(p->hw_detail)];
  snprintf(
    detail,
    sizeof(detail),
    "%s %s %dx%d",
    avcodec_get_name(ctx->codec_id),
    profile ? profile : "unknown-profile",
    ctx->coded_width,
    ctx->coded_height
  );
  set_hw_status(p, YVIDTRIM_FFMPEG_HW_SW_FORMAT, detail);
}

static enum AVPixelFormat vaapi_get_format(
  AVCodecContext *ctx,
  const enum AVPixelFormat *fmts
) {
  yvidtrim_ffmpeg_Player *p = (yvidtrim_ffmpeg_Player *)ctx->opaque;
  for (const enum AVPixelFormat *f = fmts; *f != AV_PIX_FMT_NONE; f++) {
    if (*f == p->hw_pix_fmt) {
      p->hw_status = YVIDTRIM_FFMPEG_HW_VAAPI;
      return *f;
    }
  }
  set_hw_format_fallback(p, ctx);
  /* An alternate decoder (e.g. native av1) cannot decode in software;
   * the step loop swaps in the default decoder when it errors out. */
  p->hw_reopen = p->hw_alt_dec;
  for (const enum AVPixelFormat *f = fmts; *f != AV_PIX_FMT_NONE; f++) {
    const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get(*f);
    if (desc && !(desc->flags & AV_PIX_FMT_FLAG_HWACCEL)) {
      return *f;
    }
  }
  return AV_PIX_FMT_NONE;
}

static int find_vaapi_config(
  const AVCodec *dec,
  enum AVPixelFormat *pix_fmt_out
) {
  for (int i = 0; ; i++) {
    const AVCodecHWConfig *cfg = avcodec_get_hw_config(dec, i);
    if (!cfg) {
      return -1;
    }
    if ((cfg->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX)
        && cfg->device_type == AV_HWDEVICE_TYPE_VAAPI) {
      *pix_fmt_out = cfg->pix_fmt;
      return 0;
    }
  }
}

/* Tries DRM render nodes first so the chosen node can be reported, then
 * FFmpeg's default device lookup. Returns 0 or the last AVERROR. */
static int create_vaapi_device(yvidtrim_ffmpeg_Player *p) {
  char node[32];
  for (int i = 128; i < 136; i++) {
    snprintf(node, sizeof(node), "/dev/dri/renderD%d", i);
    if (av_hwdevice_ctx_create(
          &p->hw_device_ctx, AV_HWDEVICE_TYPE_VAAPI, node, NULL, 0
        ) == 0) {
      copy_str(p->hw_detail, sizeof(p->hw_detail), node);
      return 0;
    }
  }
  const int rc = av_hwdevice_ctx_create(
    &p->hw_device_ctx, AV_HWDEVICE_TYPE_VAAPI, NULL, NULL, 0
  );
  if (rc == 0) {
    copy_str(p->hw_detail, sizeof(p->hw_detail), "default");
  }
  return rc;
}

/* The default decoder may lack VAAPI (e.g. libdav1d for AV1); returns
 * another decoder for the same codec that has it (e.g. native av1). */
static const AVCodec *find_vaapi_decoder(enum AVCodecID id) {
  void *it = NULL;
  const AVCodec *c = NULL;
  enum AVPixelFormat fmt = AV_PIX_FMT_NONE;
  while ((c = av_codec_iterate(&it)) != NULL) {
    if (c->id == id && av_codec_is_decoder(c)
        && find_vaapi_config(c, &fmt) == 0) {
      return c;
    }
  }
  return NULL;
}

/* Picks the video decoder. When VAAPI applies, creates the device, sets
 * hw_pix_fmt and status PENDING; otherwise records why software is used
 * and returns sw_dec. */
static const AVCodec *select_video_decoder(
  yvidtrim_ffmpeg_Player *p,
  const AVCodec *sw_dec,
  int flags
) {
  if (flags & YVIDTRIM_FFMPEG_OPEN_SW_DECODE) {
    set_hw_status(p, YVIDTRIM_FFMPEG_HW_SW_FORCED, "");
    return sw_dec;
  }
  const AVCodec *dec = sw_dec;
  if (find_vaapi_config(dec, &p->hw_pix_fmt) != 0) {
    dec = find_vaapi_decoder(sw_dec->id);
    if (!dec || find_vaapi_config(dec, &p->hw_pix_fmt) != 0) {
      p->hw_pix_fmt = AV_PIX_FMT_NONE;
      set_hw_status(p, YVIDTRIM_FFMPEG_HW_SW_CODEC, sw_dec->name);
      return sw_dec;
    }
  }
  const int rc = create_vaapi_device(p);
  if (rc < 0) {
    char av_err[AV_ERROR_MAX_STRING_SIZE];
    av_strerror(rc, av_err, sizeof(av_err));
    p->hw_pix_fmt = AV_PIX_FMT_NONE;
    set_hw_status(p, YVIDTRIM_FFMPEG_HW_SW_DEVICE, av_err);
    return sw_dec;
  }
  p->hw_alt_dec = (dec != sw_dec);
  p->hw_status = YVIDTRIM_FFMPEG_HW_PENDING;
  return dec;
}

/* Returns 0 on success, -1 when out of memory. */
static int attach_vaapi(yvidtrim_ffmpeg_Player *p, AVCodecContext *ctx) {
  ctx->hw_device_ctx = av_buffer_ref(p->hw_device_ctx);
  if (!ctx->hw_device_ctx) {
    return -1;
  }
  ctx->opaque = p;
  ctx->get_format = vaapi_get_format;
  return 0;
}

/* hw_player is non-NULL for the video decoder (VAAPI attempt and frame
 * threading), NULL for audio. */
static int open_decoder(
  yvidtrim_ffmpeg_Player *hw_player,
  const AVStream *st,
  int flags,
  AVCodecContext **ctx_out,
  char *err_buf,
  size_t err_cap
) {
  const AVCodec *dec = avcodec_find_decoder(st->codecpar->codec_id);
  if (!dec) {
    write_err(err_buf, err_cap, "Decoder not found", 0);
    return -1;
  }
  if (hw_player) {
    dec = select_video_decoder(hw_player, dec, flags);
  }
  AVCodecContext *ctx = avcodec_alloc_context3(dec);
  if (!ctx) {
    write_err(err_buf, err_cap, "Failed to allocate codec context", 0);
    return -1;
  }
  int rc = avcodec_parameters_to_context(ctx, st->codecpar);
  const int want_hw = hw_player && hw_player->hw_pix_fmt != AV_PIX_FMT_NONE;
  if (rc < 0 || (want_hw && attach_vaapi(hw_player, ctx) != 0)) {
    write_err(err_buf, err_cap, "Failed to set up codec context", rc);
    avcodec_free_context(&ctx);
    return -1;
  }
  /* Keep frame threading even with VAAPI: get_format may still fall back
   * to software (SW_FORMAT), which must not run single-threaded. Frames
   * are downloaded right away, so extra hw surfaces stay bounded. */
  if (hw_player) {
    ctx->thread_count = 0;
  }
  rc = avcodec_open2(ctx, dec, NULL);
  if (rc < 0) {
    write_err(err_buf, err_cap, "Failed to open decoder", rc);
    avcodec_free_context(&ctx);
    return -1;
  }
  *ctx_out = ctx;
  return 0;
}

static int init_swr_from_params(
  yvidtrim_ffmpeg_Player *p,
  const AVChannelLayout *ch_layout,
  enum AVSampleFormat sample_fmt,
  int sample_rate
) {
  if (sample_rate <= 0 || sample_fmt == AV_SAMPLE_FMT_NONE) {
    return -1;
  }
  AVChannelLayout in_layout;
  AVChannelLayout out_layout;
  av_channel_layout_copy(&in_layout, ch_layout);
  if (in_layout.nb_channels <= 0) {
    av_channel_layout_default(&in_layout, 2);
  }
  av_channel_layout_copy(&out_layout, &in_layout);

  swr_free(&p->swr_ctx);
  const int rc = swr_alloc_set_opts2(
    &p->swr_ctx,
    &out_layout,
    AV_SAMPLE_FMT_FLT,
    sample_rate,
    &in_layout,
    sample_fmt,
    sample_rate,
    0,
    NULL
  );
  const int channels = out_layout.nb_channels;
  av_channel_layout_uninit(&in_layout);
  av_channel_layout_uninit(&out_layout);
  if (rc < 0 || !p->swr_ctx || swr_init(p->swr_ctx) < 0) {
    swr_free(&p->swr_ctx);
    return -1;
  }
  p->swr_in_rate = sample_rate;
  p->swr_in_fmt = sample_fmt;
  p->swr_in_channels = channels;
  return 0;
}

static int validate_player_streams(
  const AVFormatContext *fmt_ctx,
  int video_idx,
  int audio_idx,
  char *err_buf,
  size_t err_cap
) {
  if (video_idx < 0 && audio_idx < 0) {
    write_err(err_buf, err_cap, "At least one stream index required", 0);
    return -1;
  }
  if (video_idx >= 0) {
    if ((unsigned int)video_idx >= fmt_ctx->nb_streams
        || fmt_ctx->streams[video_idx]->codecpar->codec_type
          != AVMEDIA_TYPE_VIDEO) {
      write_err(err_buf, err_cap, "Invalid video stream index", 0);
      return -1;
    }
  }
  if (audio_idx >= 0) {
    if ((unsigned int)audio_idx >= fmt_ctx->nb_streams
        || fmt_ctx->streams[audio_idx]->codecpar->codec_type
          != AVMEDIA_TYPE_AUDIO) {
      write_err(err_buf, err_cap, "Invalid audio stream index", 0);
      return -1;
    }
  }
  return 0;
}

static int init_player_codecs(
  yvidtrim_ffmpeg_Player *p,
  int flags,
  char *err_buf,
  size_t err_cap
) {
  if (p->video_idx >= 0) {
    if (open_decoder(
          p,
          p->fmt_ctx->streams[p->video_idx],
          flags,
          &p->v_ctx,
          err_buf,
          err_cap
        ) != 0) {
      return -1;
    }
  }
  if (p->audio_idx >= 0) {
    if (open_decoder(
          NULL,
          p->fmt_ctx->streams[p->audio_idx],
          0,
          &p->a_ctx,
          err_buf,
          err_cap
        ) != 0) {
      return -1;
    }
    if (p->a_ctx->sample_fmt != AV_SAMPLE_FMT_NONE
        && p->a_ctx->sample_rate > 0) {
      if (init_swr_from_params(
            p,
            &p->a_ctx->ch_layout,
            p->a_ctx->sample_fmt,
            p->a_ctx->sample_rate
          ) != 0) {
        write_err(err_buf, err_cap, "Failed to init SwrContext", 0);
        return -1;
      }
    }
  }
  return 0;
}

/* Fills fields of a zeroed player; allocation failures leave NULL members
 * for the caller to check. */
static void init_player_state(
  yvidtrim_ffmpeg_Player *p,
  AVFormatContext *fmt_ctx,
  int video_idx,
  int audio_idx
) {
  p->fmt_ctx = fmt_ctx;
  p->video_idx = video_idx;
  p->audio_idx = audio_idx;
  p->start_time_us = compute_start_time_us(fmt_ctx);
  p->drop_before_us = INT64_MIN;
  p->audio_enabled = 1;
  p->video_eof = (video_idx < 0);
  p->audio_eof = (audio_idx < 0);
  p->hw_pix_fmt = AV_PIX_FMT_NONE;
  p->hw_status = video_idx < 0
    ? YVIDTRIM_FFMPEG_HW_SW_NO_VIDEO
    : YVIDTRIM_FFMPEG_HW_PENDING;
  p->tmp_pkt = av_packet_alloc();
  p->tmp_frame = av_frame_alloc();
  p->hw_sw_frame = av_frame_alloc();
  for (unsigned int i = 0; i < fmt_ctx->nb_streams; i++) {
    if ((int)i != video_idx && (int)i != audio_idx) {
      fmt_ctx->streams[i]->discard = AVDISCARD_ALL;
    }
  }
}

yvidtrim_ffmpeg_Player *yvidtrim_ffmpeg_player_open(
  const char *path,
  int video_idx,
  int audio_idx,
  int flags,
  char *err_buf,
  size_t err_cap
) {
  if (!path || path[0] == '\0') {
    write_err(err_buf, err_cap, "Invalid empty path", 0);
    return NULL;
  }
  AVFormatContext *fmt_ctx = NULL;
  if (open_format(path, &fmt_ctx, err_buf, err_cap) != 0) {
    return NULL;
  }
  if (validate_player_streams(
        fmt_ctx, video_idx, audio_idx, err_buf, err_cap
      ) != 0) {
    avformat_close_input(&fmt_ctx);
    return NULL;
  }
  yvidtrim_ffmpeg_Player *p =
    (yvidtrim_ffmpeg_Player *)calloc(1, sizeof(*p));
  if (!p) {
    write_err(err_buf, err_cap, "Out of memory", 0);
    avformat_close_input(&fmt_ctx);
    return NULL;
  }
  init_player_state(p, fmt_ctx, video_idx, audio_idx);
  if (!p->tmp_pkt || !p->tmp_frame || !p->hw_sw_frame
      || init_player_codecs(p, flags, err_buf, err_cap) != 0) {
    yvidtrim_ffmpeg_player_close(p);
    return NULL;
  }
  return p;
}

int yvidtrim_ffmpeg_player_seek(
  yvidtrim_ffmpeg_Player *player,
  int64_t target_us,
  int keyframe_only
) {
  if (!player || !player->fmt_ctx) {
    return -1;
  }
  if (target_us < 0) {
    target_us = 0;
  }
  const int64_t raw_target = target_us + player->start_time_us;
  const int rc = av_seek_frame(
    player->fmt_ctx, -1, raw_target, AVSEEK_FLAG_BACKWARD
  );
  if (rc < 0) {
    return -1;
  }
  if (player->v_ctx) {
    avcodec_flush_buffers(player->v_ctx);
    /* The native av1 decoder (FFmpeg 6.1) aborts on a DR1 assertion with
     * skip_frame; for alt decoders non-keys are dropped at send instead. */
    player->v_ctx->skip_frame = keyframe_only && !player->hw_alt_dec
      ? AVDISCARD_NONKEY
      : AVDISCARD_DEFAULT;
  }
  if (player->a_ctx) {
    avcodec_flush_buffers(player->a_ctx);
  }
  if (player->swr_ctx) {
    swr_init(player->swr_ctx);
  }
  av_frame_free(&player->held_before);
  av_frame_free(&player->held_after);
  player->demux_eof = 0;
  player->video_eof = (player->video_idx < 0);
  player->audio_eof = (player->audio_idx < 0);
  player->keyframe_only = (keyframe_only != 0);
  player->drop_before_us = keyframe_only ? INT64_MIN : target_us;
  player->last_seek_us = target_us;
  return 0;
}

/* Replaces the VAAPI-only alternate decoder with the default software
 * one after the driver rejected the stream, keeping the SW_FORMAT reason,
 * and restarts decoding from the last seek target. Returns 0 or -1. */
static int reopen_video_sw(yvidtrim_ffmpeg_Player *p) {
  const yvidtrim_ffmpeg_HwStatus status = p->hw_status;
  char detail[sizeof(p->hw_detail)];
  copy_str(detail, sizeof(detail), p->hw_detail);
  avcodec_free_context(&p->v_ctx);
  p->hw_reopen = 0;
  p->hw_alt_dec = 0;
  p->hw_pix_fmt = AV_PIX_FMT_NONE;
  char err[128];
  const int rc = open_decoder(
    p,
    p->fmt_ctx->streams[p->video_idx],
    YVIDTRIM_FFMPEG_OPEN_SW_DECODE,
    &p->v_ctx,
    err,
    sizeof(err)
  );
  set_hw_status(p, status, detail);
  if (rc != 0) {
    return -1;
  }
  return yvidtrim_ffmpeg_player_seek(p, p->last_seek_us, p->keyframe_only);
}

static AVFrame *convert_to_i420(
  yvidtrim_ffmpeg_Player *p,
  const AVFrame *src
) {
  p->sws_ctx = sws_getCachedContext(
    p->sws_ctx,
    src->width,
    src->height,
    (enum AVPixelFormat)src->format,
    src->width,
    src->height,
    AV_PIX_FMT_YUV420P,
    SWS_BILINEAR,
    NULL,
    NULL,
    NULL
  );
  if (!p->sws_ctx) {
    return NULL;
  }
  AVFrame *dst = av_frame_alloc();
  if (!dst) {
    return NULL;
  }
  dst->format = AV_PIX_FMT_YUV420P;
  dst->width = src->width;
  dst->height = src->height;
  if (av_frame_get_buffer(dst, 32) < 0) {
    av_frame_free(&dst);
    return NULL;
  }
  sws_scale(
    p->sws_ctx,
    (const uint8_t *const *)src->data,
    src->linesize,
    0,
    src->height,
    dst->data,
    dst->linesize
  );
  return dst;
}

static void populate_video_planes(
  const AVFrame *owned,
  yvidtrim_ffmpeg_PixFmt pix_fmt,
  yvidtrim_ffmpeg_StepResult *out
) {
  out->pix_fmt = pix_fmt;
  out->planes[0] = owned->data[0];
  out->pitches[0] = owned->linesize[0];
  if (pix_fmt == YVIDTRIM_FFMPEG_PIX_I420) {
    out->planes[1] = owned->data[1];
    out->planes[2] = owned->data[2];
    out->pitches[1] = owned->linesize[1];
    out->pitches[2] = owned->linesize[2];
  } else if (pix_fmt == YVIDTRIM_FFMPEG_PIX_NV12) {
    out->planes[1] = owned->data[1];
    out->planes[2] = NULL;
    out->pitches[1] = owned->linesize[1];
    out->pitches[2] = 0;
  } else {
    out->planes[1] = NULL;
    out->planes[2] = NULL;
    out->pitches[1] = 0;
    out->pitches[2] = 0;
  }
}

static int emit_video_frame(
  yvidtrim_ffmpeg_Player *p,
  const AVFrame *src,
  int64_t pts_us,
  yvidtrim_ffmpeg_StepResult *out
) {
  yvidtrim_ffmpeg_PixFmt pix_fmt = YVIDTRIM_FFMPEG_PIX_I420;
  AVFrame *owned = NULL;
  if (src->format == AV_PIX_FMT_YUV420P
      || src->format == AV_PIX_FMT_YUVJ420P) {
    pix_fmt = YVIDTRIM_FFMPEG_PIX_I420;
    owned = av_frame_clone(src);
  } else if (src->format == AV_PIX_FMT_NV12) {
    pix_fmt = YVIDTRIM_FFMPEG_PIX_NV12;
    owned = av_frame_clone(src);
  } else if (src->format == AV_PIX_FMT_RGBA) {
    pix_fmt = YVIDTRIM_FFMPEG_PIX_RGBA8;
    owned = av_frame_clone(src);
  } else {
    pix_fmt = YVIDTRIM_FFMPEG_PIX_I420;
    owned = convert_to_i420(p, src);
  }
  if (!owned) {
    out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
    copy_str(out->err_msg, sizeof(out->err_msg), "Failed to clone/convert");
    return -1;
  }
  yvidtrim_ffmpeg_FrameHandle *fh =
    (yvidtrim_ffmpeg_FrameHandle *)malloc(sizeof(*fh));
  if (!fh) {
    av_frame_free(&owned);
    out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
    copy_str(out->err_msg, sizeof(out->err_msg), "Out of memory");
    return -1;
  }
  fh->frame = owned;
  out->kind = YVIDTRIM_FFMPEG_STEP_VIDEO;
  out->pts_us = pts_us;
  out->width = owned->width;
  out->height = owned->height;
  out->color_space = map_color_space(src->colorspace);
  out->color_range = map_color_range(
    src->color_range, (enum AVPixelFormat)src->format
  );
  populate_video_planes(owned, pix_fmt, out);
  out->frame_handle = fh;
  return 0;
}

static int emit_held_before(
  yvidtrim_ffmpeg_Player *p,
  yvidtrim_ffmpeg_StepResult *out
) {
  AVFrame *to_emit = p->held_before;
  const int64_t pts_us = p->held_before_pts_us;
  p->held_before = NULL;
  p->drop_before_us = INT64_MIN;
  const int rc = emit_video_frame(p, to_emit, pts_us, out);
  av_frame_free(&to_emit);
  return rc == 0 ? 1 : -1;
}

/* Downloads a VAAPI surface into p->hw_sw_frame (normally NV12) so no
 * hardware surface is held past this call. Returns the frame to use, or
 * NULL on failure (out filled with STEP_ERROR). */
static AVFrame *download_hw_frame(
  yvidtrim_ffmpeg_Player *p,
  AVFrame *frame,
  yvidtrim_ffmpeg_StepResult *out
) {
  if (frame->format != p->hw_pix_fmt || p->hw_pix_fmt == AV_PIX_FMT_NONE) {
    return frame;
  }
  av_frame_unref(p->hw_sw_frame);
  int rc = av_hwframe_transfer_data(p->hw_sw_frame, frame, 0);
  if (rc >= 0) {
    rc = av_frame_copy_props(p->hw_sw_frame, frame);
  }
  if (rc < 0) {
    char av_err[AV_ERROR_MAX_STRING_SIZE];
    av_strerror(rc, av_err, sizeof(av_err));
    set_hw_status(p, YVIDTRIM_FFMPEG_HW_SW_TRANSFER, av_err);
    out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
    write_err(out->err_msg, sizeof(out->err_msg), "HW frame transfer", rc);
    return NULL;
  }
  return p->hw_sw_frame;
}

static int handle_decoded_video(
  yvidtrim_ffmpeg_Player *p,
  AVFrame *hw_or_sw_frame,
  yvidtrim_ffmpeg_StepResult *out
) {
  AVFrame *frame = download_hw_frame(p, hw_or_sw_frame, out);
  if (!frame) {
    return -1;
  }
  const AVStream *st = p->fmt_ctx->streams[p->video_idx];
  const int64_t raw_ts = frame->best_effort_timestamp != AV_NOPTS_VALUE
    ? frame->best_effort_timestamp
    : frame->pts;
  const int64_t pts_us = normalize_pts_us(
    raw_ts, st->time_base, p->start_time_us
  );
  if (p->drop_before_us != INT64_MIN && pts_us < p->drop_before_us) {
    av_frame_free(&p->held_before);
    p->held_before = av_frame_clone(frame);
    p->held_before_pts_us = pts_us;
    return 0;
  }
  if (p->drop_before_us != INT64_MIN && p->held_before
      && pts_us > p->drop_before_us) {
    av_frame_free(&p->held_after);
    p->held_after = av_frame_clone(frame);
    p->held_after_pts_us = pts_us;
    return emit_held_before(p, out);
  }
  av_frame_free(&p->held_before);
  p->drop_before_us = INT64_MIN;
  return emit_video_frame(p, frame, pts_us, out) == 0 ? 1 : -1;
}

static int ensure_swr_for_frame(
  yvidtrim_ffmpeg_Player *p,
  const AVFrame *frame
) {
  const int ch = frame->ch_layout.nb_channels;
  if (p->swr_ctx && p->swr_in_rate == frame->sample_rate
      && p->swr_in_fmt == (enum AVSampleFormat)frame->format
      && p->swr_in_channels == ch) {
    return 0;
  }
  return init_swr_from_params(
    p, &frame->ch_layout, (enum AVSampleFormat)frame->format, frame->sample_rate
  );
}

static int ensure_audio_buf(yvidtrim_ffmpeg_Player *p, int needed) {
  if (needed <= p->audio_buf_cap) {
    return 0;
  }
  float *next = (float *)realloc(p->audio_buf, (size_t)needed * sizeof(float));
  if (!next) {
    return -1;
  }
  p->audio_buf = next;
  p->audio_buf_cap = needed;
  return 0;
}

static int handle_decoded_audio(
  yvidtrim_ffmpeg_Player *p,
  const AVFrame *frame,
  yvidtrim_ffmpeg_StepResult *out
) {
  const AVStream *st = p->fmt_ctx->streams[p->audio_idx];
  const int64_t raw_ts = frame->best_effort_timestamp != AV_NOPTS_VALUE
    ? frame->best_effort_timestamp
    : frame->pts;
  const int64_t pts_us = normalize_pts_us(
    raw_ts, st->time_base, p->start_time_us
  );
  if (p->drop_before_us != INT64_MIN && pts_us < p->drop_before_us) {
    return 0;
  }
  if (p->video_idx < 0) {
    p->drop_before_us = INT64_MIN;
  }
  if (ensure_swr_for_frame(p, frame) != 0) {
    out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
    copy_str(out->err_msg, sizeof(out->err_msg), "Failed to configure Swr");
    return -1;
  }
  const int out_samples = swr_get_out_samples(p->swr_ctx, frame->nb_samples);
  if (ensure_audio_buf(p, out_samples * p->swr_in_channels) != 0) {
    out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
    copy_str(out->err_msg, sizeof(out->err_msg), "Out of memory");
    return -1;
  }
  uint8_t *dst_ptr = (uint8_t *)p->audio_buf;
  const int got = swr_convert(
    p->swr_ctx,
    &dst_ptr,
    out_samples,
    (const uint8_t **)frame->extended_data,
    frame->nb_samples
  );
  if (got < 0) {
    out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
    write_err(out->err_msg, sizeof(out->err_msg), "Audio resample error", got);
    return -1;
  }
  if (got == 0) {
    return 0;
  }
  out->kind = YVIDTRIM_FFMPEG_STEP_AUDIO;
  out->pts_us = pts_us;
  out->samples_ptr = p->audio_buf;
  out->frame_count = got;
  out->byte_count = got * p->swr_in_channels * (int)sizeof(float);
  return 1;
}

static int drain_video_decoder(
  yvidtrim_ffmpeg_Player *p,
  yvidtrim_ffmpeg_StepResult *out
) {
  if (!p->v_ctx || p->video_eof) {
    return 0;
  }
  for (;;) {
    const int rc = avcodec_receive_frame(p->v_ctx, p->tmp_frame);
    if (rc == AVERROR(EAGAIN)) {
      return 0;
    }
    if (rc == AVERROR_EOF) {
      p->video_eof = 1;
      if (p->held_before) {
        return emit_held_before(p, out);
      }
      return 0;
    }
    if (rc < 0 && p->hw_reopen && reopen_video_sw(p) == 0) {
      return 0;
    }
    if (rc < 0) {
      out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
      write_err(out->err_msg, sizeof(out->err_msg), "Video decode error", rc);
      return -1;
    }
    const int res = handle_decoded_video(p, p->tmp_frame, out);
    av_frame_unref(p->tmp_frame);
    if (res != 0) {
      return res;
    }
  }
}

/* Counts an audio packet or frame dropped as invalid data and keeps the
 * reason for yvidtrim_ffmpeg_player_take_audio_skips. */
static void record_audio_skip(
  yvidtrim_ffmpeg_Player *p,
  const char *prefix,
  int errnum
) {
  if (p->audio_skips < INT_MAX) {
    ++p->audio_skips;
  }
  write_err(p->audio_skip_err, sizeof(p->audio_skip_err), prefix, errnum);
}

/* Sends the current audio packet. Invalid data (a partial frame after a
 * seek, a corrupt chunk) is skipped like the ffmpeg CLI does, so a bad
 * audio packet never ends video playback. Returns the send result or 0. */
static int send_audio_packet(yvidtrim_ffmpeg_Player *p) {
  const int rc = avcodec_send_packet(p->a_ctx, p->tmp_pkt);
  if (rc == AVERROR_INVALIDDATA) {
    record_audio_skip(p, "Audio packet skipped", rc);
    return 0;
  }
  return rc;
}

static int drain_audio_decoder(
  yvidtrim_ffmpeg_Player *p,
  yvidtrim_ffmpeg_StepResult *out
) {
  if (!p->a_ctx || p->audio_eof) {
    return 0;
  }
  if (!p->audio_enabled) {
    if (p->demux_eof) {
      p->audio_eof = 1;
    }
    return 0;
  }
  for (;;) {
    const int rc = avcodec_receive_frame(p->a_ctx, p->tmp_frame);
    if (rc == AVERROR(EAGAIN)) {
      return 0;
    }
    if (rc == AVERROR_EOF) {
      p->audio_eof = 1;
      return 0;
    }
    if (rc == AVERROR_INVALIDDATA) {
      record_audio_skip(p, "Audio decode error", rc);
      continue;
    }
    if (rc < 0) {
      out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
      write_err(out->err_msg, sizeof(out->err_msg), "Audio decode error", rc);
      return -1;
    }
    const int res = handle_decoded_audio(p, p->tmp_frame, out);
    av_frame_unref(p->tmp_frame);
    if (res != 0) {
      return res;
    }
  }
}

static int step_demux_one(
  yvidtrim_ffmpeg_Player *p,
  yvidtrim_ffmpeg_StepResult *out
) {
  if (p->demux_eof) {
    return 0;
  }
  const int rc = av_read_frame(p->fmt_ctx, p->tmp_pkt);
  if (rc == AVERROR_EOF) {
    p->demux_eof = 1;
    if (p->v_ctx && !p->video_eof) {
      avcodec_send_packet(p->v_ctx, NULL);
    }
    if (p->a_ctx && !p->audio_eof) {
      if (p->audio_enabled) {
        avcodec_send_packet(p->a_ctx, NULL);
      } else {
        p->audio_eof = 1;
      }
    }
    return 0;
  }
  if (rc < 0) {
    out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
    write_err(out->err_msg, sizeof(out->err_msg), "Demux error", rc);
    return -1;
  }
  int send_rc = 0;
  int is_video = 0;
  if (p->tmp_pkt->stream_index == p->video_idx && p->v_ctx) {
    const int skip = p->keyframe_only && p->hw_alt_dec
      && !(p->tmp_pkt->flags & AV_PKT_FLAG_KEY);
    send_rc = skip ? 0 : avcodec_send_packet(p->v_ctx, p->tmp_pkt);
    is_video = 1;
  } else if (p->tmp_pkt->stream_index == p->audio_idx && p->a_ctx
      && p->audio_enabled) {
    send_rc = send_audio_packet(p);
  }
  av_packet_unref(p->tmp_pkt);
  if (send_rc < 0 && is_video && p->hw_reopen) {
    return reopen_video_sw(p) == 0 ? 0 : -1;
  }
  if (send_rc < 0 && send_rc != AVERROR(EAGAIN) && send_rc != AVERROR_EOF) {
    out->kind = YVIDTRIM_FFMPEG_STEP_ERROR;
    write_err(out->err_msg, sizeof(out->err_msg), "Send packet error", send_rc);
    return -1;
  }
  return 0;
}

int yvidtrim_ffmpeg_player_step(
  yvidtrim_ffmpeg_Player *player,
  int budget_ms,
  yvidtrim_ffmpeg_StepResult *out
) {
  if (!player || !out) {
    return -1;
  }
  memset(out, 0, sizeof(*out));
  if (player->held_after) {
    AVFrame *to_emit = player->held_after;
    const int64_t pts_us = player->held_after_pts_us;
    player->held_after = NULL;
    const int rc = emit_video_frame(player, to_emit, pts_us, out);
    av_frame_free(&to_emit);
    return rc;
  }
  const int64_t deadline = budget_ms > 0
    ? av_gettime_relative() + (int64_t)budget_ms * 1000
    : 0;
  for (int iters = 0; ; iters++) {
    int res = drain_video_decoder(player, out);
    if (res != 0) {
      return res > 0 ? 0 : -1;
    }
    res = drain_audio_decoder(player, out);
    if (res != 0) {
      return res > 0 ? 0 : -1;
    }
    if (player->video_eof && player->audio_eof) {
      if (player->held_before) {
        return emit_held_before(player, out) > 0 ? 0 : -1;
      }
      out->kind = YVIDTRIM_FFMPEG_STEP_EOF;
      return 0;
    }
    if (budget_ms > 0 && iters > 0 && av_gettime_relative() >= deadline) {
      out->kind = YVIDTRIM_FFMPEG_STEP_AGAIN;
      return 0;
    }
    if (step_demux_one(player, out) != 0) {
      return -1;
    }
  }
}

void yvidtrim_ffmpeg_player_set_audio_enabled(
  yvidtrim_ffmpeg_Player *player,
  int enabled
) {
  if (!player) {
    return;
  }
  player->audio_enabled = (enabled != 0);
}

int yvidtrim_ffmpeg_player_take_audio_skips(
  yvidtrim_ffmpeg_Player *player,
  char *last_err,
  size_t last_err_cap
) {
  if (!player || player->audio_skips == 0) {
    return 0;
  }
  const int count = player->audio_skips;
  player->audio_skips = 0;
  copy_str(last_err, last_err_cap, player->audio_skip_err);
  return count;
}

yvidtrim_ffmpeg_HwStatus yvidtrim_ffmpeg_player_hw_status(
  const yvidtrim_ffmpeg_Player *player,
  char *detail,
  size_t detail_cap
) {
  if (!player) {
    copy_str(detail, detail_cap, "");
    return YVIDTRIM_FFMPEG_HW_SW_NO_VIDEO;
  }
  copy_str(detail, detail_cap, player->hw_detail);
  return player->hw_status;
}

void yvidtrim_ffmpeg_frame_release(void *handle) {
  if (!handle) {
    return;
  }
  yvidtrim_ffmpeg_FrameHandle *fh = (yvidtrim_ffmpeg_FrameHandle *)handle;
  av_frame_free(&fh->frame);
  free(fh);
}

void yvidtrim_ffmpeg_player_close(yvidtrim_ffmpeg_Player *player) {
  if (!player) {
    return;
  }
  av_frame_free(&player->held_before);
  av_frame_free(&player->held_after);
  av_frame_free(&player->tmp_frame);
  av_frame_free(&player->hw_sw_frame);
  av_packet_free(&player->tmp_pkt);
  swr_free(&player->swr_ctx);
  sws_freeContext(player->sws_ctx);
  avcodec_free_context(&player->v_ctx);
  avcodec_free_context(&player->a_ctx);
  av_buffer_unref(&player->hw_device_ctx);
  avformat_close_input(&player->fmt_ctx);
  free(player->audio_buf);
  free(player);
}
