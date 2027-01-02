import 'package:flutter/material.dart';

/// Todos los iconos de la app se piden aquí: cambiar de juego de iconos es
/// tocar solo este archivo. `…On` es la versión rellena (activo).
abstract final class RensiIcons {
  // Secciones
  static const IconData home = Icons.home_outlined;
  static const IconData homeOn = Icons.home_rounded;
  static const IconData search = Icons.search_rounded;
  static const IconData movies = Icons.movie_outlined;
  static const IconData moviesOn = Icons.movie_rounded;
  static const IconData series = Icons.video_library_outlined;
  static const IconData seriesOn = Icons.video_library_rounded;
  static const IconData live = Icons.live_tv_outlined;
  static const IconData liveOn = Icons.live_tv_rounded;
  static const IconData myList = Icons.bookmark_border_rounded;
  static const IconData myListOn = Icons.bookmark_rounded;
  static const IconData settings = Icons.settings_outlined;
  static const IconData settingsOn = Icons.settings_rounded;
  static const IconData guide = Icons.calendar_view_day_outlined;
  static const IconData history = Icons.history_rounded;
  static const IconData source = Icons.playlist_play_rounded;

  // Reproducción
  static const IconData play = Icons.play_arrow_rounded;
  static const IconData pause = Icons.pause_rounded;
  static const IconData restart = Icons.replay_rounded;
  static const IconData back10 = Icons.replay_10_rounded;
  static const IconData forward10 = Icons.forward_10_rounded;
  static const IconData previous = Icons.skip_previous_rounded;
  static const IconData next = Icons.skip_next_rounded;
  static const IconData audio = Icons.graphic_eq_rounded;
  static const IconData subtitles = Icons.subtitles_outlined;
  static const IconData subtitlesOn = Icons.subtitles_rounded;
  static const IconData speed = Icons.speed_rounded;
  static const IconData aspect = Icons.aspect_ratio_rounded;
  static const IconData episodes = Icons.format_list_numbered_rounded;
  static const IconData quality = Icons.high_quality_outlined;
  static const IconData volume = Icons.volume_up_rounded;
  static const IconData mute = Icons.volume_off_rounded;
  static const IconData brightness = Icons.brightness_6_rounded;
  static const IconData timer = Icons.bedtime_outlined;
  static const IconData record = Icons.fiber_manual_record_rounded;
  static const IconData pip = Icons.picture_in_picture_alt_rounded;
  static const IconData fullscreen = Icons.fullscreen_rounded;

  // Acciones
  static const IconData favorite = Icons.star_border_rounded;
  static const IconData favoriteOn = Icons.star_rounded;
  static const IconData watched = Icons.check_circle_outline_rounded;
  static const IconData watchedOn = Icons.check_circle_rounded;
  static const IconData trailer = Icons.smart_display_outlined;
  static const IconData download = Icons.download_rounded;
  static const IconData downloadDone = Icons.download_done_rounded;
  static const IconData cast = Icons.cast_rounded;
  static const IconData castOn = Icons.cast_connected_rounded;
  static const IconData share = Icons.ios_share_rounded;
  static const IconData add = Icons.add_rounded;
  static const IconData edit = Icons.edit_outlined;
  static const IconData delete = Icons.delete_outline_rounded;
  static const IconData refresh = Icons.refresh_rounded;
  static const IconData sort = Icons.sort_rounded;
  static const IconData filter = Icons.filter_list_rounded;
  static const IconData letter = Icons.sort_by_alpha_rounded;
  static const IconData paste = Icons.content_paste_rounded;

  /// La cruceta del mando.
  static const IconData dpad = Icons.gamepad_outlined;
  static const IconData viewGrid = Icons.grid_view_rounded;
  static const IconData viewDetail = Icons.view_agenda_outlined;
  static const IconData mic = Icons.mic_none_rounded;
  static const IconData assistant = Icons.auto_awesome_outlined;
  static const IconData keyboard = Icons.keyboard_outlined;
  static const IconData backspace = Icons.backspace_outlined;
  static const IconData more = Icons.more_horiz_rounded;
  static const IconData hide = Icons.visibility_off_outlined;
  static const IconData show = Icons.visibility_outlined;
  static const IconData lock = Icons.lock_outline_rounded;
  static const IconData unlock = Icons.lock_open_rounded;

  // Estado y navegación
  static const IconData check = Icons.check_rounded;
  static const IconData close = Icons.close_rounded;
  static const IconData back = Icons.arrow_back_rounded;
  static const IconData chevronEnd = Icons.chevron_right_rounded;
  static const IconData chevronStart = Icons.chevron_left_rounded;
  static const IconData chevronDown = Icons.expand_more_rounded;
  static const IconData chevronUp = Icons.expand_less_rounded;
  static const IconData info = Icons.info_outline_rounded;
  static const IconData warning = Icons.warning_amber_rounded;
  static const IconData error = Icons.error_outline_rounded;
  static const IconData offline = Icons.wifi_off_rounded;
  static const IconData empty = Icons.inbox_outlined;
  static const IconData person = Icons.person_outline_rounded;
  static const IconData palette = Icons.palette_outlined;
  static const IconData backup = Icons.cloud_outlined;
  static const IconData send = Icons.cloud_upload_outlined;
  static const IconData outbox = Icons.outbox_outlined;
  static const IconData language = Icons.translate_rounded;
  static const IconData remote = Icons.settings_remote_outlined;
}
