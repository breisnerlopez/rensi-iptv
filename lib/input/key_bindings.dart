import 'dart:convert';

import 'package:rensi_iptv/input/bindings/global.dart';
import 'package:rensi_iptv/input/bindings/guide.dart';
import 'package:rensi_iptv/input/bindings/live_player.dart';
import 'package:rensi_iptv/input/bindings/navigation.dart';
import 'package:rensi_iptv/input/bindings/text.dart';
import 'package:rensi_iptv/input/bindings/vod_player.dart';
import 'package:rensi_iptv/input/key_binding.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/rensi_action.dart';

/// Registro de tablas de fábrica, una por contexto.
final Map<RemoteContext, Map<RemoteKey, KeyBinding>> factoryBindings = {
  RemoteContext.global: globalBindings,
  RemoteContext.navigation: navigationBindings,
  RemoteContext.vodPlayer: vodPlayerBindings,
  RemoteContext.livePlayer: livePlayerBindings,
  RemoteContext.guide: guideBindings,
  RemoteContext.text: textBindings,
};

/// De dónde sale la acción de una tecla.
enum BindingSource {
  /// Valor de fábrica del contexto.
  factory,

  /// Heredada de la tabla global de fábrica.
  inherited,

  /// Elegida por el usuario en este contexto.
  user,

  /// Elegida por el usuario en Global y heredada aquí.
  userGlobal,
}

class ResolvedBinding {
  const ResolvedBinding(this.action, this.source);
  final RensiAction action;
  final BindingSource source;

  bool get isUser =>
      source == BindingSource.user || source == BindingSource.userGlobal;
  bool get isInherited =>
      source == BindingSource.inherited || source == BindingSource.userGlobal;
}

/// Una pulsación concreta: tecla + corta o mantenida.
typedef KeySlot = ({RemoteKey key, KeyPress press});

enum AssignResult {
  ok,

  /// La cruceta, OK y ATRÁS no se tocan fuera de los reproductores.
  protectedKey,

  /// Inicio, encendido, volumen: son del televisor.
  systemKey,

  /// El contexto no es editable (escritura).
  notRemappable,

  /// La tecla repite al mantenerla: no admite acción larga.
  noLongPress,

  /// La acción no existe en ese contexto.
  invalidAction,

  /// El reproductor se quedaría sin una tecla para volver atrás.
  needsBack,

  /// El reproductor se quedaría sin una tecla para abrir las opciones.
  needsOptions;

  bool get isOk => this == ok;
}

/// Tecla añadida o identificada por el usuario en un aparato concreto.
class LearnedKey {
  const LearnedKey({
    required this.id,
    this.alias,
    this.model = '',
    this.also = const [],
    this.remote = '',
  });

  /// Cuántos televisores más recuerda una tecla.
  static const int maxAlso = 7;

  /// Identificador de [RemoteKey] tal como llega (`k291`, `s745`).
  final String id;

  /// Botón del catálogo al que corresponde (`star`), o null si es otro.
  final String? alias;

  /// Modelo del televisor donde se detectó: en otro queda inactiva.
  final String model;

  /// Otros televisores donde se ha confirmado que la tecla también llega.
  /// Confirmarla en el segundo no la apaga en el primero: la copia va y viene
  /// entre los dos.
  final List<String> also;

  /// Nombre del mando que la envió.
  final String remote;

  /// ¿Vale en [deviceModel]? Sin modelo apuntado, en todos.
  bool activeOn(String deviceModel) =>
      deviceModel.isEmpty ||
      model.isEmpty ||
      model == deviceModel ||
      also.contains(deviceModel);

  /// La misma tecla, confirmada además en [deviceModel].
  LearnedKey confirmedOn(String deviceModel) {
    if (deviceModel.isEmpty || activeOn(deviceModel)) return this;
    final more = [...also, deviceModel];
    return LearnedKey(
      id: id,
      alias: alias,
      model: model,
      also: more.sublist(more.length > maxAlso ? more.length - maxAlso : 0),
      remote: remote,
    );
  }

  Map<String, Object> toJson() => {
        'id': id,
        if (alias != null) 'as': alias!,
        if (model.isNotEmpty) 'model': model,
        if (also.isNotEmpty) 'also': also,
        if (remote.isNotEmpty) 'remote': remote,
      };

  static LearnedKey? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String) return null;
    final key = RemoteKey.parse(id);
    if (key == null || key.isKnown) return null;
    final alias = raw['as'];
    final known = alias is String ? RemoteKey.parse(alias) : null;
    final model = _short(raw['model']);
    final also = raw['also'];
    return LearnedKey(
      id: id,
      alias: known != null && known.isKnown ? known.id : null,
      model: model,
      also: [
        // Sin modelo principal la tecla vale en todos: no hay nada que sumar.
        if (model.isNotEmpty && also is List)
          ...{
            for (final item in also)
              if (_short(item) case final m when m.isNotEmpty && m != model) m,
          }.take(maxAlso),
      ],
      remote: _short(raw['remote']),
    );
  }

  static String _short(Object? v) =>
      v is String ? v.substring(0, v.length > 80 ? 80 : v.length) : '';
}

/// Mapa de teclas en vigor: fábrica + cambios del usuario. Dart puro.
///
/// Guarda SOLO las diferencias con los valores de fábrica, de modo que un cambio
/// futuro de fábrica llega a quien no tocó esa tecla.
class KeyBindings {
  KeyBindings({this.deviceModel = ''});

  static const int formatVersion = 1;

  /// Modelo del televisor actual ('' = desconocido: todo se da por propio).
  String deviceModel;

  final Map<RemoteContext, Map<String, Map<KeyPress, RensiAction>>> _user = {};
  final Map<String, LearnedKey> _learned = {};

  // --- Consulta -------------------------------------------------------------

  /// Acción de [key] en [context]. El contexto gana siempre a Global.
  ResolvedBinding resolve(RemoteContext context, RemoteKey key, KeyPress press) {
    final k = canonical(key);
    if (press == KeyPress.long && !k.acceptsLong) {
      return const ResolvedBinding(RensiAction.none, BindingSource.factory);
    }
    final active = isActive(k);
    if (context.remappable && active) {
      final own = _user[context]?[k.id]?[press];
      if (own != null) return ResolvedBinding(own, BindingSource.user);
    }
    final cell = factoryBindings[context]![k] ?? KeyBinding.inherit;
    if (!cell.inherits || context == RemoteContext.global) {
      return ResolvedBinding(cell.of(press), BindingSource.factory);
    }
    if (context.remappable && active) {
      final global = _user[RemoteContext.global]?[k.id]?[press];
      if (global != null) {
        return ResolvedBinding(global, BindingSource.userGlobal);
      }
    }
    final base = factoryBindings[RemoteContext.global]![k];
    return ResolvedBinding(
      base?.of(press) ?? RensiAction.none,
      BindingSource.inherited,
    );
  }

  RensiAction actionOf(RemoteContext context, RemoteKey key, KeyPress press) =>
      resolve(context, key, press).action;

  /// Valor sin ningún cambio del usuario.
  RensiAction factoryActionOf(
    RemoteContext context,
    RemoteKey key,
    KeyPress press,
  ) =>
      KeyBindings().actionOf(context, canonical(key), press);

  /// ¿Ha cambiado el usuario algo de esta tecla que valga en [context]?
  bool isCustomized(RemoteContext context, RemoteKey key) =>
      KeyPress.values.any((p) => resolve(context, key, p).isUser);

  bool get hasUserChanges => _user.values.any((m) => m.isNotEmpty);

  /// Traduce una tecla identificada por el usuario a su botón del catálogo.
  RemoteKey canonical(RemoteKey key) {
    if (key.isKnown) return key;
    final learned = _learned[key.id];
    if (learned == null || learned.alias == null || !_sameModel(learned)) {
      return key;
    }
    return RemoteKey.parse(learned.alias!) ?? key;
  }

  bool _sameModel(LearnedKey k) => k.activeOn(deviceModel);

  /// Una tecla aprendida en otro televisor se conserva, pero no actúa.
  bool isActive(RemoteKey key) {
    final learned = _learned[key.id];
    return learned == null || _sameModel(learned);
  }

  List<LearnedKey> get learned => List.unmodifiable(_learned.values);

  /// Teclas añadidas que no son un botón del catálogo.
  List<RemoteKey> get customKeys => [
        for (final l in _learned.values)
          if (l.alias == null) RemoteKey.parse(l.id)!,
      ];

  /// Catálogo más las añadidas.
  List<RemoteKey> get allKeys => [...RemoteKeys.known, ...customKeys];

  /// Pulsaciones que ejecutan [action] en [context].
  List<KeySlot> slotsOf(RemoteContext context, RensiAction action) => [
        for (final key in allKeys)
          if (isActive(key))
            for (final press in KeyPress.values)
              if (actionOf(context, key, press) == action)
                (key: key, press: press),
      ];

  static bool isProtected(
    RemoteContext context,
    RemoteKey key,
    KeyPress press,
  ) {
    if (context.isPlayer || key.group != KeyGroup.core) return false;
    return key.isDpad || press == KeyPress.short;
  }

  /// Acciones que se pueden poner en esta pulsación, sin mirar las reglas que
  /// dependen del resto del mapa.
  static List<RensiAction> actionsFor(RemoteContext context) {
    final hidden = unavailable?.call() ?? const <RensiAction>{};
    return [
      for (final a in RensiAction.values)
        if (a.assignable && a.validIn(context) && !hidden.contains(a)) a,
    ];
  }

  /// Acciones que ahora no se ofrecen para asignar porque lo que abren está
  /// apagado en Ajustes (el asistente). Lo pone la app al arrancar. Una tecla
  /// que ya la tuviera la conserva: vuelve a servir al encenderlo.
  static Set<RensiAction> Function()? unavailable;

  // --- Cambios --------------------------------------------------------------

  /// Asigna [action]. Si el resultado rompe una regla, no cambia nada.
  ///
  /// [reachable] son las teclas que se sabe que llegan en este aparato; la
  /// cruceta, OK y ATRÁS cuentan siempre. Solo con esas se comprueba que un
  /// reproductor conserve cómo volver y cómo abrir las opciones: una tecla de
  /// colores que el mando no tiene no salvaría a nadie.
  AssignResult assign(
    RemoteContext context,
    RemoteKey key,
    KeyPress press,
    RensiAction action, {
    Set<RemoteKey> reachable = const {},
  }) {
    final k = canonical(key);
    final error = _check(context, k, press, action);
    if (error != null) return error;
    final undo = _snapshot();
    _put(context, k, press, action);
    final broken = _brokenRule(reachable);
    if (broken != null) {
      _restore(undo);
      return broken;
    }
    return AssignResult.ok;
  }

  /// Intercambia las acciones de dos pulsaciones, o no cambia nada.
  AssignResult swap(
    RemoteContext context,
    KeySlot a,
    KeySlot b, {
    Set<RemoteKey> reachable = const {},
  }) {
    final ka = canonical(a.key), kb = canonical(b.key);
    final actionA = actionOf(context, ka, a.press);
    final actionB = actionOf(context, kb, b.press);
    final error = _check(context, ka, a.press, actionB) ??
        _check(context, kb, b.press, actionA);
    if (error != null) return error;
    final undo = _snapshot();
    _put(context, ka, a.press, actionB);
    _put(context, kb, b.press, actionA);
    final broken = _brokenRule(reachable);
    if (broken != null) {
      _restore(undo);
      return broken;
    }
    return AssignResult.ok;
  }

  /// Vuelve al valor de fábrica una pulsación, o la tecla entera sin [press].
  AssignResult reset(
    RemoteContext context,
    RemoteKey key, {
    KeyPress? press,
    Set<RemoteKey> reachable = const {},
  }) {
    final k = canonical(key);
    final undo = _snapshot();
    for (final p in press == null ? KeyPress.values : [press]) {
      _remove(context, k, p);
    }
    final broken = _brokenRule(reachable);
    if (broken != null) {
      _restore(undo);
      return broken;
    }
    return AssignResult.ok;
  }

  void resetContext(
    RemoteContext context, {
    Set<RemoteKey> reachable = const {},
  }) {
    _user.remove(context);
    // Un reproductor podía apoyarse en lo que se acaba de quitar de Global.
    _repair(reachable);
  }

  /// Fábrica en todo. Las teclas aprendidas se conservan: dicen qué botones
  /// tiene el mando, no qué hacen.
  void resetAll() => _user.clear();

  /// Añade una tecla que no está en el catálogo, o dice qué botón es.
  ///
  /// Si ya se conocía de otro televisor, sigue valiendo también en aquel.
  void learn(LearnedKey key) {
    final parsed = RemoteKey.parse(key.id);
    if (parsed == null || parsed.isKnown) return;
    final before = _learned[key.id];
    if (before == null || before.model.isEmpty || key.model.isEmpty) {
      _learned[key.id] = key;
      return;
    }
    var merged = LearnedKey(
      id: key.id,
      alias: key.alias,
      model: before.model,
      also: before.also,
      remote: key.remote,
    );
    for (final m in [key.model, ...key.also]) {
      merged = merged.confirmedOn(m);
    }
    _learned[key.id] = merged;
  }

  /// Confirma que una tecla traída de otro televisor existe también en este.
  bool confirm(RemoteKey key) {
    final l = _learned[key.id];
    if (l == null || _sameModel(l)) return false;
    // Se suma este televisor: en el que la aprendió sigue funcionando.
    _learned[key.id] = l.confirmedOn(deviceModel);
    return true;
  }

  void forget(RemoteKey key, {Set<RemoteKey> reachable = const {}}) {
    _learned.remove(key.id);
    for (final m in _user.values) {
      m.remove(key.id);
    }
    _user.removeWhere((_, m) => m.isEmpty);
    _repair(reachable);
  }

  AssignResult? _check(
    RemoteContext context,
    RemoteKey key,
    KeyPress press,
    RensiAction action,
  ) {
    if (!context.remappable) return AssignResult.notRemappable;
    if (RemoteKeys.neverAssignable.contains(key)) return AssignResult.systemKey;
    if (isProtected(context, key, press)) return AssignResult.protectedKey;
    if (press == KeyPress.long && !key.acceptsLong) {
      return AssignResult.noLongPress;
    }
    final isFactory = action == factoryActionOf(context, key, press);
    if (!isFactory && (!action.assignable || !action.validIn(context))) {
      return AssignResult.invalidAction;
    }
    return null;
  }

  void _put(
    RemoteContext context,
    RemoteKey key,
    KeyPress press,
    RensiAction action,
  ) {
    _remove(context, key, press);
    if (actionOf(context, key, press) == action) return;
    _user
        .putIfAbsent(context, () => {})
        .putIfAbsent(key.id, () => {})[press] = action;
  }

  void _remove(RemoteContext context, RemoteKey key, KeyPress press) {
    final keys = _user[context];
    keys?[key.id]?.remove(press);
    if (keys?[key.id]?.isEmpty ?? false) keys!.remove(key.id);
    if (keys?.isEmpty ?? false) _user.remove(context);
  }

  AssignResult? _brokenRule(Set<RemoteKey> reachable) {
    final keys = {
      for (final k in RemoteKeys.known)
        if (k.group == KeyGroup.core) k,
      for (final k in reachable) canonical(k),
    }.where(isActive);
    for (final context in const [
      RemoteContext.vodPlayer,
      RemoteContext.livePlayer,
    ]) {
      final actions = {
        for (final k in keys)
          for (final p in KeyPress.values) actionOf(context, k, p),
      };
      if (!actions.contains(RensiAction.back)) return AssignResult.needsBack;
      if (!actions.contains(RensiAction.showOptions) &&
          !actions.contains(RensiAction.showBanner)) {
        return AssignResult.needsOptions;
      }
    }
    return null;
  }

  /// Red de seguridad para mapas que no pasaron por [assign] (una copia editada
  /// a mano): devuelve a fábrica cruceta, OK y ATRÁS de los reproductores.
  void _repair(Set<RemoteKey> reachable) {
    if (_brokenRule(reachable) == null) return;
    for (final context in [
      RemoteContext.vodPlayer,
      RemoteContext.livePlayer,
    ]) {
      for (final k in RemoteKeys.known) {
        if (k.group != KeyGroup.core) continue;
        for (final p in KeyPress.values) {
          _remove(context, k, p);
        }
      }
    }
  }

  Map<RemoteContext, Map<String, Map<KeyPress, RensiAction>>> _snapshot() => {
        for (final c in _user.entries)
          c.key: {for (final k in c.value.entries) k.key: Map.of(k.value)},
      };

  void _restore(
    Map<RemoteContext, Map<String, Map<KeyPress, RensiAction>>> snapshot,
  ) {
    _user
      ..clear()
      ..addAll(snapshot);
  }

  // --- Copia ----------------------------------------------------------------

  String encode() => jsonEncode({
        'v': formatVersion,
        if (deviceModel.isNotEmpty) 'model': deviceModel,
        'bindings': {
          for (final c in _user.entries)
            c.key.name: {
              for (final k in c.value.entries)
                k.key: {for (final p in k.value.entries) p.key.name: p.value.name},
            },
        },
        if (_learned.isNotEmpty)
          'learned': [for (final l in _learned.values) l.toJson()],
      });

  /// Lee un mapa guardado. Descarta lo que no entiende o no está permitido en
  /// vez de fallar: puede venir de una copia editada o de otra versión.
  factory KeyBindings.decode(
    String? raw, {
    String deviceModel = '',
    Set<RemoteKey> reachable = const {},
  }) {
    final result = KeyBindings(deviceModel: deviceModel);
    final root = _parse(raw);
    if (root == null) return result;
    final learned = root['learned'];
    if (learned is List) {
      for (final item in learned.take(100)) {
        final l = LearnedKey.fromJson(item);
        if (l != null) result._learned[l.id] = l;
      }
    }
    final bindings = root['bindings'];
    if (bindings is Map) {
      for (final c in bindings.entries) {
        final context = RemoteContext.byName('${c.key}');
        if (context == null || c.value is! Map) continue;
        for (final k in (c.value as Map).entries) {
          final key = RemoteKey.parse('${k.key}');
          if (key == null || k.value is! Map) continue;
          for (final press in KeyPress.values) {
            final action = RensiAction.byName((k.value as Map)[press.name]);
            if (action == null) continue;
            if (result._check(context, key, press, action) != null) continue;
            result._user
                .putIfAbsent(context, () => {})
                .putIfAbsent(key.id, () => {})[press] = action;
          }
        }
      }
    }
    result._repair(reachable);
    return result;
  }

  /// ¿Es [raw] un mapa que esta versión sabe leer? Filtro de la copia.
  static bool isValid(Object? raw) => raw is String && _parse(raw) != null;

  static Map<dynamic, dynamic>? _parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final root = jsonDecode(raw);
      if (root is! Map) return null;
      final v = root['v'];
      return v is int && v >= 1 && v <= formatVersion ? root : null;
    } catch (_) {
      return null;
    }
  }
}
