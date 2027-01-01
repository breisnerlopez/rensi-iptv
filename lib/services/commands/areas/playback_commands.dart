// Manejar lo que se ve en la TV: estado, pausa, salto, siguiente episodio,
// audio, subtítulos, velocidad y dejar de ver.
//
// Las pistas viajan como datos (código de idioma, título propio, canales,
// códec): el nombre legible lo compone cada cara en su idioma.
//
// Dart puro (sin Flutter).
import '../../cast/cast_handoff.dart';
import '../../cast/cast_protocol_v2.dart';
import '../app_commands.dart';
import 'companion_commands.dart';

/// Lo que se ve ahora en la TV.
class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.playing,
    this.buffering = false,
    this.posMs = 0,
    this.durMs = 0,
    this.live = false,
    this.rate = 1,
    this.title = '',
    this.seriesTitle = '',
    this.season,
    this.episode,
    this.hasNext = false,
    this.ref,
    this.saved,
  });

  final bool playing;
  final bool buffering;
  final int posMs;
  final int durMs;
  final bool live;
  final double rate;

  /// Vacíos si lo que se ve no deja rastro (incógnito, oculto): se puede
  /// pausar, no se cuenta qué es.
  final String title;
  final String seriesTitle;
  final int? season;
  final int? episode;
  final bool hasNext;

  /// Para «Ver después» y «Pasar a la otra TV». null si no se puede nombrar.
  final HandoffRef? ref;
  final bool? saved;

  Map<String, dynamic> toWire() => {
        'code': buffering ? 'buffering' : (playing ? 'playing' : 'paused'),
        'pos': posMs < 0 ? 0 : posMs,
        if (durMs > 0) 'dur': durMs,
        if (live) 'live': true,
        'rate': rate,
        if (safeLabel(title).isNotEmpty) 'title': safeLabel(title),
        if (safeLabel(seriesTitle).isNotEmpty) 'st': safeLabel(seriesTitle),
        if (season != null) 's': season,
        if (episode != null) 'e': episode,
        if (hasNext) 'next': true,
        if (ref?.isValid ?? false) 'ref': ref!.toJson(),
        if (saved != null) 'saved': saved,
      };
}

/// Una pista de audio o de subtítulos.
class PlaybackTrack {
  const PlaybackTrack({
    required this.id,
    this.language = '',
    this.title = '',
    this.channels,
    this.codec = '',
    this.selected = false,
  });
  final String id;
  final String language;
  final String title;
  final int? channels;
  final String codec;
  final bool selected;

  Map<String, dynamic> toWire() => {
        'id': id,
        if (_code(language).isNotEmpty) 'lang': _code(language),
        if (safeLabel(title, 80).isNotEmpty) 'title': safeLabel(title, 80),
        if ((channels ?? 0) > 0) 'ch': channels,
        if (_code(codec).isNotEmpty) 'codec': _code(codec),
        if (selected) 'sel': true,
      };

  static String _code(String s) =>
      RegExp(r'^[A-Za-z0-9_.\-]{1,24}$').hasMatch(s.trim()) ? s.trim() : '';
}

class PlaybackTracks {
  const PlaybackTracks({this.audio = const [], this.subtitles = const []});
  final List<PlaybackTrack> audio;

  /// Sin la opción «sin subtítulos»: esa es el id ''. Ninguna seleccionada =
  /// apagados.
  final List<PlaybackTrack> subtitles;
}

/// El reproductor de la TV visto desde fuera.
abstract class PlaybackHost {
  /// Lo que se ve, o null si no hay nada.
  Future<PlaybackSnapshot?> snapshot(String Function(String url) urlKey);

  /// Hay algo reproduciéndose (sin contar qué).
  bool get active;
  bool get isLive;

  /// [play] true = reproducir, false = pausar, null = alternar.
  void toggle({bool? play});
  void seekTo(int ms);

  /// Cierra lo que se ve y suelta su conexión con el proveedor. [to] es quien
  /// lo pide, para decirlo en pantalla.
  Future<void> stop({String to = ''});

  /// Pasa al siguiente episodio. false = no hay.
  bool next();
  PlaybackTracks get tracks;

  /// false = esa pista no existe.
  bool selectAudio(String id);

  /// '' apaga los subtítulos. false = esa pista no existe.
  bool selectSubtitle(String id);
  void setRate(double rate);
}

abstract final class PlaybackCommands {
  /// → `{code: playing|paused|buffering, pos, dur?, live?, rate, title?, st?,
  /// s?, e?, next?, ref?, saved?}` · error `nothing`.
  static const state = 'player.state';

  /// `{play?}` (sin él, alterna) → estado.
  static const toggle = 'player.toggle';

  /// `{pos}` (ms absolutos) o `{by}` (ms relativos) → estado · error `live`.
  static const seek = 'player.seek';

  /// → `{}` · error `last`.
  static const next = 'player.next';

  /// → `{audio:[{id, lang?, title?, ch?, codec?, sel?}], subs:[…]}`.
  static const tracks = 'player.tracks';

  /// `{id}` → `{}` · error `not_found`.
  static const audio = 'player.audio';

  /// `{id}` ('' = sin subtítulos) → `{}` · error `not_found`.
  static const subtitle = 'player.subtitle';

  /// `{x}` en centésimas (100 = normal) → `{}` · error `live`, `bad`.
  static const speed = 'player.speed';

  /// Deja de ver: cierra el reproductor de la TV → `{}`. Lo mismo que
  /// `player.release`, con el interruptor de «Conectar el móvil».
  static const stop = 'player.stop';

  static const names = [
    state, toggle, seek, next, stop, tracks, audio, subtitle, speed //
  ];

  /// Velocidades admitidas, en centésimas.
  static const speeds = [50, 75, 100, 125, 150, 200];
}

List<AppCommand> playbackCommands(PlaybackHost host) {
  const nothing = CommandResult.error(CompanionCode.nothing);
  Future<CommandResult> state(CommandContext c) async {
    final s = await host.snapshot(urlKeyOf(c));
    return s == null ? nothing : CommandResult.ok(s.toWire());
  }

  return [
    AppCommand(
      name: PlaybackCommands.state,
      roles: CommandRoles.everyone,
      mutates: false,
      run: (c, _) => state(c),
    ),
    AppCommand(
      name: PlaybackCommands.toggle,
      roles: CommandRoles.everyone,
      args: const {'play': CommandArg(ArgType.boolean)},
      run: (c, a) {
        if (!host.active) return nothing;
        host.toggle(play: a['play'] is bool ? a['play'] as bool : null);
        return const CommandResult.ok();
      },
    ),
    AppCommand(
      name: PlaybackCommands.seek,
      roles: CommandRoles.everyone,
      args: const {
        'pos': CommandArg(ArgType.integer),
        'by': CommandArg(ArgType.integer),
      },
      run: (c, a) async {
        if (!host.active) return nothing;
        if (host.isLive) return const CommandResult.error(CompanionCode.live);
        final pos = wireIntOrNull(a['pos']), by = wireIntOrNull(a['by']);
        if ((pos == null) == (by == null)) {
          return const CommandResult.error(CommandError.bad);
        }
        var target = pos ?? 0;
        if (by != null) {
          final s = await host.snapshot(urlKeyOf(c));
          if (s == null) return nothing;
          target = s.posMs + by;
        }
        final to = target.clamp(0, 1 << 40);
        host.seekTo(to);
        return CommandResult.ok({'pos': to});
      },
    ),
    AppCommand(
      name: PlaybackCommands.next,
      roles: CommandRoles.everyone,
      run: (c, _) {
        if (!host.active) return nothing;
        return host.next()
            ? const CommandResult.ok()
            : const CommandResult.error(CompanionCode.last);
      },
    ),
    AppCommand(
      name: PlaybackCommands.stop,
      // Cerrar lo que ve otro no es cosa de una visita.
      roles: CommandRoles.members,
      run: (c, _) async {
        if (!host.active) return nothing;
        await host.stop(to: c.deviceName);
        return const CommandResult.ok();
      },
    ),
    AppCommand(
      name: PlaybackCommands.tracks,
      roles: CommandRoles.members,
      mutates: false,
      run: (c, _) {
        if (!host.active) return nothing;
        final t = host.tracks;
        return CommandResult.ok({
          'audio': [for (final a in t.audio) a.toWire()],
          'subs': [for (final s in t.subtitles) s.toWire()],
        });
      },
    ),
    AppCommand(
      name: PlaybackCommands.audio,
      roles: CommandRoles.members,
      args: const {'id': CommandArg(ArgType.string, required: true, max: 64)},
      run: (c, a) {
        if (!host.active) return nothing;
        return host.selectAudio(wireString(a['id']))
            ? const CommandResult.ok()
            : const CommandResult.error(CompanionCode.notFound);
      },
    ),
    AppCommand(
      name: PlaybackCommands.subtitle,
      roles: CommandRoles.members,
      args: const {'id': CommandArg(ArgType.string, required: true, max: 64)},
      run: (c, a) {
        if (!host.active) return nothing;
        return host.selectSubtitle(wireString(a['id']))
            ? const CommandResult.ok()
            : const CommandResult.error(CompanionCode.notFound);
      },
    ),
    AppCommand(
      name: PlaybackCommands.speed,
      roles: CommandRoles.members,
      args: const {'x': CommandArg(ArgType.integer, required: true)},
      run: (c, a) {
        if (!host.active) return nothing;
        if (host.isLive) return const CommandResult.error(CompanionCode.live);
        final x = wireInt(a['x']);
        if (!PlaybackCommands.speeds.contains(x)) {
          return const CommandResult.error(CommandError.bad);
        }
        host.setRate(x / 100);
        return const CommandResult.ok();
      },
    ),
  ];
}
