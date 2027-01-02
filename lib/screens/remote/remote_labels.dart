import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Nombres para las pantallas del mando.
extension RemoteLabels on AppLocalizations {
  String remoteAction(RensiAction action) => switch (action) {
        RensiAction.none => map_act_none,
        RensiAction.moveUp => map_act_move,
        RensiAction.moveDown => map_act_move,
        RensiAction.moveLeft => map_act_move,
        RensiAction.moveRight => map_act_move,
        RensiAction.numberEntry => map_act_digits,
        RensiAction.system => map_act_system,
        RensiAction.activate => map_act_activate,
        RensiAction.back => map_act_back,
        RensiAction.goHome => map_act_go_home,
        RensiAction.goMovies => map_act_go_movies,
        RensiAction.goSeries => map_act_go_series,
        RensiAction.goLive => map_act_go_live,
        RensiAction.goGuide => map_act_go_guide,
        RensiAction.goMyList => map_act_go_my_list,
        RensiAction.goSettings => map_act_go_settings,
        RensiAction.goSearch => map_act_go_search,
        RensiAction.voiceSearch => map_act_voice_search,
        RensiAction.goAssistant => asi_title,
        RensiAction.resumeLast => map_act_resume_last,
        RensiAction.lastLiveChannel => map_act_last_live,
        RensiAction.contextMenu => map_act_context_menu,
        RensiAction.playFocused => map_act_play_focused,
        RensiAction.toggleMyList => map_act_my_list,
        RensiAction.markWatched => map_act_watched,
        RensiAction.pageUp => map_act_page_up,
        RensiAction.pageDown => map_act_page_down,
        RensiAction.listStart => map_act_list_start,
        RensiAction.listEnd => map_act_list_end,
        RensiAction.jumpToLetter => map_act_letter,
        RensiAction.sortFilter => map_act_sort,
        RensiAction.toggleView => map_act_view,
        RensiAction.togglePlay => map_act_toggle_play,
        RensiAction.play => map_act_play,
        RensiAction.pause => map_act_pause,
        RensiAction.stop => map_act_stop,
        RensiAction.showTransport => map_act_transport,
        RensiAction.showOptions => map_act_options,
        RensiAction.seekBack => map_act_seek_back,
        RensiAction.seekForward => map_act_seek_forward,
        RensiAction.restart => map_act_restart,
        RensiAction.nextEpisode => map_act_next_episode,
        RensiAction.previousEpisode => map_act_previous_episode,
        RensiAction.episodeList => map_act_episodes,
        RensiAction.cycleSpeed => map_act_speed,
        RensiAction.screenMode => map_act_screen,
        RensiAction.streamInfo => map_act_stream_info,
        RensiAction.statistics => map_act_statistics,
        RensiAction.externalPlayer => map_act_external,
        RensiAction.videoLooksWrong => map_act_looks_wrong,
        RensiAction.closePlayer => map_act_close_player,
        RensiAction.audioPicker => map_act_audio,
        RensiAction.subtitlePicker => map_act_subtitles,
        RensiAction.nextAudioTrack => map_act_next_audio,
        RensiAction.toggleSubtitles => map_act_toggle_subs,
        RensiAction.audioDelay => map_act_audio_delay,
        RensiAction.channelUp => map_act_channel_up,
        RensiAction.channelDown => map_act_channel_down,
        RensiAction.channelList => map_act_channels,
        RensiAction.lastChannel => map_act_last_channel,
        RensiAction.showBanner => map_act_banner,
        RensiAction.goToLiveEdge => map_act_live_edge,
        RensiAction.enterChannelNumber => map_act_channel_number,
        RensiAction.guideOverlay => map_act_guide_overlay,
        RensiAction.channelGroups => map_act_groups,
        RensiAction.guideNow => map_act_guide_now,
        RensiAction.guideNextDay => map_act_guide_next,
        RensiAction.guidePreviousDay => map_act_guide_previous,
        RensiAction.switchPlaylist => map_act_playlist,
        RensiAction.sleepTimer => map_act_sleep,
        RensiAction.exitApp => map_act_exit,
      };

  /// Los rótulos impresos en el mando (OK, MENU, CH) no se
  /// traducen. CH con + y −: las tipografías de la app no tienen ▲▼.
  String remoteKey(RemoteKey key) => switch (key.id) {
        'ok' => 'OK',
        'menu' => 'MENU',
        'liveTv' => 'Live TV',
        'channelUp' => 'CH +',
        'channelDown' => 'CH −',
        'keypad' => '123',
        'netflix' => 'Netflix',
        'youtube' => 'YouTube',
        'primeVideo' => 'Prime Video',
        'disneyPlus' => 'Disney+',
        'volumeUp' => 'VOL +',
        'volumeDown' => 'VOL −',
        'up' => map_key_up,
        'down' => map_key_down,
        'left' => map_key_left,
        'right' => map_key_right,
        'back' => map_key_back,
        'guide' => map_key_guide,
        'star' => map_key_star,
        'home' => map_key_home,
        'power' => map_key_power,
        'mute' => map_key_mute,
        'assistant' => map_key_assistant,
        'settings' => map_key_settings,
        'input' => map_key_input,
        'profile' => map_key_profile,
        'allApps' => map_key_all_apps,
        'playPause' => map_key_play_pause,
        'play' => map_key_play,
        'pause' => map_key_pause,
        'stop' => map_key_stop,
        'next' => map_key_next,
        'previous' => map_key_previous,
        'rewind' => map_key_rewind,
        'fastForward' => map_key_fast_forward,
        'red' => map_key_red,
        'green' => map_key_green,
        'yellow' => map_key_yellow,
        'blue' => map_key_blue,
        'info' => map_key_info,
        'captions' => map_key_captions,
        'audioTrack' => map_key_audio,
        'lastChannel' => map_key_last_channel,
        'search' => map_key_search,
        'pageUp' => map_key_page_up,
        'pageDown' => map_key_page_down,
        _ when key.isDigit => key.id.substring(5),
        _ => map_key_other(key.code ?? key.id),
      };

  String remoteSlot(KeySlot slot) => slot.press == KeyPress.long
      ? map_hold(remoteKey(slot.key))
      : remoteKey(slot.key);

  String remoteContext(RemoteContext context) => switch (context) {
        RemoteContext.global => map_ctx_global,
        RemoteContext.navigation || RemoteContext.text => map_ctx_navigation,
        RemoteContext.vodPlayer => map_ctx_vod,
        RemoteContext.livePlayer => map_ctx_live,
        RemoteContext.guide => map_ctx_guide,
      };

  String remoteGroup(ActionGroup group) => switch (group) {
        ActionGroup.basic => map_grp_basic,
        ActionGroup.goTo => map_grp_goto,
        ActionGroup.browse => map_grp_browse,
        ActionGroup.playback => map_grp_playback,
        ActionGroup.tracks => map_grp_tracks,
        ActionGroup.live => map_grp_live,
        ActionGroup.guide => map_grp_guide,
        ActionGroup.system => map_grp_system,
      };

  /// Acción en vigor, con «sin acción» distinto de «ignorar».
  String remoteBinding(ResolvedBinding b) {
    if (b.action == RensiAction.none) {
      return b.isUser ? map_act_none : map_act_unset;
    }
    final name = remoteAction(b.action);
    return b.source == BindingSource.userGlobal ? map_inherited(name) : name;
  }

  String remoteError(AssignResult result) => switch (result) {
        AssignResult.ok => '',
        AssignResult.protectedKey || AssignResult.notRemappable => map_locked,
        AssignResult.systemKey => map_err_system,
        AssignResult.noLongPress => map_err_no_long,
        AssignResult.invalidAction => map_err_invalid,
        AssignResult.needsBack => map_err_back,
        AssignResult.needsOptions => map_err_options,
      };
}
