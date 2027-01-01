import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/interlaced_marks.dart';

void main() {
  test('cada modo, su filtro; apagado, ninguno', () {
    expect(InterlacedMarks.off.option, '');
    expect(InterlacedMarks.mira.option, 'h264_rensi_campos=modo=0');
    expect(InterlacedMarks.marca.option, 'h264_rensi_campos=modo=1');
    expect(InterlacedMarks.quita.option, 'h264_rensi_campos=modo=2');
    expect(InterlacedMarks.junta.option, 'h264_rensi_campos=modo=3');
    expect(InterlacedMarks.pts.option, 'h264_rensi_campos=modo=4');
  });

  test('lo que no se entiende es lo de fábrica', () {
    expect(InterlacedMarks.parse('marca'), InterlacedMarks.marca);
    expect(InterlacedMarks.parse(' QUITA '), InterlacedMarks.quita);
    expect(InterlacedMarks.parse('off'), InterlacedMarks.off);
    expect(InterlacedMarks.parse(''), InterlacedMarks.standard);
    expect(InterlacedMarks.parse(null), InterlacedMarks.standard);
    expect(InterlacedMarks.parse('otra'), InterlacedMarks.standard);
  });

  test('fuera de la app de pruebas no se elige', () async {
    expect(await InterlacedMarks.current(), InterlacedMarks.standard);
  });

  test('sin el motor propio no se le pide nada a mpv', () async {
    expect(InterlacedMarks.available, isFalse);
    expect(await InterlacedMarks.optionFor(live: true), isNull);
    expect(await InterlacedMarks.optionFor(live: false), isNull);
  });

  test('con el motor propio: el filtro en directo, y fuera de él ninguno',
      () async {
    InterlacedMarks.debugAvailable = true;
    addTearDown(() => InterlacedMarks.debugAvailable = null);
    expect(await InterlacedMarks.optionFor(live: true),
        InterlacedMarks.standard.option);
    expect(await InterlacedMarks.optionFor(live: false), '');
  });

  test('lee el aviso del filtro tal como lo escribe el motor', () {
    final r = InterlacedReport.parse(
        'h264_rensi_campos: campos cambio ent=1 img=183 prog_sei=6 prog_cod=0 '
        'cambios_sei=4 cambios_cod=0 tocados=6 errores=0 modo=1\n')!;
    expect(r.when, 'cambio');
    expect(r.interlaced, isTrue);
    expect(r.pictures, 183);
    expect(r.progressive, 6);
    expect(r.changes, 4);
    expect(r.changesCoded, 0);
    expect(r.rewritten, 6);
    expect(r.mode, InterlacedMarks.marca);
    final (what, data) = r.note;
    expect(what, 'entrelazado si marca_cambia');
    expect(data, {
      'n': 4,
      'prog': 6,
      'cod_cambia': 0,
      'est_cambia': 0,
      'campos': 0,
      'mbaff': 0,
      'cuadros': 0,
      'sin_sei': 0,
      'entran': 0,
      'salen': 0,
      'sin_pts': 0,
      'unidos': 0,
      'sueltos': 0,
      'pts_puestos': 0,
      'img': 183,
      'arreglados': 6,
      'errores': 0,
      'modo': 'marca',
      'en': 'cambio',
    });
  });

  test('un canal progresivo: entrelazado no', () {
    final r = InterlacedReport.parse(
        'campos inicio ent=0 img=60 prog_sei=60 prog_cod=60 cambios_sei=0 '
        'cambios_cod=0 tocados=0 errores=0 modo=0')!;
    expect(r.note.$1, 'entrelazado no marca_cambia');
    expect(r.note.$2['n'], 0);
  });

  test('campos, cuadros MBAFF, cuadros enteros e imágenes sin SEI', () {
    final r = InterlacedReport.parse(
        'campos cambio ent=1 img=900 prog_sei=0 prog_cod=0 cambios_sei=0 '
        'cambios_cod=0 tocados=0 errores=0 modo=0 campos=1700 mbaff=47 cuadros=3 '
        'cambios_est=12 sin_sei=2')!;
    expect(
        [r.fields, r.mbaff, r.frames, r.structureChanges, r.withoutTiming],
        [1700, 47, 3, 12, 2]);
    expect(r.changed(r), isFalse);
    final before = InterlacedReport.parse(
        'campos cambio ent=1 img=890 prog_sei=0 prog_cod=0 cambios_sei=0 '
        'cambios_cod=0 tocados=0 errores=0 modo=0 campos=1690 mbaff=47 cuadros=3 '
        'cambios_est=11 sin_sei=2')!;
    expect(r.changed(before), isTrue);
  });

  test('paquetes hacia el decodificador, sin hora y juntados', () {
    final r = InterlacedReport.parse(
        'campos resumen ent=1 img=3600 prog_sei=0 prog_cod=0 cambios_sei=0 '
        'cambios_cod=0 tocados=0 errores=0 modo=3 campos=3600 mbaff=0 cuadros=0 '
        'cambios_est=0 sin_sei=0 entran=3600 salen=1800 sin_pts=1800 unidos=1800 '
        'sueltos=0 pts_puestos=0')!;
    expect(r.mode, InterlacedMarks.junta);
    expect([r.packetsIn, r.packetsOut, r.withoutPts, r.joined],
        [3600, 1800, 1800, 1800]);
    expect(r.note.$2['salen'], 1800);
    // El resumen se apunta aunque nada más cambie: da los paquetes por segundo.
    final before = InterlacedReport.parse(
        'campos resumen ent=1 img=1800 prog_sei=0 prog_cod=0 cambios_sei=0 '
        'cambios_cod=0 tocados=0 errores=0 modo=3 campos=1800 mbaff=0 cuadros=0 '
        'cambios_est=0 sin_sei=0 entran=1800 salen=900 sin_pts=900 unidos=900 '
        'sueltos=0 pts_puestos=0')!;
    expect(r.changed(before), isTrue);
  });

  test('otras líneas del motor no son avisos', () {
    expect(InterlacedReport.parse('Will reconnect at 0 in 1 second(s)'), isNull);
    expect(InterlacedReport.parse('campos cambio ent=1'), isNull);
  });
}
