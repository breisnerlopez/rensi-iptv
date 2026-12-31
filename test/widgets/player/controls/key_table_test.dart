// Tabla estado × tecla (PLAN §4.3) sobre el doble del reproductor.
//
// Cada fila: tecla | órdenes al reproductor | capa | elemento con foco
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_controls_delegate.dart';

const keys = <String, LogicalKeyboardKey>{
  'ok': LogicalKeyboardKey.select,
  'okLargo': LogicalKeyboardKey.select,
  'arriba': LogicalKeyboardKey.arrowUp,
  'abajo': LogicalKeyboardKey.arrowDown,
  'izq': LogicalKeyboardKey.arrowLeft,
  'der': LogicalKeyboardKey.arrowRight,
  'atras': LogicalKeyboardKey.goBack,
  'menu': LogicalKeyboardKey.contextMenu,
  'canal+': LogicalKeyboardKey.channelUp,
  'canal-': LogicalKeyboardKey.channelDown,
  'guia': LogicalKeyboardKey.guide,
  'info': LogicalKeyboardKey.info,
  'dos': LogicalKeyboardKey.digit2,
  'play': LogicalKeyboardKey.mediaPlay,
  'pausa': LogicalKeyboardKey.mediaPause,
  'avance': LogicalKeyboardKey.mediaFastForward,
  'siguiente': LogicalKeyboardKey.mediaTrackNext,
  'stop': LogicalKeyboardKey.mediaStop,
  'volumen': LogicalKeyboardKey.audioVolumeUp,
};

/// `flutter_test` solo sabe la tecla física de algunas teclas lógicas.
final physical = <LogicalKeyboardKey, PhysicalKeyboardKey>{
  LogicalKeyboardKey.goBack: PhysicalKeyboardKey.escape,
  LogicalKeyboardKey.guide: PhysicalKeyboardKey.select,
};

Future<bool> press(WidgetTester t, String name) async {
  final k = keys[name]!;
  final p = physical[k];
  final used = await t.sendKeyDownEvent(k, physicalKey: p);
  if (name == 'okLargo') await t.pump(const Duration(milliseconds: 460));
  await t.pump(const Duration(milliseconds: 20));
  await t.sendKeyUpEvent(k, physicalKey: p);
  await t.pump(const Duration(milliseconds: 20));
  return used;
}

void table(
  String state,
  FakeControlsDelegate Function() create,
  List<String> steps,
  String rows,
) {
  for (final line in rows.trim().split('\n')) {
    final c = [for (final x in line.split('|')) x.trim()];
    testWidgets('$state + ${c[0]}', (t) async {
      final d = create();
      final h = await ControlsHarness.pump(t, d);
      for (final s in steps) {
        await press(t, s);
      }
      d.log.clear();
      final used = await press(t, c[0]);
      await t.pump(const Duration(milliseconds: 400)); // zapping
      final log = d.log.where((x) => !x.startsWith('epg')).join(', ');
      final layer = h.c.panelKind == null
          ? h.c.layer.name
          : 'panel ${h.c.panelKind!.name}';
      expect(
          [used ? 'sí' : 'no', log.isEmpty ? '-' : log, layer, h.c.focusId ?? '-']
              .join(' | '),
          c.sublist(1).join(' | '));
      await h.close();
    });
  }
}

void main() {
  FakeControlsDelegate movie() => FakeControlsDelegate();
  FakeControlsDelegate series() => FakeControlsDelegate.series();
  FakeControlsDelegate live() => FakeControlsDelegate.live()
    ..previousIndex = 9
    ..push();

  // El salto se aplica a los 700 ms: aquí (440 ms) aún está pendiente.
  table('película limpia', movie, [], '''
ok        | sí | pause    | transport       | play
okLargo   | sí | -        | options         | audio
arriba    | sí | -        | transport       | play
abajo     | sí | -        | options         | audio
izq       | sí | -        | transport       | bar
der       | sí | -        | transport       | bar
atras     | no | -        | none            | -
menu      | sí | -        | options         | audio
canal+    | sí | -        | none            | -
canal-    | sí | -        | none            | -
guia      | sí | -        | panel audio     | audio_auto
info      | sí | -        | transport       | play
dos       | sí | -        | transport       | bar
play      | sí | play     | transport       | play
pausa     | sí | pause    | transport       | play
avance    | sí | -        | transport       | bar
siguiente | sí | -        | none            | -
stop      | sí | exit     | none            | -
volumen   | no | -        | none            | -
''');

  // Se está viendo el segundo episodio, pasado el minuto 10: CH▼ vuelve al
  // principio del episodio antes que al anterior.
  table('serie limpia', series, [], '''
ok        | sí | pause    | transport       | play
canal+    | sí | index 2  | none            | -
canal-    | sí | seek 0   | transport       | play
siguiente | sí | index 2  | none            | -
''');

  table('transporte', movie, ['arriba'], '''
ok        | sí | pause    | transport       | play
arriba    | sí | -        | transport       | bar
abajo     | sí | -        | options         | audio
izq       | sí | -        | transport       | back10
der       | sí | -        | transport       | fwd10
atras     | sí | -        | none            | -
menu      | sí | -        | options         | audio
guia      | sí | -        | panel audio     | audio_auto
''');

  table('línea de tiempo', movie, ['arriba', 'arriba'], '''
ok        | sí | pause    | transport       | bar
arriba    | sí | -        | transport       | bar
abajo     | sí | -        | transport       | play
izq       | sí | -        | transport       | bar
der       | sí | -        | transport       | bar
atras     | sí | -        | none            | -
menu      | sí | -        | options         | audio
''');

  table('salto a medias', movie, ['der', 'der'], '''
ok        | sí | seek 620 | transport       | bar
abajo     | sí | seek 620 | transport       | play
atras     | sí | -        | transport       | bar
menu      | sí | seek 620 | options         | audio
''');

  table('opciones', movie, ['abajo'], '''
ok        | sí | -        | panel audio     | audio_auto
arriba    | sí | -        | transport       | play
abajo     | sí | -        | options         | audio
izq       | sí | -        | options         | audio
der       | sí | -        | options         | subs
atras     | sí | -        | none            | -
menu      | sí | -        | none            | -
''');

  table('selector de audio', movie, ['abajo', 'ok'], '''
ok        | sí | audio auto | panel audio   | audio_auto
abajo     | sí | -        | panel audio     | audio_1
arriba    | sí | -        | panel audio     | audio_delay
der       | sí | -        | panel subtitles | subs_off
izq       | sí | -        | panel audio     | audio_auto
atras     | sí | -        | options         | audio
menu      | sí | -        | none            | -
guia      | sí | -        | none            | -
''');

  table('directo limpio', live, [], '''
ok        | sí | -        | options         | audio
okLargo   | sí | favorite | none            | -
arriba    | sí | index 6  | banner          | -
abajo     | sí | index 4  | banner          | -
izq       | sí | -        | panel channels  | item_5
der       | sí | index 9  | banner          | -
atras     | no | -        | none            | -
menu      | sí | -        | options         | audio
canal+    | sí | index 6  | banner          | -
canal-    | sí | index 4  | banner          | -
guia      | sí | -        | panel channels  | item_5
dos       | sí | -        | none            | -
pausa     | sí | pause    | banner          | -
volumen   | no | -        | none            | -
''');

  table('banner de directo', live, ['arriba'], '''
ok        | sí | index 6  | options         | audio
arriba    | sí | index 7  | banner          | -
atras     | sí | index 6  | none            | -
''');

  table('opciones de directo', live, ['ok'], '''
arriba    | sí | -        | none            | -
abajo     | sí | -        | options         | audio
der       | sí | -        | options         | subs
canal+    | sí | index 6  | options         | audio
atras     | sí | -        | none            | -
''');

  table('lista de canales', live, ['izq'], '''
abajo     | sí | -        | panel channels  | item_6
arriba    | sí | -        | panel channels  | item_4
canal-    | sí | -        | panel channels  | item_12
ok        | sí | -        | banner          | -
der       | sí | -        | none            | -
izq       | sí | -        | panel channels  | item_5
atras     | sí | -        | none            | -
guia      | sí | -        | none            | -
''');
}
