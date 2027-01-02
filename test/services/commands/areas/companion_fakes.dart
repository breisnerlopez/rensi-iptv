// Una «TV» de mentira para las órdenes del compañero: su catálogo lleva a
// propósito direcciones del proveedor con usuario y clave, para comprobar que
// no salen.
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';

const providerUrl = 'http://proveedor.example:8080';
const providerUser = 'usuario-secreto';
const providerPass = 'clave-secreta';
const parentalPin = '4821';
final source = castSourceKey(url: providerUrl, username: providerUser);

/// Nada de esto puede aparecer en una respuesta.
const secrets = [
  'proveedor.example',
  providerUser,
  providerPass,
  parentalPin,
  '://proveedor',
  ':8080',
];

/// Una carátula como la da un proveedor: con su dirección y la cuenta.
const providerImage =
    '$providerUrl/images/$providerUser/$providerPass/poster.jpg';
const publicImage = 'https://image.tmdb.org/t/p/w342/abc.jpg';

HandoffRef movieRef([String id = '4711', String title = 'Dune']) =>
    HandoffRef(contentType: 'vod', id: id, title: title, source: source);

HandoffRef episodeRef(String id, int s, int e) => HandoffRef(
      contentType: 'series',
      id: id,
      seriesId: '77',
      season: s,
      episode: e,
      title: 'Episodio $e',
      seriesTitle: 'Severance',
      source: source,
    );

class FakeField {
  FakeField({
    this.value = '',
    this.label = 'Buscar',
    this.kind = RemoteTextKind.search,
    this.secret = false,
    this.maxLength,
    this.canSubmit = true,
    this.echo = true,
  });
  bool echo;
  String value;
  String label;
  RemoteTextKind kind;
  bool secret;
  int? maxLength;
  bool canSubmit;
  int submitted = 0;
  final writers = <String>[];

  RemoteTextTarget get target => RemoteTextTarget(
        read: () => value,
        write: (v, {required from}) {
          value = v;
          writers.add(from);
        },
        submit: canSubmit ? () => submitted++ : null,
        label: label,
        kind: kind,
        secret: secret,
        maxLength: maxLength,
        identity: this,
        echo: echo,
      );
}

class FakeNav implements NavHost {
  bool playerInFront = false;
  final pressed = <String>[];
  bool works = true;

  @override
  bool get backLeavesPlayer => playerInFront;

  bool atRoot = false;
  @override
  bool get backLeavesApp => atRoot;

  @override
  bool press(String key) {
    pressed.add(key);
    return works;
  }
}

class FakeCatalog implements SearchHost, LibraryHost {
  bool hasSource = true;

  /// Con todo lo que un catálogo real lleva pegado.
  final movies = <CatalogEntry>[
    CatalogEntry(
        kind: CatalogEntry.vod,
        ref: movieRef(),
        title: 'Dune',
        image: providerImage),
    CatalogEntry(
        kind: CatalogEntry.vod,
        ref: movieRef('9', 'Dune: Parte Dos'),
        title: 'Dune: Parte Dos',
        image: publicImage),
    // Un título que en realidad es una dirección (listas M3U mal hechas).
    CatalogEntry(
        kind: CatalogEntry.vod,
        ref: movieRef('10', ''),
        title: '$providerUrl/movie/$providerUser/$providerPass/10.mkv',
        image: ''),
  ];
  late final shows = <CatalogEntry>[
    CatalogEntry(
        kind: CatalogEntry.show,
        showId: '77',
        source: source,
        title: 'Severance',
        image: providerImage),
  ];
  final episodesOf = <String, List<CatalogEntry>>{
    '77': [
      for (var e = 1; e <= 3; e++)
        CatalogEntry(
            kind: CatalogEntry.episode,
            ref: episodeRef('e$e', 1, e),
            title: 'Episodio $e',
            seriesTitle: 'Severance',
            image: providerImage),
    ],
  };
  final saved = <String>{};
  final detailsOpened = <String>[];
  String detailCode = SearchCommands.opened;
  final queries = <(String, String, int, int)>[];

  static String keyOf(CatalogKey k) =>
      k.show != null ? 'show:${k.show!.id}' : 'ref:${k.ref!.id}';

  bool _known(CatalogKey k) {
    if (k.show != null) return episodesOf.containsKey(k.show!.id);
    return k.ref!.source == source &&
        (movies.any((m) => m.ref!.id == k.ref!.id) ||
            episodesOf.values.any((l) => l.any((e) => e.ref!.id == k.ref!.id)));
  }

  @override
  Future<SearchPage?> search(String query,
      {required String type,
      required int offset,
      required int limit,
      required String Function(String url) urlKey}) async {
    queries.add((query, type, offset, limit));
    if (!hasSource) return null;
    final all = switch (type) {
      CatalogEntry.vod => movies,
      CatalogEntry.show => shows,
      _ => const <CatalogEntry>[],
    };
    final q = query.toLowerCase();
    final found = [
      for (final e in all)
        if (e.title.toLowerCase().contains(q) || q == '*') e
    ];
    final page = found.skip(offset).take(limit).toList();
    return SearchPage(page, more: offset + page.length < found.length);
  }

  @override
  Future<List<CatalogEntry>?> episodes(ShowKey show,
      {String session = ''}) async {
    if (limited) throw const ProviderLimited();
    return show.source == source ? episodesOf[show.id] : null;
  }

  final watched = <({HandoffRef ref, int posMs, String from})>[];
  String watchCode = SearchCommands.opened;
  Duration watchDelay = Duration.zero;

  @override
  Future<String> watch(HandoffRef ref,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = '',
      String session = ''}) async {
    if (watchDelay > Duration.zero) await Future<void>.delayed(watchDelay);
    if (!hasSource) return CompanionCode.noSource;
    if (ref.source != source) return CompanionCode.noSource;
    if (!_known(CatalogKey.ref(ref))) return CompanionCode.notFound;
    if (watchCode == SearchCommands.opened) {
      watched.add((ref: ref, posMs: posMs, from: from));
      onWatch?.call(ref, posMs);
    }
    return watchCode;
  }

  void Function(HandoffRef ref, int posMs)? onWatch;

  /// El tope de consultas al proveedor no deja contestar.
  bool limited = false;

  @override
  Future<String> showDetail(CatalogKey key, String Function(String url) urlKey,
      {String from = '', String session = ''}) async {
    if (!hasSource) return CompanionCode.noSource;
    if (!_known(key)) return CompanionCode.notFound;
    if (detailCode == SearchCommands.opened) detailsOpened.add(keyOf(key));
    return detailCode;
  }

  @override
  Future<List<CatalogEntry>?> continueWatching(
          int limit, String Function(String url) urlKey) async =>
      !hasSource
          ? null
          : [
              CatalogEntry(
                  kind: CatalogEntry.vod,
                  ref: movieRef(),
                  title: 'Dune',
                  image: providerImage,
                  posMs: 600000,
                  durMs: 9000000),
              CatalogEntry(
                  kind: CatalogEntry.episode,
                  ref: episodeRef('e2', 1, 2),
                  title: 'Episodio 2',
                  seriesTitle: 'Severance',
                  posMs: 1000,
                  durMs: 3000000),
            ].take(limit).toList();

  @override
  Future<List<CatalogEntry>?> later(
          int limit, String Function(String url) urlKey) async =>
      !hasSource
          ? null
          : [
              for (final m in movies)
                if (saved.contains('ref:${m.ref!.id}'))
                  CatalogEntry(
                      kind: m.kind,
                      ref: m.ref,
                      title: m.title,
                      image: m.image,
                      saved: true),
              for (final s in shows)
                if (saved.contains('show:${s.showId}'))
                  CatalogEntry(
                      kind: s.kind,
                      showId: s.showId,
                      source: s.source,
                      title: s.title,
                      image: s.image,
                      saved: true),
            ].take(limit).toList();

  @override
  Future<bool?> save(
      CatalogKey key, bool on, String Function(String url) urlKey) async {
    if (!_known(key)) return null;
    on ? saved.add(keyOf(key)) : saved.remove(keyOf(key));
    return on;
  }

  @override
  Future<bool?> isSaved(
          CatalogKey key, String Function(String url) urlKey) async =>
      _known(key) ? saved.contains(keyOf(key)) : null;
}

class FakePlayer implements PlaybackHost {
  bool on = false;
  bool playing = true;
  bool live = false;
  bool private = false;
  int posMs = 60000;
  int durMs = 3000000;
  double rate = 1;
  int index = 0;
  int episodes = 3;
  String audio = '1';
  String subtitle = '';
  final log = <String>[];

  /// Lo que se mandó a ver; null = el episodio [index] de la serie.
  HandoffRef? nowRef;

  @override
  bool get active => on;

  @override
  bool get isLive => live;

  @override
  Future<PlaybackSnapshot?> snapshot(
      String Function(String url) urlKey) async {
    if (!on) return null;
    final ref = private
        ? null
        : (nowRef ?? episodeRef('e${index + 1}', 1, index + 1));
    return PlaybackSnapshot(
      playing: playing,
      posMs: live ? 0 : posMs,
      durMs: live ? 0 : durMs,
      live: live,
      rate: rate,
      title: ref?.title ?? '',
      seriesTitle: ref?.seriesTitle ?? '',
      season: ref?.season,
      episode: ref?.episode,
      hasNext: index < episodes - 1,
      ref: ref,
      saved: ref == null ? null : false,
    );
  }

  int stopped = 0;
  String stoppedBy = '';

  @override
  Future<void> stop({String to = ''}) async {
    on = false;
    stopped++;
    stoppedBy = to;
  }

  @override
  void toggle({bool? play}) {
    playing = play ?? !playing;
    log.add('toggle');
  }

  @override
  void seekTo(int ms) {
    posMs = ms.clamp(0, durMs);
    log.add('seek:$ms');
  }

  @override
  bool next() {
    if (index >= episodes - 1) return false;
    index++;
    posMs = 0;
    log.add('next');
    return true;
  }

  @override
  PlaybackTracks get tracks => PlaybackTracks(
        audio: [
          PlaybackTrack(
              id: '1',
              language: 'spa',
              // Hay pistas cuyo «título» es la dirección de donde salieron.
              title: '$providerUrl/$providerUser/$providerPass',
              channels: 6,
              codec: 'eac3',
              selected: audio == '1'),
          PlaybackTrack(
              id: '2',
              language: 'eng',
              title: 'Original',
              channels: 2,
              codec: 'aac',
              selected: audio == '2'),
        ],
        subtitles: [
          PlaybackTrack(
              id: '3',
              language: 'spa',
              title: 'Forzados',
              codec: 'subrip',
              selected: subtitle == '3'),
        ],
      );

  @override
  bool selectAudio(String id) {
    if (id != '1' && id != '2') return false;
    audio = id;
    return true;
  }

  @override
  bool selectSubtitle(String id) {
    if (id.isNotEmpty && id != '3') return false;
    subtitle = id;
    return true;
  }

  @override
  void setRate(double r) => rate = r;
}

/// La app de una TV, sin pantalla.
class FakeTv {
  FakeField? field = FakeField();
  final nav = FakeNav();
  final catalog = FakeCatalog();
  final player = FakePlayer();
  bool switchOn = true;
  bool locked = false;

  FakeTv() {
    // Lo que se manda a ver, se ve.
    catalog.onWatch = (ref, posMs) {
      player
        ..on = true
        ..playing = true
        ..nowRef = ref
        ..posMs = posMs;
    };
  }

  late final commands = companionCommands(
    CompanionHosts(
      text: () => field?.target,
      nav: nav,
      search: catalog,
      library: catalog,
      playback: player,
    ),
    enabled: () => switchOn,
    locked: () => locked,
  );
}
