import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_controller.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';

import 'guide_support.dart';

void main() {
  late FakeEpgStore store;
  late EpgGuideController c;
  late DateTime clock;

  int at(int hour, [int minute = 0, int day = 15]) =>
      epgSeconds(DateTime(2026, 8, day, hour, minute));

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 250));

  setUp(() async {
    await setUpGuide();
    store = FakeEpgStore();
    clock = guideNow;
    c = EpgGuideController(
      playlist: guidePlaylist,
      database: guideDb,
      store: store,
      clock: () => clock,
    );
    c.setMetrics(span: 8700, rows: 8);
    await c.load();
    await settle();
  });
  tearDown(() async {
    c.dispose();
    await tearDownGuide();
  });

  String? title() => c.focusedCell?.programme?.title;

  test('empieza en «ahora», en todos los canales', () {
    expect(c.status, EpgGuideStatus.ready);
    expect(c.group!.kind, EpgGroupKind.all);
    expect(c.channels, hasLength(300));
    expect(c.viewStart.value, at(20));
    expect(title(), 'P1-20');
    expect(c.isHome, isTrue);
    expect([for (final g in c.groups) g.kind], [
      EpgGroupKind.favorites,
      EpgGroupKind.all,
      EpgGroupKind.category,
      EpgGroupKind.category,
    ]);
  });

  test('derecha e izquierda recorren programas y la ventana los sigue', () {
    c.forward();
    expect(title(), 'P1-21');
    expect(c.viewStart.value, at(20));
    c.forward();
    expect(title(), 'P1-22');
    expect(c.viewStart.value, at(21));
    expect(c.isHome, isFalse);
    c.backward();
    c.backward();
    expect(title(), 'P1-20');
    expect(c.isHome, isTrue);
    expect(c.backward(), isTrue);
    expect(c.focus.value.onChannel, isTrue);
    expect(c.backward(), isFalse, reason: 'la pantalla abre los grupos');
    c.forward();
    expect(c.focus.value.onChannel, isFalse);
    expect(title(), 'P1-20');
  });

  test('arriba y abajo conservan la hora', () async {
    c.forward();
    c.moveRows(1);
    await settle();
    expect(title(), 'P2-21');
    c.moveRows(8);
    await settle();
    expect(c.focusedChannel!.name, 'Canal 10');
    expect(title(), 'P10-21');
    expect(c.topRow, greaterThan(0));
    c.moveRows(-100);
    expect(c.focus.value.row, 0);
    expect(c.moveRows(-1), isFalse);
  });

  test('sin guía hay una celda enfocable y se puede avanzar', () async {
    c.focusAt(6);
    await settle();
    expect(c.focusedChannel!.name, 'Canal 7');
    expect(c.focusedCell!.programme, isNull);
    expect(c.focusedCell!.loading, isFalse);
    final before = c.viewStart.value;
    c.forward();
    expect(c.viewStart.value, greaterThan(before));
    c.backward();
    expect(c.viewStart.value, before);
  });

  test('con archivo, izquierda sigue hacia el pasado hasta donde llega',
      () async {
    c.focusAt(2);
    await settle();
    c.backward();
    await settle();
    expect(title(), 'P3-19');
    for (var i = 0; i < 200 && !c.focus.value.onChannel; i++) {
      c.backward();
      await Future<void>.delayed(Duration.zero);
      if (i % 5 == 0) await settle();
    }
    expect(c.focus.value.onChannel, isTrue);
    expect(c.viewStart.value, greaterThanOrEqualTo(at(20, 0, 12)));
    expect(c.viewStart.value, lessThan(at(23, 0, 12)));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('no se pasa del último día', () async {
    c.goTo(c.maxTime + 999999);
    expect(c.viewStart.value, c.maxTime - c.span);
    for (var i = 0; i < 10; i++) {
      c.forward();
    }
    expect(c.viewStart.value, lessThanOrEqualTo(c.maxTime - c.span));
  });

  test('cambiar de día conserva la hora; ahora vuelve', () {
    c.shiftDays(1);
    expect(c.viewStart.value, at(20, 0, 16));
    expect(c.isHome, isFalse);
    c.goHome();
    expect(c.isHome, isTrue);
    expect(c.days(), hasLength(14), reason: 'hay un canal con archivo');
  });

  test('cambiar de grupo conserva el canal si está', () {
    c.focusAt(4);
    c.selectGroup(c.groups.first);
    expect(c.channels, hasLength(2));
    expect(c.focusedChannel!.name, 'Canal 5');
  });

  test('solo se piden las filas a la vista y unas pocas más', () async {
    store.asked.clear();
    c.focusAt(200);
    await settle();
    final keys = store.asked.expand((k) => k).toSet();
    expect(keys, contains('201'));
    expect(keys.length, lessThan(25));
  });

  test('con una guía nueva se vuelve a pedir', () async {
    store.empty = true;
    store.changed();
    await settle();
    expect(c.focusedCell!.programme, isNull);
    store.empty = false;
    store.changed();
    await settle();
    expect(title(), 'P1-20');
  });

  test('sin base de guía se ven los canales igual', () async {
    store.fail = true;
    store.changed();
    await settle();
    expect(c.status, EpgGuideStatus.ready);
    expect(c.focusedCell!.loading, isFalse);
  });

  test('el reloj avanza con el foco en lo que se emite', () async {
    clock = DateTime(2026, 8, 15, 21, 5);
    c.refreshClock();
    expect(c.viewStart.value, at(21));
    expect(title(), 'P1-21');
    expect(c.isHome, isTrue);
  });

  test('la cabecera completa la sinopsis al parar', () async {
    c.forward();
    await settle();
    expect(c.detail.value!.cell.programme!.description, 'Sinopsis de P1-21');
  });
}
