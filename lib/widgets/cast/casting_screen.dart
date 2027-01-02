// Mando a pantalla completa de lo que se reproduce en la TV: progreso, transporte,
// volumen, pistas, cola y salida. Se abre desde el minicontrol y al terminar de
// enviar algo.
import 'package:rensi_iptv/design/design.dart';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../l10n/localization_extension.dart';
import '../../redesign/rensi_widgets.dart';
import '../../services/app_navigator.dart';
import '../../services/cast/cast_protocol_v2.dart';
import '../../services/cinema/engine_features.dart';
import '../../utils/app_themes.dart';
import 'cast_flow.dart';
import 'cast_format.dart';
import 'cast_handback.dart';
import 'cast_queue_sheet.dart';
import 'cast_remote_screen.dart';

class CastingScreen extends StatefulWidget {
  const CastingScreen({super.key, this.closeWhenDone = false});

  /// Cerrar la ruta cuando deja de haber envío (hoja modal).
  final bool closeWhenDone;

  @override
  State<CastingScreen> createState() => _CastingScreenState();
}

class _CastingScreenState extends State<CastingScreen> {
  bool _closing = false;

  void _close() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      final nav = Navigator.of(context);
      // Las hojas de pistas o de cola que hubiera encima se van con él.
      nav.popUntil((r) => identical(r, route) || r.isFirst);
      if (route?.isCurrent ?? false) nav.pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CastSenderController>();
    if (widget.closeWhenDone && !c.hasSession) _close();
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        child: Column(
          children: [
            _topBar(context, c),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxWidth: 560, minHeight: box.maxHeight),
                      child: _body(context, c, box.maxHeight),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context, CastSenderController c) {
    final r = rensi(context);
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Navigator.canPop(context)
                ? IconButton(
                    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                    icon: const Icon(RensiIcons.chevronDown),
                    onPressed: () => Navigator.of(context).maybePop(),
                  )
                : null,
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(RensiIcons.castOn, color: r.accent, size: 18),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(c.device?.name ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface,
                          fontSize: AppThemes.bodySize,
                          fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
          SizedBox(width: 56, child: _menu(context, c)),
        ],
      ),
    );
  }

  Widget _menu(BuildContext context, CastSenderController c) {
    final loc = context.loc;
    final offline = c.isReconnecting || c.connectionLost;
    return PopupMenuButton<VoidCallback>(
      tooltip: loc.cst_more,
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: () => changeCastTv(
              appNavigatorKey.currentContext ?? context, c),
          child: Text(loc.cst_change_tv),
        ),
        if (!offline && c.can(CastCap.rate) && !c.isLive)
          PopupMenuItem(
              value: () => _openTuning(context, c), child: Text(loc.cst_speed)),
        if (!offline && c.can(CastCap.subExt) && !c.isLive)
          PopupMenuItem(
              value: () => _pickSubtitle(context, c),
              child: Text(loc.cst_load_subtitle)),
        if (!offline && c.can(CastCap.remote))
          PopupMenuItem(
              value: () => openCastRemote(context, c),
              child: Text(loc.cst_remote_mode)),
        if (!offline && c.can(CastCap.config))
          PopupMenuItem(
              value: () => confirmSendConfiguration(context, c),
              child: Text(loc.cst_send_config)),
      ],
    );
  }

  Widget _body(BuildContext context, CastSenderController c, double height) {
    final loc = context.loc;
    final r = rensi(context);
    final media = c.media;
    final offline = c.isReconnecting || c.connectionLost;
    final artHeight = (height * 0.32).clamp(96.0, 280.0);
    final overline = [
      if ((media?.seriesTitle ?? '').isNotEmpty) media!.seriesTitle,
      castEpisodeCode(loc, media),
    ].where((s) => s.isNotEmpty).join(' · ');
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        CastArtwork(
          media: media,
          height: artHeight,
          width: c.isLive ? artHeight * 1.4 : artHeight * 2 / 3,
          radius: 14,
        ),
        const SizedBox(height: 16),
        // El título de la ficha ya lleva serie y número.
        if (overline.isNotEmpty &&
            !(media!.seriesTitle.isNotEmpty &&
                media.title.startsWith(media.seriesTitle)))
          Text(overline,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: r.accent, fontSize: AppThemes.labelSize)),
        if ((media?.title ?? '').isNotEmpty)
          Text(media!.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: AppThemes.h3Size,
                  fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        _status(context, c),
        const SizedBox(height: 8),
        if (!c.isLive) _scrubRow(context, c, enabled: !offline),
        _transport(context, c, enabled: !offline),
        const SizedBox(height: 8),
        _volumeRow(context, c, enabled: !offline),
        const SizedBox(height: 8),
        _chips(context, c),
        _nextUp(context, c),
        const SizedBox(height: 8),
        if (!c.isLive && c.can(CastCap.queue))
          OutlinedButton.icon(
            onPressed: () => continueCastHere(context, c),
            icon: const Icon(Icons.phone_android),
            label: Text(loc.cst_continue_here),
          ),
        TextButton.icon(
          onPressed: c.stopCasting,
          icon: Icon(Icons.stop_circle_outlined, color: r.text2),
          label: Text(loc.cst_stop,
              style: TextStyle(
                  color: r.text2, fontSize: AppThemes.bodySmallSize)),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  /// Error de la TV, conexión perdida, carga o la pista de que esto es el mando.
  Widget _status(BuildContext context, CastSenderController c) {
    final loc = context.loc;
    final device = c.device?.name ?? '';
    final error = c.tvError;
    if (c.connectionLost && !c.isReconnecting) {
      return _Notice(
        // «Sigue reproduciendo» solo si era así cuando se perdió: con la TV
        // en pausa se dice lo que se sabe.
        title: c.isTvPlaying ? loc.cst_lost(device) : loc.cst_lost_body,
        body: c.isTvPlaying ? loc.cst_lost_body : loc.cst_still_body,
        actions: [
          FilledButton(
              onPressed: c.retryConnection, child: Text(loc.cast_retry)),
          TextButton(onPressed: c.disconnect, child: Text(loc.cst_disconnect)),
        ],
      );
    }
    final pinUntil = c.tvPinUntil;
    if (pinUntil != null) {
      return _PinOnTv(
          until: pinUntil, device: device, onCancel: c.stopCasting);
    }
    if (c.isAsking) {
      return _Notice(
        title: loc.cst_still_title,
        body: loc.cst_still_body,
        actions: [
          FilledButton(
              onPressed: () => c.answerStillThere(true),
              child: Text(loc.cst_still_yes)),
          TextButton(
              onPressed: () => c.answerStillThere(false),
              child: Text(loc.cst_stop)),
        ],
      );
    }
    if (error != null) {
      return _Notice(
        title: loc.cst_error_title(device),
        body: castErrorText(loc, error),
        actions: [
          FilledButton(onPressed: c.retryPlayback, child: Text(loc.cast_retry)),
          if (c.otherVersion != null)
            TextButton(
                onPressed: c.tryOtherVersion,
                child: Text(loc.cst_other_version)),
          TextButton(
              onPressed: () => continueCastHere(context, c),
              child: Text(loc.cst_play_here)),
        ],
      );
    }
    final text = c.isReconnecting
        ? loc.cst_reconnecting
        : c.isBuffering
            ? loc.cst_buffering
            : c.isSendingLocalFile
                ? loc.cst_keep_awake
                : loc.cast_remote_hint;
    return Text(text,
        textAlign: TextAlign.center,
        style: TextStyle(
            color: rensi(context).text3, fontSize: AppThemes.labelSize));
  }

  Widget _transport(BuildContext context, CastSenderController c,
      {required bool enabled}) {
    final loc = context.loc;
    final prev = c.canZap
        ? c.channelDown
        : c.canCastPrevious
            ? c.castPrevious
            : null;
    final next = c.canZap
        ? c.channelUp
        : c.canCastNextEpisode
            ? c.castNextEpisode
            : null;
    final seek = c.canScrub && enabled;
    // El transporte es un control físico: no se invierte en idiomas RTL.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _roundBtn(context, RensiIcons.previous, loc.cst_previous,
              enabled ? prev : null),
          if (!c.isLive)
            _roundBtn(context, RensiIcons.back10, loc.cst_back_10,
                seek ? () => c.seekBy(-10) : null),
          _roundBtn(
              context,
              c.isTvPlaying ? RensiIcons.pause : RensiIcons.play,
              c.isTvPlaying ? loc.pause : loc.play,
              enabled ? c.playPause : null,
              big: true),
          if (!c.isLive)
            _roundBtn(context, RensiIcons.forward10, loc.cst_forward_10,
                seek ? () => c.seekBy(10) : null),
          _roundBtn(context, RensiIcons.next, loc.cst_next,
              enabled ? next : null),
        ],
      ),
    );
  }

  Widget _roundBtn(BuildContext context, IconData icon, String label,
      VoidCallback? onTap,
      {bool big = false}) {
    final r = rensi(context);
    final on = onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: label,
      child: Material(
        color: big ? (on ? r.accent : r.surface3) : Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox.square(
            dimension: big ? 72 : 48,
            child: Icon(icon,
                color: !on
                    ? r.text3.withValues(alpha: 0.5)
                    : big
                        ? r.onAccent
                        : Theme.of(context).colorScheme.onSurface,
                size: big ? 38 : 30),
          ),
        ),
      ),
    );
  }

  SliderThemeData _sliderTheme(BuildContext context) {
    final r = rensi(context);
    return SliderTheme.of(context).copyWith(
      activeTrackColor: r.accent,
      secondaryActiveTrackColor: r.text3,
      thumbColor: r.accent,
      inactiveTrackColor: r.surface3,
      overlayColor: r.accent.withValues(alpha: 0.2),
      showValueIndicator: ShowValueIndicator.onlyForContinuous,
    );
  }

  /// Progreso arrastrable. Hasta conocer la duración queda deshabilitado: sin
  /// ella no hay a dónde saltar.
  Widget _scrubRow(BuildContext context, CastSenderController c,
      {required bool enabled}) {
    final dur = c.castDurationMs;
    final pos = c.castPositionMs;
    final on = enabled && c.canScrub;
    Duration at(double v) => Duration(milliseconds: (v * dur).round());
    double part(int ms) => dur > 0 ? (ms / dur).clamp(0.0, 1.0) : 0;
    return Column(
      children: [
        SliderTheme(
          data: _sliderTheme(context),
          child: Slider(
            value: part(pos),
            secondaryTrackValue: c.bufferedMs > pos ? part(c.bufferedMs) : null,
            label: castClock(pos),
            semanticFormatterCallback: (v) =>
                castClock(at(v).inMilliseconds),
            onChanged: on ? (v) => c.updateSeekDrag(at(v)) : null,
            onChangeStart: on ? (_) => c.beginSeekDrag() : null,
            onChangeEnd: on ? (v) => c.endSeekDrag(at(v)) : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(castClock(pos), style: castLabelStyle(context)),
              Text(dur > 0 ? castClock(dur) : '--:--',
                  style: castLabelStyle(context)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _volumeRow(BuildContext context, CastSenderController c,
      {required bool enabled}) {
    final v = c.volume;
    return Row(
      children: [
        Icon(
            v <= 0
                ? RensiIcons.mute
                : v < 50
                    ? Icons.volume_down
                    : RensiIcons.volume,
            color: rensi(context).text2,
            size: 22),
        Expanded(
          child: SliderTheme(
            data: _sliderTheme(context),
            child: Slider(
              value: (v / 100).clamp(0.0, 1.0),
              semanticFormatterCallback: (x) =>
                  '${context.loc.cst_volume} ${(x * 100).round()}%',
              onChanged: enabled ? (x) => c.setVolume(x * 100) : null,
              // Mientras dura el gesto se ignora el eco de la TV, que haría
              // saltar el mando bajo el dedo.
              onChangeStart: (_) => c.beginVolumeDrag(),
              onChangeEnd: (x) => c.endVolumeDrag(x * 100),
            ),
          ),
        ),
        SizedBox(
          width: 44,
          child: Text('${v.round()}%',
              textAlign: TextAlign.end, style: castLabelStyle(context)),
        ),
      ],
    );
  }

  Widget _chips(BuildContext context, CastSenderController c) {
    final loc = context.loc;
    final offline = c.isReconnecting || c.connectionLost;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionChip(
          avatar: const Icon(RensiIcons.audio, size: 18),
          label: Text(loc.cast_audio),
          onPressed: offline ? null : () => _openTracks(context, c, audio: true),
        ),
        ActionChip(
          avatar: const Icon(RensiIcons.subtitles, size: 18),
          label: Text(loc.cast_subtitles),
          onPressed:
              offline ? null : () => _openTracks(context, c, audio: false),
        ),
        if (c.hasQueue)
          ActionChip(
            avatar: const Icon(RensiIcons.episodes, size: 18),
            label: Text(
                loc.cst_queue_position(c.queueIndex + 1, c.queue.length)),
            tooltip: loc.cst_queue,
            onPressed: () => openCastQueue(context, c),
          ),
      ],
    );
  }

  /// En los últimos segundos, qué viene después.
  Widget _nextUp(BuildContext context, CastSenderController c) {
    final left = c.castDurationMs - c.castPositionMs;
    final next = c.queueIndex + 1;
    if (c.isLive ||
        !c.isV2 ||
        !c.autoNext ||
        c.castDurationMs <= 0 ||
        left > 45000 ||
        next >= c.queue.length) {
      return const SizedBox.shrink();
    }
    final loc = context.loc;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: ListTile(
        leading: CastArtwork(media: c.queue[next], width: 56, height: 36),
        title: Text(castTitleLine(loc, c.queue[next]),
            maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(loc.cst_next_up),
        trailing: TextButton(
            onPressed: () => c.playAt(next), child: Text(loc.cst_play_now)),
      ),
    );
  }

  void _openTracks(BuildContext context, CastSenderController c,
      {required bool audio}) {
    c.requestTracks(); // pide a la TV sus pistas actuales
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: rensi(context).surface2,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ChangeNotifierProvider<CastSenderController>.value(
        value: c,
        child: TrackSheetBody(audio: audio),
      ),
    );
  }

  void _openTuning(BuildContext context, CastSenderController c) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: rensi(context).surface2,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ChangeNotifierProvider<CastSenderController>.value(
          value: c, child: const _TuningSheet()),
    );
  }

  Future<void> _pickSubtitle(
      BuildContext context, CastSenderController c) async {
    final failed = context.loc.cst_load_subtitle_failed;
    final messenger = ScaffoldMessenger.maybeOf(context);
    // `any`: Android no conoce el tipo de .srt o .ass y con un filtro los
    // enseñaría deshabilitados.
    final picked = await FilePicker.platform.pickFiles();
    final path = picked?.files.single.path;
    if (path == null) return;
    if (!await c.loadSubtitleFile(path)) {
      messenger?.showSnackBar(SnackBar(content: Text(failed)));
    }
  }
}

/// La TV pide su PIN para lo enviado: dónde escribirlo y cuánto queda.
class _PinOnTv extends StatefulWidget {
  const _PinOnTv(
      {required this.until, required this.device, required this.onCancel});
  final DateTime until;
  final String device;
  final VoidCallback onCancel;

  @override
  State<_PinOnTv> createState() => _PinOnTvState();
}

class _PinOnTvState extends State<_PinOnTv> {
  late final Timer _tick =
      Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _tick; // arranca la cuenta atrás
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final left = widget.until.difference(DateTime.now()).inSeconds;
    return _Notice(
      title: loc.pta_pin_on_tv_title(widget.device),
      body: loc.pta_pin_on_tv_body(left < 0 ? 0 : left),
      actions: [
        TextButton(onPressed: widget.onCancel, child: Text(loc.cst_stop)),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(
      {required this.title, required this.body, required this.actions});
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Column(
          children: [
            Text(title,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: AppThemes.bodySize,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(body,
                textAlign: TextAlign.center, style: castLabelStyle(context)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, alignment: WrapAlignment.center, children: actions),
          ],
        ),
      );
}

/// Velocidad y retardos.
class _TuningSheet extends StatelessWidget {
  const _TuningSheet();

  static const _rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  static const _delayStep = 100;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = context.watch<CastSenderController>();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(loc.cst_speed, style: castLabelStyle(context)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final x in _rates)
                  ChoiceChip(
                    label: Text('$x×'),
                    selected: (c.rate - x).abs() < 0.01,
                    onSelected: (_) => c.setRate(x),
                  ),
              ],
            ),
            if (c.can(CastCap.subDelay))
              _delay(context, loc.cst_sub_delay, c.subtitleDelayMs,
                  c.setSubtitleDelay),
            if (c.can(CastCap.audioDelay))
              _delay(context, loc.cst_audio_delay, c.audioDelayMs,
                  c.setAudioDelay),
          ],
        ),
      ),
    );
  }

  Widget _delay(BuildContext context, String label, int ms,
          ValueChanged<int> onChanged) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            IconButton(
                tooltip: context.loc.cst_earlier,
                icon: const Icon(Icons.remove),
                onPressed: () => onChanged(ms - _delayStep)),
            SizedBox(
                width: 72,
                child: Text('$ms ms', textAlign: TextAlign.center)),
            IconButton(
                tooltip: context.loc.cst_later,
                icon: const Icon(RensiIcons.add),
                onPressed: () => onChanged(ms + _delayStep)),
          ],
        ),
      );
}

/// Cuerpo del selector de pistas (audio/subtítulos). FIX-3: si la TV no responde
/// a `getTracks` (socket muerto en reconexión, o contenido sin pistas), el
/// spinner NO gira para siempre — tras un timeout muestra un estado vacío honesto
/// ("sin pistas") en vez de una rueda eterna.
class TrackSheetBody extends StatefulWidget {
  const TrackSheetBody({super.key, required this.audio});
  final bool audio;

  @override
  State<TrackSheetBody> createState() => TrackSheetBodyState();
}

class TrackSheetBodyState extends State<TrackSheetBody> {
  Timer? _timeout;
  bool _timedOut = false;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _timedOut = true);
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final audio = widget.audio;
    final r = rensi(context);
    return Consumer<CastSenderController>(
      builder: (context, c, _) {
        final tracks = audio ? c.audioTracks : c.subtitleTracks;
        // Pistas llegaron → cancelar el timeout (por si un rebuild posterior).
        if (tracks.isNotEmpty && !_timedOut) _timeout?.cancel();
        return SafeArea(
          child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                    audio ? context.loc.cast_audio : context.loc.cast_subtitles,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: AppThemes.bodySize,
                        fontWeight: FontWeight.bold)),
              ),
              if (!audio)
                ListTile(
                  leading: Icon(Icons.subtitles_off, color: r.text2),
                  title: Text(context.loc.cast_subtitles_off,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface)),
                  onTap: () {
                    c.selectSubtitle('');
                    Navigator.pop(context);
                  },
                ),
              if (tracks.isEmpty && !_timedOut)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: CircularProgressIndicator(color: r.accent),
                ),
              if (tracks.isEmpty && _timedOut)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 24, vertical: 20),
                  child: Text(context.loc.no_tracks_available,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: r.text3)),
                ),
              for (final t in tracks)
                ListTile(
                  // La TV lleva el mismo motor: lo que aquí no se lee, allí tampoco.
                  enabled: audio ||
                      EngineFeatures.current.canShowSubtitle(t.codec),
                  leading: Icon(
                      t.selected ? RensiIcons.check : Icons.circle_outlined,
                      color: t.selected ? r.accent : r.text3),
                  title: Text(t.label,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface)),
                  subtitle: castTrackDetail(context.loc, t).isEmpty
                      ? null
                      : Text(
                          !audio &&
                                  !EngineFeatures.current
                                      .canShowSubtitle(t.codec)
                              ? '${castTrackDetail(context.loc, t)} · '
                                  '${context.loc.son_subs_unsupported}'
                              : castTrackDetail(context.loc, t),
                          style: castLabelStyle(context)),
                  onTap: () {
                    audio ? c.selectAudio(t.id) : c.selectSubtitle(t.id);
                    Navigator.pop(context);
                  },
                ),
              const SizedBox(height: 12),
            ],
          )),
        );
      },
    );
  }
}
