import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import '../design/design_harness.dart';

/// Lo que dice un lector de pantalla de cada pieza del sistema de diseño.
void main() {
  setUpAll(loadDesignFonts);

  SemanticsData read(WidgetTester tester, Finder f) =>
      tester.getSemantics(f).getSemanticsData();

  void noop() {}

  testWidgets('póster: título, insignia, nota, estado y avance en una frase',
      (tester) async {
    await pumpDesign(
      tester,
      Row(children: [
        RensiPosterCard(
          key: const ValueKey('a'),
          title: 'Dune',
          rating: '7,4',
          badge: '4K',
          favorite: true,
          progress: 0.4,
          onPressed: noop,
        ),
        RensiPosterCard(
          key: const ValueKey('b'),
          title: 'Alien',
          isNew: true,
          watched: true,
          progress: 1,
          onPressed: noop,
        ),
      ]),
    );
    final a = read(tester, find.byKey(const ValueKey('a')));
    expect(a.label, 'Dune, 4K, nota 7,4, En mi lista, visto al 40 %');
    expect(a.flagsCollection.isButton, isTrue);
    expect(a.hasAction(SemanticsAction.tap), isTrue);
    expect(read(tester, find.byKey(const ValueKey('b'))).label,
        'Alien, Nuevo, Visto',
        reason: 'si ya está visto, el avance sobra');
  });

  testWidgets('tarjeta de canal: dice que es en vivo y no repite el rótulo',
      (tester) async {
    await pumpDesign(
      tester,
      RensiLandscapeCard(
          title: 'Canal 1',
          subtitle: 'Noticias',
          isLive: true,
          onPressed: noop),
    );
    final label = read(tester, find.byType(RensiLandscapeCard)).label;
    expect(label, startsWith('Canal 1, Noticias, '));
    expect('Canal 1'.allMatches(label), hasLength(1));
  });

  testWidgets('botones: con nombre, estado apagado, elegido y cargando',
      (tester) async {
    await pumpDesign(
      tester,
      Column(children: [
        RensiIconButton(
            key: const ValueKey('icono'),
            icon: RensiIcons.close,
            label: 'Cerrar',
            selected: true,
            onPressed: noop),
        const RensiButton(
            key: ValueKey('apagado'), label: 'Guardar', onPressed: null),
        RensiButton(
            key: const ValueKey('cargando'),
            label: 'Probar',
            loading: true,
            onPressed: noop),
        RensiPill(
            key: const ValueKey('pildora'),
            label: 'Drama',
            count: '12',
            selected: true,
            onPressed: noop),
      ]),
    );
    final icon = read(tester, find.byKey(const ValueKey('icono')));
    expect(icon.label, 'Cerrar');
    expect(icon.flagsCollection.isButton, isTrue);
    expect(icon.flagsCollection.isSelected, isTrue);
    final off = read(tester, find.byKey(const ValueKey('apagado')));
    expect(off.label, 'Guardar');
    expect(off.hasAction(SemanticsAction.tap), isFalse);
    expect(read(tester, find.byKey(const ValueKey('cargando'))).label,
        startsWith('Probar, '));
    expect(read(tester, find.byKey(const ValueKey('pildora'))).label,
        'Drama, 12');
  });

  testWidgets('fila con valor: un control que sube y baja, no dos flechas',
      (tester) async {
    for (final surface in [tvSurface, phoneSurface]) {
      final steps = <int>[];
      await pumpDesign(
        tester,
        RensiListRow.stepper(
            title: 'Tamaño', value: '32', onStep: steps.add),
        surface: surface,
      );
      final data = read(tester, find.byType(RensiListRow));
      expect(data.label, 'Tamaño, 32');
      expect(data.hasAction(SemanticsAction.increase), isTrue);
      expect(data.hasAction(SemanticsAction.decrease), isTrue);
      final row = find.semantics.byLabel('Tamaño, 32');
      tester.semantics.increase(row);
      tester.semantics.decrease(row);
      expect(steps, [1, -1]);
    }
  });

  testWidgets('radio e interruptor: se oye si están puestos', (tester) async {
    await pumpDesign(
      tester,
      Column(children: [
        RensiListRow.radio(
            key: const ValueKey('si'),
            title: 'Español',
            on: true,
            onPressed: noop),
        RensiListRow.radio(
            key: const ValueKey('no'),
            title: 'Inglés',
            on: false,
            onPressed: noop),
      ]),
    );
    final on = read(tester, find.byKey(const ValueKey('si')));
    final off = read(tester, find.byKey(const ValueKey('no')));
    expect(on.label, 'Español');
    expect(on.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
    expect(on.flagsCollection.isChecked, isTrue);
    expect(off.flagsCollection.hasCheckedState, isTrue);
    expect(off.flagsCollection.isChecked, isFalse);
  });

  testWidgets('avance: el valor en tanto por ciento; sin valor, «cargando»',
      (tester) async {
    await pumpDesign(
      tester,
      const Column(children: [
        RensiProgressBar(key: ValueKey('v'), value: 0.25),
        RensiProgressBar(key: ValueKey('i'), value: null),
      ]),
    );
    expect(read(tester, find.byKey(const ValueKey('v'))).value, '25 %');
    expect(read(tester, find.byKey(const ValueKey('i'))).label, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('insignias: la nota se dice; las mayúsculas no se deletrean',
      (tester) async {
    await pumpDesign(
      tester,
      const Row(children: [
        RensiBadge('Estreno', key: ValueKey('n')),
        RensiBadge.rating('8,1', key: ValueKey('r')),
      ]),
    );
    expect(find.bySemanticsLabel('Estreno'), findsOneWidget);
    expect(find.bySemanticsLabel('nota 8,1'), findsOneWidget);
  });

  testWidgets('estado y diálogo: el título es cabecera y se anuncia',
      (tester) async {
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => RensiStateView.error(
          icon: RensiIcons.error,
          title: 'Sin conexión',
          message: 'Revisa la red',
          actionLabel: 'Abrir',
          onAction: () => showRensiDialog<int>(context,
              title: '¿Borrar?',
              message: 'No se puede deshacer.',
              actions: const [RensiDialogAction(label: 'Cancelar', value: 1)]),
        ),
      ),
    );
    final title = read(tester, find.text('Sin conexión'));
    expect(title.flagsCollection.isHeader, isTrue);
    expect(title.flagsCollection.isLiveRegion, isTrue);
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    final dialog = read(tester, find.text('¿Borrar?'));
    expect(dialog.flagsCollection.isHeader, isTrue);
    expect(dialog.flagsCollection.namesRoute, isTrue);
  });

  testWidgets('aviso: se lee solo y espera más con lector de pantalla',
      (tester) async {
    for (final (reader, stays) in [(false, false), (true, true)]) {
      await pumpDesign(
        tester,
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(accessibleNavigation: reader),
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () => RensiToast.show(context, 'Guardado'),
                child: const Text('x'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('x'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(read(tester, find.text('Guardado')).flagsCollection.isLiveRegion,
          isTrue);
      await tester.pump(RensiMotion.toast);
      expect(find.text('Guardado'), stays ? findsOneWidget : findsNothing);
      RensiToast.hide();
      await tester.pump();
    }
  });
}
