import 'package:rensi_iptv/input/key_binding.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/rensi_action.dart';

/// Herencia: vale en los contextos que declaran `inherit` para esa tecla.
///
/// Una entrada por CADA tecla del catálogo (lo exige
/// `test/input/key_table_test.dart`); `inherit` = lo que diga la tabla global.
final Map<RemoteKey, KeyBinding> globalBindings = {
  RemoteKeys.guide: const KeyBinding(RensiAction.goGuide),
  RemoteKeys.channelUp: KeyBinding.unassigned,
  RemoteKeys.channelDown: KeyBinding.unassigned,
  RemoteKeys.menu: const KeyBinding(
    RensiAction.contextMenu,
    long: RensiAction.goSearch,
  ),
  RemoteKeys.liveTv: const KeyBinding(RensiAction.lastLiveChannel),
  RemoteKeys.star: const KeyBinding(RensiAction.toggleMyList),
  RemoteKeys.keypad: KeyBinding.unassigned,
  RemoteKeys.netflix: KeyBinding.unassigned,
  RemoteKeys.youtube: KeyBinding.unassigned,
  RemoteKeys.primeVideo: KeyBinding.unassigned,
  RemoteKeys.disneyPlus: KeyBinding.unassigned,
  RemoteKeys.up: const KeyBinding(RensiAction.moveUp),
  RemoteKeys.down: const KeyBinding(RensiAction.moveDown),
  RemoteKeys.left: const KeyBinding(RensiAction.moveLeft),
  RemoteKeys.right: const KeyBinding(RensiAction.moveRight),
  RemoteKeys.ok: const KeyBinding(RensiAction.activate),
  RemoteKeys.back: const KeyBinding(RensiAction.back, long: RensiAction.goHome),
  RemoteKeys.red: KeyBinding.unassigned,
  RemoteKeys.green: KeyBinding.unassigned,
  RemoteKeys.yellow: KeyBinding.unassigned,
  RemoteKeys.blue: KeyBinding.unassigned,
  RemoteKeys.playPause: KeyBinding.unassigned,
  RemoteKeys.play: KeyBinding.unassigned,
  RemoteKeys.pause: KeyBinding.unassigned,
  RemoteKeys.stop: KeyBinding.unassigned,
  RemoteKeys.previous: KeyBinding.unassigned,
  RemoteKeys.next: KeyBinding.unassigned,
  RemoteKeys.rewind: KeyBinding.unassigned,
  RemoteKeys.fastForward: KeyBinding.unassigned,
  RemoteKeys.info: KeyBinding.unassigned,
  RemoteKeys.captions: KeyBinding.unassigned,
  RemoteKeys.audioTrack: KeyBinding.unassigned,
  RemoteKeys.lastChannel: KeyBinding.unassigned,
  RemoteKeys.search: const KeyBinding(
    RensiAction.goSearch,
    long: RensiAction.voiceSearch,
  ),
  RemoteKeys.pageUp: KeyBinding.unassigned,
  RemoteKeys.pageDown: KeyBinding.unassigned,
  for (final k in RemoteKeys.digits) k: const KeyBinding(RensiAction.numberEntry),
  RemoteKeys.home: KeyBinding.system,
  RemoteKeys.power: KeyBinding.system,
  RemoteKeys.volumeUp: KeyBinding.system,
  RemoteKeys.volumeDown: KeyBinding.system,
  RemoteKeys.mute: KeyBinding.system,
  RemoteKeys.assistant: KeyBinding.system,
  RemoteKeys.settings: KeyBinding.system,
  RemoteKeys.input: KeyBinding.system,
  RemoteKeys.profile: KeyBinding.system,
  RemoteKeys.allApps: KeyBinding.system,
};
