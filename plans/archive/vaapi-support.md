# Plan: VAAPI hardware-accelerated decoding (`vaapi-support`)

Source: TODO.md item "add vaapi decoding acceleration (via ffmpeg) for
playback: autoenabled if available, or force software decoder via command
line switch".

## Decisions
- Download VAAPI frames to system memory (NV12; P010 via existing sws
  path) in the C wrapper; reuse the NV12 GL upload. No yguilib change.
  Zero-copy DMA-BUF stays future work.
- CLI: `--sw-decode` (long-only bool). Default: try VAAPI, fall back.
- `info` log line with decode method and reason (forced by flag, codec
  unsupported, device init failed, profile/size rejected, download fail).

## Flow
```
open --(flag?)--> SW_FORCED
     --(no VAAPI hw config)--> SW_CODEC
     --(av_hwdevice_ctx_create fails)--> SW_DEVICE
     --> PENDING --get_format--> VAAPI | SW_FORMAT
decode: VAAPI surface -> av_hwframe_transfer_data -> NV12 -> GL upload
```

## Phases
| #  | File                      | Scope                              | Status |
|----|---------------------------|------------------------------------|--------|
| 01 | `vaapi-support-01.md`     | C wrapper, C tests, D binding      | done   |
| 02 | `vaapi-support-02.md`     | CLI, session, logging, docs, TODO  | done   |

## Notes from execution
- 01: VAAPI device opens here (radeonsi); the C test clip (MPEG-4 64x64)
  reports SW_FORMAT. Video keeps `thread_count = 0` even with VAAPI so a
  SW_FORMAT fallback is not single-threaded.
- Known pre-existing failure, not part of this plan: `version_info.d:56`
  asserts semver `0.1.0` (meson.build is 0.3.0, HEAD was 0.2.0).
- Follow-up fix (AV1): FFmpeg's default AV1 decoder is libdav1d (no
  VAAPI). The wrapper now picks another decoder for the same codec that
  has a VAAPI config (native `av1`). That decoder is hw-only, so when the
  driver rejects a stream (e.g. 4:4:4 High) the step loop reopens the
  default decoder and restarts from the last seek target. C test
  `test_av1_decoder_selection` covers both paths (skips without
  libaom-av1).
