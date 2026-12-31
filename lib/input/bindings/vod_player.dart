import 'package:rensi_iptv/input/key_binding.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/rensi_action.dart';

/// Reproductor de películas y series.
///
/// Una entrada por CADA tecla del catálogo (lo exige
/// `test/input/key_table_test.dart`); `inherit` = lo que diga la tabla global.
final Map<RemoteKey, KeyBinding> vodPlayerBindings = {
  RemoteKeys.guide: const KeyBinding(RensiAction.audioPicker),
  RemoteKeys.channelUp: const KeyBinding(RensiAction.nextEpisode),
  RemoteKeys.channelDown: const KeyBinding(RensiAction.previousEpisode),
  RemoteKeys.menu: const KeyBinding(
    RensiAction.showOptions,
    long: RensiAction.goSearch,
  ),
  RemoteKeys.liveTv: KeyBinding.inherit,
  RemoteKeys.star: KeyBinding.inherit,
  RemoteKeys.keypad: KeyBinding.inherit,
  RemoteKeys.netflix: KeyBinding.inherit,
  RemoteKeys.youtube: KeyBinding.inherit,
  RemoteKeys.primeVideo: KeyBinding.inherit,
  RemoteKeys.disneyPlus: KeyBinding.inherit,
  RemoteKeys.up: const KeyBinding(RensiAction.showTransport),
  RemoteKeys.down: const KeyBinding(RensiAction.showOptions),
  RemoteKeys.left: const KeyBinding(RensiAction.seekBack),
  RemoteKeys.right: const KeyBinding(RensiAction.seekForward),
  RemoteKeys.ok: const KeyBinding(
    RensiAction.togglePlay,
    long: RensiAction.showOptions,
  ),
  RemoteKeys.back: const KeyBinding(
    RensiAction.back,
    long: RensiAction.closePlayer,
  ),
  RemoteKeys.red: const KeyBinding(RensiAction.audioPicker),
  RemoteKeys.green: const KeyBinding(RensiAction.subtitlePicker),
  RemoteKeys.yellow: const KeyBinding(RensiAction.toggleMyList),
  RemoteKeys.blue: const KeyBinding(RensiAction.streamInfo),
  RemoteKeys.playPause: const KeyBinding(RensiAction.togglePlay),
  RemoteKeys.play: const KeyBinding(RensiAction.play),
  RemoteKeys.pause: const KeyBinding(RensiAction.pause),
  RemoteKeys.stop: const KeyBinding(RensiAction.stop),
  RemoteKeys.previous: const KeyBinding(RensiAction.previousEpisode),
  RemoteKeys.next: const KeyBinding(RensiAction.nextEpisode),
  RemoteKeys.rewind: const KeyBinding(RensiAction.seekBack),
  RemoteKeys.fastForward: const KeyBinding(RensiAction.seekForward),
  RemoteKeys.info: const KeyBinding(
    RensiAction.showTransport,
    long: RensiAction.streamInfo,
  ),
  RemoteKeys.captions: const KeyBinding(
    RensiAction.toggleSubtitles,
    long: RensiAction.subtitlePicker,
  ),
  RemoteKeys.audioTrack: const KeyBinding(
    RensiAction.nextAudioTrack,
    long: RensiAction.audioPicker,
  ),
  RemoteKeys.lastChannel: KeyBinding.inherit,
  RemoteKeys.search: KeyBinding.inherit,
  RemoteKeys.pageUp: const KeyBinding(RensiAction.nextEpisode),
  RemoteKeys.pageDown: const KeyBinding(RensiAction.previousEpisode),
  for (final k in RemoteKeys.digits) k: const KeyBinding(RensiAction.numberEntry),
  RemoteKeys.home: KeyBinding.inherit,
  RemoteKeys.power: KeyBinding.inherit,
  RemoteKeys.volumeUp: KeyBinding.inherit,
  RemoteKeys.volumeDown: KeyBinding.inherit,
  RemoteKeys.mute: KeyBinding.inherit,
  RemoteKeys.assistant: KeyBinding.inherit,
  RemoteKeys.settings: KeyBinding.inherit,
  RemoteKeys.input: KeyBinding.inherit,
  RemoteKeys.profile: KeyBinding.inherit,
  RemoteKeys.allApps: KeyBinding.inherit,
};
