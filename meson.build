project(
  'yvidtrim',
  ['d', 'c'],
  version : '0.10.0',
  meson_version : '>= 1.3.0',
  default_options : ['warning_level=3'],
)

subdir('yguilib')
subdir('yvidtrim-clibs')

build_version_in = configure_file(
  input : 'source/yvidtrim/build_version.d.in',
  output : 'yvidtrim_build_version.d.in',
  configuration : {
    'SEMVER' : meson.project_version(),
    'VCS_TAG' : '@VCS_TAG@',
  },
)
build_version_d = vcs_tag(
  input : build_version_in,
  output : 'yvidtrim_build_version.d',
  command : [
    'git', 'describe', '--always', '--dirty', '--exclude', '*', '--abbrev=7',
  ],
  fallback : 'unknown',
)
build_date_d = vcs_tag(
  input : 'source/yvidtrim/build_date.d.in',
  output : 'yvidtrim_build_date.d',
  command : ['date', '-u', '+%Y-%m-%d'],
  replace_string : '@BUILD_DATE@',
  fallback : 'unknown',
)

yvidtrim_lib_src = files(
  'source/yvidtrim/cli.d',
  'source/yvidtrim/clibs/ffmpeg.d',
  'source/yvidtrim/clibs/sdl3.d',
  'source/yvidtrim/commands.d',
  'source/yvidtrim/controller.d',
  'source/yvidtrim/media/audio_clock.d',
  'source/yvidtrim/media/player.d',
  'source/yvidtrim/media/probe.d',
  'source/yvidtrim/media/shuttle.d',
  'source/yvidtrim/model.d',
  'source/yvidtrim/smartcut/planner.d',
  'source/yvidtrim/smartcut/runner.d',
  'source/yvidtrim/timecode_parse.d',
  'source/yvidtrim/uitree/busy_indicator.d',
  'source/yvidtrim/uitree/mainview.d',
  'source/yvidtrim/uitree/overlays.d',
  'source/yvidtrim/uitree/timeline.d',
  'source/yvidtrim/version_info.d',
  'source/yvidtrim/view.d',
)

yvidtrim_src = yvidtrim_lib_src + files(
  'source/yvidtrim/app.d',
)

yvidtrim_inc = include_directories('source')

executable(
  'yvidtrim',
  yvidtrim_src + [build_version_d, build_date_d],
  include_directories : yvidtrim_inc,
  d_import_dirs : yvidtrim_inc,
  dependencies : [yguilib_dep, yvidtrim_sdl3_dep, yvidtrim_ffmpeg_dep],
)

yvidtrim_test_exe = executable(
  'yvidtrim_test',
  yvidtrim_lib_src + [build_version_d, build_date_d]
    + files('source/yvidtrim/test_main.d'),
  d_unittest : true,
  include_directories : yvidtrim_inc,
  d_import_dirs : yvidtrim_inc,
  dependencies : [yguilib_dep, yvidtrim_sdl3_dep, yvidtrim_ffmpeg_dep],
)
test('yvidtrim_test', yvidtrim_test_exe)

guidemo_lib_src = files(
  'source/guidemo/assets.d',
  'source/guidemo/commands.d',
  'source/guidemo/common.d',
  'source/guidemo/controller.d',
  'source/guidemo/demo_model_helpers.d',
  'source/guidemo/hover_button.d',
  'source/guidemo/hover_button_system.d',
  'source/guidemo/model.d',
  'source/guidemo/pages/button_controller.d',
  'source/guidemo/pages/button_page.d',
  'source/guidemo/pages/button_system_controller.d',
  'source/guidemo/pages/button_system_page.d',
  'source/guidemo/pages/canvas_controller.d',
  'source/guidemo/pages/canvas_page.d',
  'source/guidemo/pages/dialogs_controller.d',
  'source/guidemo/pages/dialogs_page.d',
  'source/guidemo/pages/gamepad_controller.d',
  'source/guidemo/pages/gamepad_page.d',
  'source/guidemo/pages/knob_controller.d',
  'source/guidemo/pages/knob_page.d',
  'source/guidemo/pages/layout_painter_controller.d',
  'source/guidemo/pages/layout_painter_page.d',
  'source/guidemo/pages/popupmenu_controller.d',
  'source/guidemo/pages/popupmenu_page.d',
  'source/guidemo/pages/scrollbars_controller.d',
  'source/guidemo/pages/scrollbars_page.d',
  'source/guidemo/pages/simple_button_controller.d',
  'source/guidemo/pages/simple_button_page.d',
  'source/guidemo/pages/tabcontrol_controller.d',
  'source/guidemo/pages/tabcontrol_page.d',
  'source/guidemo/pages/textedit_controller.d',
  'source/guidemo/pages/textedit_page.d',
  'source/guidemo/pages/textlabel_controller.d',
  'source/guidemo/pages/textlabel_page.d',
  'source/guidemo/pages/video_controller.d',
  'source/guidemo/pages/video_page.d',
  'source/guidemo/pages/video_producer.d',
  'source/guidemo/pages/video_transport.d',
  'source/guidemo/pages/virtlist_controller.d',
  'source/guidemo/pages/virtlist_items.d',
  'source/guidemo/pages/virtlist_page.d',
  'source/guidemo/pages/virtlist_providers.d',
  'source/guidemo/view.d',
)

guidemo_assets_inc = include_directories('assets')

guidemo_src = guidemo_lib_src + files(
  'source/guidemo/guidemoapp.d',
)

executable(
  'guidemo',
  guidemo_src,
  include_directories : yvidtrim_inc,
  d_import_dirs : [yvidtrim_inc, guidemo_assets_inc],
  dependencies : [yguilib_dep],
)

guidemo_test_exe = executable(
  'guidemo_test',
  guidemo_lib_src + files('source/guidemo/test_main.d'),
  d_unittest : true,
  include_directories : yvidtrim_inc,
  d_import_dirs : [yvidtrim_inc, guidemo_assets_inc],
  dependencies : [yguilib_dep],
)
test('guidemo_test', guidemo_test_exe)

hover_button_test_exe = executable(
  'hover_button_test',
  files('source/guidemo/hover_button.d', 'source/guidemo/test_main.d'),
  d_unittest : true,
  include_directories : yvidtrim_inc,
  d_import_dirs : yvidtrim_inc,
  dependencies : [yguilib_dep],
)
test('hover_button_test', hover_button_test_exe)
