// Grabando, ver otra cosa es una segunda conexión: cuándo cabe en la cuenta.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/dvr/recording_switch.dart';

void main() {
  final realMax = RecordingSwitchPlan.maxOf, realOthers = RecordingSwitchPlan.others;
  tearDown(() {
    RecordingSwitchPlan.maxOf = realMax;
    RecordingSwitchPlan.others = realOthers;
  });

  Future<RecordingSwitchPlan> plan(int? max, {int downloads = 0}) {
    RecordingSwitchPlan.maxOf = (_) async => max;
    RecordingSwitchPlan.others = () async => downloads;
    return RecordingSwitchPlan.of(null);
  }

  test('grabar + ver son 2 conexiones: caben con 2 o más', () async {
    expect((await plan(3)).needed, 2);
    expect((await plan(3)).canKeep, isTrue);
    expect((await plan(2)).canKeep, isTrue);
  });

  test('con una sola conexión no cabe', () async {
    expect((await plan(1)).canKeep, isFalse);
  });

  test('sin dato (lista M3U, o panel que no lo dice) nunca se ofrece seguir',
      () async {
    final p = await plan(null);
    expect(p.max, isNull);
    expect(p.canKeep, isFalse);
  });

  test('las descargas en curso también cuentan: nunca se pasa del tope',
      () async {
    final one = await plan(3, downloads: 1);
    expect(one.needed, 3);
    expect(one.canKeep, isTrue, reason: '3 de 3: cabe justo');
    final two = await plan(3, downloads: 2);
    expect(two.needed, 4);
    expect(two.canKeep, isFalse, reason: 'sería la cuarta');
    expect((await plan(2, downloads: 1)).canKeep, isFalse);
  });
}
