// Tabla estado × tecla (PLAN §4.3) sobre el doble del reproductor.
//
// Cada fila: tecla | consumida | órdenes al reproductor | capa | foco | aviso
//
// Los estados «completos» tienen que decir qué hace CADA tecla del mando: la
// última prueba falla si falta una celda o si se añade una tecla al mapa sin
// ponerla aquí.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/player_key_map.dart';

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
  'estrella': LogicalKeyboardKey.browserFavorites,
  'asterisco': LogicalKeyboardKey.asterisk,
  'livetv': LogicalKeyboardKey.tv,
  'rojo': LogicalKeyboardKey.colorF0Red,
  'verde': LogicalKeyboardKey.colorF1Green,
  'amarillo': LogicalKeyboardKey.colorF2Yellow,
  'azul': LogicalKeyboardKey.colorF3Blue,
  'playpausa': LogicalKeyboardKey.mediaPlayPause,
  'espacio': LogicalKeyboardKey.space,
  'retroceso': LogicalKeyboardKey.mediaRewind,
  'pasoAdelante': LogicalKeyboardKey.mediaStepForward,
  'pasoAtras': LogicalKeyboardKey.mediaStepBackward,
  'anterior': LogicalKeyboardKey.mediaTrackPrevious,
  'ultimo': LogicalKeyboardKey.mediaLast,
  'audio': LogicalKeyboardKey.mediaAudioTrack,
  'cc': LogicalKeyboardKey.closedCaptionToggle,
  'letraM': LogicalKeyboardKey.keyM,
  'letraA': LogicalKeyboardKey.keyA,
  'letraI': LogicalKeyboardKey.keyI,
  'pagina+': LogicalKeyboardKey.pageUp,
  'pagina-': LogicalKeyboardKey.pageDown,
};

const _print = bool.fromEnvironment('TABLA_IMPRIME');
final Map<String, Set<String>> _covered = {};

/// `flutter_test` solo sabe la tecla física de algunas teclas lógicas.
final physical = <LogicalKeyboardKey, PhysicalKeyboardKey>{
  LogicalKeyboardKey.goBack: PhysicalKeyboardKey.escape,
  LogicalKeyboardKey.guide: PhysicalKeyboardKey.select,
  LogicalKeyboardKey.asterisk: PhysicalKeyboardKey.digit8,
};

PhysicalKeyboardKey? _physicalOf(LogicalKeyboardKey k) =>
    physical[k] ??
    // Las demás teclas de mando sin tecla física conocida: cualquiera vale.
    (k.keyId > 0x100000000 && !_arrows.contains(k) ? PhysicalKeyboardKey.f1 : null);

final _arrows = {
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
};

Future<bool> press(WidgetTester t, String name) async {
  final k = keys[name]!;
  final p = _physicalOf(k);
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
  String rows, {
  Future<void> Function(WidgetTester t, ControlsHarness h, FakeControlsDelegate d)?
      prepare,
}) {
  final lines = _print
      ? [for (final k in keys.keys) '$k | - | - | - | -']
      : rows.trim().split('\n');
  _covered[state] = {for (final l in lines) l.split('|').first.trim()};
  for (final line in lines) {
    final c = [for (final x in line.split('|')) x.trim()];
    testWidgets('$state + ${c[0]}', (t) async {
      final d = create();
      final h = await ControlsHarness.pump(t, d);
      for (final s in steps) {
        await press(t, s);
      }
      await prepare?.call(t, h, d);
      d.log.clear();
      h.c.clearToast();
      final used = await press(t, c[0]);
      await t.pump(const Duration(milliseconds: 400)); // zapping
      final log = d.log.where((x) => !x.startsWith('epg')).join(', ');
      final layer = h.c.panelKind == null
          ? h.c.layer.name
          : 'panel ${h.c.panelKind!.name}';
      final cells = [
        used ? 'sí' : 'no',
        log.isEmpty ? '-' : log,
        layer,
        h.c.focusId ?? '-',
        // El aviso solo se anota si es lo único que pasa.
        if (log.isEmpty && h.c.toast != null) h.c.toast!.text,
      ];
      if (_print) {
        // ignore: avoid_print
        print('@@$state@@${c[0].padRight(12)} | ${cells.join(' | ')}');
      } else {
        expect(cells.join(' | '), c.sublist(1).join(' | '));
      }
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
ok           | sí | pause      | transport       | play
okLargo      | sí | -          | options         | audio
arriba       | sí | -          | transport       | play
abajo        | sí | -          | options         | audio
izq          | sí | -          | transport       | bar
der          | sí | -          | transport       | bar
atras        | no | -          | none            | -
menu         | sí | -          | options         | audio
canal+       | sí | -          | none            | -          | Es una película: no hay más episodios
canal-       | sí | -          | none            | -          | Es una película: no hay más episodios
guia         | sí | -          | panel audio     | audio_auto
info         | sí | -          | transport       | play
dos          | sí | -          | transport       | bar
play         | sí | play       | transport       | play
pausa        | sí | pause      | transport       | play
avance       | sí | -          | transport       | bar
siguiente    | sí | -          | none            | -          | Es una película: no hay más episodios
stop         | sí | exit       | none            | -
volumen      | no | -          | none            | -
estrella     | sí | favorite   | none            | -
asterisco    | sí | favorite   | none            | -
livetv       | sí | -          | none            | -          | No disponible en este vídeo
rojo         | sí | -          | panel audio     | audio_auto
verde        | sí | -          | panel subtitles | subs_off
amarillo     | sí | favorite   | none            | -
azul         | sí | -          | panel info      | -
playpausa    | sí | pause      | transport       | play
espacio      | sí | pause      | transport       | play
retroceso    | sí | -          | transport       | bar
pasoAdelante | sí | -          | transport       | bar
pasoAtras    | sí | -          | transport       | bar
anterior     | sí | -          | none            | -          | Es una película: no hay más episodios
ultimo       | no | -          | none            | -
audio        | sí | -          | panel audio     | audio_auto
cc           | sí | subs 3     | none            | -
letraM       | sí | -          | options         | audio
letraA       | sí | -          | panel audio     | audio_auto
letraI       | sí | -          | panel info      | -
pagina+      | no | -          | none            | -
pagina-      | no | -          | none            | -
''');

  // Se está viendo el segundo episodio, pasado el minuto 10: CH▼ vuelve al
  // principio del episodio antes que al anterior.
  table('serie limpia', series, [], '''
ok           | sí | pause      | transport       | play
okLargo      | sí | -          | options         | audio
arriba       | sí | -          | transport       | play
abajo        | sí | -          | options         | audio
izq          | sí | -          | transport       | bar
der          | sí | -          | transport       | bar
atras        | no | -          | none            | -
menu         | sí | -          | options         | audio
canal+       | sí | index 2    | none            | -
canal-       | sí | index 0    | none            | -
guia         | sí | -          | panel audio     | audio_auto
info         | sí | -          | transport       | play
dos          | sí | -          | transport       | bar
play         | sí | play       | transport       | play
pausa        | sí | pause      | transport       | play
avance       | sí | -          | transport       | bar
siguiente    | sí | index 2    | none            | -
stop         | sí | exit       | none            | -
volumen      | no | -          | none            | -
estrella     | sí | favorite   | none            | -
asterisco    | sí | favorite   | none            | -
livetv       | sí | -          | none            | -          | No disponible en este vídeo
rojo         | sí | -          | panel audio     | audio_auto
verde        | sí | -          | panel subtitles | subs_off
amarillo     | sí | favorite   | none            | -
azul         | sí | -          | panel info      | -
playpausa    | sí | pause      | transport       | play
espacio      | sí | pause      | transport       | play
retroceso    | sí | -          | transport       | bar
pasoAdelante | sí | -          | transport       | bar
pasoAtras    | sí | -          | transport       | bar
anterior     | sí | index 0    | none            | -
ultimo       | no | -          | none            | -
audio        | sí | -          | panel audio     | audio_auto
cc           | sí | subs 3     | none            | -
letraM       | sí | -          | options         | audio
letraA       | sí | -          | panel audio     | audio_auto
letraI       | sí | -          | panel info      | -
pagina+      | no | -          | none            | -
pagina-      | no | -          | none            | -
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
ok           | sí | -          | options         | audio
okLargo      | sí | favorite   | none            | -
arriba       | sí | index 6    | banner          | -
abajo        | sí | index 4    | banner          | -
izq          | sí | -          | panel channels  | item_5
der          | sí | index 9    | banner          | -
atras        | no | -          | none            | -
menu         | sí | -          | options         | audio
canal+       | sí | index 6    | banner          | -
canal-       | sí | index 4    | banner          | -
guia         | sí | -          | panel channels  | item_5
info         | sí | -          | options         | audio
dos          | sí | -          | none            | -
play         | sí | play       | banner          | -
pausa        | sí | pause      | banner          | -
avance       | no | -          | none            | -
siguiente    | sí | index 6    | banner          | -
stop         | sí | exit       | none            | -
volumen      | no | -          | none            | -
estrella     | sí | favorite   | none            | -
asterisco    | sí | favorite   | none            | -
livetv       | sí | index 9    | banner          | -
rojo         | sí | -          | panel audio     | audio_auto
verde        | sí | -          | panel subtitles | subs_off
amarillo     | sí | favorite   | none            | -
azul         | sí | -          | panel info      | -
playpausa    | sí | pause      | banner          | -
espacio      | sí | pause      | banner          | -
retroceso    | no | -          | none            | -
pasoAdelante | no | -          | none            | -
pasoAtras    | no | -          | none            | -
anterior     | sí | index 4    | banner          | -
ultimo       | sí | index 9    | banner          | -
audio        | sí | -          | panel audio     | audio_auto
cc           | sí | subs 3     | none            | -
letraM       | sí | -          | options         | audio
letraA       | sí | -          | panel audio     | audio_auto
letraI       | sí | -          | panel info      | -
pagina+      | sí | index 6    | banner          | -
pagina-      | sí | index 4    | banner          | -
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

  // --- Estados en los que manda otra cosa: tabla completa ---------------------

  Future<void> dimmed(WidgetTester t, ControlsHarness h, FakeControlsDelegate d) async {
    d.pause();
    await t.pump(const Duration(minutes: 5, seconds: 1));
  }

  table('pausa larga', movie, [], prepare: dimmed, '''
ok           | sí | play       | transport       | play
okLargo      | sí | play       | transport       | play
arriba       | sí | -          | transport       | play
abajo        | sí | -          | transport       | play
izq          | sí | -          | transport       | play
der          | sí | -          | transport       | play
atras        | sí | -          | transport       | play
menu         | sí | -          | options         | audio
canal+       | sí | -          | transport       | play       | Es una película: no hay más episodios
canal-       | sí | -          | transport       | play       | Es una película: no hay más episodios
guia         | sí | -          | panel audio     | audio_auto
info         | sí | -          | transport       | play
dos          | sí | -          | transport       | play
play         | sí | play       | transport       | play
pausa        | sí | -          | transport       | play
avance       | sí | -          | transport       | bar
siguiente    | sí | -          | transport       | play       | Es una película: no hay más episodios
stop         | sí | exit       | transport       | play
volumen      | no | -          | dimmed          | -
estrella     | sí | favorite   | transport       | play
asterisco    | sí | favorite   | transport       | play
livetv       | sí | -          | transport       | play       | No disponible en este vídeo
rojo         | sí | -          | panel audio     | audio_auto
verde        | sí | -          | panel subtitles | subs_off
amarillo     | sí | favorite   | transport       | play
azul         | sí | -          | panel info      | -
playpausa    | sí | play       | transport       | play
espacio      | sí | play       | transport       | play
retroceso    | sí | -          | transport       | bar
pasoAdelante | sí | -          | transport       | bar
pasoAtras    | sí | -          | transport       | bar
anterior     | sí | -          | transport       | play       | Es una película: no hay más episodios
ultimo       | no | -          | dimmed          | -
audio        | sí | -          | panel audio     | audio_auto
cc           | sí | subs 3     | transport       | play
letraM       | sí | -          | options         | audio
letraA       | sí | -          | panel audio     | audio_auto
letraI       | sí | -          | panel info      | -
pagina+      | no | -          | dimmed          | -
pagina-      | no | -          | dimmed          | -
''');

  table('¿Sigues ahí?', series, [], prepare: (t, h, d) async {
    for (var i = 0; i < 3; i++) {
      d.autoAdvance();
      await t.pump();
    }
  }, '''
ok           | sí | play       | none            | -
okLargo      | sí | play       | none            | -
arriba       | sí | -          | stillThere      | exit
abajo        | sí | -          | stillThere      | exit
izq          | sí | -          | stillThere      | exit
der          | sí | -          | stillThere      | exit
atras        | sí | exit       | stillThere      | continue
menu         | sí | -          | stillThere      | continue
canal+       | sí | -          | stillThere      | continue
canal-       | sí | -          | stillThere      | continue
guia         | sí | -          | stillThere      | continue
info         | sí | -          | stillThere      | continue
dos          | sí | -          | stillThere      | continue
play         | sí | play       | none            | -
pausa        | sí | -          | stillThere      | continue
avance       | sí | -          | stillThere      | continue
siguiente    | sí | -          | stillThere      | continue
stop         | sí | exit       | stillThere      | continue
volumen      | no | -          | stillThere      | continue
estrella     | sí | -          | stillThere      | continue
asterisco    | sí | -          | stillThere      | continue
livetv       | sí | -          | stillThere      | continue
rojo         | sí | -          | stillThere      | continue
verde        | sí | -          | stillThere      | continue
amarillo     | sí | -          | stillThere      | continue
azul         | sí | -          | stillThere      | continue
playpausa    | sí | play       | none            | -
espacio      | sí | play       | none            | -
retroceso    | sí | -          | stillThere      | continue
pasoAdelante | sí | -          | stillThere      | continue
pasoAtras    | sí | -          | stillThere      | continue
anterior     | sí | -          | stillThere      | continue
ultimo       | no | -          | stillThere      | continue
audio        | sí | -          | stillThere      | continue
cc           | sí | -          | stillThere      | continue
letraM       | sí | -          | stillThere      | continue
letraA       | sí | -          | stillThere      | continue
letraI       | sí | -          | stillThere      | continue
pagina+      | no | -          | stillThere      | continue
pagina-      | no | -          | stillThere      | continue
''');

  table('tarjeta de siguiente episodio', series, [], prepare: (t, h, d) async {
    d.at(const Duration(minutes: 49, seconds: 40));
    await t.pump();
  }, '''
ok           | sí | index 2    | none            | -
okLargo      | sí | index 2    | none            | -
arriba       | sí | -          | transport       | play
abajo        | sí | -          | options         | audio
izq          | sí | -          | none            | now
der          | sí | -          | none            | cancel
atras        | sí | auto false | none            | -
menu         | sí | -          | options         | audio
canal+       | sí | index 2    | none            | -
canal-       | sí | index 0    | none            | -
guia         | sí | -          | panel audio     | audio_auto
info         | sí | -          | transport       | play
dos          | sí | -          | transport       | bar
play         | sí | play       | transport       | play
pausa        | sí | pause      | transport       | play
avance       | sí | -          | transport       | bar
siguiente    | sí | index 2    | none            | -
stop         | sí | exit       | none            | now
volumen      | no | -          | none            | now
estrella     | sí | favorite   | none            | now
asterisco    | sí | favorite   | none            | now
livetv       | sí | -          | none            | now        | No disponible en este vídeo
rojo         | sí | -          | panel audio     | audio_auto
verde        | sí | -          | panel subtitles | subs_off
amarillo     | sí | favorite   | none            | now
azul         | sí | -          | panel info      | -
playpausa    | sí | pause      | transport       | play
espacio      | sí | pause      | transport       | play
retroceso    | sí | -          | transport       | bar
pasoAdelante | sí | -          | transport       | bar
pasoAtras    | sí | -          | transport       | bar
anterior     | sí | index 0    | none            | -
ultimo       | no | -          | none            | now
audio        | sí | -          | panel audio     | audio_auto
cc           | sí | subs 3     | none            | now
letraM       | sí | -          | options         | audio
letraA       | sí | -          | panel audio     | audio_auto
letraI       | sí | -          | panel info      | -
pagina+      | no | -          | none            | now
pagina-      | no | -          | none            | now
''');

  table('directo en pausa', live, ['pausa'], '''
ok           | sí | live       | banner          | -
okLargo      | sí | live       | banner          | -
arriba       | sí | index 6    | banner          | -
abajo        | sí | index 4    | banner          | -
izq          | sí | -          | panel channels  | item_5
der          | sí | index 9    | banner          | -
atras        | sí | -          | none            | -
menu         | sí | -          | options         | go_live
canal+       | sí | index 6    | banner          | -
canal-       | sí | index 4    | banner          | -
guia         | sí | -          | panel channels  | item_5
info         | sí | -          | options         | go_live
dos          | sí | -          | banner          | -
play         | sí | live       | banner          | -
pausa        | sí | -          | banner          | -
avance       | no | -          | banner          | -
siguiente    | sí | index 6    | banner          | -
stop         | sí | exit       | banner          | -
volumen      | no | -          | banner          | -
estrella     | sí | favorite   | banner          | -
asterisco    | sí | favorite   | banner          | -
livetv       | sí | index 9    | banner          | -
rojo         | sí | -          | panel audio     | audio_auto
verde        | sí | -          | panel subtitles | subs_off
amarillo     | sí | favorite   | banner          | -
azul         | sí | -          | panel info      | -
playpausa    | sí | live       | banner          | -
espacio      | sí | live       | banner          | -
retroceso    | no | -          | banner          | -
pasoAdelante | no | -          | banner          | -
pasoAtras    | no | -          | banner          | -
anterior     | sí | index 4    | banner          | -
ultimo       | sí | index 9    | banner          | -
audio        | sí | -          | panel audio     | audio_auto
cc           | sí | subs 3     | banner          | -
letraM       | sí | -          | options         | go_live
letraA       | sí | -          | panel audio     | audio_auto
letraI       | sí | -          | panel info      | -
pagina+      | sí | index 6    | banner          | -
pagina-      | sí | index 4    | banner          | -
''');

  Future<void> loading(WidgetTester t, ControlsHarness h, FakeControlsDelegate d) async {
    d.phase = PlayerPhase.loading;
  }

  Future<void> error(WidgetTester t, ControlsHarness h, FakeControlsDelegate d) async {
    d.phase = PlayerPhase.error;
  }

  table('película cargando', movie, [], prepare: loading, '''
ok           | sí | startNow   | none            | -
okLargo      | sí | startNow   | none            | -
arriba       | sí | -          | none            | -
abajo        | sí | -          | none            | -
izq          | sí | -          | none            | -
der          | sí | -          | none            | -
atras        | no | -          | none            | -
menu         | sí | -          | none            | -
canal+       | sí | -          | none            | -
canal-       | sí | -          | none            | -
guia         | sí | -          | none            | -
info         | sí | -          | none            | -
dos          | sí | -          | none            | -
play         | sí | -          | none            | -
pausa        | sí | -          | none            | -
avance       | sí | -          | none            | -
siguiente    | sí | -          | none            | -
stop         | sí | exit       | none            | -
volumen      | no | -          | none            | -
estrella     | sí | -          | none            | -
asterisco    | sí | -          | none            | -
livetv       | sí | -          | none            | -
rojo         | sí | -          | none            | -
verde        | sí | -          | none            | -
amarillo     | sí | -          | none            | -
azul         | sí | -          | none            | -
playpausa    | sí | -          | none            | -
espacio      | sí | -          | none            | -
retroceso    | sí | -          | none            | -
pasoAdelante | sí | -          | none            | -
pasoAtras    | sí | -          | none            | -
anterior     | sí | -          | none            | -
ultimo       | no | -          | none            | -
audio        | sí | -          | none            | -
cc           | sí | -          | none            | -
letraM       | sí | -          | none            | -
letraA       | sí | -          | none            | -
letraI       | sí | -          | none            | -
pagina+      | no | -          | none            | -
pagina-      | no | -          | none            | -
''');
  table('directo cargando', live, [], prepare: loading, '''
ok           | sí | startNow   | none            | -
okLargo      | sí | startNow   | none            | -
arriba       | sí | index 6    | none            | -
abajo        | sí | index 4    | none            | -
izq          | sí | -          | none            | -
der          | sí | index 9    | none            | -
atras        | no | -          | none            | -
menu         | sí | -          | none            | -
canal+       | sí | index 6    | none            | -
canal-       | sí | index 4    | none            | -
guia         | sí | -          | none            | -
info         | sí | -          | none            | -
dos          | sí | -          | none            | -
play         | sí | -          | none            | -
pausa        | sí | -          | none            | -
avance       | no | -          | none            | -
siguiente    | sí | index 6    | none            | -
stop         | sí | exit       | none            | -
volumen      | no | -          | none            | -
estrella     | sí | -          | none            | -
asterisco    | sí | -          | none            | -
livetv       | sí | index 9    | none            | -
rojo         | sí | -          | none            | -
verde        | sí | -          | none            | -
amarillo     | sí | -          | none            | -
azul         | sí | -          | none            | -
playpausa    | sí | -          | none            | -
espacio      | sí | -          | none            | -
retroceso    | no | -          | none            | -
pasoAdelante | no | -          | none            | -
pasoAtras    | no | -          | none            | -
anterior     | sí | index 4    | none            | -
ultimo       | sí | index 9    | none            | -
audio        | sí | -          | none            | -
cc           | sí | -          | none            | -
letraM       | sí | -          | none            | -
letraA       | sí | -          | none            | -
letraI       | sí | -          | none            | -
pagina+      | sí | index 6    | none            | -
pagina-      | sí | index 4    | none            | -
''');
  table('película con error', movie, [], prepare: error, '''
ok           | no | -          | none            | -
okLargo      | no | -          | none            | -
arriba       | sí | -          | none            | -
abajo        | sí | -          | none            | -
izq          | sí | -          | none            | -
der          | sí | -          | none            | -
atras        | no | -          | none            | -
menu         | no | -          | none            | -
canal+       | no | -          | none            | -
canal-       | no | -          | none            | -
guia         | no | -          | none            | -
info         | no | -          | none            | -
dos          | no | -          | none            | -
play         | no | -          | none            | -
pausa        | no | -          | none            | -
avance       | no | -          | none            | -
siguiente    | no | -          | none            | -
stop         | sí | exit       | none            | -
volumen      | no | -          | none            | -
estrella     | no | -          | none            | -
asterisco    | no | -          | none            | -
livetv       | no | -          | none            | -
rojo         | no | -          | none            | -
verde        | no | -          | none            | -
amarillo     | no | -          | none            | -
azul         | no | -          | none            | -
playpausa    | no | -          | none            | -
espacio      | no | -          | none            | -
retroceso    | no | -          | none            | -
pasoAdelante | no | -          | none            | -
pasoAtras    | no | -          | none            | -
anterior     | no | -          | none            | -
ultimo       | no | -          | none            | -
audio        | no | -          | none            | -
cc           | no | -          | none            | -
letraM       | no | -          | none            | -
letraA       | no | -          | none            | -
letraI       | no | -          | none            | -
pagina+      | no | -          | none            | -
pagina-      | no | -          | none            | -
''');
  table('canal con error', live, [], prepare: error, '''
ok           | no | -          | none            | -
okLargo      | no | -          | none            | -
arriba       | sí | index 6    | banner          | -
abajo        | sí | index 4    | banner          | -
izq          | sí | -          | panel channels  | item_5
der          | sí | index 9    | banner          | -
atras        | no | -          | none            | -
menu         | no | -          | none            | -
canal+       | sí | index 6    | banner          | -
canal-       | sí | index 4    | banner          | -
guia         | sí | -          | panel channels  | item_5
info         | no | -          | none            | -
dos          | sí | -          | none            | -
play         | no | -          | none            | -
pausa        | no | -          | none            | -
avance       | no | -          | none            | -
siguiente    | sí | index 6    | banner          | -
stop         | sí | exit       | none            | -
volumen      | no | -          | none            | -
estrella     | no | -          | none            | -
asterisco    | no | -          | none            | -
livetv       | sí | index 9    | banner          | -
rojo         | no | -          | none            | -
verde        | no | -          | none            | -
amarillo     | no | -          | none            | -
azul         | no | -          | none            | -
playpausa    | no | -          | none            | -
espacio      | no | -          | none            | -
retroceso    | no | -          | none            | -
pasoAdelante | no | -          | none            | -
pasoAtras    | no | -          | none            | -
anterior     | sí | index 4    | banner          | -
ultimo       | sí | index 9    | banner          | -
audio        | no | -          | none            | -
cc           | no | -          | none            | -
letraM       | no | -          | none            | -
letraA       | no | -          | none            | -
letraI       | no | -          | none            | -
pagina+      | sí | index 6    | banner          | -
pagina-      | sí | index 4    | banner          | -
''');

  test('ninguna celda sin definir', () {
    const complete = [
      'película limpia',
      'serie limpia',
      'directo limpio',
      'pausa larga',
      '¿Sigues ahí?',
      'tarjeta de siguiente episodio',
      'directo en pausa',
      'película cargando',
      'directo cargando',
      'película con error',
      'canal con error',
    ];
    for (final state in complete) {
      expect(keys.keys.toSet().difference(_covered[state]!), isEmpty, reason: state);
    }
    // Y toda tecla con acción está en la lista de teclas de estas tablas.
    for (final context in PlayerKeyContext.values) {
      expect(boundKeys(context).difference(keys.values.toSet()), isEmpty,
          reason: context.name);
    }
  });
}
