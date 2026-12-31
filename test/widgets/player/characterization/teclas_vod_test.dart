// Tabla estado × tecla en TV: películas y series.
// Formato de las filas: ver `tabla.dart`. Describe lo que hace HOY el
// reproductor, también lo que parece un defecto.
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';
import 'tabla.dart';

void main() {
  setUpAll(PlayerBench.prepara);

  // CARACTERIZACIÓN: cambiará con «controles»
  // ARRIBA y ABAJO no hacen nada visible (los consume la navegación de foco de
  // Flutter, que no encuentra destino). MENU abre ajustes porque no hay cola.
  // `mediaPlay` y `mediaPause` ALTERNAN: «play» sobre un vídeo en marcha lo pausa.
  tabla('película reproduciendo', peliculaReproduciendo, '''
arriba     | sí | - | - | mando | ▶
abajo      | sí | - | - | mando | ▶
izq        | sí | seek 590s, play | mini-barra | mando | ▶
der        | sí | seek 610s, play | mini-barra | mando | ▶
ok         | sí | - | mini-barra | mando | ▶
okLargo    | sí | - | ajustes | cerrar | ▶
atras      | no | - | aviso-salir | mando | ▶
menu       | sí | - | ajustes | cerrar | ▶
canalMas   | sí | - | - | mando | ▶
canalMenos | sí | - | - | mando | ▶
guia       | no | - | - | mando | ▶
playPausa  | sí | alternar | panel-pausa | mando | ⏸
play       | sí | alternar | panel-pausa | mando | ⏸
pausa      | sí | alternar | panel-pausa | mando | ⏸
avance     | sí | seek 610s, play | mini-barra | mando | ▶
retroceso  | sí | seek 590s, play | mini-barra | mando | ▶
stop       | no | - | - | mando | ▶
siguiente  | no | - | - | mando | ▶
audio      | sí | - | ajustes | cerrar | ▶
info       | sí | - | ajustes | cerrar | ▶
letraI     | sí | - | info | cerrar | ▶
dos        | no | - | - | mando | ▶
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  // Se abrió el episodio 2 de 3. CH▲/CH▼ cambian de episodio sin confirmar.
  tabla('serie reproduciendo', serieReproduciendo, '''
arriba     | sí | - | - | mando | ▶
abajo      | sí | - | - | mando | ▶
izq        | sí | seek 590s, play | mini-barra | mando | ▶
der        | sí | seek 610s, play | mini-barra | mando | ▶
ok         | sí | - | mini-barra | mando | ▶
okLargo    | sí | - | ajustes | cerrar | ▶
atras      | no | - | aviso-salir | mando | ▶
menu       | sí | - | lista 2 / 3 | mando | ▶
canalMas   | sí | jump 3/3 | - | mando | ▶
canalMenos | sí | jump 1/3 | - | mando | ▶
guia       | no | - | - | mando | ▶
playPausa  | sí | alternar | panel-pausa | mando | ⏸
play       | sí | alternar | panel-pausa | mando | ⏸
pausa      | sí | alternar | panel-pausa | mando | ⏸
avance     | sí | seek 610s, play | mini-barra | mando | ▶
retroceso  | sí | seek 590s, play | mini-barra | mando | ▶
stop       | no | - | - | mando | ▶
siguiente  | no | - | - | mando | ▶
audio      | sí | - | ajustes | cerrar | ▶
info       | sí | - | lista 2 / 3 | mando | ▶
letraI     | sí | - | info | cerrar | ▶
dos        | sí | - | numero 2 | mando | ▶
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  // Un salto en pausa mueve la posición pero NO reanuda ni muestra la mini barra.
  tabla('película en pausa', peliculaPausada, '''
arriba     | sí | - | panel-pausa | mando | ⏸
abajo      | sí | - | panel-pausa | mando | ⏸
izq        | sí | seek 590s | panel-pausa | mando | ⏸
der        | sí | seek 610s | panel-pausa | mando | ⏸
ok         | sí | alternar | - | mando | ▶
okLargo    | sí | - | ajustes | cerrar | ⏸
atras      | no | - | panel-pausa+aviso-salir | mando | ⏸
menu       | sí | - | ajustes | cerrar | ⏸
canalMas   | sí | - | panel-pausa | mando | ⏸
canalMenos | sí | - | panel-pausa | mando | ⏸
guia       | no | - | panel-pausa | mando | ⏸
playPausa  | sí | alternar | mini-barra | mando | ▶
play       | sí | alternar | mini-barra | mando | ▶
pausa      | sí | alternar | mini-barra | mando | ▶
avance     | sí | seek 610s | panel-pausa | mando | ⏸
retroceso  | sí | seek 590s | panel-pausa | mando | ⏸
stop       | no | - | panel-pausa | mando | ⏸
siguiente  | no | - | panel-pausa | mando | ⏸
audio      | sí | - | ajustes | cerrar | ⏸
info       | sí | - | ajustes | cerrar | ⏸
letraI     | sí | - | info | cerrar | ⏸
dos        | no | - | panel-pausa | mando | ⏸
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  tabla('serie en pausa', seriePausada, '''
arriba     | sí | - | panel-pausa | mando | ⏸
abajo      | sí | - | panel-pausa | siguiente | ⏸
izq        | sí | seek 590s | panel-pausa | mando | ⏸
der        | sí | seek 610s | panel-pausa | mando | ⏸
ok         | sí | alternar | - | mando | ▶
okLargo    | sí | - | ajustes | cerrar | ⏸
atras      | no | - | panel-pausa+aviso-salir | mando | ⏸
menu       | sí | - | lista 2 / 3 | mando | ⏸
canalMas   | sí | jump 3/3 | - | mando | ▶
canalMenos | sí | jump 1/3 | - | mando | ▶
guia       | no | - | panel-pausa | mando | ⏸
playPausa  | sí | alternar | mini-barra | mando | ▶
play       | sí | alternar | mini-barra | mando | ▶
pausa      | sí | alternar | mini-barra | mando | ▶
avance     | sí | seek 610s | panel-pausa | mando | ⏸
retroceso  | sí | seek 590s | panel-pausa | mando | ⏸
stop       | no | - | panel-pausa | mando | ⏸
siguiente  | no | - | panel-pausa | mando | ⏸
audio      | sí | - | ajustes | cerrar | ⏸
info       | sí | - | lista 2 / 3 | mando | ⏸
letraI     | sí | - | info | cerrar | ⏸
dos        | sí | - | panel-pausa+numero 2 | mando | ⏸
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  // OK largo salta de episodio (no abre ajustes): actúa al soltar.
  // ATRÁS devuelve el foco al mando y, con la misma pulsación, arma la salida.
  tabla('serie en pausa, foco en «Siguiente episodio»', seriePausadaEnSiguiente, '''
arriba     | sí | - | panel-pausa | mando | ⏸
abajo      | sí | - | panel-pausa | siguiente | ⏸
izq        | sí | seek 590s | panel-pausa | siguiente | ⏸
der        | sí | seek 610s | panel-pausa | siguiente | ⏸
ok         | sí | jump 3/3 | - | mando | ▶
okLargo    | sí | jump 3/3 | - | mando | ▶
atras      | no | - | panel-pausa+aviso-salir | mando | ⏸
menu       | sí | - | lista 2 / 3 | mando | ⏸
canalMas   | sí | jump 3/3 | - | mando | ▶
canalMenos | sí | jump 1/3 | - | mando | ▶
guia       | no | - | panel-pausa | siguiente | ⏸
playPausa  | sí | alternar | mini-barra | mando | ▶
play       | sí | alternar | mini-barra | mando | ▶
pausa      | sí | alternar | mini-barra | mando | ▶
avance     | sí | seek 610s | panel-pausa | siguiente | ⏸
retroceso  | sí | seek 590s | panel-pausa | siguiente | ⏸
stop       | no | - | panel-pausa | siguiente | ⏸
siguiente  | no | - | panel-pausa | siguiente | ⏸
audio      | sí | - | ajustes | cerrar | ⏸
info       | sí | - | lista 2 / 3 | mando | ⏸
letraI     | sí | - | info | cerrar | ⏸
dos        | sí | - | panel-pausa+numero 2 | siguiente | ⏸
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  tabla('película con mini barra', peliculaConMiniBarra, '''
arriba     | sí | - | mini-barra | mando | ▶
abajo      | sí | - | mini-barra | mando | ▶
izq        | sí | seek 590s, play | mini-barra | mando | ▶
der        | sí | seek 610s, play | mini-barra | mando | ▶
ok         | sí | alternar | panel-pausa | mando | ⏸
okLargo    | sí | - | mini-barra+ajustes | cerrar | ▶
atras      | no | - | mini-barra+aviso-salir | mando | ▶
menu       | sí | - | mini-barra+ajustes | cerrar | ▶
canalMas   | sí | - | mini-barra | mando | ▶
canalMenos | sí | - | mini-barra | mando | ▶
guia       | no | - | mini-barra | mando | ▶
playPausa  | sí | alternar | panel-pausa | mando | ⏸
play       | sí | alternar | panel-pausa | mando | ⏸
pausa      | sí | alternar | panel-pausa | mando | ⏸
avance     | sí | seek 610s, play | mini-barra | mando | ▶
retroceso  | sí | seek 590s, play | mini-barra | mando | ▶
stop       | no | - | mini-barra | mando | ▶
siguiente  | no | - | mini-barra | mando | ▶
audio      | sí | - | mini-barra+ajustes | cerrar | ▶
info       | sí | - | mini-barra+ajustes | cerrar | ▶
letraI     | sí | - | mini-barra+info | cerrar | ▶
dos        | no | - | mini-barra | mando | ▶
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  // Se pulsó DER y aún no han pasado los 350 ms. Todas las teclas dejan que el
  // salto se confirme; OK y play/pausa lo confirman ya, sin reanudar.
  tabla('película con salto pendiente', peliculaConSaltoPendiente, '''
arriba     | sí | seek 610s, play | mini-barra | mando | ▶
abajo      | sí | seek 610s, play | mini-barra | mando | ▶
izq        | sí | seek 590s, play | mini-barra | mando | ▶
der        | sí | seek 620s, play | mini-barra | mando | ▶
ok         | sí | seek 610s, alternar | panel-pausa | mando | ⏸
okLargo    | sí | seek 610s, play | mini-barra+ajustes | cerrar | ▶
atras      | no | seek 610s, play | mini-barra+aviso-salir | mando | ▶
menu       | sí | seek 610s, play | mini-barra+ajustes | cerrar | ▶
canalMas   | sí | seek 610s, play | mini-barra | mando | ▶
canalMenos | sí | seek 610s, play | mini-barra | mando | ▶
guia       | no | seek 610s, play | mini-barra | mando | ▶
playPausa  | sí | seek 610s, alternar | panel-pausa | mando | ⏸
play       | sí | seek 610s, alternar | panel-pausa | mando | ⏸
pausa      | sí | seek 610s, alternar | panel-pausa | mando | ⏸
avance     | sí | seek 620s, play | mini-barra | mando | ▶
retroceso  | sí | seek 590s, play | mini-barra | mando | ▶
stop       | no | seek 610s, play | mini-barra | mando | ▶
siguiente  | no | seek 610s, play | mini-barra | mando | ▶
audio      | sí | seek 610s, play | mini-barra+ajustes | cerrar | ▶
info       | sí | seek 610s, play | mini-barra+ajustes | cerrar | ▶
letraI     | sí | seek 610s, play | mini-barra+info | cerrar | ▶
dos        | no | seek 610s, play | mini-barra | mando | ▶
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  // Un ATRÁS previo hace < 3 s. Otras teclas no desarman la salida.
  tabla('película con salida armada', salidaArmada, '''
arriba     | sí | - | aviso-salir | mando | ▶
abajo      | sí | - | aviso-salir | mando | ▶
izq        | sí | seek 590s, play | mini-barra+aviso-salir | mando | ▶
der        | sí | seek 610s, play | mini-barra+aviso-salir | mando | ▶
ok         | sí | - | mini-barra+aviso-salir | mando | ▶
okLargo    | sí | - | ajustes+aviso-salir | cerrar | ▶
atras      | no | dispose | FUERA | ambito | ▶
menu       | sí | - | ajustes+aviso-salir | cerrar | ▶
canalMas   | sí | - | aviso-salir | mando | ▶
canalMenos | sí | - | aviso-salir | mando | ▶
guia       | no | - | aviso-salir | mando | ▶
playPausa  | sí | alternar | panel-pausa+aviso-salir | mando | ⏸
play       | sí | alternar | panel-pausa+aviso-salir | mando | ⏸
pausa      | sí | alternar | panel-pausa+aviso-salir | mando | ⏸
avance     | sí | seek 610s, play | mini-barra+aviso-salir | mando | ▶
retroceso  | sí | seek 590s, play | mini-barra+aviso-salir | mando | ▶
stop       | no | - | aviso-salir | mando | ▶
siguiente  | no | - | aviso-salir | mando | ▶
audio      | sí | - | ajustes+aviso-salir | cerrar | ▶
info       | sí | - | ajustes+aviso-salir | cerrar | ▶
letraI     | sí | - | info+aviso-salir | cerrar | ▶
dos        | no | - | aviso-salir | mando | ▶
''', cambiaConControles: true);
}
