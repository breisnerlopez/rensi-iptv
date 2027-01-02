import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/interlaced_copy.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/escenario_directo.dart';

// Canal entrelazado por copia: la DECISIÓN y la MEMORIA, alimentadas por lo
// que el relevo detecta de verdad en el flujo del proveedor simulado.
//
// El cambio de salida en sí (que pinte mpv en el plano de la TV) necesita el
// plano de vídeo de Android, que aquí no existe: eso lo cubre
// test/playback/player_widget_plane_test.dart con el lado nativo simulado.
void main() {
  escenario(
      'entrelazado',
      'canal 1080 entrelazado y canal 720p progresivo: el relevo lo dice '
          'antes de que haya imagen, la decisión es «por copia» solo para el '
          'entrelazado, se recuerda por canal sin guardar su dirección, y '
          'sin plano de vídeo no se toca la salida', (t, r) async {
    final p = ProveedorSimulado(programa: Programa.i1080(), rafaga: 10)
      ..programas['2'] = Programa.p720();
    final d = CanalSimulado(t, p, canales: 2);
    await d.empieza(imagen: 0.2);
    final campos1 = lineas('campos');
    expect(campos1, hasLength(1), reason: 'se sabe antes de la primera imagen');
    expect(campos1.single,
        allOf(contains('entrelazado=1'), contains('alto=1088'), contains('primero=1')));
    d.seVe(await d.mira(dura(3, 60)));
    expect(await d.texto('video-dec-params/h'), '1080');
    expect(await d.texto('deinterlace'), 'yes');

    // La decisión, con lo detectado: en una TV con el decodificador directo
    // al plano, un solo cambio a que pinte mpv; y ya por copia, ninguno.
    InterlacedMove mueve(bool entrelazado,
            {bool directo = false, bool copia = false, bool movido = false}) =>
        interlacedMove(
            allowed: true,
            interlaced: entrelazado,
            onDirect: directo,
            onCopy: copia,
            first: true,
            moved: movido);
    final uno = d.cola(d.contenido(''), '')[0], dos = d.cola(uno, '')[1];
    final es1 = campos1.single.contains('entrelazado=1');
    expect(mueve(es1, directo: true), InterlacedMove.toCopy);
    expect(mueve(es1, directo: true, movido: true), InterlacedMove.none);
    expect(mueve(es1, copia: true), InterlacedMove.none);

    // Aquí no hay plano: la app no cambia la salida ni apunta nada.
    final prefs = await SharedPreferences.getInstance();
    expect(lineas('entrelazado modo='), isEmpty);
    expect(prefs.getStringList('interlaced_channels') ?? const [], isEmpty);

    // La memoria: se apunta el canal y la próxima vez abre ya por copia.
    final clave1 = PlayerLinks.recallKey(uno), clave2 = PlayerLinks.recallKey(dos);
    await InterlacedChannels.note(clave1, interlaced: es1);
    expect(await InterlacedCopy.remembered(clave1, decoder: 'auto', isLive: true),
        isTrue);
    expect(await InterlacedCopy.remembered(clave2, decoder: 'auto', isLive: true),
        isFalse, reason: 'por canal');
    expect(await InterlacedCopy.remembered(clave1, decoder: 'hw_direct', isLive: true),
        isFalse, reason: 'quien eligió decodificador a mano, manda');
    final guardado = prefs.getStringList('interlaced_channels')!.join(' ');
    for (final no in [ProveedorSimulado.usuario, ProveedorSimulado.clave, '127.0.0.1']) {
      expect(guardado, isNot(contains(no)),
          reason: 'se guarda un resumen del canal, nunca su dirección');
    }

    // El otro canal es progresivo: su veredicto es el contrario, y si se
    // recordaba entrelazado se olvida y vuelve al directo.
    EventBus().emit('player_content_item_index_changed', 1);
    await d.mira(15, listo: () => lineas('campos').length >= 2);
    d.seVe(await d.mira(dura(2.5, 60)));
    final campos2 = lineas('campos');
    expect(campos2, hasLength(2));
    expect(campos2.last,
        allOf(contains('entrelazado=0'), contains('alto=720'), contains('primero=1')));
    expect(await d.texto('video-dec-params/h'), '720');
    final es2 = campos2.last.contains('entrelazado=1');
    expect(mueve(es2, directo: true), InterlacedMove.none);
    expect(mueve(es2, copia: true), InterlacedMove.toDirect);
    await InterlacedChannels.note(clave2, interlaced: true); // de otra vez
    await InterlacedChannels.note(clave2, interlaced: es2);
    expect(await InterlacedCopy.remembered(clave2, decoder: 'auto', isLive: true),
        isFalse, reason: 'ya no lo es: se olvida');
    expect(await InterlacedCopy.remembered(clave1, decoder: 'auto', isLive: true),
        isTrue);

    r.addAll({
      ...d.cuenta(),
      'canal_1': campos1.single.split(' campos ').last,
      'canal_2': campos2.last.split(' campos ').last,
    });
    expect(p.maxALaVez, 1);
    expect(d.error(), isFalse);
    expect(d.recargas, 0);
    await d.termina();
  });
}
