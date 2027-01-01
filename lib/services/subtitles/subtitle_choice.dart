// Qué pista de sonido y de subtítulos se pone sola al abrir un título.
import 'dart:convert';

import 'package:media_kit/media_kit.dart';

/// Código guardado en Ajustes → cómo lo escriben los archivos.
const Map<String, Set<String>> _names = {
  'spa': {
    'spa', 'es', 'esp', 'cas', 'lat', 'ea', 'spanish', 'castellano', 'español', //
    'espanol', 'latino',
  },
  'eng': {'eng', 'en', 'english', 'ingles', 'inglés'},
  'por': {'por', 'pt', 'pob', 'pb', 'portuguese', 'português', 'portugues', 'portugués'},
  'fra': {'fra', 'fre', 'fr', 'french', 'français', 'francais', 'francés', 'frances'},
  'ita': {'ita', 'it', 'italian', 'italiano'},
  'deu': {'deu', 'ger', 'de', 'german', 'deutsch', 'alemán', 'aleman'},
};

final _words = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// ¿Es [language] (o, si la pista no lo dice, [title]) el idioma [wanted]?
/// Palabra por palabra: «Portuguese» lleva dentro «es» y no es español.
bool languageMatches(String? language, String? title, String wanted) {
  final want = wanted.trim().toLowerCase();
  if (const {'', 'auto', 'null', 'off', 'none'}.contains(want)) return false;
  final names = _names.entries
          .where((e) => e.key == want || e.value.contains(want))
          .firstOrNull
          ?.value ??
      {want};
  final lang = language?.trim().toLowerCase() ?? '';
  if (!const {'', 'und', 'null', 'mis', 'mul'}.contains(lang)) {
    // Solo la lengua: «ca-ES» es catalán de España, no español.
    return names.contains(lang.split(_words).first);
  }
  final words = (title ?? '').split(_words).where((w) => w.isNotEmpty).toList();
  // Dos letras sueltas solo cuentan como código si van en mayúsculas o solas:
  // «Versión de cine» no es alemán.
  return words.any((w) =>
      (w.length > 2 || words.length == 1 || w == w.toUpperCase()) &&
      names.contains(w.toLowerCase()));
}

/// Lo que media_kit no cuenta de cada pista.
class SubtitleFlags {
  const SubtitleFlags({this.forced = const {}, this.external = const {}});

  /// De la propiedad `track-list` de mpv, en JSON. Vacío si no se entiende.
  factory SubtitleFlags.parse(String json) {
    try {
      final forced = <String>{}, external = <String>{};
      for (final t in jsonDecode(json) as List) {
        if (t is! Map || t['type'] != 'sub') continue;
        if (t['forced'] == true) forced.add('${t['id']}');
        if (t['external'] == true) external.add('${t['id']}');
      }
      return SubtitleFlags(forced: forced, external: external);
    } catch (_) {
      return const SubtitleFlags();
    }
  }

  final Set<String> forced;
  final Set<String> external;
}

final _forcedTitle = RegExp(r'forced|forzad|forcé|forçad|\bforc\b', caseSensitive: false);
final _deafTitle = RegExp(r'\bsdh\b|\bcc\b|sordos|hearing', caseSensitive: false);
final _commentTitle = RegExp(r'comment|comentario', caseSensitive: false);

/// Pista de subtítulos al abrir. Orden: idioma preferido, segundo idioma y, si el
/// usuario quiere subtítulos, el archivo que esté junto al vídeo aunque no diga
/// su idioma. Sin preferencia no se enciende nada, salvo los forzados (los que
/// solo traducen lo que se habla en otra lengua) en el idioma del sonido y solo
/// si [forced]. A quien pidió un idioma le valen aunque sea lo único que hay.
///
/// [canShow] descarta lo que el motor no sabe pintar.
SubtitleTrack chooseSubtitle({
  required List<SubtitleTrack> tracks,
  required String preferred,
  String second = 'none',
  bool forced = false,
  String? audioLanguage,
  SubtitleFlags flags = const SubtitleFlags(),
  bool Function(SubtitleTrack)? canShow,
}) {
  if (preferred == 'off') return SubtitleTrack.no();
  final real = [
    for (final t in tracks)
      if (t.id != 'auto' && t.id != 'no' && (canShow?.call(t) ?? true)) t,
  ];
  bool isForced(SubtitleTrack t) =>
      flags.forced.contains(t.id) || _forcedTitle.hasMatch(t.title ?? '');
  int rank(SubtitleTrack t) =>
      (_commentTitle.hasMatch(t.title ?? '') ? 4 : 0) +
      (_deafTitle.hasMatch(t.title ?? '') ? 1 : 0);

  SubtitleTrack? of(String wanted, {required bool onlyForced}) {
    SubtitleTrack? best;
    for (final t in real) {
      if (isForced(t) != onlyForced) continue;
      if (!languageMatches(t.language, t.title, wanted)) continue;
      if (best == null || rank(t) < rank(best)) best = t;
    }
    return best;
  }

  final wants = !const {'', 'auto', 'null'}.contains(preferred);
  final chosen = !wants
      ? null
      : of(preferred, onlyForced: false) ??
          of(second, onlyForced: false) ??
          real
              .where((t) =>
                  flags.external.contains(t.id) &&
                  (t.language ?? '').isEmpty &&
                  !isForced(t))
              .firstOrNull;
  if (chosen != null) return chosen;
  return (forced ? of(audioLanguage ?? '', onlyForced: true) : null) ??
      (wants ? of(preferred, onlyForced: true) : null) ??
      SubtitleTrack.no();
}

/// Qué apuntar como «Audio preferido» al elegir una pista en el reproductor, o
/// null si la pista no dice su idioma: entonces se deja la preferencia como
/// estaba (antes se guardaba la palabra «null», y se veía en Ajustes).
String? audioPreferenceFor({required String id, String? language}) {
  if (id == 'auto') return 'auto';
  final lang = language?.trim() ?? '';
  return const {'', 'und', 'null'}.contains(lang.toLowerCase()) ? null : lang;
}

/// Lo mismo para «Subtítulos preferidos»; apagarlos sí es una preferencia.
String? subtitlePreferenceFor({required String id, String? language}) =>
    id == 'no' ? 'off' : audioPreferenceFor(id: id, language: language);
