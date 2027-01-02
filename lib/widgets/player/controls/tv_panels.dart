// Contenido de los selectores laterales: qué filas tiene cada uno, cuál está
// activa y qué orden da al pulsar OK. Sin pintar nada (eso es `tv_side_panel`).
import 'package:rensi_iptv/alma/alma.dart';

import 'player_controls_delegate.dart';
import 'player_links.dart';
import 'track_labels.dart';
import 'tv_player_controller.dart';

enum TvPanelKind {
  audio,
  subtitles,
  speed,
  fit,
  episodes,
  channels,
  more,
  video,
  sleep,
  info,
  episodeSettings,
  nextCard,
  skipIntro,
  menuDuration,
  keypad,
  goTo,
  onlineSubs,
}

enum TvRowKind {
  /// Opción excluyente: marca la activa; elegir aplica sin cerrar.
  radio,

  /// Hace algo o abre otro nivel; `detail` es el valor actual.
  action,

  /// Interruptor.
  toggle,

  /// Valor que se cambia con IZQUIERDA/DERECHA; OK vuelve al de fábrica.
  stepper,

  /// Rótulo de grupo, sin foco.
  header,

  /// Fila de la lista de canales o episodios.
  entry,

  /// Tecla del teclado numérico.
  keypad,
}

class TvPanelRow {
  const TvPanelRow({
    required this.id,
    required this.label,
    this.kind = TvRowKind.action,
    this.detail = '',
    this.selected = false,
    this.onOk,
    this.onAdjust,
    this.queueIndex,
    this.imageUrl = '',
    this.favorite = false,
    this.opensPanel = false,
    this.enabled = true,
  });

  final String id;
  final String label;
  final TvRowKind kind;
  final String detail;
  final bool selected;
  final void Function()? onOk;
  final void Function(int direction)? onAdjust;

  /// Posición en la cola de reproducción (canales y episodios).
  final int? queueIndex;
  final String imageUrl;
  final bool favorite;
  final bool opensPanel;

  /// Apagada: recibe el foco para que se pueda leer por qué, y OK lo explica.
  final bool enabled;

  bool get focusable => kind != TvRowKind.header;
}

class TvPanelData {
  TvPanelData({
    required this.kind,
    required this.title,
    required this.rows,
    this.left,
    this.right,
    this.columns = 1,
    this.startsAtLeft = false,
    this.emptyText = '',
    this.hint = '',
    int? focus,
  }) : initialIndex = focus ?? _initial(rows);

  final TvPanelKind kind;
  final String title;
  final List<TvPanelRow> rows;

  /// Selectores vecinos (Audio ⟷ Subtítulos).
  final TvPanelKind? left;
  final TvPanelKind? right;
  final int columns;

  /// Sale por la izquierda (lista de canales).
  final bool startsAtLeft;
  final String emptyText;

  /// Ayuda de teclas al pie.
  final String hint;

  /// El foco entra en la opción activa; si no hay, en la primera.
  final int initialIndex;

  static int _initial(List<TvPanelRow> rows) {
    final sel = rows.indexWhere((r) => r.selected && r.focusable);
    return sel >= 0 ? sel : rows.indexWhere((r) => r.focusable);
  }

  /// Siguiente fila con foco desde [from]. Las listas de hasta 12 opciones dan
  /// la vuelta; las largas, no.
  int move(int from, int delta, {required bool wrap}) {
    // Paso a paso, sin recorrer la lista entera: puede tener miles de canales.
    final dir = delta.sign;
    var at = from;
    for (var left = delta.abs(); left > 0; left--) {
      final next = _nextFocusable(at + dir, dir);
      if (next < 0) break;
      at = next;
    }
    if (at != from || !wrap || rows.length > 30) return at;
    final count = rows.where((r) => r.focusable).length;
    if (count > 12) return at;
    final other = _nextFocusable(dir > 0 ? 0 : rows.length - 1, dir);
    return other < 0 ? at : other;
  }

  int _nextFocusable(int from, int dir) {
    for (var i = from; i >= 0 && i < rows.length; i += dir) {
      if (rows[i].focusable) return i;
    }
    return -1;
  }
}

const List<double> kPlayerSpeeds = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];
const List<int> kSleepMinutes = [15, 30, 45, 60, 90, 120];
const List<int> kSkipIntroSeconds = [30, 45, 60, 85, 90, 120];
const Duration kDelayStep = Duration(milliseconds: 50);
const Duration kDelayMax = Duration(seconds: 5);
const double kDefaultSubtitleSize = 32;
const int kSubtitlePositionStep = 5;
const int kSubtitlePositionMax = 40;

String _levelName(int level, String none, String medium, String high) =>
    switch (level) { 0 => none, 1 => medium, _ => high };

/// Tamaños de subtítulo: el valor es el de `UserPreferences` (px a 1080p).
const List<double> kSubtitleSizes = [24, 28, 32, 38, 44, 52, 60];

Duration _stepDelay(Duration d, int dir) {
  final next = d + kDelayStep * dir;
  if (next > kDelayMax) return kDelayMax;
  if (next < -kDelayMax) return -kDelayMax;
  return next;
}

double _stepSize(double size, int dir) {
  // El más cercano al valor guardado, que pudo fijarse en Ajustes con otro paso.
  var i = 0;
  for (var j = 1; j < kSubtitleSizes.length; j++) {
    if ((kSubtitleSizes[j] - size).abs() < (kSubtitleSizes[i] - size).abs()) i = j;
  }
  return kSubtitleSizes[(i + dir).clamp(0, kSubtitleSizes.length - 1)];
}

TvPanelData buildTvPanel(TvPanelKind kind, TvPlayerController c) {
  final s = c.snap;
  final loc = c.loc;
  final d = c.delegate;
  final set = c.settings;
  // Relojes: null con los detalles apagados, en directo o sin duración.
  final alma = c.clock;
  final left = d.progress.value.duration - c.displayPosition;
  switch (kind) {
    case TvPanelKind.audio:
      final tracks = realTracks(s.audioTracks);
      final auto = s.audioTrackId == PlayerTrack.autoId;
      final resolved = resolvedAudio(s);
      return TvPanelData(
        kind: kind,
        title: loc.audio_track,
        right: TvPanelKind.subtitles,
        emptyText: loc.no_tracks_available,
        rows: [
          if (tracks.isNotEmpty) ...[
            TvPanelRow(
              id: 'audio_auto',
              kind: TvRowKind.radio,
              label: loc.rep_auto,
              // Con otra pista elegida no se sabe cuál pondría «Automático».
              detail: resolved == null || !auto
                  ? ''
                  : trackLabel(resolved, loc, ordinal: tracks.indexOf(resolved) + 1),
              selected: auto,
              onOk: () => d.selectAudio(PlayerTrack.autoId),
            ),
            for (var i = 0; i < tracks.length; i++)
              TvPanelRow(
                id: 'audio_${tracks[i].id}',
                kind: TvRowKind.radio,
                label: trackLabel(tracks[i], loc, ordinal: i + 1),
                detail: trackDetail(tracks[i], loc),
                selected: tracks[i].id == s.audioTrackId,
                onOk: () => d.selectAudio(tracks[i].id),
              ),
            TvPanelRow(
              id: 'audio_off',
              kind: TvRowKind.radio,
              label: loc.rep_off,
              selected: s.audioTrackId == PlayerTrack.offId,
              onOk: () => d.selectAudio(PlayerTrack.offId),
            ),
          ],
          TvPanelRow(
            id: 'audio_delay',
            kind: TvRowKind.stepper,
            label: loc.rep_audio_delay,
            detail: delayLabel(s.audioDelay),
            onAdjust: (dir) => d.setAudioDelay(_stepDelay(s.audioDelay, dir)),
            onOk: () => d.setAudioDelay(Duration.zero),
          ),
          if (s.nightMode case final night?)
            TvPanelRow(
              id: 'audio_night',
              kind: TvRowKind.toggle,
              label: loc.cin_night,
              detail: loc.cin_night_short,
              selected: night,
              onOk: () => d.setNightMode(!night),
            ),
          if (s.dialogueBoost case final level?)
            TvPanelRow(
              id: 'audio_dialogue',
              kind: TvRowKind.stepper,
              label: loc.cin_dialogue,
              detail: _levelName(level, loc.rep_off, loc.cin_medium, loc.cin_high),
              onAdjust: (dir) => d.setDialogueBoost((level + dir).clamp(0, 2)),
              onOk: () => d.setDialogueBoost(0),
            ),
        ],
      );

    case TvPanelKind.subtitles:
      final tracks = realTracks(s.subtitleTracks);
      final off = s.subtitleTrackId == PlayerTrack.offId;
      final external = !off &&
          s.subtitleTrackId != PlayerTrack.autoId &&
          activeTrack(tracks, s.subtitleTrackId) == null;
      return TvPanelData(
        kind: kind,
        title: loc.rep_subtitles,
        left: TvPanelKind.audio,
        rows: [
          TvPanelRow(
            id: 'subs_off',
            kind: TvRowKind.radio,
            label: loc.rep_subs_off,
            selected: off,
            onOk: () => d.selectSubtitle(PlayerTrack.offId),
          ),
          for (var i = 0; i < tracks.length; i++)
            TvPanelRow(
              id: 'subs_${tracks[i].id}',
              kind: TvRowKind.radio,
              label: trackLabel(tracks[i], loc, ordinal: i + 1),
              detail: d.canShowSubtitle(tracks[i])
                  ? trackDetail(tracks[i], loc)
                  : '${loc.son_subs_unsupported} · ${trackDetail(tracks[i], loc)}',
              enabled: d.canShowSubtitle(tracks[i]),
              selected: tracks[i].id == s.subtitleTrackId,
              onOk: () => d.canShowSubtitle(tracks[i])
                  ? d.selectSubtitle(tracks[i].id)
                  : c.showToast(c.onlyUnreadableSubtitles
                      ? loc.son_subs_only_unsupported
                      : loc.cin_subs_unsupported),
            ),
          if (external)
            TvPanelRow(
              id: 'subs_external',
              kind: TvRowKind.radio,
              label: loc.rep_external,
              selected: true,
              onOk: () {},
            ),
          TvPanelRow(id: 'h_load', kind: TvRowKind.header, label: loc.rep_subs_load),
          if (d.onlineSubtitles != null)
            TvPanelRow(
              id: 'subs_online',
              label: loc.rep_subs_online,
              opensPanel: true,
              onOk: c.openOnlineSubtitles,
            ),
          TvPanelRow(
            id: 'subs_file',
            label: loc.rep_subs_file,
            onOk: () => c.onRequestSubtitleFile?.call(),
          ),
          TvPanelRow(
            id: 'subs_url',
            label: loc.rep_subs_url,
            onOk: () => c.onRequestSubtitleUrl?.call(),
          ),
          TvPanelRow(id: 'h_adjust', kind: TvRowKind.header, label: loc.rep_adjust),
          TvPanelRow(
            id: 'subs_position',
            kind: TvRowKind.stepper,
            label: loc.cin_subs_position,
            detail: '${s.subtitlePosition} %',
            onAdjust: (dir) => d.setSubtitlePosition(
                (s.subtitlePosition + dir * kSubtitlePositionStep)
                    .clamp(0, kSubtitlePositionMax)),
            onOk: () => d.setSubtitlePosition(0),
          ),
          TvPanelRow(
            id: 'subs_outline',
            kind: TvRowKind.stepper,
            label: loc.cin_subs_outline,
            detail: _levelName(s.subtitleOutline, loc.cin_outline_none,
                loc.cin_outline_thin, loc.cin_outline_thick),
            onAdjust: (dir) =>
                d.setSubtitleOutline((s.subtitleOutline + dir).clamp(0, 2)),
            onOk: () => d.setSubtitleOutline(0),
          ),
          TvPanelRow(
            id: 'subs_size',
            kind: TvRowKind.stepper,
            label: loc.rep_subs_size,
            detail: '${(s.subtitleSize / kDefaultSubtitleSize * 100).round()} %',
            onAdjust: (dir) => d.setSubtitleSize(_stepSize(s.subtitleSize, dir)),
            onOk: () => d.setSubtitleSize(kDefaultSubtitleSize),
          ),
          TvPanelRow(
            id: 'subs_delay',
            kind: TvRowKind.stepper,
            label: loc.rep_subs_delay,
            detail: delayLabel(s.subtitleDelay),
            onAdjust: (dir) => d.setSubtitleDelay(_stepDelay(s.subtitleDelay, dir)),
            onOk: () => d.setSubtitleDelay(Duration.zero),
          ),
        ],
      );

    case TvPanelKind.speed:
      return TvPanelData(kind: kind, title: loc.rep_speed, rows: [
        for (final v in kPlayerSpeeds)
          TvPanelRow(
            id: 'speed_$v',
            kind: TvRowKind.radio,
            label: speedLabel(v, loc),
            detail: alma?.finishAt(left, speed: v) ?? '',
            selected: (s.speed - v).abs() < 0.001,
            onOk: () => d.setSpeed(v),
          ),
      ]);

    case TvPanelKind.fit:
      return TvPanelData(kind: kind, title: loc.rep_screen, rows: [
        for (final f in PlayerFit.values)
          TvPanelRow(
            id: 'fit_${f.name}',
            kind: TvRowKind.radio,
            label: fitLabel(f, loc),
            detail: switch (f) {
              PlayerFit.contain => loc.rep_fit_contain_help,
              PlayerFit.cover => loc.rep_fit_cover_help,
              PlayerFit.fill => loc.rep_fit_fill_help,
            },
            selected: s.fit == f,
            onOk: () => d.setFit(f),
          ),
      ]);

    case TvPanelKind.episodes:
    case TvPanelKind.channels:
      return _queuePanel(kind, c);

    case TvPanelKind.more:
      final sleep = s.sleepRemaining;
      return TvPanelData(kind: kind, title: loc.rep_more, rows: [
        TvPanelRow(
          id: 'more_info',
          label: loc.rep_info,
          detail: resolutionBadge(s.videoWidth, s.videoHeight) ?? '',
          opensPanel: true,
          onOk: () => c.openPanel(TvPanelKind.info),
        ),
        if (d.canTryVideoMode)
          TvPanelRow(
            id: 'more_video_mode',
            label: loc.rep_video_bad,
            detail: loc.rep_video_bad_help,
            onOk: c.tryVideoMode,
          ),
        if (d.canGoTo)
          TvPanelRow(
            id: 'more_goto',
            label: loc.rep_go_to,
            opensPanel: true,
            onOk: () => c.openPanel(TvPanelKind.goTo),
          ),
        TvPanelRow(
          id: 'more_sleep',
          label: loc.rep_sleep,
          detail: sleep != null
              ? formatClock(sleep)
              : c.sleepAtEnd
                  ? loc.rep_sleep_end
                  : loc.rep_off,
          opensPanel: true,
          onOk: () => c.openPanel(TvPanelKind.sleep),
        ),
        if (!s.isLive && s.canFavorite)
          TvPanelRow(
            id: 'more_favorite',
            kind: TvRowKind.toggle,
            label: loc.rep_my_list,
            selected: s.isFavorite,
            onOk: d.toggleFavorite,
          ),
        if (s.isEpisode)
          TvPanelRow(
            id: 'more_episodes',
            label: loc.rep_episode_settings,
            opensPanel: true,
            onOk: () => c.openPanel(TvPanelKind.episodeSettings),
          ),
        if (s.isLive && s.queueLength > 1) ...[
          TvPanelRow(
            id: 'more_keypad',
            label: loc.rep_go_to_channel,
            opensPanel: true,
            onOk: () => c.openPanel(TvPanelKind.keypad),
          ),
          TvPanelRow(
            id: 'more_zap',
            kind: TvRowKind.toggle,
            label: loc.rep_zap_invert,
            selected: set.zapInvert,
            onOk: () => d.updateSettings(set.copyWith(zapInvert: !set.zapInvert)),
          ),
        ],
        if (realTracks(s.videoTracks).length > 1)
          TvPanelRow(
            id: 'more_video',
            label: loc.rep_video_track,
            detail: s.videoTrackId == PlayerTrack.autoId
                ? loc.rep_auto
                : videoTrackLabel(
                    activeTrack(s.videoTracks, s.videoTrackId) ??
                        const PlayerTrack(id: PlayerTrack.autoId),
                    loc),
            opensPanel: true,
            onOk: () => c.openPanel(TvPanelKind.video),
          ),
        if (s.canRecord)
          TvPanelRow(
            id: 'more_record',
            kind: TvRowKind.toggle,
            label: loc.rep_record,
            selected: s.recording,
            onOk: d.toggleRecording,
          ),
        if (s.isLive && PlayerLinks.startOver != null)
          TvPanelRow(
            id: 'more_start_over',
            label: loc.epg_from_start,
            onOk: () => PlayerLinks.startOver?.call(),
          ),
        TvPanelRow(
          id: 'more_incognito',
          kind: TvRowKind.toggle,
          label: loc.rep_incognito,
          detail: loc.rep_incognito_help,
          selected: s.incognito,
          onOk: () => d.setIncognito(!s.incognito),
        ),
        TvPanelRow(
          id: 'more_duration',
          label: loc.rep_menu_duration,
          detail: _durationName(set.menuDuration, c),
          opensPanel: true,
          onOk: () => c.openPanel(TvPanelKind.menuDuration),
        ),
        TvPanelRow(
          id: 'more_confirm_exit',
          kind: TvRowKind.toggle,
          label: loc.rep_confirm_exit,
          selected: set.confirmExit,
          onOk: () =>
              d.updateSettings(set.copyWith(confirmExit: !set.confirmExit)),
        ),
        if (s.canOpenExternal)
          TvPanelRow(
            id: 'more_external',
            label: loc.rep_external_player,
            onOk: d.openExternal,
          ),
      ]);

    case TvPanelKind.video:
      return TvPanelData(kind: kind, title: loc.rep_video_track, rows: [
        for (final t in s.videoTracks)
          if (!t.isOff)
            TvPanelRow(
              id: 'video_${t.id}',
              kind: TvRowKind.radio,
              label: videoTrackLabel(t, loc),
              detail: t.codec == null ? '' : codecLabel(t.codec!),
              selected: t.id == s.videoTrackId,
              onOk: () => d.selectVideo(t.id),
            ),
      ]);

    case TvPanelKind.goTo:
      TvPanelRow go(PlayerDestination to, String label) => TvPanelRow(
          id: 'goto_${to.name}', label: label, onOk: () => d.goTo(to));
      return TvPanelData(kind: kind, title: loc.rep_go_to, rows: [
        go(PlayerDestination.live, loc.rep_go_live),
        go(PlayerDestination.movies, loc.rep_go_movies),
        go(PlayerDestination.series, loc.rep_go_series),
        go(PlayerDestination.search, loc.rep_go_search),
      ]);

    case TvPanelKind.onlineSubs:
      final results = c.onlineResults;
      final error = c.onlineError;
      final left = d.onlineSubtitles?.remaining;
      return TvPanelData(
        kind: kind,
        title: loc.rep_subs_online,
        emptyText: results == null
            ? loc.rep_online_searching
            : error != null
                ? c.onlineErrorText(error)
                : loc.rep_online_none,
        hint: left == null ? loc.rep_online_daily : loc.rep_online_left(left),
        rows: [
          for (final r in results ?? const <OnlineSubtitle>[])
            TvPanelRow(
              id: 'online_${r.fileId}',
              label: languageName(r.language) ?? r.language,
              detail: [
                if (c.onlineLoading == r.fileId)
                  loc.rep_online_downloading
                else ...[
                  if (r.saved) loc.rep_online_saved,
                  if (r.hearingImpaired) 'SDH',
                  if (r.aiTranslated) loc.rep_online_ai,
                  if (r.release.isNotEmpty) r.release,
                ],
              ].join(' · '),
              onOk: () => c.pickOnlineSubtitle(r),
            ),
        ],
      );

    case TvPanelKind.sleep:
      return TvPanelData(kind: kind, title: loc.rep_sleep, rows: [
        TvPanelRow(
          id: 'sleep_off',
          kind: TvRowKind.radio,
          label: loc.rep_off,
          selected: s.sleepRemaining == null && !c.sleepAtEnd,
          onOk: () => c.setSleep(null),
        ),
        for (final m in kSleepMinutes)
          TvPanelRow(
            id: 'sleep_$m',
            kind: TvRowKind.radio,
            label: loc.rep_minutes('$m'),
            detail: alma?.sleepAt(Duration(minutes: m)) ?? '',
            onOk: () => c.setSleep(Duration(minutes: m)),
          ),
        if (!s.isLive)
          TvPanelRow(
            id: 'sleep_end',
            kind: TvRowKind.radio,
            label: loc.rep_sleep_end,
            detail: alma?.sleepAtEnd(left, speed: s.speed) ?? '',
            selected: c.sleepAtEnd,
            onOk: c.setSleepAtEnd,
          ),
      ]);

    case TvPanelKind.episodeSettings:
      final intro = set.skipIntroBySeries[s.seriesId] ?? 0;
      return TvPanelData(kind: kind, title: loc.rep_episode_settings, rows: [
        TvPanelRow(
          id: 'ep_autoplay',
          kind: TvRowKind.toggle,
          label: loc.rep_autoplay,
          selected: set.autoplayNext,
          onOk: () =>
              d.updateSettings(set.copyWith(autoplayNext: !set.autoplayNext)),
        ),
        TvPanelRow(
          id: 'ep_card',
          label: loc.rep_next_card,
          detail: _cardName(set.nextCardSeconds, c),
          opensPanel: true,
          onOk: () => c.openPanel(TvPanelKind.nextCard),
        ),
        if (s.seriesId != null)
          TvPanelRow(
            id: 'ep_intro',
            label: loc.rep_skip_intro_series,
            detail: intro == 0 ? loc.rep_off : loc.rep_seconds('$intro'),
            opensPanel: true,
            onOk: () => c.openPanel(TvPanelKind.skipIntro),
          ),
        TvPanelRow(
          id: 'ep_still',
          kind: TvRowKind.toggle,
          label: loc.rep_still_there_setting,
          selected: set.stillThere,
          onOk: () => d.updateSettings(set.copyWith(stillThere: !set.stillThere)),
        ),
      ]);

    case TvPanelKind.nextCard:
      return TvPanelData(kind: kind, title: loc.rep_next_card, rows: [
        for (final v in const [15, 30, 60, 0])
          TvPanelRow(
            id: 'card_$v',
            kind: TvRowKind.radio,
            label: _cardName(v, c),
            selected: set.nextCardSeconds == v,
            onOk: () => d.updateSettings(set.copyWith(nextCardSeconds: v)),
          ),
      ]);

    case TvPanelKind.skipIntro:
      final id = s.seriesId ?? '';
      final current = set.skipIntroBySeries[id] ?? 0;
      return TvPanelData(kind: kind, title: loc.rep_skip_intro_series, rows: [
        for (final v in const [0, ...kSkipIntroSeconds])
          TvPanelRow(
            id: 'intro_$v',
            kind: TvRowKind.radio,
            label: v == 0 ? loc.rep_off : loc.rep_seconds('$v'),
            selected: current == v,
            onOk: () {
              final map = Map<String, int>.of(set.skipIntroBySeries);
              v == 0 ? map.remove(id) : map[id] = v;
              d.updateSettings(set.copyWith(skipIntroBySeries: map));
            },
          ),
      ]);

    case TvPanelKind.menuDuration:
      return TvPanelData(kind: kind, title: loc.rep_menu_duration, rows: [
        for (final v in PlayerMenuDuration.values)
          TvPanelRow(
            id: 'menu_${v.name}',
            kind: TvRowKind.radio,
            label: _durationName(v, c),
            selected: set.menuDuration == v,
            onOk: () => d.updateSettings(set.copyWith(menuDuration: v)),
          ),
      ]);

    case TvPanelKind.info:
      // Las filas las pinta la vista con datos en vivo; aquí no hay foco.
      return TvPanelData(kind: kind, title: loc.rep_info, rows: const []);

    case TvPanelKind.keypad:
      final typed = c.keypad;
      final target = int.tryParse(typed);
      final entry = c.entryForNumber(target);
      TvPanelRow k(String id, String label, void Function() onOk) => TvPanelRow(
          id: 'key_$id', label: label, kind: TvRowKind.keypad, onOk: onOk);
      return TvPanelData(
        kind: kind,
        title: loc.rep_go_to_channel,
        columns: 3,
        hint: entry?.title ?? loc.rep_channel_range('${_lastNumber(d, s)}'),
        focus: 4,
        rows: [
          for (var n = 1; n <= 9; n++) k('$n', '$n', () => c.typeKeypad('$n')),
          k('del', '⌫', c.eraseKeypad),
          k('0', '0', () => c.typeKeypad('0')),
          k('go', loc.rep_go, () {
            if (target != null) c.goToNumber(target);
          }),
        ],
      );
  }
}

/// El número más alto que se puede teclear.
int _lastNumber(PlayerControlsDelegate d, PlayerSnapshot s) {
  var last = 0;
  for (final e in d.queueEntries()) {
    if (e.displayNumber > last) last = e.displayNumber;
  }
  return last == 0 ? s.queueLength : last;
}

String _cardName(int seconds, TvPlayerController c) =>
    seconds == 0 ? c.loc.rep_never : c.loc.rep_seconds_before('$seconds');

String _durationName(PlayerMenuDuration v, TvPlayerController c) => switch (v) {
      PlayerMenuDuration.short => c.loc.rep_duration_short,
      PlayerMenuDuration.normal => c.loc.rep_duration_normal,
      PlayerMenuDuration.long => c.loc.rep_duration_long,
      PlayerMenuDuration.never => c.loc.rep_duration_never,
    };

TvPanelData _queuePanel(TvPanelKind kind, TvPlayerController c) {
  final s = c.snap;
  final loc = c.loc;
  final channels = kind == TvPanelKind.channels;
  final entries = c.delegate.queueEntries();
  final rows = <TvPanelRow>[];
  final previous = s.previousChannelIndex;
  if (channels && previous != null && previous != s.queueIndex) {
    final e = c.delegate.queueEntryAt(previous);
    if (e != null) {
      rows
        ..add(TvPanelRow(
            id: 'h_last', kind: TvRowKind.header, label: loc.rep_last_channel))
        ..add(TvPanelRow(
          id: 'last_channel',
          kind: TvRowKind.entry,
          label: e.title,
          detail: '${e.displayNumber}',
          imageUrl: e.imageUrl,
          favorite: e.isFavorite,
          onOk: () => c.playFromList(previous),
        ))
        ..add(TvPanelRow(
            id: 'h_all', kind: TvRowKind.header, label: loc.rep_channels));
    }
  }
  int? season;
  final seasons = {for (final e in entries) e.season};
  for (final e in entries) {
    if (!channels && seasons.length > 1 && e.season != season) {
      season = e.season;
      rows.add(TvPanelRow(
        id: 'h_season_$season',
        kind: TvRowKind.header,
        label: season == null ? loc.rep_episodes : loc.rep_season_n('$season'),
      ));
    }
    rows.add(TvPanelRow(
      id: 'item_${e.index}',
      kind: TvRowKind.entry,
      label: e.title.isEmpty ? loc.rep_episode_n('${e.episode ?? e.index + 1}') : e.title,
      detail: '${channels ? e.displayNumber : e.episode ?? e.index + 1}',
      selected: e.index == s.queueIndex,
      queueIndex: e.index,
      imageUrl: e.imageUrl,
      favorite: e.isFavorite,
      onOk: () => c.playFromList(e.index),
    ));
  }
  return TvPanelData(
    kind: kind,
    title: channels ? loc.rep_channels : loc.rep_episodes,
    startsAtLeft: channels,
    rows: rows,
  );
}
