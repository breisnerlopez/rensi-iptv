import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:drift/drift.dart' show BooleanExpressionOperators, OrderingTerm;
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_panel.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/live/live_favorites.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/parental_service.dart';

enum EpgGroupKind { favorites, recents, all, category }

class EpgGroup {
  const EpgGroup(this.kind, this.id, this.name, this.channels,
      {this.locked = false});
  final EpgGroupKind kind;
  final String id;

  /// Nombre del proveedor; vacío en los automáticos.
  final String name;
  final List<EpgChannelRef> channels;

  /// Categoría con control parental y sesión sin desbloquear.
  final bool locked;
}

/// Un tramo de la fila de un canal.
class EpgCell {
  const EpgCell(this.start, this.end, this.programme, {this.loading = false});
  final int start, end;

  /// Null = hueco sin información (o aún cargando).
  final EpgProgramme? programme;
  final bool loading;

  bool contains(int t) => start <= t && t < end;
}

/// Dónde está el foco: canal [row] e instante [cursor] (el programa enfocado es
/// el que lo contiene), o la columna del canal.
@immutable
class EpgFocus {
  const EpgFocus(this.row, this.cursor, {this.onChannel = false});
  final int row, cursor;
  final bool onChannel;

  @override
  bool operator ==(Object other) =>
      other is EpgFocus &&
      other.row == row &&
      other.cursor == cursor &&
      other.onChannel == onChannel;
  @override
  int get hashCode => Object.hash(row, cursor, onChannel);
}

/// Lo que enseña la cabecera.
class EpgDetail {
  const EpgDetail(this.channel, this.cell);
  final EpgChannelRef channel;
  final EpgCell cell;
}

enum EpgGuideStatus { loading, ready, empty, error }

/// Estado y navegación de la guía, sin nada de pintura.
///
/// Solo pide la programación de las filas a la vista (y unas pocas alrededor),
/// en bloques de 12 horas, y olvida la de los canales por los que se pasó hace
/// rato: recorrer 2.900 canales no hace crecer la memoria.
class EpgGuideController extends ChangeNotifier {
  EpgGuideController({
    required this.playlist,
    required AppDatabase database,
    required this.store,
    this.panel,
    this.futureDays = 7,
    this.retentionDays = 1,
    DateTime Function()? clock,
  })  : _db = database,
        _clock = clock ?? DateTime.now {
    now = ValueNotifier(epgSeconds(_clock()));
    viewStart = ValueNotifier(homeStart.toDouble());
    focus = ValueNotifier(EpgFocus(0, now.value));
    store.changes.addListener(_onStoreChanged);
    viewStart.addListener(_schedule);
    focus.addListener(_onFocus);
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => refreshClock());
  }

  final Playlist playlist;
  final AppDatabase _db;
  final EpgStore store;

  /// Respaldo canal a canal cuando no hay guía guardada (solo Xtream).
  final EpgPanel? panel;
  int futureDays, retentionDays;
  final DateTime Function() _clock;

  static const int halfHour = 1800, hour = 3600, day = 86400;
  static const int _block = 12 * hour;
  static const int _maxChannels = 160;

  /// Filas de más que se piden por arriba y por abajo.
  static const int _around = 6;

  // --- Estado que la vista observa -----------------------------------------------------

  EpgGuideStatus status = EpgGuideStatus.loading;
  List<EpgGroup> groups = const [];
  EpgGroup? group;
  List<EpgChannelRef> get channels => group?.channels ?? const [];

  late final ValueNotifier<int> now;

  /// Instante del borde izquierdo. Con decimales para el arrastre táctil.
  late final ValueNotifier<double> viewStart;
  late final ValueNotifier<EpgFocus> focus;
  final ValueNotifier<EpgDetail?> detail = ValueNotifier(null);

  /// Avisa cuando llegan programas: solo repinta filas.
  final ValueNotifier<int> data = ValueNotifier(0);

  /// Segundos visibles y filas a la vista: los fija la vista al medirse.
  int span = 2 * hour;
  int rows = 8;
  int topRow = 0;

  Set<String> favorites = {};
  Set<String> reminders = {};

  bool _disposed = false;
  Timer? _tick;

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    _loadTimer?.cancel();
    _retryTimer?.cancel();
    _panelTimer?.cancel();
    _detailTimer?.cancel();
    store.changes.removeListener(_onStoreChanged);
    now.dispose();
    viewStart.dispose();
    focus.dispose();
    detail.dispose();
    data.dispose();
    super.dispose();
  }

  // --- Canales y grupos --------------------------------------------------------------------

  Future<void> load({String? channelId, String? groupId}) async {
    try {
      final rules = await LiveRules.load(playlist.id);
      final all = [
        for (final c
            in await EpgChannels(_db).load(playlist.id, playlist.type))
          if (!rules.hidden.contains(c.key)) c,
      ];
      final hidden = (await UserPreferences.getHiddenCategories()).toSet();
      final locked = ParentalService.instance.isUnlocked
          ? const <String>{}
          : (await UserPreferences.getLockedCategories()).toSet();
      final categories = await _db.getCategoriesByTypeAndPlaylist(
          playlist.id, CategoryType.live);
      final favoriteIds = await LiveFavorites(_db, playlist).ids();
      final recentKeys = await LiveRecents.read(playlist.id);
      final recentIds =
          recentKeys == null ? await _recentIds() : const <String>[];
      await loadReminders();
      if (_disposed) return;

      final byCategory = <String, List<EpgChannelRef>>{};
      final open = <EpgChannelRef>[];
      for (final c in all) {
        (byCategory[c.category ?? ''] ??= []).add(c);
        if (!hidden.contains(c.category) && !locked.contains(c.category)) {
          open.add(c);
        }
      }
      final byId = {for (final c in open) c.id: c};
      List<EpgChannelRef> pick(Iterable<String> ids) => [
            for (final id in LinkedHashSet.of(ids))
              if (byId[id] case final c?) c,
          ];
      final favoriteChannels = pick(favoriteIds);
      favorites = {for (final c in favoriteChannels) c.id};
      final byKey = {
        if (recentKeys != null)
          for (final c in open) c.key: c,
      };
      final recents = recentKeys == null
          ? pick(recentIds)
          : [
              for (final k in recentKeys)
                if (byKey[k] case final c?) c,
            ];
      final shown = [
        for (final c in categories)
          if (!hidden.contains(c.categoryId) &&
              byCategory.containsKey(c.categoryId))
            c,
      ];
      final labels = groupLabels([for (final c in shown) c.categoryName]);
      groups = [
        EpgGroup(EpgGroupKind.favorites, 'favorites', '', favoriteChannels),
        if (recents.isNotEmpty)
          EpgGroup(EpgGroupKind.recents, 'recents', '', recents),
        EpgGroup(EpgGroupKind.all, 'all', '', open),
        for (final (i, c) in shown.indexed)
          EpgGroup(EpgGroupKind.category, 'c:${c.categoryId}', labels[i],
              byCategory[c.categoryId]!,
              locked: locked.contains(c.categoryId)),
      ];
      final wanted = groupId ?? group?.id;
      group = groups.where((g) => g.id == wanted && !g.locked).firstOrNull ??
          groups.firstWhere((g) => g.kind == EpgGroupKind.all);
      status = all.isEmpty ? EpgGuideStatus.empty : EpgGuideStatus.ready;
      final target =
          channelId == null ? null : EpgChannels.find(channels, channelId);
      final row = target == null
          ? math.min(focus.value.row, math.max(0, channels.length - 1))
          : channels.indexOf(target);
      _setFocus(EpgFocus(math.max(0, row), focus.value.cursor));
    } catch (_) {
      if (_disposed) return;
      status = EpgGuideStatus.error;
    }
    notifyListeners();
    _onFocus();
    _schedule();
  }

  Future<List<String>> _recentIds() async {
    final rows = await (_db.select(_db.watchHistories)
          ..where((h) =>
              h.playlistId.equals(playlist.id) &
              h.contentType.equalsValue(ContentType.liveStream))
          ..orderBy([(h) => OrderingTerm.desc(h.lastWatched)])
          ..limit(20))
        .get();
    return [for (final h in rows) h.streamId];
  }

  Future<void> loadReminders() async {
    final all = await _db.getAllReminders();
    if (_disposed) return;
    reminders = {
      for (final r in all)
        if (r.playlistId == playlist.id)
          '${r.channelId}:${epgSeconds(r.start)}',
    };
    data.value++;
  }

  bool hasReminder(EpgChannelRef c, EpgProgramme p) =>
      reminders.contains('${c.key}:${p.start}');

  /// Marca o desmarca en memoria; quien llama ya lo guardó.
  void setFavorite(EpgChannelRef c, bool on) {
    favorites = on ? {...favorites, c.id} : ({...favorites}..remove(c.id));
    groups = [
      for (final g in groups)
        if (g.kind == EpgGroupKind.favorites)
          EpgGroup(g.kind, g.id, g.name, [
            for (final x in g.channels)
              if (x.id != c.id) x,
            if (on) c,
          ])
        else
          g,
    ];
    // Si se está en Favoritos, la lista no cambia bajo los pies: lo hará al
    // volver a entrar en el grupo.
    data.value++;
  }

  /// Cambia de grupo conservando el canal si también está en el nuevo.
  void selectGroup(EpgGroup g) {
    final same = groups.where((x) => x.id == g.id).firstOrNull ?? g;
    if (same.locked || identical(same, group)) return;
    final current = focusedChannel;
    group = same;
    final keep =
        current == null ? -1 : channels.indexWhere((c) => c.id == current.id);
    topRow = 0;
    _setFocus(EpgFocus(math.max(0, keep), focus.value.cursor));
    notifyListeners();
    _onFocus();
    _schedule();
  }

  // --- Reloj -----------------------------------------------------------------------------------

  static int floor(int t, int step) => t - t % step;

  /// Media hora en la que cae «ahora»: el borde izquierdo de partida.
  int get homeStart => floor(now.value, halfHour);

  /// Hasta dónde se puede ir.
  int get maxTime => homeStart + futureDays * day;
  int get minTime => homeStart - math.max(retentionDays, 7) * day;

  bool get isHome =>
      (viewStart.value - homeStart).abs() < 60 &&
      (focusedCell?.contains(now.value) ?? true);

  void refreshClock() {
    final before = homeStart;
    final wasHome = (viewStart.value - before).abs() < 60;
    final cursorWasNow = (focus.value.cursor - now.value).abs() < 2;
    now.value = epgSeconds(_clock());
    if (wasHome && homeStart != before) {
      viewStart.value = homeStart.toDouble();
    }
    // El programa enfocado puede haber quedado detrás del borde izquierdo.
    final gone = (focusedCell?.end ?? _view + 1) <= _view;
    if ((wasHome && cursorWasNow) || gone) {
      _setFocus(
          EpgFocus(focus.value.row, gone && !wasHome ? _view : now.value,
              onChannel: focus.value.onChannel),
          reveal: false);
    }
  }

  // --- Navegación ---------------------------------------------------------------------------------

  int get _view => viewStart.value.round();

  EpgChannelRef? get focusedChannel =>
      channels.isEmpty ? null : channels[focus.value.row.clamp(0, channels.length - 1)];

  EpgCell? get focusedCell {
    final c = focusedChannel;
    return c == null ? null : cellAt(c, focus.value.cursor);
  }

  /// Mueve el foco. [reveal] false: sin mover la lista, para lo que no viene del
  /// mando (el reloj, un toque sobre algo que ya se ve).
  void _setFocus(EpgFocus f, {bool reveal = true}) {
    // Primero la ventana y después el foco: quien escucha el foco pide los
    // programas de las filas a la vista, y han de ser las nuevas.
    final before = topRow;
    if (reveal) _reveal(f.row);
    final same = focus.value == f;
    focus.value = f;
    if (same && topRow != before) _schedule();
  }

  /// Fila enfocada siempre con otra visible por encima y por debajo.
  void _reveal(int row) {
    final last = math.max(0, channels.length - rows);
    final margin = rows > 3 ? 1 : 0;
    var top = topRow;
    if (row - margin < top) top = row - margin;
    if (row + margin > top + rows - 1) top = row + margin - rows + 1;
    topRow = top.clamp(0, last);
  }

  void setMetrics({required int span, required int rows}) {
    if (span == this.span && rows == this.rows) return;
    final row = focus.value.row;
    // Con el dedo, la fila enfocada puede haber quedado lejos: que cambie el alto
    // no devuelve la lista a ella.
    final visible = row >= topRow && row < topRow + this.rows;
    this.span = math.max(halfHour, span);
    this.rows = math.max(1, rows);
    if (visible) _reveal(row);
    _schedule();
  }

  /// Fila [row] como si se tocara; [time] null conserva el instante.
  void focusAt(int row,
      {int? time, bool onChannel = false, bool reveal = true}) {
    if (channels.isEmpty) return;
    _setFocus(
        EpgFocus(row.clamp(0, channels.length - 1),
            time ?? focus.value.cursor,
            onChannel: onChannel),
        reveal: reveal);
  }

  /// Mueve [delta] canales. False si ya se estaba en el extremo.
  bool moveRows(int delta) {
    if (channels.isEmpty) return false;
    final f = focus.value;
    final row = (f.row + delta).clamp(0, channels.length - 1);
    if (row == f.row) return false;
    // El instante no cambia: subir y bajar no te saca de la hora que miras.
    final t = f.cursor.clamp(_view, _view + span - 1);
    _setFocus(EpgFocus(row, t, onChannel: f.onChannel));
    return true;
  }

  /// Avanza en el tiempo.
  void forward() {
    final f = focus.value;
    final cell = focusedCell;
    if (cell == null) return;
    if (f.onChannel) {
      _setFocus(EpgFocus(f.row, f.cursor));
      return;
    }
    final viewEnd = _view + span;
    if (cell.end > viewEnd || (cell.programme == null && cell.end >= viewEnd)) {
      // No cabe entero: se desplaza la hora, no el foco.
      final to = math.min(_view + hour, maxTime - span);
      if (to <= _view) return;
      viewStart.value = to.toDouble();
      _setFocus(EpgFocus(f.row, math.max(cell.start, to)));
      return;
    }
    final next = cell.end;
    if (next >= maxTime) return;
    // Que se vea al menos media hora de lo que se enfoca.
    if (next > viewEnd - halfHour) {
      _scrollTo(floor(next, halfHour) - math.max(0, floor(span ~/ 2, halfHour)));
    }
    _setFocus(EpgFocus(f.row, next));
  }

  /// Retrocede en el tiempo. Desde lo que se emite pasa a la columna del canal
  /// (salvo con archivo: ahí sigue hacia el pasado). False si el foco ya estaba
  /// en el canal: la pantalla abre los grupos.
  bool backward() {
    final f = focus.value;
    if (f.onChannel) return false;
    final cell = focusedCell;
    final channel = focusedChannel;
    if (cell == null || channel == null) return false;
    final floorTime = channel.hasArchive
        ? now.value - math.min(channel.archiveDays, 7) * day
        : now.value;
    if (cell.start < _view && _view > math.min(homeStart, floorTime)) {
      final low = channel.hasArchive ? floor(floorTime, halfHour) : homeStart;
      final to = math.max(_view - hour, low);
      if (to < _view) {
        viewStart.value = to.toDouble();
        _setFocus(EpgFocus(f.row, math.max(cell.start, to)));
        return true;
      }
    }
    if (cell.start <= floorTime || cell.start <= minTime) {
      _setFocus(EpgFocus(f.row, f.cursor, onChannel: true));
      return true;
    }
    final previous = cellAt(channel, cell.start - 1)!;
    // En un hueco largo no se salta entero: media ventana como mucho.
    final start = math.max(previous.start, cell.start - span);
    if (start < _view) {
      _scrollTo(math.max(
          floor(start, halfHour), floor(cell.start - span ~/ 2, halfHour)));
    }
    _setFocus(EpgFocus(f.row, math.max(start, _view)));
    return true;
  }

  void _scrollTo(int t) =>
      viewStart.value = t.clamp(minTime, maxTime - span).toDouble();

  void goHome() {
    viewStart.value = homeStart.toDouble();
    _setFocus(
        EpgFocus(focus.value.row, now.value, onChannel: focus.value.onChannel),
        reveal: false);
  }

  /// Misma hora, [days] días después (o antes).
  void shiftDays(int days) {
    final at = DateTime.fromMillisecondsSinceEpoch(_view * 1000);
    goTo(epgSeconds(DateTime(
        at.year, at.month, at.day + days, at.hour, at.minute)));
  }

  /// Coloca la ventana en [t] y enfoca lo que haya entonces.
  void goTo(int t) {
    _scrollTo(floor(t, halfHour));
    final at = now.value >= _view && now.value < _view + span
        ? now.value
        : _view;
    _setFocus(EpgFocus(focus.value.row, at));
  }

  /// Lleva la guía a [channelKey] en el instante [t]. Si el grupo actual no lo
  /// tiene, pasa a todos los canales. False si no está.
  bool show(String channelKey, int t) {
    var row = channels.indexWhere((c) => c.key == channelKey);
    if (row < 0) {
      final all = groups.where((g) => g.kind == EpgGroupKind.all).firstOrNull;
      row = all?.channels.indexWhere((c) => c.key == channelKey) ?? -1;
      if (all == null || row < 0) return false;
      selectGroup(all);
    }
    if (t < now.value + span ~/ 2 && t > homeStart - hour) {
      _scrollTo(homeStart);
    } else {
      _scrollTo(floor(t, halfHour));
    }
    _setFocus(EpgFocus(row, math.max(t, _view)));
    return true;
  }

  /// Días que se pueden elegir: con archivo, también los pasados.
  List<DateTime> days() {
    final today = _clock();
    final past = channels.any((c) => c.hasArchive) ? 7 : 0;
    return [
      for (var i = -past; i < futureDays; i++)
        DateTime(today.year, today.month, today.day + i),
    ];
  }

  /// Arrastre táctil: segundos que se mueve la ventana.
  void drag(double seconds) => viewStart.value = (viewStart.value + seconds)
      .clamp(minTime.toDouble(), (maxTime - span).toDouble());

  // --- Programas -------------------------------------------------------------------------------------

  /// clave de canal → bloque de 12 h → programas. El orden es el de uso.
  final LinkedHashMap<String, Map<int, List<EpgProgramme>>> _cache =
      LinkedHashMap();

  /// Canales sin guía guardada → lo que dijo el panel (vacío = nada).
  final Map<String, List<EpgProgramme>> _fromPanel = {};
  final Set<String> _unlinked = {};
  final Set<(String, int)> _asked = {};

  /// Canales cuya consulta falló: ni «cargando» ni «sin guía», hasta reintentar.
  final Set<String> _failed = {};
  int _failures = 0;
  Timer? _retryTimer;

  /// Cambia con cada guía nueva: una respuesta de la anterior se tira.
  int _epoch = 0;

  Timer? _loadTimer, _panelTimer, _detailTimer;

  bool isUnlinked(EpgChannelRef c) => _unlinked.contains(c.key);

  /// Tramos de [c] que pisan `[from, to)`, contiguos: los huecos son celdas.
  List<EpgCell> cells(EpgChannelRef c, int from, int to) {
    final out = <EpgCell>[];
    final blocks = _cache[c.key];
    final panel = _fromPanel[c.key];
    var at = from;
    for (var b = from ~/ _block; b * _block < to; b++) {
      final blockEnd = (b + 1) * _block;
      if (at >= blockEnd) continue;
      var list = blocks?[b];
      if (list == null &&
          !_unlinked.contains(c.key) &&
          !_failed.contains(c.key)) {
        out.add(EpgCell(at, math.min(blockEnd, to), null, loading: true));
        at = blockEnd;
        continue;
      }
      if (list == null || list.isEmpty) list = panel ?? const [];
      for (final p in list) {
        if (p.end <= at || p.start >= blockEnd) continue;
        if (p.start >= to) break;
        if (p.start > at) out.add(EpgCell(at, p.start, null));
        out.add(EpgCell(p.start, p.end, p));
        at = p.end;
      }
      if (at < blockEnd && at < to) {
        // Hueco: si sigue en el bloque siguiente, se funde con él.
        final end = math.min(blockEnd, to);
        out.add(EpgCell(at, end, null));
        at = end;
      }
    }
    // Funde huecos contiguos del mismo tipo.
    final merged = <EpgCell>[];
    for (final x in out) {
      if (merged.isNotEmpty &&
          x.programme == null &&
          merged.last.programme == null &&
          merged.last.loading == x.loading &&
          merged.last.end == x.start) {
        merged.last = EpgCell(merged.last.start, x.end, null,
            loading: x.loading);
      } else {
        merged.add(x);
      }
    }
    return merged;
  }

  EpgCell? cellAt(EpgChannelRef c, int t) {
    final from = math.min(t - 6 * hour, _view), to = math.max(t + 6 * hour, _view + span + hour);
    for (final x in cells(c, from, to)) {
      if (x.contains(t)) return x;
    }
    return EpgCell(t, t + halfHour, null);
  }

  void _onStoreChanged() {
    _epoch++;
    _failed.clear();
    _cache.clear();
    _unlinked.clear();
    _asked.clear();
    _fromPanel.clear();
    _schedule();
  }

  DateTime _lastSchedule = DateTime.fromMillisecondsSinceEpoch(0);

  /// Pide lo que falte. Quieto, al momento; con una tecla mantenida, cuando
  /// pare: no se consulta por canales que solo pasan.
  void _schedule() {
    if (_disposed) return;
    final t = _clock();
    final fast = t.difference(_lastSchedule).inMilliseconds.abs() < 120;
    _lastSchedule = t;
    _loadTimer?.cancel();
    if (fast) {
      _loadTimer = Timer(const Duration(milliseconds: 90), _load);
    } else {
      _load();
    }
    _panelTimer?.cancel();
    if (panel != null) {
      _panelTimer = Timer(const Duration(milliseconds: 300), _askPanel);
    }
  }

  /// La vista avisa de qué fila es la primera (desplazamiento táctil).
  void setTopRow(int row) {
    if (row == topRow) return;
    topRow = row.clamp(0, math.max(0, channels.length - 1));
    _schedule();
  }

  Iterable<EpgChannelRef> _near(int around) => channels
      .skip(math.max(0, topRow - around))
      .take(rows + 1 + around + math.min(topRow, around));

  Future<void> _load() async {
    if (_disposed || channels.isEmpty) return;
    final first = (_view - hour) ~/ _block;
    final last = (_view + span + 3 * hour) ~/ _block;
    final keys = <String>{};
    final asked = <(String, int)>[];
    var low = last, high = first;
    for (final c in _near(_around)) {
      if (_unlinked.contains(c.key)) continue;
      for (var b = first; b <= last; b++) {
        if (_cache[c.key]?[b] != null || _asked.contains((c.key, b))) continue;
        keys.add(c.key);
        asked.add((c.key, b));
        low = math.min(low, b);
        high = math.max(high, b);
      }
    }
    if (keys.isEmpty) return;
    _asked.addAll(asked);
    final epoch = _epoch;
    Map<String, List<EpgProgramme>> found;
    try {
      found = await store.range(
        playlist.id,
        keys.toList(),
        DateTime.fromMillisecondsSinceEpoch(low * _block * 1000),
        DateTime.fromMillisecondsSinceEpoch((high + 1) * _block * 1000),
      );
    } catch (_) {
      if (_disposed || epoch != _epoch) return;
      // Base ocupada o dañada. Se sigue pudiendo ver y elegir canales, y se
      // vuelve a preguntar: que haya fallado no es que no tengan guía.
      _asked.removeAll(asked);
      _failed.addAll(keys);
      _failures++;
      _retryTimer?.cancel();
      _retryTimer = Timer(
          Duration(milliseconds: 500 << math.min(_failures - 1, 6)), _load);
      data.value++;
      return;
    }
    if (_disposed || epoch != _epoch) return; // la guía cambió mientras tanto
    _asked.removeAll(asked);
    _failures = 0;
    _failed.removeAll(keys);
    for (final k in keys) {
      final list = found[k];
      if (list == null) {
        _unlinked.add(k);
        continue;
      }
      final blocks = _cache.remove(k) ?? {};
      for (var b = low; b <= high; b++) {
        blocks[b] = [
          for (final p in list)
            if (p.end > b * _block && p.start < (b + 1) * _block) p,
        ];
      }
      // Lejos en el tiempo también se olvida.
      blocks.removeWhere((b, _) => b < low - 2 || b > high + 2);
      _cache[k] = blocks;
    }
    while (_cache.length > _maxChannels) {
      _cache.remove(_cache.keys.first);
    }
    data.value++;
    _onFocus();
  }

  /// Canales a la vista y quietos sin guía guardada: se pregunta al panel, que
  /// limita, recuerda y se retira si le rechazan (ver [EpgPanel]).
  Future<void> _askPanel() async {
    final source = panel;
    if (source == null || _disposed) return;
    final block = now.value ~/ _block;
    for (final c in _near(0).toList()) {
      // Lo que ya dijo sirve mientras llegue hasta ahora.
      if (_fromPanel[c.key]?.any((p) => p.end > now.value) ?? false) continue;
      final stored = _cache[c.key]?[block];
      final missing = _unlinked.contains(c.key) ||
          (stored != null && !stored.any((p) => p.end > now.value));
      if (!missing) continue;
      bool wanted() => !_disposed && _near(1).any((x) => x.key == c.key);
      unawaited(source.short(c.id, wanted: wanted).then((entries) {
        if (_disposed || entries.isEmpty) return;
        _fromPanel[c.key] = [
          for (final e in entries) EpgProgramme.fromEntry(e),
        ];
        if (_fromPanel.length > _maxChannels) {
          _fromPanel.remove(_fromPanel.keys.first);
        }
        data.value++;
        _onFocus();
      }));
    }
  }

  void _onFocus() {
    if (_disposed) return;
    final c = focusedChannel, cell = focusedCell;
    if (c == null || cell == null) {
      detail.value = null;
      return;
    }
    detail.value = EpgDetail(c, cell);
    _schedule();
    _detailTimer?.cancel();
    final p = cell.programme;
    if (p?.textId == null) return;
    _detailTimer = Timer(const Duration(milliseconds: 120), () async {
      try {
        final full = await store.details(p!);
        final d = detail.value;
        if (_disposed || d == null || d.cell.programme != p) return;
        detail.value =
            EpgDetail(d.channel, EpgCell(cell.start, cell.end, full));
      } catch (_) {
        // Sin sinopsis; el título y la hora ya se ven.
      }
    });
  }
}
