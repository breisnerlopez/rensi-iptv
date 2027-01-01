import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/playback/image_subtitles.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';

/// Qué se hace con la marca de entrelazado de un canal H.264 antes de que llegue al
/// decodificador.
///
/// Un canal 1080i trae a ratos unos pocos fotogramas anunciados como progresivos.
/// En las TV MediaTek medidas el decodificador pasa esa marca fotograma a
/// fotograma y la cadena de imagen se reinicia dos veces con cada ráfaga: la
/// pantalla se queda en negro un tercio de segundo con el sonido siguiendo. El
/// arreglo va en el motor propio (`tool/motor/`: filtro `h264_rensi_campos` y
/// opción `vd-lavc-bsf`); con la libmpv de media_kit no hay nada que hacer aquí y
/// no se le pide nada.
enum InterlacedMarks {
  /// Sin filtro.
  off(null),

  /// El filtro cuenta y avisa, y no cambia ni un byte.
  mira(0),

  /// Los fotogramas progresivos de un canal entrelazado se anuncian como dos
  /// campos, igual que los demás.
  marca(1),

  /// Se quita el aviso (SEI de temporización): el decodificador decide solo.
  quita(2),

  /// En un canal de campos sueltos, los dos campos de cada fotograma llegan al
  /// decodificador en un solo paquete, con la hora del primero. FFmpeg los da por
  /// separado y el segundo sin hora, que MediaCodec recibe con hora 0.
  junta(3),

  /// Sin juntar: el campo sin hora lleva la del anterior más lo que dura un campo.
  pts(4);

  const InterlacedMarks(this.mode);
  final int? mode;

  /// Lo que se usa si nadie dice otra cosa. Mientras no esté visto en una TV cuál
  /// quita los negros, solo se mira.
  static const standard = InterlacedMarks.mira;

  static InterlacedMarks parse(String? value) => values.firstWhere(
      (m) => m.name == value?.trim().toLowerCase(),
      orElse: () => standard);

  /// Valor de `vd-lavc-bsf`. Solo vale para H.264: con otro vídeo el motor no
  /// monta el filtro y sigue como siempre.
  String get option => mode == null ? '' : 'h264_rensi_campos=modo=$mode';

  /// ¿Lleva la app el motor que sabe hacerlo?
  static bool get available => debugAvailable ?? ImageSubtitles.available;

  @visibleForTesting
  static bool? debugAvailable;

  /// Lo que hay que escribir en `vd-lavc-bsf` antes de abrir, o null si el motor no
  /// tiene esa opción. Solo en directo; en lo demás se deja vacía, por si el
  /// reproductor viene de un canal.
  static Future<String?> optionFor({required bool live}) async =>
      !available ? null : live ? (await current()).option : '';

  /// El modo para el canal que se va a abrir. En la app de pruebas se elige con
  /// `set-pref?k=qa_entrelazado&v=off|mira|marca|quita`, sin reinstalar.
  static Future<InterlacedMarks> current() async =>
      kRensiQa ? parse(await qaEntrelazado.read()) : standard;
}

/// Lo que cuenta el filtro, tal como lo escribe en el registro de mpv.
@immutable
class InterlacedReport {
  const InterlacedReport({
    required this.when,
    required this.interlaced,
    required this.pictures,
    required this.progressive,
    required this.progressiveCoded,
    required this.changes,
    required this.changesCoded,
    required this.rewritten,
    required this.errors,
    required this.mode,
    this.fields = 0,
    this.mbaff = 0,
    this.frames = 0,
    this.structureChanges = 0,
    this.withoutTiming = 0,
    this.packetsIn = 0,
    this.packetsOut = 0,
    this.withoutPts = 0,
    this.joined = 0,
    this.orphans = 0,
    this.ptsSet = 0,
  });

  /// `inicio` (a los 60 fotogramas), `cambio`, `resumen` (cada minuto) o `fin`.
  final String when;

  /// Algún fotograma se anuncia o está codificado en campos.
  final bool interlaced;
  final int pictures;

  /// Fotogramas anunciados como progresivos, y codificados como tales.
  final int progressive, progressiveCoded;

  /// Veces que la marca cambió de un fotograma al siguiente: lo que reinicia la
  /// cadena de imagen. [changesCoded], lo mismo en la codificación, que ningún
  /// filtro puede cambiar.
  final int changes, changesCoded;
  final int rewritten, errors;
  final InterlacedMarks mode;

  /// Imágenes que vienen como un campo suelto, como cuadro con macrobloques de
  /// campo (MBAFF) y como cuadro entero; [structureChanges], veces que eso cambió
  /// de una imagen a la siguiente; [withoutTiming], imágenes sin SEI de
  /// temporización en un flujo que dice llevarlo.
  final int fields, mbaff, frames, structureChanges, withoutTiming;

  /// Paquetes que entran al filtro y que salen hacia el decodificador; cuántos
  /// entran sin hora; fotogramas juntados, campos sin pareja tirados y horas puestas.
  final int packetsIn, packetsOut, withoutPts, joined, orphans, ptsSet;

  static final _line = RegExp(r'campos (\w+) ent=(\d) img=(\d+) prog_sei=(\d+) '
      r'prog_cod=(\d+) cambios_sei=(\d+) cambios_cod=(\d+) tocados=(\d+) '
      r'errores=(\d+) modo=(\d)'
      r'(?: campos=(\d+) mbaff=(\d+) cuadros=(\d+) cambios_est=(\d+) '
      r'sin_sei=(\d+))?'
      r'(?: entran=(\d+) salen=(\d+) sin_pts=(\d+) unidos=(\d+) '
      r'sueltos=(\d+) pts_puestos=(\d+))?');

  static InterlacedReport? parse(String text) {
    final m = _line.firstMatch(text);
    if (m == null) return null;
    int n(int g) => int.parse(m[g]!);
    return InterlacedReport(
      when: m[1]!,
      interlaced: n(2) == 1,
      pictures: n(3),
      progressive: n(4),
      progressiveCoded: n(5),
      changes: n(6),
      changesCoded: n(7),
      rewritten: n(8),
      errors: n(9),
      mode: InterlacedMarks.values.firstWhere((v) => v.mode == n(10),
          orElse: () => InterlacedMarks.mira),
      fields: int.parse(m[11] ?? '0'),
      mbaff: int.parse(m[12] ?? '0'),
      frames: int.parse(m[13] ?? '0'),
      structureChanges: int.parse(m[14] ?? '0'),
      withoutTiming: int.parse(m[15] ?? '0'),
      packetsIn: int.parse(m[16] ?? '0'),
      packetsOut: int.parse(m[17] ?? '0'),
      withoutPts: int.parse(m[18] ?? '0'),
      joined: int.parse(m[19] ?? '0'),
      orphans: int.parse(m[20] ?? '0'),
      ptsSet: int.parse(m[21] ?? '0'),
    );
  }

  /// ¿Dice algo que [before] no dijera ya?
  bool changed(InterlacedReport? before) =>
      before == null ||
      interlaced != before.interlaced ||
      changes != before.changes ||
      changesCoded != before.changesCoded ||
      structureChanges != before.structureChanges ||
      withoutTiming != before.withoutTiming ||
      orphans != before.orphans ||
      // Los paquetes, solo con el resumen: cambian con cada fotograma.
      (when != 'cambio' && packetsOut != before.packetsOut) ||
      errors != before.errors ||
      pictures < before.pictures;

  /// La línea de `RENSI_LIVE`: `entrelazado si marca_cambia n=4 …`.
  (String, Map<String, Object?>) get note => (
        'entrelazado ${interlaced ? 'si' : 'no'} marca_cambia',
        {
          'n': changes,
          'prog': progressive,
          'cod_cambia': changesCoded,
          'est_cambia': structureChanges,
          'campos': fields,
          'mbaff': mbaff,
          'cuadros': frames,
          'sin_sei': withoutTiming,
          'entran': packetsIn,
          'salen': packetsOut,
          'sin_pts': withoutPts,
          'unidos': joined,
          'sueltos': orphans,
          'pts_puestos': ptsSet,
          'img': pictures,
          'arreglados': rewritten,
          'errores': errors,
          'modo': mode.name,
          'en': when,
        }
      );
}
