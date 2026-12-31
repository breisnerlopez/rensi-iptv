import 'dart:async';
import 'dart:math' as math;

import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';
import 'package:rensi_iptv/widgets/live/live_multi_source.dart';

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

  static Future<(LiveChannelSource, LiveGroup)> Function()? _origin;

  /// Lo llama la lista antes de abrir un canal: «se viene de este grupo».
  /// Null cuando esa apertura termina.
  static void openingFrom(LiveChannelSource? source, [LiveGroup? group]) =>
      _origin = source == null || group == null
          ? null
          : () async => (source, group);

  /// Lo mismo para una lista que no es un grupo de En vivo (resultados de la
  /// búsqueda, filas de la guía): [channels] tal como se ven, de una o de varias
  /// listas. Al terminar la apertura, `openingFrom(null)`.
  static void openingFromChannels(List<(Playlist, String id)> channels) {
    if (channels.isEmpty) return openingFrom(null);
    // Se resuelve al abrir: el PIN puede haber cambiado lo que se enseña.
    _origin = () async {
      final lists = {for (final (p, _) in channels) p.id: p}.values.toList();
      final many = lists.length > 1;
      final source = many
          ? LiveMultiSource(lists.first, lists)
          : LiveChannelSource(lists.first);
      await source.groups();
      final ids = await source.visible([
        for (final (p, id) in channels)
          many ? LiveMultiSource.idIn(p.id, id) : id,
      ]);
      return (
        source,
        LiveGroup(
            kind: LiveGroupKind.search,
            id: 'opened',
            count: ids.length,
            ids: ids),
      );
    };
  }

  /// ¿La ventana es el grupo entero? Si no, en su borde no se da la vuelta.
  bool get isWhole => _lo == 0 && _hi >= group.count;

  /// ¿Puede haber llevado el zapeo a [playlist]?
  bool reaches(Playlist playlist) =>
      _items.any((i) => _source.playlistOf(i).id == playlist.id);

  int _lo = 0, _hi = 0;
  List<ContentItem> _items = const [];

  /// La ventana actual. Cada cambio es una lista NUEVA (el reproductor compara
  /// por identidad).
  List<ContentItem> get items => _items;

  /// El mismo que en la lista y en la guía ([LiveChannelSource.numberOf]).
  int? numberOf(ContentItem item) => _source.numberOf(item);

  Playlist playlistOf(ContentItem item) => _source.playlistOf(item);

  /// Cola para [content]: la lista desde la que se abrió o, si se viene de fuera
  /// de una (Inicio, Google TV, un enlace), su categoría. Null si el canal no
  /// está en la base: se reproduce solo.
  static Future<LiveZapQueue?> open(ContentItem content) async {
    final origin = _origin;
    _origin = null;
    if (origin != null) {
      final (source, group) = await origin();
      final queue = LiveZapQueue._(source, group);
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
    // El reproductor busca en la cola por id: con dos canales de id igual (de dos
    // listas) abriría el otro. Va el que se ve; si no, el primero.
    final used = <String>{keep.id};
    for (var i = lo; i < hi; i += _chunk) {
      final page =
          await _source.page(group, i, limit: math.min(_chunk, hi - i));
      for (final item in page) {
        final own = _source.idOf(item) == keepId;
        if (own || !_source.rulesOf(item).asksPin(item) && used.add(item.id)) {
          next.add(item);
        }
      }
    }
    _lo = lo;
    _hi = hi;
    _items = next;
  }
}
