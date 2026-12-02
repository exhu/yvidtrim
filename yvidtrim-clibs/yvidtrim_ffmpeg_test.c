#include "yvidtrim_ffmpeg.h"

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/frame.h>
#include <libavutil/opt.h>
#include <libavutil/samplefmt.h>

#include <assert.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

_Static_assert(
  sizeof(yvidtrim_ffmpeg_StreamInfo) == 472,
  "StreamInfo size"
);
_Static_assert(
  offsetof(yvidtrim_ffmpeg_StreamInfo, is_default) == 464,
  "StreamInfo.is_default offset"
);
_Static_assert(
  sizeof(yvidtrim_ffmpeg_ContainerInfo) == 168,
  "ContainerInfo size"
);
_Static_assert(
  offsetof(yvidtrim_ffmpeg_ContainerInfo, primary_audio_index) == 160,
  "ContainerInfo.primary_audio_index offset"
);
#if INTPTR_MAX == INT64_MAX
_Static_assert(
  sizeof(yvidtrim_ffmpeg_StepResult) == 360,
  "StepResult size"
);
_Static_assert(
  offsetof(yvidtrim_ffmpeg_StepResult, err_msg) == 104,
  "StepResult.err_msg offset"
);
#endif

typedef struct TestMuxer {
  AVFormatContext *fmt;
  AVCodecContext *v_ctx;
  AVStream *v_st;
  AVCodecContext *a_ctx;
  AVStream *a_st;
} TestMuxer;

static void flush_encoder(
  AVFormatContext *fmt,
  AVCodecContext *ctx,
  AVStream *st,
  AVPacket *pkt
) {
  avcodec_send_frame(ctx, NULL);
  while (avcodec_receive_packet(ctx, pkt) == 0) {
    av_packet_rescale_ts(pkt, ctx->time_base, st->time_base);
    pkt->stream_index = st->index;
    assert(av_interleaved_write_frame(fmt, pkt) >= 0);
    av_packet_unref(pkt);
  }
}

static void add_video_stream(TestMuxer *m) {
  const AVCodec *enc = avcodec_find_encoder(AV_CODEC_ID_MPEG4);
  assert(enc != NULL);
  m->v_st = avformat_new_stream(m->fmt, NULL);
  assert(m->v_st != NULL);
  m->v_ctx = avcodec_alloc_context3(enc);
  assert(m->v_ctx != NULL);
  m->v_ctx->width = 64;
  m->v_ctx->height = 64;
  m->v_ctx->time_base = (AVRational){1, 10};
  m->v_ctx->framerate = (AVRational){10, 1};
  m->v_ctx->gop_size = 5;
  m->v_ctx->max_b_frames = 0;
  m->v_ctx->pix_fmt = AV_PIX_FMT_YUV420P;
  if (m->fmt->oformat->flags & AVFMT_GLOBALHEADER) {
    m->v_ctx->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
  }
  assert(avcodec_open2(m->v_ctx, enc, NULL) >= 0);
  assert(avcodec_parameters_from_context(m->v_st->codecpar, m->v_ctx) >= 0);
  m->v_st->time_base = m->v_ctx->time_base;
}

static void add_audio_stream(
  TestMuxer *m,
  enum AVCodecID codec_id,
  enum AVSampleFormat fmt
) {
  const AVCodec *enc = avcodec_find_encoder(codec_id);
  assert(enc != NULL);
  m->a_st = avformat_new_stream(m->fmt, NULL);
  assert(m->a_st != NULL);
  m->a_ctx = avcodec_alloc_context3(enc);
  assert(m->a_ctx != NULL);
  m->a_ctx->sample_rate = 48000;
  av_channel_layout_default(&m->a_ctx->ch_layout, 2);
  m->a_ctx->sample_fmt = fmt;
  m->a_ctx->time_base = (AVRational){1, 48000};
  if (m->fmt->oformat->flags & AVFMT_GLOBALHEADER) {
    m->a_ctx->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
  }
  assert(avcodec_open2(m->a_ctx, enc, NULL) >= 0);
  assert(avcodec_parameters_from_context(m->a_st->codecpar, m->a_ctx) >= 0);
  m->a_st->time_base = m->a_ctx->time_base;
}

static void write_video_frames(TestMuxer *m, AVPacket *pkt, int count) {
  AVFrame *f = av_frame_alloc();
  assert(f != NULL);
  f->format = m->v_ctx->pix_fmt;
  f->width = m->v_ctx->width;
  f->height = m->v_ctx->height;
  assert(av_frame_get_buffer(f, 32) >= 0);
  for (int i = 0; i < count; i++) {
    assert(av_frame_make_writable(f) >= 0);
    memset(f->data[0], 64, (size_t)f->linesize[0] * f->height);
    for (int row = 0; row < 4; row++) {
      memset(f->data[0] + (8 + row) * f->linesize[0] + (i % 16), 200, 4);
    }
    memset(f->data[1], 128, (size_t)f->linesize[1] * (f->height / 2));
    memset(f->data[2], 128, (size_t)f->linesize[2] * (f->height / 2));
    f->pts = i;
    f->duration = 1;
    assert(avcodec_send_frame(m->v_ctx, f) >= 0);
    while (avcodec_receive_packet(m->v_ctx, pkt) == 0) {
      if (pkt->duration <= 0) {
        pkt->duration = 1;
      }
      av_packet_rescale_ts(pkt, m->v_ctx->time_base, m->v_st->time_base);
      pkt->stream_index = m->v_st->index;
      assert(av_interleaved_write_frame(m->fmt, pkt) >= 0);
      av_packet_unref(pkt);
    }
  }
  av_frame_free(&f);
}

static void fill_audio_frame(AVFrame *f, int64_t sample_offset) {
  if (f->format == AV_SAMPLE_FMT_FLTP) {
    float *l = (float *)f->data[0];
    float *r = (float *)f->data[1];
    for (int i = 0; i < f->nb_samples; i++) {
      const float v = sinf(2.0f * 3.14159f * 440.0f
        * (float)(sample_offset + i) / 48000.0f) * 0.25f;
      l[i] = v;
      r[i] = v;
    }
  } else {
    int16_t *pcm = (int16_t *)f->data[0];
    for (int i = 0; i < f->nb_samples; i++) {
      const int16_t v = (int16_t)(sinf(2.0f * 3.14159f * 440.0f
        * (float)(sample_offset + i) / 48000.0f) * 8000.0f);
      pcm[i * 2] = v;
      pcm[i * 2 + 1] = v;
    }
  }
}

static void write_audio_frames(TestMuxer *m, AVPacket *pkt, int total_samples) {
  AVFrame *f = av_frame_alloc();
  assert(f != NULL);
  const int frame_sz = m->a_ctx->frame_size > 0
    ? m->a_ctx->frame_size
    : 1024;
  f->nb_samples = frame_sz;
  f->format = m->a_ctx->sample_fmt;
  av_channel_layout_copy(&f->ch_layout, &m->a_ctx->ch_layout);
  assert(av_frame_get_buffer(f, 0) >= 0);
  int64_t pts = 0;
  while (pts < total_samples) {
    assert(av_frame_make_writable(f) >= 0);
    fill_audio_frame(f, pts);
    f->pts = pts;
    pts += frame_sz;
    assert(avcodec_send_frame(m->a_ctx, f) >= 0);
    while (avcodec_receive_packet(m->a_ctx, pkt) == 0) {
      av_packet_rescale_ts(pkt, m->a_ctx->time_base, m->a_st->time_base);
      pkt->stream_index = m->a_st->index;
      assert(av_interleaved_write_frame(m->fmt, pkt) >= 0);
      av_packet_unref(pkt);
    }
  }
  av_frame_free(&f);
}

static void create_test_clip(const char *path, int with_video) {
  TestMuxer m;
  memset(&m, 0, sizeof(m));
  assert(avformat_alloc_output_context2(&m.fmt, NULL, NULL, path) >= 0);
  if (with_video) {
    add_video_stream(&m);
    add_audio_stream(&m, AV_CODEC_ID_AAC, AV_SAMPLE_FMT_FLTP);
  } else {
    add_audio_stream(&m, AV_CODEC_ID_PCM_S16LE, AV_SAMPLE_FMT_S16);
  }
  assert(avio_open(&m.fmt->pb, path, AVIO_FLAG_WRITE) >= 0);
  assert(avformat_write_header(m.fmt, NULL) >= 0);
  AVPacket *pkt = av_packet_alloc();
  assert(pkt != NULL);
  if (with_video) {
    write_video_frames(&m, pkt, 20);
    write_audio_frames(&m, pkt, 96000);
    flush_encoder(m.fmt, m.v_ctx, m.v_st, pkt);
    flush_encoder(m.fmt, m.a_ctx, m.a_st, pkt);
  } else {
    write_audio_frames(&m, pkt, 24000);
    flush_encoder(m.fmt, m.a_ctx, m.a_st, pkt);
  }
  av_packet_free(&pkt);
  assert(av_write_trailer(m.fmt) >= 0);
  avio_closep(&m.fmt->pb);
  avcodec_free_context(&m.v_ctx);
  avcodec_free_context(&m.a_ctx);
  avformat_free_context(m.fmt);
}

static void test_null_and_invalid(const char *va_path) {
  char err[128] = {0};
  assert(yvidtrim_ffmpeg_probe_open(NULL, err, sizeof(err)) == NULL);
  assert(err[0] != '\0');
  err[0] = '\0';
  assert(yvidtrim_ffmpeg_probe_open("/nonexistent/yvidtrim.mp4",
    err, sizeof(err)) == NULL);
  assert(err[0] != '\0');
  assert(yvidtrim_ffmpeg_probe_open("/nonexistent/yvidtrim.mp4",
    NULL, 0) == NULL);

  yvidtrim_ffmpeg_ContainerInfo cinfo;
  yvidtrim_ffmpeg_StreamInfo sinfo;
  int64_t *kpts = NULL;
  size_t kcnt = 0;
  assert(yvidtrim_ffmpeg_probe_container(NULL, &cinfo) == -1);
  assert(yvidtrim_ffmpeg_probe_stream(NULL, 0, &sinfo) == -1);
  assert(yvidtrim_ffmpeg_probe_keyframes(NULL, 0, &kpts, &kcnt) == -1);
  yvidtrim_ffmpeg_free_i64_array(NULL);
  yvidtrim_ffmpeg_probe_close(NULL);

  err[0] = '\0';
  assert(yvidtrim_ffmpeg_player_open(NULL, 0, -1, err, sizeof(err)) == NULL);
  assert(err[0] != '\0');
  assert(yvidtrim_ffmpeg_player_open(va_path, -1, -1,
    err, sizeof(err)) == NULL);
  assert(yvidtrim_ffmpeg_player_open(va_path, 99, -1,
    err, sizeof(err)) == NULL);
  assert(yvidtrim_ffmpeg_player_seek(NULL, 0, 0) == -1);
  yvidtrim_ffmpeg_StepResult res;
  assert(yvidtrim_ffmpeg_player_step(NULL, 0, &res) == -1);
  yvidtrim_ffmpeg_player_set_audio_enabled(NULL, 0);
  yvidtrim_ffmpeg_frame_release(NULL);
  yvidtrim_ffmpeg_player_close(NULL);
}

static void test_probe_va(const char *va_path) {
  char err[128] = {0};
  yvidtrim_ffmpeg_Probe *p = yvidtrim_ffmpeg_probe_open(
    va_path, err, sizeof(err)
  );
  assert(p != NULL);
  yvidtrim_ffmpeg_ContainerInfo c;
  assert(yvidtrim_ffmpeg_probe_container(p, NULL) == -1);
  assert(yvidtrim_ffmpeg_probe_container(p, &c) == 0);
  assert(c.format_name[0] != '\0');
  assert(c.duration_us >= 1500000);
  assert(c.start_time_us >= 0);
  assert(c.stream_count == 2);
  assert(c.primary_video_index == 0);
  assert(c.primary_audio_index == 1);

  yvidtrim_ffmpeg_StreamInfo vs;
  assert(yvidtrim_ffmpeg_probe_stream(p, -1, &vs) == -1);
  assert(yvidtrim_ffmpeg_probe_stream(p, 2, &vs) == -1);
  assert(yvidtrim_ffmpeg_probe_stream(p, 0, &vs) == 0);
  assert(vs.kind == YVIDTRIM_FFMPEG_STREAM_VIDEO);
  assert(vs.width == 64 && vs.height == 64);
  assert(vs.fps_num > 0 && vs.fps_den > 0);
  assert(vs.codec_name[0] != '\0' && vs.pix_fmt_name[0] != '\0');

  yvidtrim_ffmpeg_StreamInfo as;
  assert(yvidtrim_ffmpeg_probe_stream(p, 1, &as) == 0);
  assert(as.kind == YVIDTRIM_FFMPEG_STREAM_AUDIO);
  assert(as.sample_rate == 48000 && as.channels == 2);
  assert(as.channel_layout[0] != '\0' && as.sample_fmt_name[0] != '\0');

  int64_t *kpts = NULL;
  size_t kcnt = 0;
  assert(yvidtrim_ffmpeg_probe_keyframes(p, 1, &kpts, &kcnt) == -1);
  assert(yvidtrim_ffmpeg_probe_keyframes(p, 0, &kpts, &kcnt) == 0);
  assert(kcnt >= 4 && kpts != NULL);
  assert(kpts[0] == 0);
  for (size_t i = 1; i < kcnt; i++) {
    assert(kpts[i] > kpts[i - 1]);
  }
  yvidtrim_ffmpeg_free_i64_array(kpts);
  yvidtrim_ffmpeg_probe_close(p);
}

static void step_to_eof(
  yvidtrim_ffmpeg_Player *pl,
  int *vid_count,
  int *aud_count
) {
  yvidtrim_ffmpeg_StepResult r;
  *vid_count = 0;
  *aud_count = 0;
  for (;;) {
    assert(yvidtrim_ffmpeg_player_step(pl, 0, &r) == 0);
    if (r.kind == YVIDTRIM_FFMPEG_STEP_EOF) {
      break;
    }
    if (r.kind == YVIDTRIM_FFMPEG_STEP_VIDEO) {
      assert(r.width == 64 && r.height == 64);
      assert(r.pix_fmt == YVIDTRIM_FFMPEG_PIX_I420);
      assert(r.planes[0] && r.planes[1] && r.planes[2]);
      assert(r.pitches[0] > 0 && r.pitches[1] > 0 && r.pitches[2] > 0);
      assert(r.frame_handle != NULL);
      yvidtrim_ffmpeg_frame_release(r.frame_handle);
      (*vid_count)++;
    } else if (r.kind == YVIDTRIM_FFMPEG_STEP_AUDIO) {
      assert(r.samples_ptr != NULL);
      assert(r.frame_count > 0);
      assert(r.byte_count == r.frame_count * 2 * (int)sizeof(float));
      (*aud_count)++;
    } else {
      assert(r.kind == YVIDTRIM_FFMPEG_STEP_AGAIN);
    }
  }
}

static void test_player_precise_seek(yvidtrim_ffmpeg_Player *pl) {
  assert(yvidtrim_ffmpeg_player_seek(pl, 650000, 0) == 0);
  yvidtrim_ffmpeg_StepResult r;
  int64_t first_pts = -1;
  int64_t second_pts = -1;
  for (;;) {
    assert(yvidtrim_ffmpeg_player_step(pl, 0, &r) == 0);
    assert(r.kind != YVIDTRIM_FFMPEG_STEP_EOF);
    if (r.kind == YVIDTRIM_FFMPEG_STEP_VIDEO) {
      if (first_pts < 0) {
        first_pts = r.pts_us;
        yvidtrim_ffmpeg_frame_release(r.frame_handle);
      } else {
        second_pts = r.pts_us;
        yvidtrim_ffmpeg_frame_release(r.frame_handle);
        break;
      }
    }
  }
  assert(first_pts >= 550000 && first_pts <= 650000);
  assert(second_pts > 650000);
}

static void test_player_va(const char *va_path) {
  char err[128] = {0};
  yvidtrim_ffmpeg_Player *pl = yvidtrim_ffmpeg_player_open(
    va_path, 0, 1, err, sizeof(err)
  );
  assert(pl != NULL);
  assert(yvidtrim_ffmpeg_player_step(pl, 0, NULL) == -1);

  int vc = 0;
  int ac = 0;
  step_to_eof(pl, &vc, &ac);
  assert(vc == 20 && ac > 0);

  test_player_precise_seek(pl);

  /* Keyframe-only seek at 1000ms -> decodes only keyframes. */
  assert(yvidtrim_ffmpeg_player_seek(pl, 1000000, 1) == 0);
  step_to_eof(pl, &vc, &ac);
  assert(vc >= 2 && vc <= 4);

  /* Mute audio skips all audio packets. */
  yvidtrim_ffmpeg_player_set_audio_enabled(pl, 0);
  assert(yvidtrim_ffmpeg_player_seek(pl, 0, 0) == 0);
  step_to_eof(pl, &vc, &ac);
  assert(vc == 20 && ac == 0);

  /* Re-enable audio restores audio output. */
  yvidtrim_ffmpeg_player_set_audio_enabled(pl, 1);
  assert(yvidtrim_ffmpeg_player_seek(pl, 0, 0) == 0);
  step_to_eof(pl, &vc, &ac);
  assert(vc == 20 && ac > 0);
  yvidtrim_ffmpeg_player_close(pl);
}

static void test_audio_only(const char *ao_path) {
  char err[128] = {0};
  yvidtrim_ffmpeg_Probe *p = yvidtrim_ffmpeg_probe_open(
    ao_path, err, sizeof(err)
  );
  assert(p != NULL);
  yvidtrim_ffmpeg_ContainerInfo c;
  assert(yvidtrim_ffmpeg_probe_container(p, &c) == 0);
  assert(c.primary_video_index == -1 && c.primary_audio_index == 0);
  yvidtrim_ffmpeg_probe_close(p);

  yvidtrim_ffmpeg_Player *pl = yvidtrim_ffmpeg_player_open(
    ao_path, -1, 0, err, sizeof(err)
  );
  assert(pl != NULL);
  int vc = 0;
  int ac = 0;
  step_to_eof(pl, &vc, &ac);
  assert(vc == 0 && ac > 0);

  assert(yvidtrim_ffmpeg_player_seek(pl, 200000, 0) == 0);
  yvidtrim_ffmpeg_StepResult r;
  assert(yvidtrim_ffmpeg_player_step(pl, 0, &r) == 0);
  assert(r.kind == YVIDTRIM_FFMPEG_STEP_AUDIO);
  assert(r.pts_us >= 150000);
  yvidtrim_ffmpeg_player_close(pl);
}

int main(void) {
  char va_path[128];
  char ao_path[128];
  const int pid = (int)getpid();
  snprintf(va_path, sizeof(va_path), "/tmp/yvidtrim_test_%d_va.mp4", pid);
  snprintf(ao_path, sizeof(ao_path), "/tmp/yvidtrim_test_%d_ao.wav", pid);
  unlink(va_path);
  unlink(ao_path);

  create_test_clip(va_path, 1);
  create_test_clip(ao_path, 0);

  test_null_and_invalid(va_path);
  test_probe_va(va_path);
  test_player_va(va_path);
  test_audio_only(ao_path);

  unlink(va_path);
  unlink(ao_path);
  return 0;
}
