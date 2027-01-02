import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/widgets/live/remote_list.dart';

import '../../integration/harness.dart';

/// El foco inicial de una lista (`autofocus`) nunca se lo quita a lo que haya
/// encima: si la lista nace bajo un diálogo, lo pide al quedar arriba.
Widget _list({Key? key, bool autofocus = true}) => SizedBox(
      height: 200,
      child: RemoteList(
        key: key,
        autofocus: autofocus,
        itemCount: 4,
        itemExtent: 48,
        itemKey: (i) => 'fila$i',
        itemBuilder: (context, i, node) => RensiFocusable(
          key: ValueKey('f:fila:$i'),
          focusNode: node,
          onPressed: () {},
          child: Text('Fila $i'),
        ),
      ),
    );

class _Host extends StatefulWidget {
  const _Host();
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool list = false;
  int generation = 0;
  void show() => setState(() {
        list = true;
        generation++;
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        body: list ? _list(key: ValueKey(generation)) : const SizedBox.expand(),
      );
}

String? _focused() {
  String? found;
  bool check(Element e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('f:')) {
      found = k.value;
      return false;
    }
    return true;
  }

  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  if (check(context as Element)) context.visitAncestorElements(check);
  return found;
}

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('sin nada encima, la primera fila toma el foco al nacer',
      (t) async {
    await pumpScreen(t, const _Host());
    t.state<_HostState>(find.byType(_Host)).show();
    await t.pumpAndSettle();
    expect(_focused(), 'f:fila:0');
  });

  testWidgets('sin `autofocus` no lo pide', (t) async {
    await pumpScreen(t, Scaffold(body: _list(autofocus: false)));
    await t.pumpAndSettle();
    expect(_focused(), isNull);
  });

  for (final material in [false, true]) {
    testWidgets('nace bajo un diálogo ${material ? 'de Material' : 'de Rensi'}: '
        'no le quita el foco, y lo toma al cerrarse', (t) async {
      await pumpScreen(t, const _Host());
      final host = t.state<_HostState>(find.byType(_Host));
      final context = t.element(find.byType(_Host));
      if (material) {
        // Sin el guardián de los diálogos de Rensi: la lista sola no lo roba.
        showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(actions: [
            TextButton(
                key: const ValueKey('f:material'),
                autofocus: true,
                onPressed: () => Navigator.pop(c),
                child: const Text('Vale')),
          ]),
        );
      } else {
        showRensiDialog<bool>(context, title: 'Título', actions: const [
          RensiDialogAction(label: 'Vale', value: true),
        ]);
      }
      await t.pumpAndSettle();
      final dialog = _focused();
      expect(dialog, material ? 'f:material' : 'f:dialogo:0');

      host.show();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(_focused(), dialog, reason: 'la lista le quitó el foco');
      // Se rehace otra vez debajo: igual.
      host.show();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(_focused(), dialog);

      Navigator.of(context, rootNavigator: true).pop();
      await t.pumpAndSettle();
      expect(_focused(), 'f:fila:0', reason: 'al quedar arriba, lo toma');
    });
  }

  testWidgets('una capa suelta con foco propio sobre un diálogo de Rensi se '
      'queda con él', (t) async {
    await pumpScreen(t, const _Host());
    final context = t.element(find.byType(_Host));
    showRensiDialog<bool>(context, title: 'Título', actions: const [
      RensiDialogAction(label: 'Vale', value: true),
    ]);
    await t.pumpAndSettle();
    expect(_focused(), 'f:dialogo:0');
    final node = FocusNode(debugLabel: 'capa');
    addTearDown(node.dispose);
    final entry = OverlayEntry(
      builder: (_) => Align(
        alignment: Alignment.topCenter,
        child: Material(
          child: Focus(
            key: const ValueKey('f:capa'),
            focusNode: node,
            child: const Text('Capa suelta'),
          ),
        ),
      ),
    );
    Navigator.of(context, rootNavigator: true).overlay!.insert(entry);
    addTearDown(entry.remove);
    await t.pump();
    node.requestFocus();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(_focused(), 'f:capa', reason: 'el diálogo se lo quitó a la capa');
  });
}
