sdl3_deps = [
  dependency('sdl3'),
]

yvidtrim_sdl3_lib = static_library(
  'yvidtrim_sdl3',
  ['yvidtrim_sdl3.c'],
  install : false,
  gnu_symbol_visibility : 'hidden',
  dependencies : sdl3_deps,
)

sdl3_test_exe = executable(
  'yvidtrim_sdl3_test',
  'yvidtrim_sdl3_test.c',
  dependencies : sdl3_deps,
  link_with : yvidtrim_sdl3_lib,
)
test('yvidtrim_sdl3', sdl3_test_exe)

yvidtrim_sdl3_dep = declare_dependency(
  link_with : yvidtrim_sdl3_lib,
  include_directories : include_directories('.'),
  dependencies : sdl3_deps,
)

ffmpeg_deps = [
  dependency('libavformat'),
  dependency('libavcodec'),
  dependency('libavutil'),
  dependency('libswresample'),
  dependency('libswscale'),
]

yvidtrim_ffmpeg_lib = static_library(
  'yvidtrim_ffmpeg',
  ['yvidtrim_ffmpeg.c'],
  install : false,
  gnu_symbol_visibility : 'hidden',
  dependencies : ffmpeg_deps,
)

ffmpeg_test_exe = executable(
  'yvidtrim_ffmpeg_test',
  'yvidtrim_ffmpeg_test.c',
  dependencies : ffmpeg_deps + [meson.get_compiler('c').find_library('m')],
  link_with : yvidtrim_ffmpeg_lib,
)
test('yvidtrim_ffmpeg', ffmpeg_test_exe)

yvidtrim_ffmpeg_dep = declare_dependency(
  link_with : yvidtrim_ffmpeg_lib,
  include_directories : include_directories('.'),
  dependencies : ffmpeg_deps,
)
