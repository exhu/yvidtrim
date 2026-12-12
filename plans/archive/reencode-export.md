# Reencoding export path: ffmpeg-default .mp4 / .webm

## Context
Export today is always smart cut (`yvidtrim.smartcut`): stream copy, with
reencoding only between keyframes. A `TODO.md` item asks for a second,
full-reencode path, to later host codec, crop and scale. This first step adds
an Export Options checkbox (off by default) "Reencode with ffmpeg defaults
to:" with a `.mp4` / `.webm` drop-down (disabled while off), a combobox
control in `yguilib.controls`, and the module `yvidtrim.reencode`. Smart cut
stays unchanged when the box is off.

With `-o out.mkv` and `.webm` selected the extension is swapped (`out.webm`);
without `-y` an existing file gets a `_2` suffix.

No commits without asking the user.

## Phases
| Phase | File                                     | Status  |
| ----- | ---------------------------------------- | ------- |
| 1     | [combobox](reencode-export-01.md)        | done    |
| 2     | [reencode module](reencode-export-02.md) | done    |
| 3     | [app wiring](reencode-export-03.md)      | done    |

## Final verification
- Run the planned ffmpeg command on `sampleav14k.webm` (short range) for both
  containers into a scratch dir and check codecs with `ffprobe`.
- Manual (user): Ctrl+, , tick the box, pick `.webm` by mouse and keyboard
  (Tab, Enter, arrows, Esc closes only the menu), then Ctrl+Enter. Check the
  `guidemo` popup menu page.
