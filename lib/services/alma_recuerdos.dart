import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/adult_content.dart';

/// El historial que hay en este aparato (lo visto aquí y lo que la sincronía
/// trajo de otros: no se distinguen), listo para «Tu año», las sorpresas y el
/// juego: solo lo que se puede nombrar (`AlmaPrivacy`) y con el nombre de la
/// serie en lugar del título del episodio.
///
/// Solo lee la base local. No hay red, no escribe nada y no guarda nada entre
/// llamadas: se llama al abrir la pantalla que lo necesita y el resultado
/// muere con ella. Nada del arranque ni de Inicio llega aquí
/// (`test/alma/estructura_test.dart`).
///
/// **Sin parar la interfaz.** La base contesta en su propio hilo. Se le pide
/// por páginas de [pagina] filas, solo con las columnas que hacen falta y con
/// el nombre y la categoría del catálogo ya unidos (una consulta, no cinco por
/// lista); entre página y página la interfaz respira. El resumen de «Tu año»
/// ([anio]) se calcula en otro hilo cuando el historial es grande.
///
/// Privacidad: categoría oculta, con candado o de adultos, título de adultos,
/// fila sin título o sin carátula, o que ya no está en el catálogo → fuera.
/// App cerrada con PIN o sesión en incógnito → lista vacía. Lo visto en
/// incógnito nunca llegó al historial.
abstract final class AlmaRecuerdos {
  /// Filas por página: lo que se convierte de un tirón en el hilo de interfaz.
  static const int pagina = 100;

  /// A partir de cuántas filas el resumen se calcula en otro hilo.
  static const int enOtroHilo = 400;

  /// Cuánto tardó cada tramo seguido en el hilo de interfaz (para pruebas).
  @visibleForTesting
  static void Function(Duration tramo)? debugTramo;

  /// Cuántas veces se ha calculado el resumen en otro hilo (para pruebas).
  @visibleForTesting
  static int debugEnOtroHilo = 0;

  /// ¿Sigue valiendo el PIN que se dio al entrar? Sí sin PIN configurado o
  /// dentro de su gracia. Lo preguntan «Tu año» y el juego al volver de
  /// segundo plano: con la gracia vencida se cierran (si no se puede saber,
  /// también).
  static Future<bool> pinVigente() async {
    try {
      final pin = ParentalService.instance;
      return pin.isUnlocked || !await pin.hasPin();
    } catch (_) {
      return false;
    }
  }

  /// Cierra la pantalla de [context] si el PIN ya no vale ([pinVigente]).
  static Future<void> cerrarSiCaduco(BuildContext context) async {
    if (await pinVigente() || !context.mounted) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    route.isCurrent
        ? Navigator.of(context).pop()
        : Navigator.of(context).removeRoute(route);
  }

  static final _vod = ContentType.vod.index;
  static final _serie = ContentType.series.index;

  /// Una consulta: la fila del historial con lo que el catálogo sabe de ella.
  /// `m`: su elemento M3U; `v`: su película; `s`: su serie (por `series_id`);
  /// `ms`: su serie M3U.
  static final String _sql =
      'SELECT h.rowid AS r, h.playlist_id AS p, h.content_type AS t, '
      'h.stream_id AS id, '
      'h.series_id AS sid, h.watch_duration AS w, h.total_duration AS d, '
      'h.last_watched AS at, h.watched_at AS fin, '
      'h.title AS title, '
      "(h.image_path IS NOT NULL AND h.image_path <> '') AS cover, "
      'm.id IS NOT NULL AS hm, m.category_id AS mc, m.name AS mn, '
      'm.clean_title AS mt, '
      'v.stream_id IS NOT NULL AS hv, v.category_id AS vc, v.name AS vn, '
      'v.clean_title AS vt, v.genre AS vg, '
      's.series_id IS NOT NULL AS hs, s.category_id AS sc, s.name AS sn, '
      's.clean_title AS st, s.genre AS sg, '
      'ms.name AS msn, ms.clean_title AS mst '
      'FROM watch_histories h '
      'LEFT JOIN m3u_items m ON m.id = h.stream_id '
      'AND m.playlist_id = h.playlist_id '
      'LEFT JOIN vod_streams v ON h.content_type = $_vod '
      'AND v.stream_id = h.stream_id AND v.playlist_id = h.playlist_id '
      'LEFT JOIN series_streams s ON h.content_type = $_serie '
      'AND s.series_id = h.series_id AND s.playlist_id = h.playlist_id '
      'LEFT JOIN m3u_series ms ON h.content_type = $_serie '
      'AND ms.series_id = h.series_id AND ms.playlist_id = h.playlist_id '
      'WHERE h.content_type IN ($_vod, $_serie)';

  /// Las filas que se pueden nombrar. Con [recientes], solo de entre las
  /// últimas tantas del historial (para quien solo quiere lo último: el
  /// juego); sin él, todas, por páginas.
  static Future<List<AlmaVisto>> load({
    AppDatabase? database,
    HomeFilter? filter,
    AlmaPrivacy? privacy,
    int? recientes,
  }) async {
    final db = database ?? getIt<AppDatabase>();
    final f = filter ?? await HomeFilter.load();
    final p = privacy ?? AlmaPrivacy(f);
    if (p.silent) return const [];

    final out = <AlmaVisto>[];
    // Episodios del historial antiguo, que no traen su serie: se resuelven
    // después, todos juntos.
    final sueltos = <_Suelto>[];
    final reloj = Stopwatch();
    // Por páginas, siguiendo el orden en que la tabla guarda las filas: cada
    // página empieza donde acabó la anterior (sin OFFSET, que las relee).
    var ultima = -1;
    while (true) {
      final filas = await db.customSelect(
        recientes == null
            ? '$_sql AND h.rowid > ? ORDER BY h.rowid LIMIT ?'
            : '$_sql AND ? ORDER BY h.last_watched DESC LIMIT ?',
        variables: [
          Variable.withInt(recientes == null ? ultima : 1),
          Variable.withInt(recientes ?? pagina),
        ],
      ).get();
      // El bloqueo o el incógnito pueden haber llegado mientras se leía.
      if (p.silent) return const [];
      reloj
        ..reset()
        ..start();
      for (final r in filas) {
        final visto = _fila(r, p, sueltos);
        if (visto != null) out.add(visto);
      }
      reloj.stop();
      debugTramo?.call(reloj.elapsed);
      if (recientes != null || filas.length < pagina) break;
      ultima = filas.last.read<int>('r');
    }
    if (sueltos.isNotEmpty) out.addAll(await _resuelve(db, sueltos, p));
    return p.silent ? const [] : out;
  }

  static final _separator = RegExp(r'[,/|;]');

  static List<String> _generos(String? g) => g == null || g.isEmpty
      ? const []
      : [
          for (final x in g.split(_separator))
            if (x.trim().isNotEmpty) x.trim(),
        ];

  /// El título limpio del catálogo; nunca el nombre del proveedor en bruto
  /// («Título (2020) [HD]»).
  static String? _titulo(String? clean, String? name) {
    if (clean != null && clean.trim().isNotEmpty) return clean.trim();
    if (name == null || name.trim().isEmpty) return null;
    final t = deriveKeys(CatalogRaw(name: name)).title.trim();
    return t.isEmpty ? null : t;
  }

  static AlmaVisto? _fila(QueryRow r, AlmaPrivacy p, List<_Suelto> sueltos) {
    final serie = r.read<int>('t') == _serie;
    final lista = r.read<String>('p'), id = r.read<String>('id');
    final sid = r.readNullable<String>('sid');
    final hm = r.read<bool>('hm');
    final propio = serie ? r.read<bool>('hs') : r.read<bool>('hv');
    final base = _Suelto(
      lista: lista,
      id: id,
      titulo: r.read<String>('title'),
      cover: r.read<bool>('cover'),
      at: r.read<int>('at'),
      w: r.readNullable<int>('w') ?? 0,
      d: r.readNullable<int>('d') ?? 0,
      fin: r.readNullable<int>('fin'),
      // La categoría de su elemento M3U, si lo tiene: vale mientras no
      // aparezca su serie.
      categoria: hm ? r.readNullable<String>('mc') : null,
      enCatalogo: hm,
    );
    if (serie && sid == null) {
      sueltos.add(base);
      return null;
    }
    // Lo del catálogo Xtream manda sobre el elemento M3U.
    final categoria = propio
        ? r.readNullable<String>(serie ? 'sc' : 'vc')
        : base.categoria;
    if (!propio && !hm) return null; // ya no está en el catálogo
    final nombre = serie
        ? _titulo(r.readNullable<String>('st'), r.readNullable<String>('sn')) ??
            _titulo(r.readNullable<String>('mst'), r.readNullable<String>('msn'))
        : _titulo(r.readNullable<String>('vt'), r.readNullable<String>('vn')) ??
            _titulo(r.readNullable<String>('mt'), r.readNullable<String>('mn'));
    return _visto(
      base,
      p,
      serie: serie,
      categoria: categoria,
      nombre: nombre,
      grupo: serie ? sid! : id,
      generos: _generos(r.readNullable<String>(serie ? 'sg' : 'vg')),
    );
  }

  static AlmaVisto? _visto(
    _Suelto h,
    AlmaPrivacy p, {
    required bool serie,
    required String? categoria,
    required String? nombre,
    required String grupo,
    required List<String> generos,
  }) {
    if (!p.canMention(
      playlistId: h.lista,
      type: serie ? ContentType.series : ContentType.vod,
      categoryId: categoria,
      title: h.titulo,
      hasCover: h.cover,
    )) {
      return null;
    }
    final title = nombre ?? h.titulo.trim();
    final fin = h.fin;
    if (title.isEmpty || isAdultTitle(title)) return null;
    return AlmaVisto(
      key: '${h.lista}|${serie ? _serie : _vod}|$grupo',
      title: title,
      at: DateTime.fromMillisecondsSinceEpoch(h.at * 1000),
      serie: serie,
      watched: Duration(milliseconds: h.d > 0 ? h.d : 0),
      finishedAt:
          fin == null ? null : DateTime.fromMillisecondsSinceEpoch(fin * 1000),
      // «Marcar vista» deja la posición exactamente en la duración.
      byHand: h.d > 0 && h.w == h.d,
      genres: generos,
    );
  }

  /// Los episodios sin serie apuntada: su serie se sabe por el episodio. Una
  /// consulta por trozo de [pagina] ids y lista.
  static Future<List<AlmaVisto>> _resuelve(
      AppDatabase db, List<_Suelto> sueltos, AlmaPrivacy p) async {
    final out = <AlmaVisto>[];
    final porLista = <String, List<_Suelto>>{};
    for (final h in sueltos) {
      (porLista[h.lista] ??= []).add(h);
    }
    for (final e in porLista.entries) {
      for (var i = 0; i < e.value.length; i += pagina) {
        final parte = e.value.sublist(
            i, i + pagina > e.value.length ? e.value.length : i + pagina);
        final series = <String, QueryRow>{
          for (final r in await db.customSelect(
            'SELECT e.episode_id AS ep, s.series_id AS id, '
            's.category_id AS c, s.name AS n, s.clean_title AS t, '
            's.genre AS g FROM episodes e JOIN series_streams s '
            'ON s.playlist_id = e.playlist_id AND s.series_id = e.series_id '
            'WHERE e.playlist_id = ? AND e.episode_id IN '
            '(${List.filled(parte.length, '?').join(', ')})',
            variables: [
              Variable.withString(e.key),
              for (final h in parte) Variable.withString(h.id),
            ],
          ).get())
            r.read<String>('ep'): r,
        };
        for (final h in parte) {
          final r = series[h.id];
          if (r == null && !h.enCatalogo) continue;
          final visto = _visto(
            h,
            p,
            serie: true,
            categoria: r == null ? h.categoria : r.readNullable<String>('c'),
            nombre: r == null
                ? null
                : _titulo(
                    r.readNullable<String>('t'), r.readNullable<String>('n')),
            grupo: r?.read<String>('id') ?? h.id,
            generos: _generos(r?.readNullable<String>('g')),
          );
          if (visto != null) out.add(visto);
        }
      }
    }
    return out;
  }

  /// «Tu año», ya calculado: los periodos, el resumen de cada uno y (si
  /// [sorpresas]) los recuerdos. Con un historial grande el cálculo va en
  /// otro hilo; a la pantalla solo le queda consultar.
  static Future<AlmaAnioDatos> anio({
    required DateTime now,
    required bool sorpresas,
    AppDatabase? database,
    HomeFilter? filter,
    AlmaPrivacy? privacy,
  }) async {
    final rows =
        await load(database: database, filter: filter, privacy: privacy);
    if (rows.length < enOtroHilo) {
      return AlmaAnioDatos.preparar(rows, now, sorpresas: sorpresas);
    }
    debugEnOtroHilo++;
    return compute(_preparar, (rows, now, sorpresas));
  }

  static AlmaAnioDatos _preparar((List<AlmaVisto>, DateTime, bool) a) =>
      AlmaAnioDatos.preparar(a.$1, a.$2, sorpresas: a.$3);
}

/// Una fila del historial, en lo que hace falta para decidir si se nombra.
class _Suelto {
  const _Suelto({
    required this.lista,
    required this.id,
    required this.titulo,
    required this.cover,
    required this.at,
    required this.w,
    required this.d,
    required this.fin,
    required this.categoria,
    required this.enCatalogo,
  });
  final String lista, id, titulo;
  final bool cover, enCatalogo;
  final int at, w, d;
  final int? fin;
  final String? categoria;
}
