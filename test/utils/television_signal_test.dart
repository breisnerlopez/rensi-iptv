import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/utils/television_signal.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> log;
  setUp(() {
    log = [];
    SharedPreferences.setMockInitialValues({});
  });

  TelevisionSignal signal({
    String? boot,
    required Future<bool?> Function() ask,
    int before = 10,
    int background = 100,
  }) =>
      TelevisionSignal(
        readBoot: () => boot,
        askPlatform: ask,
        hasPlatform: true,
        log: log.add,
        retryDelay: const Duration(milliseconds: 1),
        answerTimeout: const Duration(milliseconds: 20),
        attemptsBeforeFirstFrame: before,
        attemptsInBackground: background,
      );

  Future<bool?> unregistered() => throw MissingPluginException();
  Future<bool?> saved() async => (await SharedPreferences.getInstance())
      .getBool(TelevisionSignal.rememberedKey);

  test('el valor de arranque basta, sin tocar el canal', () async {
    var asked = 0;
    final s = signal(
        boot: '1',
        ask: () async {
          asked++;
          return false;
        });
    await s.init();
    expect(s.value, isTrue);
    expect(asked, 0);
    expect(log, ['RENSI_NATIVE tv=true fuente=arranque']);
    await pumpEventQueue();
    expect(await saved(), isTrue);
  });

  test('un teléfono no se vuelve TV por un recuerdo equivocado', () async {
    SharedPreferences.setMockInitialValues(
        {TelevisionSignal.rememberedKey: true});
    final s = signal(boot: '0', ask: unregistered);
    await s.init();
    expect(s.value, isFalse);
    expect(s.source, TelevisionSource.arranque);
    await pumpEventQueue();
    expect(await saved(), isFalse);
  });

  test('canal sin registrar al principio: reintenta antes de seguir', () async {
    var asked = 0;
    final s = signal(
        ask: () async =>
            ++asked < 4 ? throw MissingPluginException() : true);
    await s.init();
    expect(s.value, isTrue);
    expect(s.source, TelevisionSource.canal);
  });

  test('canal que nunca contesta: no cuelga el arranque', () async {
    final s = signal(
        ask: () => Future<bool?>.delayed(const Duration(days: 1)),
        before: 2,
        background: 1);
    await s.init().timeout(const Duration(seconds: 5));
    expect(s.value, isFalse);
    expect(s.source, TelevisionSource.ninguna);
  });

  test('sin respuesta usa lo recordado, y luego lo corrige el canal',
      () async {
    SharedPreferences.setMockInitialValues(
        {TelevisionSignal.rememberedKey: true});
    var ready = false;
    final s = signal(
        ask: () async => ready ? false : throw MissingPluginException());
    await s.init();
    expect(s.value, isTrue);
    expect(s.source, TelevisionSource.recordado);

    ready = true;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(s.value, isFalse);
    expect(s.source, TelevisionSource.canal);
    expect(await saved(), isFalse);
  });

  testWidgets('una respuesta tardía redibuja la interfaz sin perder estado',
      (tester) async {
    late TelevisionSignal s;
    await tester.runAsync(() async {
      s = signal(ask: unregistered, before: 1, background: 0);
      await s.init();
    });
    expect(s.value, isFalse);
    var notified = 0;
    s.listenable.addListener(() => notified++);

    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: _Probe(s),
    ));
    final state = tester.state(find.byType(_Probe));
    expect(find.text('teléfono'), findsOneWidget);

    // La actividad se conecta después: la parte nativa empuja la respuesta.
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'info.breisner.rensi.iptv/tv',
      const StandardMethodCodec()
          .encodeMethodCall(const MethodCall('onTelevision', true)),
      (_) {},
    );
    await tester.pump();
    expect(find.text('tele'), findsOneWidget);
    expect(tester.state(find.byType(_Probe)), same(state));
    expect(notified, 1);
    expect(log.last, 'RENSI_NATIVE tv=true fuente=canal');
  });

  test('es del aparato: no viaja en la copia de seguridad', () async {
    SharedPreferences.setMockInitialValues(
        {TelevisionSignal.rememberedKey: true});
    expect((await UserPreferences.exportSettings()).keys,
        isNot(contains(TelevisionSignal.rememberedKey)));
  });
}

class _Probe extends StatefulWidget {
  const _Probe(this.signal);
  final TelevisionSignal signal;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  Widget build(BuildContext context) =>
      Text(widget.signal.value ? 'tele' : 'teléfono');
}
