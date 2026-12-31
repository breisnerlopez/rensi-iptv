// Tabla estado × tecla en TV: paneles abiertos, carga, búfer y error.
// Formato de las filas: ver `tabla.dart`. Describe lo que hace HOY el
// reproductor, también lo que parece un defecto.
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';
import 'tabla.dart';

void main() {
  setUpAll(PlayerBench.prepara);

  // Las flechas NO entran en la lista: el foco se queda en el nodo del reproductor
  // (ocupa toda la pantalla y ya tenía el foco, así que el autofocus de la fila
  // actual no actúa). Con el mando solo se puede cerrar. Es un defecto actual.
  tabla('lista de canales', listaDeCanales, '''
arriba     | sí | - | lista 1 / 3 | mando | ▶
abajo      | sí | - | lista 1 / 3 | mando | ▶
izq        | sí | - | lista 1 / 3 | mando | ▶
der        | sí | - | lista 1 / 3 | mando | ▶
ok         | no | - | lista 1 / 3 | mando | ▶
okLargo    | no | - | lista 1 / 3 | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | sí | - | - | mando | ▶
canalMas   | no | - | lista 1 / 3 | mando | ▶
canalMenos | no | - | lista 1 / 3 | mando | ▶
guia       | no | - | lista 1 / 3 | mando | ▶
playPausa  | no | - | lista 1 / 3 | mando | ▶
play       | no | - | lista 1 / 3 | mando | ▶
pausa      | no | - | lista 1 / 3 | mando | ▶
avance     | no | - | lista 1 / 3 | mando | ▶
retroceso  | no | - | lista 1 / 3 | mando | ▶
stop       | no | - | lista 1 / 3 | mando | ▶
siguiente  | no | - | lista 1 / 3 | mando | ▶
audio      | sí | - | lista 1 / 3+ajustes | cerrar | ▶
info       | sí | - | - | mando | ▶
letraI     | sí | - | lista 1 / 3+info | cerrar | ▶
dos        | sí | - | numero 2+lista 1 / 3 | mando | ▶
''');

  // Mismo defecto de foco que la lista de canales.
  tabla('lista de episodios', listaDeEpisodios, '''
arriba     | sí | - | lista 2 / 3 | mando | ▶
abajo      | sí | - | lista 2 / 3 | mando | ▶
izq        | sí | - | lista 2 / 3 | mando | ▶
der        | sí | - | lista 2 / 3 | mando | ▶
ok         | no | - | lista 2 / 3 | mando | ▶
okLargo    | no | - | lista 2 / 3 | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | sí | - | - | mando | ▶
canalMas   | no | - | lista 2 / 3 | mando | ▶
canalMenos | no | - | lista 2 / 3 | mando | ▶
guia       | no | - | lista 2 / 3 | mando | ▶
playPausa  | no | - | lista 2 / 3 | mando | ▶
play       | no | - | lista 2 / 3 | mando | ▶
pausa      | no | - | lista 2 / 3 | mando | ▶
avance     | no | - | lista 2 / 3 | mando | ▶
retroceso  | no | - | lista 2 / 3 | mando | ▶
stop       | no | - | lista 2 / 3 | mando | ▶
siguiente  | no | - | lista 2 / 3 | mando | ▶
audio      | sí | - | lista 2 / 3+ajustes | cerrar | ▶
info       | sí | - | - | mando | ▶
letraI     | sí | - | lista 2 / 3+info | cerrar | ▶
dos        | sí | - | numero 2+lista 2 / 3 | mando | ▶
''');

  // Es un Overlay raíz con su propio foco: el reproductor no recibe teclas. OK sobre
  // «cerrar» (foco inicial) lo cierra; MENU no lo cierra.
  tabla('panel de pistas', panelDePistas, '''
arriba     | sí | - | ajustes | cerrar | ▶
abajo      | sí | - | ajustes | Abrir en reproductor externo | ▶
izq        | sí | - | ajustes | Zoom | ▶
der        | sí | - | ajustes | cerrar | ▶
ok         | sí | - | - | mando | ▶
okLargo    | sí | - | - | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | no | - | ajustes | cerrar | ▶
canalMas   | no | - | ajustes | cerrar | ▶
canalMenos | no | - | ajustes | cerrar | ▶
guia       | no | - | ajustes | cerrar | ▶
playPausa  | no | - | ajustes | cerrar | ▶
play       | no | - | ajustes | cerrar | ▶
pausa      | no | - | ajustes | cerrar | ▶
avance     | no | - | ajustes | cerrar | ▶
retroceso  | no | - | ajustes | cerrar | ▶
stop       | no | - | ajustes | cerrar | ▶
siguiente  | no | - | ajustes | cerrar | ▶
audio      | no | - | ajustes | cerrar | ▶
info       | no | - | ajustes | cerrar | ▶
letraI     | no | - | ajustes | cerrar | ▶
dos        | no | - | ajustes | cerrar | ▶
''');

  // Solo se abre con la tecla I (no existe en el mando) o con el botón táctil.
  tabla('panel de información', panelDeInfo, '''
arriba     | sí | - | info | cerrar | ▶
abajo      | sí | - | info | URL | ▶
izq        | sí | - | info | URL | ▶
der        | sí | - | info | cerrar | ▶
ok         | sí | - | - | mando | ▶
okLargo    | sí | - | - | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | no | - | info | cerrar | ▶
canalMas   | no | - | info | cerrar | ▶
canalMenos | no | - | info | cerrar | ▶
guia       | no | - | info | cerrar | ▶
playPausa  | no | - | info | cerrar | ▶
play       | no | - | info | cerrar | ▶
pausa      | no | - | info | cerrar | ▶
avance     | no | - | info | cerrar | ▶
retroceso  | no | - | info | cerrar | ▶
stop       | no | - | info | cerrar | ▶
siguiente  | no | - | info | cerrar | ▶
audio      | no | - | info | cerrar | ▶
info       | no | - | info | cerrar | ▶
letraI     | no | - | info | cerrar | ▶
dos        | no | - | info | cerrar | ▶
''');

  // No hay nodo del mando: solo «Intentar de Nuevo», con foco. Ninguna tecla abre
  // la lista ni cambia de canal desde el error.
  tabla('error', conError, '''
arriba     | sí | - | error | Intentar de Nuevo | ▶
abajo      | sí | - | error | Intentar de Nuevo | ▶
izq        | sí | - | error | Intentar de Nuevo | ▶
der        | sí | - | error | Intentar de Nuevo | ▶
ok         | sí | open pelicula.mkv @600s | - | mando | ▶
okLargo    | sí | open pelicula.mkv @600s | - | mando | ▶
atras      | no | - | error+aviso-salir | Intentar de Nuevo | ▶
menu       | no | - | error | Intentar de Nuevo | ▶
canalMas   | no | - | error | Intentar de Nuevo | ▶
canalMenos | no | - | error | Intentar de Nuevo | ▶
guia       | no | - | error | Intentar de Nuevo | ▶
playPausa  | no | - | error | Intentar de Nuevo | ▶
play       | no | - | error | Intentar de Nuevo | ▶
pausa      | no | - | error | Intentar de Nuevo | ▶
avance     | no | - | error | Intentar de Nuevo | ▶
retroceso  | no | - | error | Intentar de Nuevo | ▶
stop       | no | - | error | Intentar de Nuevo | ▶
siguiente  | no | - | error | Intentar de Nuevo | ▶
audio      | no | - | error | Intentar de Nuevo | ▶
info       | no | - | error | Intentar de Nuevo | ▶
letraI     | no | - | error | Intentar de Nuevo | ▶
dos        | no | - | error | Intentar de Nuevo | ▶
''');

  // La apertura no ha terminado: no hay nodo del mando, solo funciona ATRÁS.
  tabla('cargando', cargando, '''
arriba     | sí | - | - | ambito | ⏸
abajo      | sí | - | - | ambito | ⏸
izq        | sí | - | - | ambito | ⏸
der        | sí | - | - | ambito | ⏸
ok         | no | - | - | ambito | ⏸
okLargo    | no | - | - | ambito | ⏸
atras      | no | - | aviso-salir | ambito | ⏸
menu       | no | - | - | ambito | ⏸
canalMas   | no | - | - | ambito | ⏸
canalMenos | no | - | - | ambito | ⏸
guia       | no | - | - | ambito | ⏸
playPausa  | no | - | - | ambito | ⏸
play       | no | - | - | ambito | ⏸
pausa      | no | - | - | ambito | ⏸
avance     | no | - | - | ambito | ⏸
retroceso  | no | - | - | ambito | ⏸
stop       | no | - | - | ambito | ⏸
siguiente  | no | - | - | ambito | ⏸
audio      | no | - | - | ambito | ⏸
info       | no | - | - | ambito | ⏸
letraI     | no | - | - | ambito | ⏸
dos        | no | - | - | ambito | ⏸
''');

  // CARACTERIZACIÓN: cambiará con «controles»
  // En TV el vídeo ya corre bajo el velo y las teclas lo manejan a ciegas.
  // «Reproducir ahora» no se alcanza con el mando.
  tabla('prebúfer', prebufer, '''
arriba     | sí | - | prebufer | mando | ▶
abajo      | sí | - | prebufer | mando | ▶
izq        | sí | seek 590s, play | prebufer+mini-barra | mando | ▶
der        | sí | seek 610s, play | prebufer+mini-barra | mando | ▶
ok         | sí | - | prebufer+mini-barra | mando | ▶
okLargo    | sí | - | prebufer+ajustes | cerrar | ▶
atras      | no | - | prebufer+aviso-salir | mando | ▶
menu       | sí | - | prebufer+ajustes | cerrar | ▶
canalMas   | sí | - | prebufer | mando | ▶
canalMenos | sí | - | prebufer | mando | ▶
guia       | no | - | prebufer | mando | ▶
playPausa  | sí | alternar | prebufer+mini-barra | mando | ⏸
play       | sí | alternar | prebufer+mini-barra | mando | ⏸
pausa      | sí | alternar | prebufer+mini-barra | mando | ⏸
avance     | sí | seek 610s, play | prebufer+mini-barra | mando | ▶
retroceso  | sí | seek 590s, play | prebufer+mini-barra | mando | ▶
stop       | no | - | prebufer | mando | ▶
siguiente  | no | - | prebufer | mando | ▶
audio      | sí | - | prebufer+ajustes | cerrar | ▶
info       | sí | - | prebufer+ajustes | cerrar | ▶
letraI     | sí | - | prebufer+info | cerrar | ▶
dos        | no | - | prebufer | mando | ▶
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  tabla('rebúfer a mitad', rebufer, '''
arriba     | sí | - | rebufer | mando | ▶
abajo      | sí | - | rebufer | mando | ▶
izq        | sí | seek 590s, play | mini-barra+rebufer | mando | ▶
der        | sí | seek 610s, play | mini-barra+rebufer | mando | ▶
ok         | sí | - | mini-barra+rebufer | mando | ▶
okLargo    | sí | - | rebufer+ajustes | cerrar | ▶
atras      | no | - | rebufer+aviso-salir | mando | ▶
menu       | sí | - | rebufer+ajustes | cerrar | ▶
canalMas   | sí | - | rebufer | mando | ▶
canalMenos | sí | - | rebufer | mando | ▶
guia       | no | - | rebufer | mando | ▶
playPausa  | sí | alternar | panel-pausa+rebufer | mando | ⏸
play       | sí | alternar | panel-pausa+rebufer | mando | ⏸
pausa      | sí | alternar | panel-pausa+rebufer | mando | ⏸
avance     | sí | seek 610s, play | mini-barra+rebufer | mando | ▶
retroceso  | sí | seek 590s, play | mini-barra+rebufer | mando | ▶
stop       | no | - | rebufer | mando | ▶
siguiente  | no | - | rebufer | mando | ▶
audio      | sí | - | rebufer+ajustes | cerrar | ▶
info       | sí | - | rebufer+ajustes | cerrar | ▶
letraI     | sí | - | rebufer+info | cerrar | ▶
dos        | no | - | rebufer | mando | ▶
''', cambiaConControles: true);
}
