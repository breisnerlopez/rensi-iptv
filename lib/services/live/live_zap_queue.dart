import 'dart:async';
import 'dart:math' as math;

import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';

/// Los canales por los que se hace zapping: los del MISMO grupo desde el que se
/// abrió (Favoritos, Todos, una categoría, un filtro…), en su mismo orden.
///
/// El reproductor necesita una lista ya cargada, y un grupo puede tener 30.000
/// canales. Se le da una ventana: pequeña para arrancar sin esperas, de
/// [maxItems] en cuanto hay imagen, y se corre cuando se acerca a un extremo.
/// Los ocultos no están; los bloqueados con PIN tampoco (se saltan).
class LiveZapQueue {
  LiveZapQueue._(this._source, this.group);

  final LiveChannelSource _source;
  final LiveGroup group;

  static const int firstRadius = 30;
  static const int maxItems = 1000;
  static const int _edge = 100;
  static const int _chunk = 400;

  /// La del reproductor abierto, si es de directo.
  static LiveZapQueue? current;

  static (LiveChannelSource, LiveGroup)? _origin;

  /// Lo llama la lista antes de abrir un canal: «se viene de este grupo».
  /// Null cuando esa apertura termina.
  static void openingFrom(LiveChannelSource? source, [LiveGroup? group]) =>
      _origin = source == null || group == null ? null : (source, group);

  int _lo = 0, _hi = 0;
  List<ContentItem> _items = const [];
  Map<String, int> _numbers = const {};

  /// La ventana actual. Cada cambio es una lista NUEVA (el reproductor compara
  /// por identidad).
  List<ContentItem> get items => _items;

  /// El que se ve en la lista: el del proveedor o, si no hay, el puesto en el
  /// GRUPO (no en la ventana).
  int? numberOf(ContentItem item) => _numbers[_source.idOf(item)];

  Playlist playlistOf(ContentItem item) => _source.playlistOf(item);

  /// Cola para [content], desde su grupo de origen o, si se abrió desde otro
  /// sitio (guía, búsqueda, Inicio), desde su categoría. Null si el canal no
  /// está en la base: se reproduce solo.
  static Future<LiveZapQueue?> open(ContentItem content) async {
    final origin = _origin;
    _origin = null;
    if (origin != null) {
      final queue = LiveZapQueue._(origin.$1, origin.$2);
      if (await queue._start(content)) return queue;
    }
    final playlist = AppState.currentPlaylist;
    if (playlist == null) return null;
    final source = LiveChannelSource(playlist);
    final groups = await source.groups();
    final category =
        content.liveStream?.categoryId ?? content.m3uItem?.categoryId;
    for (final id in ['c:$category', 'all']) {
      final group = groups.where((g) => g.id == id).firstOrNull;
      if (group == null) continue;
      final queue = LiveZapQueue._(source, group);
      if (await queue._start(content)) return queue;
    }
    return null;
  }

  Future<bool> _start(ContentItem content) async {
    final at = await _source.indexOfId(group, _source.idOf(content));
    if (at == null) return false;
    await _load(at - firstRadius, at + firstRadius + 1, content);
    return _items.any((i) => i.id == content.id);
  }

  /// Amplía o corre la ventana si [playing] está cerca de un extremo. Null si
  /// no hace falta cambiar nada.
  Future<List<ContentItem>?> follow(ContentItem playing) async {
    if (_lo == 0 && _hi >= group.count) return null;
    final at = await _source.indexOfId(group, _source.idOf(playing));
    if (at == null) return null;
    final farFromStart = _lo == 0 || at - _lo >= _edge;
    final farFromEnd = _hi >= group.count || _hi - at > _edge;
    if (farFromStart && farFromEnd) return null;
    return _around(at, playing);
  }

  /// Trae la zona del canal con ese número (el del proveedor o, si no hay, el
  /// puesto en el grupo) y lo devuelve: ya está en [items]. Sirve para «ir al
  /// canal» cuando cae fuera de la ventana.
  Future<ContentItem?> reach(int number) async {
    final at = await _source.indexOfNumber(group, number);
    if (at == null) return null;
    final target = (await _source.page(group, at, limit: 1)).firstOrNull;
    if (target == null || _source.rulesOf(target).asksPin(target)) return null;
    if (!_items.any((i) => i.id == target.id)) await _around(at, target);
    return _items.where((i) => i.id == target.id).firstOrNull;
  }

  Future<List<ContentItem>> _around(int at, ContentItem keep) async {
    final lo =
        math.max(0, math.min(at - maxItems ~/ 2, group.count - maxItems));
    await _load(lo, lo + maxItems, keep);
    return _items;
  }

  Future<void> _load(int from, int to, ContentItem keep) async {
    final lo = math.max(0, from), hi = math.min(group.count, to);
    final keepId = _source.idOf(keep);
    final next = <ContentItem>[];
    final numbers = <String, int>{};
    for (var i = lo; i < hi; i += _chunk) {
      final page =
          await _source.page(group, i, limit: math.min(_chunk, hi - i));
      for (final (at, item) in page.indexed) {
        numbers[_source.idOf(item)] =
            LiveChannelSource.numberOf(item) ?? i + at + 1;
        if (!_source.rulesOf(item).asksPin(item) ||
            _source.idOf(item) == keepId) {
          next.add(item);
        }
      }
    }
    _lo = lo;
    _hi = hi;
    _items = next;
    _numbers = numbers;
  }
}
