// Textos de pistas, tiempos e insignias. Funciones puras compartidas por las
// barras y los selectores.
import 'package:rensi_iptv/l10n/app_localizations.dart';

import 'player_controls_delegate.dart';

/// Nombre de cada idioma en ese idioma: se entiende igual en las diez lenguas
/// de la app y no obliga a traducir una tabla de idiomas.
const Map<String, String> _languages = {
  'spa': 'Español', 'es': 'Español', 'esp': 'Español', 'cas': 'Castellano',
  'lat': 'Español (Latino)', 'ea': 'Español (Latino)', 'es-419': 'Español (Latino)', 'es-es': 'Castellano',
  'eng': 'English', 'en': 'English',
  'por': 'Português', 'pt': 'Português', 'pob': 'Português (BR)', 'pt-br': 'Português (BR)',
  'fra': 'Français', 'fre': 'Français', 'fr': 'Français',
  'ita': 'Italiano', 'it': 'Italiano',
  'deu': 'Deutsch', 'ger': 'Deutsch', 'de': 'Deutsch',
  'rus': 'Русский', 'ru': 'Русский', 'ukr': 'Українська', 'uk': 'Українська',
  'tur': 'Türkçe', 'tr': 'Türkçe',
  'ara': 'العربية', 'ar': 'العربية', 'heb': 'עברית', 'he': 'עברית',
  'hin': 'हिन्दी', 'hi': 'हिन्दी',
  'zho': '中文', 'chi': '中文', 'zh': '中文', 'jpn': '日本語', 'ja': '日本語',
  'kor': '한국어', 'ko': '한국어', 'tha': 'ไทย', 'vie': 'Tiếng Việt',
  'ind': 'Bahasa Indonesia', 'may': 'Bahasa Melayu', 'msa': 'Bahasa Melayu',
  'nld': 'Nederlands', 'dut': 'Nederlands', 'nl': 'Nederlands',
  'pol': 'Polski', 'pl': 'Polski', 'ces': 'Čeština', 'cze': 'Čeština', 'cs': 'Čeština',
  'slk': 'Slovenčina', 'slo': 'Slovenčina', 'hun': 'Magyar', 'hu': 'Magyar',
  'ron': 'Română', 'rum': 'Română', 'ro': 'Română', 'bul': 'Български', 'bg': 'Български',
  'ell': 'Ελληνικά', 'gre': 'Ελληνικά', 'el': 'Ελληνικά',
  'swe': 'Svenska', 'sv': 'Svenska', 'nor': 'Norsk', 'nob': 'Norsk', 'no': 'Norsk',
  'dan': 'Dansk', 'da': 'Dansk', 'fin': 'Suomi', 'fi': 'Suomi',
  'cat': 'Català', 'ca': 'Català', 'glg': 'Galego', 'gl': 'Galego',
  'eus': 'Euskara', 'baq': 'Euskara', 'eu': 'Euskara',
  'hrv': 'Hrvatski', 'srp': 'Српски', 'slv': 'Slovenščina', 'fas': 'فارسی', 'per': 'فارسی',
};

String? languageName(String? code) {
  final c = code?.trim().toLowerCase() ?? '';
  if (c.isEmpty || c == 'und' || c == 'null') return null;
  return _languages[c] ?? _languages[c.split(RegExp('[-_]')).first] ?? code!.trim();
}

String? channelsLabel(int? channels, AppLocalizations loc) => switch (channels) {
      null || <= 0 => null,
      1 => loc.rep_mono,
      2 => loc.rep_stereo,
      6 => '5.1',
      8 => '7.1',
      _ => '$channels ch',
    };

String _codecName(String codec) {
  final c = codec.toLowerCase();
  const known = {
    'h264': 'H.264', 'avc1': 'H.264', 'hevc': 'HEVC', 'h265': 'HEVC',
    'mpeg2video': 'MPEG-2', 'mpeg4': 'MPEG-4', 'av1': 'AV1', 'vp9': 'VP9',
    'aac': 'AAC', 'ac3': 'Dolby Digital', 'eac3': 'Dolby Digital+',
    'truehd': 'Dolby TrueHD', 'dts': 'DTS', 'mp3': 'MP3', 'mp2': 'MP2',
    'opus': 'Opus', 'flac': 'FLAC', 'vorbis': 'Vorbis',
    'subrip': 'SRT', 'srt': 'SRT', 'ass': 'ASS', 'ssa': 'SSA',
    'webvtt': 'WebVTT', 'hdmv_pgs_subtitle': 'PGS', 'dvd_subtitle': 'VobSub',
    'dvb_subtitle': 'DVB', 'mov_text': 'MP4',
  };
  return known[c] ?? codec.toUpperCase();
}

String codecLabel(String codec) => _codecName(codec);

/// Nombre principal de una pista: idioma; si no hay, su título; si no, «Pista n».
String trackLabel(PlayerTrack t, AppLocalizations loc, {int? ordinal}) {
  final lang = languageName(t.language);
  final title = t.title?.trim() ?? '';
  if (lang != null) return isForcedTrack(t) ? '$lang · ${loc.rep_forced}' : lang;
  if (title.isNotEmpty) return title;
  return loc.rep_track_n('${ordinal ?? t.id}');
}

bool isForcedTrack(PlayerTrack t) {
  final title = t.title?.toLowerCase() ?? '';
  return title.contains('forced') || title.contains('forzad') || title.contains('forcé');
}

/// Segunda línea: título propio si aporta algo, canales y códec.
String trackDetail(PlayerTrack t, AppLocalizations loc) {
  final label = trackLabel(t, loc).toLowerCase();
  final title = t.title?.trim() ?? '';
  return [
    if (title.isNotEmpty && !label.contains(title.toLowerCase())) title,
    channelsLabel(t.channels, loc),
    if (t.codec?.isNotEmpty ?? false) _codecName(t.codec!),
  ].whereType<String>().join(' · ');
}

String videoTrackLabel(PlayerTrack t, AppLocalizations loc) {
  if (t.isAuto) return loc.rep_auto;
  final parts = [
    if ((t.width ?? 0) > 0 && (t.height ?? 0) > 0) '${t.width}×${t.height}',
    if ((t.fps ?? 0) > 0) '${formatFps(t.fps!)} fps',
  ];
  return parts.isEmpty ? loc.rep_track_n(t.id) : parts.join(' · ');
}

String formatFps(double fps) {
  final r = fps.roundToDouble();
  return (fps - r).abs() < 0.01 ? r.toStringAsFixed(0) : fps.toStringAsFixed(2);
}

/// «24 fps» de la pista que se ve.
String? fpsBadge(PlayerSnapshot s) {
  final fps = activeTrack(s.videoTracks, s.videoTrackId)?.fps ??
      s.videoFps ??
      realTracks(s.videoTracks).firstOrNull?.fps ??
      0;
  return fps > 0 ? '${formatFps(fps)} fps' : null;
}

/// Insignia de resolución por ANCHO o alto: una película 1920×800 es Full HD.
String? resolutionBadge(int? width, int? height) {
  final w = width ?? 0, h = height ?? 0;
  if (w <= 0 && h <= 0) return null;
  if (w >= 3200 || h >= 1800) return '4K';
  if (w >= 2400 || h >= 1300) return '2K';
  if (w >= 1800 || h >= 1000) return 'FHD';
  if (w >= 1200 || h >= 700) return 'HD';
  return 'SD';
}

PlayerTrack? activeTrack(List<PlayerTrack> tracks, String id) {
  for (final t in tracks) {
    if (t.id == id) return t;
  }
  return null;
}

/// Pistas reales, sin los pseudo-elementos «auto» y «no» del motor.
List<PlayerTrack> realTracks(List<PlayerTrack> tracks) =>
    [for (final t in tracks) if (!t.isAuto && !t.isOff) t];

/// La pista de audio que suena de verdad cuando la elección es «Auto».
PlayerTrack? resolvedAudio(PlayerSnapshot s) {
  final real = realTracks(s.audioTracks);
  return activeTrack(real, s.audioTrackId) ??
      activeTrack(real, s.resolvedAudioId ?? '') ??
      (real.isEmpty ? null : real.first);
}

String audioValue(PlayerSnapshot s, AppLocalizations loc) {
  if (s.audioTrackId == PlayerTrack.offId) return loc.rep_off;
  final t = resolvedAudio(s);
  if (t == null) return loc.rep_auto;
  final ch = channelsLabel(t.channels, loc);
  final name = trackLabel(t, loc, ordinal: realTracks(s.audioTracks).indexOf(t) + 1);
  return ch == null ? name : '$name · $ch';
}

String subtitleValue(PlayerSnapshot s, AppLocalizations loc) {
  if (s.subtitleTrackId == PlayerTrack.offId) return loc.rep_subs_off;
  final real = realTracks(s.subtitleTracks);
  final t = activeTrack(real, s.subtitleTrackId);
  if (t == null) {
    return s.subtitleTrackId == PlayerTrack.autoId ? loc.rep_auto : loc.rep_external;
  }
  return trackLabel(t, loc, ordinal: real.indexOf(t) + 1);
}

String fitLabel(PlayerFit fit, AppLocalizations loc) => switch (fit) {
      PlayerFit.contain => loc.rep_fit_contain,
      PlayerFit.cover => loc.rep_fit_cover,
      PlayerFit.fill => loc.rep_fit_fill,
    };

String speedLabel(double speed, AppLocalizations loc) {
  if ((speed - 1).abs() < 0.001) return loc.rep_speed_normal;
  var text = speed.toStringAsFixed(2);
  text = text.replaceFirst(RegExp(r'0$'), '');
  return '$text×';
}

String formatClock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// «T1 E3»; vacío si no se conoce el número.
String episodeCode(int? season, int? episode, AppLocalizations loc) {
  if (episode == null) return season == null ? '' : loc.rep_season_n('$season');
  return season == null
      ? loc.rep_episode_n('$episode')
      : loc.rep_season_episode('$season', '$episode');
}

String delayLabel(Duration d) {
  final ms = d.inMilliseconds;
  return '${ms > 0 ? '+' : ''}$ms ms';
}

/// Datos de episodio sacados del nombre cuando el catálogo no los da:
/// «Serie - S01E03 - Título», «Serie 1x03», «Serie S01 E03».
({String series, int? season, int? episode, String title}) parseEpisodeName(String name) {
  final m = RegExp(
    r'^(.*?)[\s\-–|.:]*\b[sSтT](\d{1,2})[\s._-]*[eE](\d{1,4})\b[\s\-–|.:]*(.*)$',
  ).firstMatch(name) ??
      RegExp(r'^(.*?)[\s\-–|.:]*\b(\d{1,2})x(\d{1,3})\b[\s\-–|.:]*(.*)$').firstMatch(name);
  if (m == null) return (series: '', season: null, episode: null, title: name.trim());
  return (
    series: m.group(1)!.trim(),
    season: int.parse(m.group(2)!),
    episode: int.parse(m.group(3)!),
    title: m.group(4)!.trim(),
  );
}
