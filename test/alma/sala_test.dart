// La sala de atrás: escondida pero encontrable (OK cinco veces sobre la
// versión), apagable de verdad, y al cerrarla el foco vuelve a su fila.
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:flutter/semantics.dart';
import 'package:rensi_iptv/alma/juegos/laberinto/juego_laberinto.dart';
import 'package:rensi_iptv/alma/juegos/laberinto/motor.dart';
import 'package:rensi_iptv/alma/sala.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_entry.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_store.dart';
import 'package:rensi_iptv/screens/settings/version_entry.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'alma2_harness.dart';
import 'cero_impacto.dart';

final _fila = VersionEntry(
  id: 'app_version',
  category: SettingsCategory.advanced,
  title: (loc) => loc.app_version,
  value: (_, __) => '2.30.0',
);

/// Un teléfono que está enviando (o no) a la TV.
class _Emisor extends ChangeNotifier implements CastSenderController {
  bool enviando = true;

  @override
  bool get isCasting => enviando;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _ajustes() => Scaffold(
      body: Builder(
        builder: (context) => ListView(children: [
          RensiListRow(title: 'otra fila', onPressed: () {}),
          _fila.build(context, SettingsStore(), const EntryHost(tv: true)),
        ]),
      ),
    );

Finder get _version => find.widgetWithText(RensiListRow, '2.30.0');

Future<void> _aLaVersion(WidgetTester tester) async {
  await pulsar(tester, abajo);
  if (!focoEn(tester, _version)) await pulsar(tester, abajo);
  expect(focoEn(tester, _version), isTrue);
}

/// Que el aviso se vaya solo, para no dejar su temporizador pendiente.
Future<void> _sinAvisos(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AlmaSwitches.debugSet(
        const AlmaSwitches(detalles: true, sorpresas: true, juegos: true));
    AppLock.set(false);
  });
  tearDown(() {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    AppLock.set(false);
  });

  testWidgets('OK cinco veces sobre la versión abre el juego; a la tercera, '
      'una pista', (tester) async {
    await montar(tester, _ajustes());
    final loc = textos(tester);
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: 2);
    expect(find.text(loc.jue_hint), findsNothing);
    await pulsar(tester, ok);
    expect(find.text(loc.jue_hint), findsOneWidget);
    expect(find.byType(JuegoLaberinto), findsNothing);
    await pulsar(tester, ok, veces: 2);
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsOneWidget);
    expect(find.text(loc.jue_name), findsOneWidget);
    await _sinAvisos(tester);
  });

  testWidgets('al salir (ATRÁS), el foco vuelve a la fila de la versión',
      (tester) async {
    await montar(tester, _ajustes());
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: salaToques);
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsNothing);
    expectSinJuegos(tester);
    expect(focoEn(tester, _version), isTrue);
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
    await _sinAvisos(tester);
  });

  testWidgets('si el foco se va de la fila, la cuenta empieza de cero',
      (tester) async {
    await montar(tester, _ajustes());
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: 4);
    await pulsar(tester, arriba);
    await pulsar(tester, abajo);
    await pulsar(tester, ok);
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsNothing);
    await _sinAvisos(tester);
  });

  testWidgets('con algo reproduciéndose (o un envío en marcha) la sala no se '
      'abre: ni pista, ni juego', (tester) async {
    addTearDown(() {
      PlayerState.isPlayerActive = false;
      CastEvents.sessionActive = false;
    });
    await montar(tester, _ajustes());
    final loc = textos(tester);
    await _aLaVersion(tester);
    for (final ocupar in <void Function(bool)>[
      (v) => PlayerState.isPlayerActive = v,
      (v) => CastEvents.sessionActive = v,
    ]) {
      ocupar(true);
      expect(
          salaDisponible(tester.element(find.byType(VersionEntry.fila))), isFalse);
      await pulsar(tester, ok, veces: salaToques + 1);
      await tester.pumpAndSettle();
      expect(find.text(loc.jue_hint), findsNothing);
      expect(find.byType(JuegoLaberinto), findsNothing);
      ocupar(false);
    }
    expect(salaDisponible(tester.element(find.byType(VersionEntry.fila))), isTrue);
    // Si empieza a sonar algo entre el cuarto OK y el quinto, tampoco.
    await pulsar(tester, ok, veces: salaToques - 1);
    PlayerState.isPlayerActive = true;
    await pulsar(tester, ok);
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsNothing);
    PlayerState.isPlayerActive = false;
    await _sinAvisos(tester);
  });

  testWidgets('con el teléfono enviando a la TV la sala no se abre, y la fila '
      'de la versión no se ve pulsable', (tester) async {
    final emisor = _Emisor();
    await montar(
        tester,
        ChangeNotifierProvider<CastSenderController>.value(
            value: emisor, child: _ajustes()));
    final loc = textos(tester);
    final fila = tester.element(find.byType(VersionEntry.fila));
    expect(salaDisponible(fila), isFalse);
    expect(tester.widget<RensiListRow>(_version).onPressed, isNull);
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: salaToques + 1);
    await tester.pumpAndSettle();
    expect(find.text(loc.jue_hint), findsNothing);
    expect(find.byType(JuegoLaberinto), findsNothing);

    // Acabado el envío, al repintarse vuelve a ser la puerta.
    emisor.enviando = false;
    expect(salaDisponible(fila), isTrue);
    await montar(
        tester,
        ChangeNotifierProvider<CastSenderController>.value(
            value: emisor, child: _ajustes()),
        locale: const Locale('en'));
    expect(tester.widget<RensiListRow>(_version).onPressed, isNotNull);
  });

  testWidgets('con algo reproduciéndose, la fila de la versión es una fila de '
      'información', (tester) async {
    addTearDown(() => PlayerState.isPlayerActive = false);
    PlayerState.isPlayerActive = true;
    final semantica = tester.ensureSemantics();
    await montar(tester, _ajustes());
    expect(tester.widget<RensiListRow>(_version).onPressed, isNull);
    expect(
        tester
            .getSemantics(find.byType(VersionEntry.fila))
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isFalse);
    semantica.dispose();
  });

  testWidgets('el juego con títulos se cierra al volver de segundo plano con '
      'la gracia del PIN vencida; sin títulos, sigue', (tester) async {
    Future<void> irYVolver() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    addTearDown(ParentalService.instance.relock);
    await tester.runAsync(() => ParentalService.instance.setPin('1234'));
    await montar(tester, _ajustes());
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: salaToques);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsOneWidget);
    await irYVolver();
    expect(find.byType(JuegoLaberinto), findsOneWidget,
        reason: 'dentro de la gracia sigue abierto');
    ParentalService.instance.relock();
    await irYVolver();
    expect(find.byType(JuegoLaberinto), findsNothing);
    expect(focoEn(tester, _version), isTrue);
    await _sinAvisos(tester);

    // Sin títulos (detalles apagados) no hay nada que proteger.
    AlmaSwitches.debugSet(
        const AlmaSwitches(detalles: false, sorpresas: true, juegos: true));
    await pulsar(tester, ok, veces: salaToques);
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsOneWidget);
    await irYVolver();
    expect(find.byType(JuegoLaberinto), findsOneWidget);
    await _sinAvisos(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('con PIN, la sala lo pide antes de enseñar títulos; sin darlo, '
      'se juega con las palabras del juego', (tester) async {
    addTearDown(ParentalService.instance.relock);
    await tester.runAsync(() => ParentalService.instance.setPin('1234'));
    ParentalService.instance.relock();
    await montar(tester, _ajustes());
    final loc = textos(tester);
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: salaToques);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byType(RensiModalFocus), findsOneWidget);
    expect(find.byType(JuegoLaberinto), findsNothing);
    Navigator.of(tester.element(find.byType(RensiModalFocus))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsOneWidget);
    await pulsar(tester, ok); // Jugar
    expect(find.text('${loc.jue_level('1')} · ${Motor.neutros.first}'),
        findsOneWidget);
    await _sinAvisos(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('con los detalles apagados no hay títulos que proteger: no se '
      'pide el PIN', (tester) async {
    addTearDown(ParentalService.instance.relock);
    await tester.runAsync(() => ParentalService.instance.setPin('1234'));
    ParentalService.instance.relock();
    AlmaSwitches.debugSet(
        const AlmaSwitches(detalles: false, sorpresas: true, juegos: true));
    await montar(tester, _ajustes());
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: salaToques);
    await tester.pumpAndSettle();
    expect(find.byType(RensiModalFocus), findsNothing);
    expect(find.byType(JuegoLaberinto), findsOneWidget);
    await _sinAvisos(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('con «Pequeños detalles» apagado el juego no nombra el '
      'historial: monta sus propias palabras', (tester) async {
    AlmaSwitches.debugSet(
        const AlmaSwitches(detalles: false, sorpresas: true, juegos: true));
    expect(await titulosDeLaSala(), isEmpty);
    await montar(tester, _ajustes());
    final loc = textos(tester);
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: salaToques);
    await tester.pumpAndSettle();
    await pulsar(tester, ok); // Jugar
    expect(find.text('${loc.jue_level('1')} · ${Motor.neutros.first}'),
        findsOneWidget);
    await _sinAvisos(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('para el lector de pantalla la versión es un dato con su valor, '
      'no un botón; y se puede pulsar igual', (tester) async {
    final semantica = tester.ensureSemantics();
    await montar(tester, _ajustes());
    final loc = textos(tester);
    final nodo = tester.getSemantics(find.byType(VersionEntry.fila));
    final datos = nodo.getSemanticsData();
    expect(datos.label, loc.app_version);
    expect(datos.value, '2.30.0');
    expect(datos.flagsCollection.isButton, isFalse);
    expect(datos.hasAction(SemanticsAction.tap), isTrue);
    // Un solo nodo: dentro no queda otro que diga «botón».
    expect(
        find.descendant(
            of: find.byType(VersionEntry.fila),
            matching: find.bySemanticsLabel(loc.app_version)),
        findsOneWidget);

    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true, sorpresas: true));
    await montar(tester, _ajustes());
    final apagado =
        tester.getSemantics(find.byType(VersionEntry.fila)).getSemanticsData();
    expect(apagado.hasAction(SemanticsAction.tap), isFalse);
    expect(apagado.value, '2.30.0');
    semantica.dispose();
  });

  testWidgets('con «Juegos de la sala de atrás» apagado es una fila de '
      'información: OK no hace nada, ni crea temporizadores ni oyentes',
      (tester) async {
    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true, sorpresas: true));
    await montar(tester, _ajustes());
    final loc = textos(tester);
    expect(tester.widget<RensiListRow>(_version).onPressed, isNull);
    await _aLaVersion(tester);
    await pulsar(tester, ok, veces: 8);
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsNothing);
    expect(find.text(loc.jue_hint), findsNothing);
    expectAlmaApagada(tester);
    // Ningún temporizador pendiente: si lo hubiera, la prueba fallaría al
    // terminar (aquí no se espera a ningún aviso).
  });

  testWidgets('con la app cerrada con PIN tampoco se abre', (tester) async {
    await montar(tester, _ajustes());
    await _aLaVersion(tester);
    AppLock.set(true);
    await pulsar(tester, ok, veces: 8);
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsNothing);
    expect(find.text(textos(tester).jue_hint), findsNothing);
  });

  testWidgets('abrirSala no empuja nada con el interruptor apagado',
      (tester) async {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    await montar(tester, _ajustes());
    await abrirSala(tester.element(_version));
    await tester.pumpAndSettle();
    expect(find.byType(JuegoLaberinto), findsNothing);
  });

  test('Ajustes: la versión es la puerta, y «Tu año» y los tres interruptores '
      'tienen fila', () {
    final entradas = {for (final e in SettingsRegistry.entries) e.id: e};
    expect(entradas['app_version'], isA<VersionEntry>());
    expect(entradas['app_version'], isA<InfoEntry>());
    expect(entradas['alma_tu_anio'], isA<ActionEntry>());
    for (final id in ['alma_detalles', 'alma_huevos', 'alma_juegos']) {
      expect(entradas[id], isA<ToggleEntry>(), reason: id);
    }
    // La mejor marca no es un ajuste: no tiene fila.
    expect(entradas.containsKey('alma_laberinto_record'), isFalse);
  });

  testWidgets('«Tu año» solo se ofrece con los detalles encendidos',
      (tester) async {
    final fila = SettingsRegistry.entries
        .firstWhere((e) => e.id == 'alma_tu_anio');
    late SettingsStore encendido, apagado;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      encendido = SettingsStore();
      await encendido.load();
      SharedPreferences.setMockInitialValues({'alma_detalles': false});
      apagado = SettingsStore();
      await apagado.load();
    });
    expect(fila.isVisible(encendido, tv: true), isTrue);
    expect(fila.isVisible(apagado, tv: true), isFalse);
    final loc = await AppLocalizations.delegate.load(const Locale('es'));
    expect(fila.title(loc), 'Tu año');
    expect(fila.group!(loc), loc.alma_group);
  });
}
