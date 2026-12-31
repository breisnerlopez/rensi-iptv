import 'package:flutter/services.dart';

/// De qué mando es una tecla y qué se puede esperar de ella.
enum KeyGroup {
  /// Cruceta, OK y ATRÁS: siempre llegan a la aplicación.
  core,

  /// Atajos del mando de referencia (Hisense): llegan o no según el televisor.
  shortcuts,

  /// Botones de aplicación (Netflix…): sin acción de fábrica.
  apps,

  /// El sistema las retiene casi siempre (Inicio, volumen, micrófono…).
  system,

  /// Solo en otros mandos: colores, transporte, dígitos físicos, info…
  otherRemotes,

  /// Tecla añadida por el usuario que no está en el catálogo.
  learned,
}

/// Una tecla del mando, con un identificador estable que es lo que se guarda.
///
/// Las conocidas usan un nombre (`guide`, `menu`); las demás, su código de
/// Android (`k291`) o, si el aparato no les asigna ninguno, el de exploración
/// (`s745`). `l…` es una tecla sin origen Android (teclado de escritorio).
class RemoteKey {
  const RemoteKey(this.id, {this.code, this.group = KeyGroup.learned});

  final String id;

  /// KEYCODE de Android; null si el botón existe en el mando pero su código no
  /// se ha medido.
  final int? code;
  final KeyGroup group;

  bool get isDpad =>
      this == RemoteKeys.up ||
      this == RemoteKeys.down ||
      this == RemoteKeys.left ||
      this == RemoteKeys.right;
  bool get isDigit => id.length == 6 && id.startsWith('digit');
  bool get isKnown => group != KeyGroup.learned;

  /// Mantener una flecha es repetir: no admite acción larga. Los dígitos
  /// escriben un número; tampoco.
  bool get acceptsLong => !isDpad && !isDigit;

  /// Tecla a partir de los códigos nativos de Android.
  factory RemoteKey.fromAndroid(int keyCode, int scanCode) {
    if (keyCode == 0) return RemoteKey('s$scanCode');
    return RemoteKeys._byCode[keyCode] ??
        RemoteKey('k$keyCode', code: keyCode);
  }

  /// Tecla a partir de un evento de Flutter. Da la MISMA identidad que
  /// [RemoteKey.fromAndroid] para la misma pulsación.
  factory RemoteKey.fromEvent(KeyEvent event) {
    final logical = event.logicalKey;
    final known = RemoteKeys._byLogical[logical];
    if (known != null) return known;
    final code = androidCodeOf(logical);
    if (code == 0) {
      return RemoteKey('s${scanCodeOf(event.physicalKey) ?? 0}');
    }
    if (code != null) return RemoteKey.fromAndroid(code, 0);
    return RemoteKey('l${logical.keyId.toRadixString(16)}');
  }

  /// Reconstruye una tecla guardada. Null si el identificador no es válido.
  static RemoteKey? parse(String id) {
    final known = RemoteKeys._byId[id];
    if (known != null) return known;
    if (id.length < 2 || id.length > 24) return null;
    final body = id.substring(1);
    switch (id[0]) {
      case 'k':
        final code = int.tryParse(body);
        if (code == null || code <= 0) return null;
        return RemoteKeys._byCode[code] ?? RemoteKey(id, code: code);
      case 's':
        return (int.tryParse(body) ?? -1) > 0 ? RemoteKey(id) : null;
      case 'l':
        return int.tryParse(body, radix: 16) == null ? null : RemoteKey(id);
    }
    return null;
  }

  static const int _androidPlane = 0x1100000000;
  static const int _valueMask = 0x00ffffffff;

  /// KEYCODE de Android de una tecla lógica de Flutter. Las que Flutter no
  /// conoce viajan en su «plano Android» con el código dentro.
  static int? androidCodeOf(LogicalKeyboardKey key) {
    if (key.keyId & ~_valueMask == _androidPlane) {
      return key.keyId & _valueMask;
    }
    return _codeByLogical[key];
  }

  static int? scanCodeOf(PhysicalKeyboardKey key) {
    if (key.usbHidUsage & ~_valueMask == _androidPlane) {
      return key.usbHidUsage & _valueMask;
    }
    return _scanByPhysical[key];
  }

  static final Map<LogicalKeyboardKey, int> _codeByLogical = {
    for (final e in kAndroidToLogicalKey.entries.toList().reversed)
      e.value: e.key,
  };
  static final Map<PhysicalKeyboardKey, int> _scanByPhysical = {
    for (final e in kAndroidToPhysicalKey.entries.toList().reversed)
      e.value: e.key,
  };

  @override
  bool operator ==(Object other) => other is RemoteKey && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'RemoteKey($id)';
}

/// Catálogo de teclas con nombre.
abstract final class RemoteKeys {
  static const up = RemoteKey('up', code: 19, group: KeyGroup.core);
  static const down = RemoteKey('down', code: 20, group: KeyGroup.core);
  static const left = RemoteKey('left', code: 21, group: KeyGroup.core);
  static const right = RemoteKey('right', code: 22, group: KeyGroup.core);
  static const ok = RemoteKey('ok', code: 23, group: KeyGroup.core);
  static const back = RemoteKey('back', code: 4, group: KeyGroup.core);

  // Mando de referencia. Medidos: guide y netflix; el resto, el código estándar.
  static const guide = RemoteKey('guide', code: 172, group: KeyGroup.shortcuts);
  static const channelUp =
      RemoteKey('channelUp', code: 166, group: KeyGroup.shortcuts);
  static const channelDown =
      RemoteKey('channelDown', code: 167, group: KeyGroup.shortcuts);
  static const menu = RemoteKey('menu', code: 82, group: KeyGroup.shortcuts);
  /// Las que muchas TV usan para su propia TV en vivo y no entregan a la app
  /// (visto en una Hisense con Android 12, con teclas inyectadas).
  static const tvOwned = [guide, liveTv];

  static const liveTv =
      RemoteKey('liveTv', code: 170, group: KeyGroup.shortcuts);
  static const star = RemoteKey('star', code: 174, group: KeyGroup.shortcuts);
  static const keypad =
      RemoteKey('keypad', code: 234, group: KeyGroup.shortcuts);

  static const netflix = RemoteKey('netflix', code: 265, group: KeyGroup.apps);
  static const youtube = RemoteKey('youtube', group: KeyGroup.apps);
  static const primeVideo = RemoteKey('primeVideo', group: KeyGroup.apps);
  static const disneyPlus = RemoteKey('disneyPlus', group: KeyGroup.apps);

  static const home = RemoteKey('home', code: 3, group: KeyGroup.system);
  static const power = RemoteKey('power', code: 26, group: KeyGroup.system);
  static const volumeUp =
      RemoteKey('volumeUp', code: 24, group: KeyGroup.system);
  static const volumeDown =
      RemoteKey('volumeDown', code: 25, group: KeyGroup.system);
  static const mute = RemoteKey('mute', code: 164, group: KeyGroup.system);
  static const assistant =
      RemoteKey('assistant', code: 219, group: KeyGroup.system);
  static const settings =
      RemoteKey('settings', code: 176, group: KeyGroup.system);
  static const input = RemoteKey('input', code: 178, group: KeyGroup.system);
  static const profile =
      RemoteKey('profile', code: 288, group: KeyGroup.system);
  static const allApps =
      RemoteKey('allApps', code: 284, group: KeyGroup.system);

  static const playPause =
      RemoteKey('playPause', code: 85, group: KeyGroup.otherRemotes);
  static const play = RemoteKey('play', code: 126, group: KeyGroup.otherRemotes);
  static const pause =
      RemoteKey('pause', code: 127, group: KeyGroup.otherRemotes);
  static const stop = RemoteKey('stop', code: 86, group: KeyGroup.otherRemotes);
  static const next = RemoteKey('next', code: 87, group: KeyGroup.otherRemotes);
  static const previous =
      RemoteKey('previous', code: 88, group: KeyGroup.otherRemotes);
  static const rewind =
      RemoteKey('rewind', code: 89, group: KeyGroup.otherRemotes);
  static const fastForward =
      RemoteKey('fastForward', code: 90, group: KeyGroup.otherRemotes);
  static const red = RemoteKey('red', code: 183, group: KeyGroup.otherRemotes);
  static const green =
      RemoteKey('green', code: 184, group: KeyGroup.otherRemotes);
  static const yellow =
      RemoteKey('yellow', code: 185, group: KeyGroup.otherRemotes);
  static const blue = RemoteKey('blue', code: 186, group: KeyGroup.otherRemotes);
  static const info = RemoteKey('info', code: 165, group: KeyGroup.otherRemotes);
  static const captions =
      RemoteKey('captions', code: 175, group: KeyGroup.otherRemotes);
  static const audioTrack =
      RemoteKey('audioTrack', code: 222, group: KeyGroup.otherRemotes);
  static const lastChannel =
      RemoteKey('lastChannel', code: 229, group: KeyGroup.otherRemotes);
  static const search =
      RemoteKey('search', code: 84, group: KeyGroup.otherRemotes);
  static const pageUp =
      RemoteKey('pageUp', code: 92, group: KeyGroup.otherRemotes);
  static const pageDown =
      RemoteKey('pageDown', code: 93, group: KeyGroup.otherRemotes);
  static const digit0 =
      RemoteKey('digit0', code: 7, group: KeyGroup.otherRemotes);
  static const digit1 =
      RemoteKey('digit1', code: 8, group: KeyGroup.otherRemotes);
  static const digit2 =
      RemoteKey('digit2', code: 9, group: KeyGroup.otherRemotes);
  static const digit3 =
      RemoteKey('digit3', code: 10, group: KeyGroup.otherRemotes);
  static const digit4 =
      RemoteKey('digit4', code: 11, group: KeyGroup.otherRemotes);
  static const digit5 =
      RemoteKey('digit5', code: 12, group: KeyGroup.otherRemotes);
  static const digit6 =
      RemoteKey('digit6', code: 13, group: KeyGroup.otherRemotes);
  static const digit7 =
      RemoteKey('digit7', code: 14, group: KeyGroup.otherRemotes);
  static const digit8 =
      RemoteKey('digit8', code: 15, group: KeyGroup.otherRemotes);
  static const digit9 =
      RemoteKey('digit9', code: 16, group: KeyGroup.otherRemotes);

  static const digits = [
    digit0, digit1, digit2, digit3, digit4, //
    digit5, digit6, digit7, digit8, digit9,
  ];

  /// Todas, en el orden en que se enseñan.
  static const List<RemoteKey> known = [
    guide, channelUp, channelDown, menu, liveTv, star, keypad, //
    netflix, youtube, primeVideo, disneyPlus, //
    up, down, left, right, ok, back, //
    red, green, yellow, blue, //
    playPause, play, pause, stop, previous, next, rewind, fastForward, //
    info, captions, audioTrack, lastChannel, search, pageUp, pageDown, //
    ...digits, //
    home, power, volumeUp, volumeDown, mute, //
    assistant, settings, input, profile, allApps,
  ];

  /// Las que ninguna aplicación puede quedarse, lleguen o no.
  static final neverAssignable = {home, power, volumeUp, volumeDown, mute};

  static final Map<String, RemoteKey> _byId = {for (final k in known) k.id: k};

  static final Map<int, RemoteKey> _byCode = {
    for (final k in known)
      if (k.code != null) k.code!: k,
    // Mismo botón, otro código: OK como ENTER / ENTER numérico / botón A de un
    // mando de juego, ATRÁS como ESCAPE, dígitos del teclado numérico y saltos.
    66: ok,
    160: ok,
    96: ok,
    111: back,
    for (var i = 0; i < 10; i++) 144 + i: digits[i],
    272: fastForward,
    273: rewind,
    274: fastForward,
    275: rewind,
  };

  static final Map<LogicalKeyboardKey, RemoteKey> _byLogical = {
    for (final e in _byCode.entries)
      if (kAndroidToLogicalKey[e.key] != null)
        kAndroidToLogicalKey[e.key]!: e.value,
    LogicalKeyboardKey.browserBack: back,
  };

  /// Tecla lógica de Flutter que emite una tecla del catálogo.
  static LogicalKeyboardKey? logicalOf(RemoteKey key) =>
      key.code == null ? null : kAndroidToLogicalKey[key.code];
}
