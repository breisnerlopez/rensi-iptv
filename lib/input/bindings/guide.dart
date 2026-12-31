import 'package:rensi_iptv/input/key_binding.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/rensi_action.dart';

/// Guía de programación.
///
/// Una entrada por CADA tecla del catálogo (lo exige
/// `test/input/key_table_test.dart`); `inherit` = lo que diga la tabla global.
final Map<RemoteKey, KeyBinding> guideBindings = {
  RemoteKeys.guide: const KeyBinding(RensiAction.channelGroups),
  RemoteKeys.channelUp: const KeyBinding(RensiAction.pageUp),
  RemoteKeys.channelDown: const KeyBinding(RensiAction.pageDown),
  RemoteKeys.menu: const KeyBinding(
    RensiAction.contextMenu,
    long: RensiAction.goSearch,
  ),
  RemoteKeys.liveTv: KeyBinding.inherit,
  RemoteKeys.star: KeyBinding.inherit,
  RemoteKeys.keypad: KeyBinding.inherit,
  RemoteKeys.netflix: KeyBinding.inherit,
  RemoteKeys.youtube: KeyBinding.inherit,
  RemoteKeys.primeVideo: KeyBinding.inherit,
  RemoteKeys.disneyPlus: KeyBinding.inherit,
  RemoteKeys.up: const KeyBinding(RensiAction.moveUp),
  RemoteKeys.down: const KeyBinding(RensiAction.moveDown),
  RemoteKeys.left: const KeyBinding(RensiAction.moveLeft),
  RemoteKeys.right: const KeyBinding(RensiAction.moveRight),
  RemoteKeys.ok: const KeyBinding(
    RensiAction.activate,
    long: RensiAction.contextMenu,
  ),
  RemoteKeys.back: const KeyBinding(RensiAction.back),
  RemoteKeys.red: const KeyBinding(RensiAction.guideNow),
  RemoteKeys.green: const KeyBinding(RensiAction.guideNextDay),
  RemoteKeys.yellow: const KeyBinding(RensiAction.toggleMyList),
  RemoteKeys.blue: const KeyBinding(RensiAction.channelGroups),
  RemoteKeys.playPause: const KeyBinding(RensiAction.playFocused),
  RemoteKeys.play: const KeyBinding(RensiAction.playFocused),
  RemoteKeys.pause: KeyBinding.inherit,
  RemoteKeys.stop: KeyBinding.inherit,
  RemoteKeys.previous: KeyBinding.inherit,
  RemoteKeys.next: KeyBinding.inherit,
  RemoteKeys.rewind: const KeyBinding(RensiAction.guidePreviousDay),
  RemoteKeys.fastForward: const KeyBinding(RensiAction.guideNextDay),
  RemoteKeys.info: KeyBinding.inherit,
  RemoteKeys.captions: KeyBinding.inherit,
  RemoteKeys.audioTrack: KeyBinding.inherit,
  RemoteKeys.lastChannel: KeyBinding.inherit,
  RemoteKeys.search: KeyBinding.inherit,
  RemoteKeys.pageUp: const KeyBinding(RensiAction.pageUp),
  RemoteKeys.pageDown: const KeyBinding(RensiAction.pageDown),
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
