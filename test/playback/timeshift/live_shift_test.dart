// Cuentas del retroceso en directo: cuánto cabe, qué se suelta y qué no.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';

const gb = 1024 * 1024 * 1024;
const mb = 1024 * 1024;

void main() {
  group('tope por espacio', () {
    test('apagado o sin saber lo libre: no se guarda', () {
      expect(liveShiftBudget(minutes: 0, freeBytes: 50 * gb), isNull);
      expect(liveShiftBudget(minutes: 30, freeBytes: null), isNull);
    });

    test('nunca toca el último GB libre', () {
      expect(liveShiftBudget(minutes: 30, freeBytes: gb + 100 * mb), isNull);
      // 400 MB por encima del GB, pero nunca más de un cuarto de lo libre.
      expect(liveShiftBudget(minutes: 30, freeBytes: gb + 400 * mb),
          (gb + 400 * mb) ~/ 4);
      expect(liveShiftBudget(minutes: 30, freeBytes: gb + 150 * mb), 150 * mb);
    });

    test('aparato con poco sitio: una cuarta parte de lo libre, no todo', () {
      expect(liveShiftBudget(minutes: 60, freeBytes: 4 * gb), gb);
      // Lo que el propio retroceso ocupa cuenta como libre.
      expect(
          liveShiftBudget(minutes: 60, freeBytes: 3 * gb, usedBytes: gb), gb);
    });

    test('con sitio de sobra, el techo es el de un canal 4K', () {
      expect(liveShiftBudget(minutes: 15, freeBytes: 100 * gb),
          15 * kLiveShiftMaxBytesPerMinute);
    });

    test('lo que se enseña en Ajustes: 45 MB por minuto', () {
      expect(liveShiftTypicalBytes(30), 30 * 45 * mb);
    });
  });

  test('etiqueta de retraso', () {
    expect(liveShiftBehindLabel(const Duration(minutes: 2, seconds: 35)), '−02:35');
    expect(liveShiftBehindLabel(const Duration(hours: 1, minutes: 2, seconds: 5)),
        '−1:02:05');
  });

  test('lee el estado de la caché de mpv', () {
    final c = CacheState.parse('{"cache-end":84.12,"total-bytes":1562656,'
        '"file-cache-bytes":64573589,'
        '"seekable-ranges":[{"start":1.0,"end":20.0},{"start":30.5,"end":84.08}]}')!;
    expect(c.cacheEnd, 84.12);
    expect(c.rangeStart, 30.5); // el tramo que llega al borde
    expect(c.ranges, 2);
    expect(c.indexBytes, 1562656);
    expect(c.fileBytes, 64573589);
    expect(CacheState.parse(''), isNull);
    expect(CacheState.parse('no es json'), isNull);
  });

  group('recortador', () {
    final t0 = DateTime(2027, 1, 1, 21);
    // Un canal de 1 MB/s apuntado cada 5 s.
    int? run(LiveShiftTrimmer t, int fromS, int toS,
        {Duration Function(int s)? behind}) {
      int? last;
      for (var s = fromS; s <= toS; s += 5) {
        final cut = t.mark(t0.add(Duration(seconds: s)), s * mb,
            behind: behind?.call(s) ?? Duration.zero);
        if (cut != null) last = cut;
      }
      return last;
    }

    test('dentro de la ventana no se suelta nada y lo disponible crece', () {
      final t = LiveShiftTrimmer(
          window: const Duration(minutes: 15), budgetBytes: 10 * gb);
      expect(run(t, 0, 600), isNull);
      expect(t.availableAt(t0.add(const Duration(seconds: 600))),
          const Duration(seconds: 600));
      expect(t.liveBytes, 600 * mb);
    });

    test('pasada la ventana suelta lo viejo, con holgura, y no ofrece más', () {
      final t = LiveShiftTrimmer(
          window: const Duration(minutes: 15), budgetBytes: 10 * gb);
      final cut = run(t, 0, 1800)!;
      // A los 1800 s se conserva desde 1800 − 900 − 45.
      expect(cut, 855 * mb);
      expect(t.liveBytes, 945 * mb);
      expect(t.availableAt(t0.add(const Duration(seconds: 1800))),
          const Duration(minutes: 15));
    });

    test('en pausa no suelta lo que aún no se ha visto', () {
      final t = LiveShiftTrimmer(
          window: const Duration(minutes: 15), budgetBytes: 10 * gb);
      // Pausado desde el segundo 100: el retraso crece con el reloj.
      final cut =
          run(t, 0, 1800, behind: (s) => Duration(seconds: s < 100 ? 0 : s - 100));
      expect(cut == null || cut <= 55 * mb, isTrue);
    });

    test('si no cabe, acorta la ventana en vez de llenar el disco', () {
      final t = LiveShiftTrimmer(
          window: const Duration(minutes: 30), budgetBytes: 300 * mb);
      run(t, 0, 900);
      expect(t.liveBytes, lessThanOrEqualTo(305 * mb));
      expect(t.overBudget, isFalse);
      final left = t.availableAt(t0.add(const Duration(seconds: 900)));
      expect(left.inSeconds, inInclusiveRange(200, 300));
    });

    test('sin sitio y viendo lo más antiguo: avisa de que se pasa del tope', () {
      final t = LiveShiftTrimmer(
          window: const Duration(minutes: 30), budgetBytes: 300 * mb);
      run(t, 0, 900, behind: (s) => Duration(seconds: s));
      expect(t.overBudget, isTrue);
    });

    test('plan B: si el almacenamiento no deja liberar, el archivo cuenta entero',
        () {
      final t = LiveShiftTrimmer(
          window: const Duration(minutes: 15), budgetBytes: 2 * gb);
      expect(run(t, 0, 1200), isNotNull);
      t.freeingFailed();
      expect(t.canFree, isFalse);
      expect(run(t, 1205, 2400), isNull);
      expect(t.liveBytes, 2400 * mb);
      expect(t.overBudget, isTrue);
      // Y lo disponible es todo lo que hay, hasta la ventana.
      expect(t.availableAt(t0.add(const Duration(seconds: 2400))),
          const Duration(minutes: 15));
    });

    test('canal reabierto (archivo nuevo): empieza de cero', () {
      final t = LiveShiftTrimmer(
          window: const Duration(minutes: 15), budgetBytes: 10 * gb);
      run(t, 0, 1800);
      final at = t0.add(const Duration(seconds: 1805));
      expect(t.mark(at, 2 * mb, behind: Duration.zero), isNull);
      expect(t.freedBytes, 0);
      expect(t.availableAt(at), Duration.zero);
    });
  });
}
