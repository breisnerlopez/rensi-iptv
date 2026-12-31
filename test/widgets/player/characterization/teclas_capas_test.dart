// Tabla estado × tecla en TV: paneles abiertos, carga, búfer y error.
// Formato de las filas: ver `tabla.dart`. Las capas son las de
// `lib/widgets/player/controls`.
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';
import 'tabla.dart';

void main() {
  setUpAll(PlayerBench.prepara);

  // El foco entra en el canal actual y las flechas lo mueven. CH▲/CH▼ pasan página.
  tabla('lista de canales', listaDeCanales, '''
arriba     | sí | - | selector channels(item_2) | mando | ▶
abajo      | sí | - | selector channels(item_1) | mando | ▶
izq        | sí | - | selector channels(item_0) | mando | ▶
der        | sí | - | - | mando | ▶
ok         | sí | - | banner | mando | ▶
okLargo    | sí | - | banner | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | sí | - | - | mando | ▶
canalMas   | sí | - | selector channels(item_0) | mando | ▶
canalMenos | sí | - | selector channels(item_2) | mando | ▶
guia       | sí | - | - | mando | ▶
playPausa  | sí | pausa | selector channels(item_0) | mando | ⏸
play       | sí | play | selector channels(item_0) | mando | ▶
pausa      | sí | pausa | selector channels(item_0) | mando | ⏸
avance     | no | - | selector channels(item_0) | mando | ▶
retroceso  | no | - | selector channels(item_0) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | open canal2.ts | selector channels(item_0) | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | - | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | selector channels(item_0)+numero 2 | mando | ▶
''');

  tabla('lista de episodios', listaDeEpisodios, '''
arriba     | sí | - | selector episodes(item_0) | mando | ▶
abajo      | sí | - | selector episodes(item_2) | mando | ▶
izq        | sí | - | selector episodes(item_1) | mando | ▶
der        | sí | - | selector episodes(item_1) | mando | ▶
ok         | sí | - | - | mando | ▶
okLargo    | sí | - | - | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | sí | - | - | mando | ▶
canalMas   | sí | - | selector episodes(item_0) | mando | ▶
canalMenos | sí | - | selector episodes(item_2) | mando | ▶
guia       | sí | - | selector audio(audio_delay) | mando | ▶
playPausa  | sí | pausa | selector episodes(item_1) | mando | ⏸
play       | sí | play | selector episodes(item_1) | mando | ▶
pausa      | sí | pausa | selector episodes(item_1) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ▶
retroceso  | sí | - | transporte(bar) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | jump 3/3 | selector episodes(item_1)+«Reproduciendo Episodio 3» | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | transporte(play) | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | selector episodes(item_1)+numero 2 | mando | ▶
''');

  // ATRÁS vuelve a las opciones; MENU cierra todo.
  tabla('panel de pistas', panelDePistas, '''
arriba     | sí | - | selector audio(audio_dialogue) | mando | ▶
abajo      | sí | - | selector audio(audio_night) | mando | ▶
izq        | sí | - | selector audio(audio_delay) | mando | ▶
der        | sí | - | selector audio(audio_delay) | mando | ▶
ok         | sí | - | selector audio(audio_delay) | mando | ▶
okLargo    | sí | - | selector audio(audio_delay) | mando | ▶
atras      | sí | - | opciones(audio) | mando | ▶
menu       | sí | - | - | mando | ▶
canalMas   | sí | - | selector audio(audio_delay) | mando | ▶
canalMenos | sí | - | selector audio(audio_dialogue) | mando | ▶
guia       | sí | - | - | mando | ▶
playPausa  | sí | pausa | selector audio(audio_delay) | mando | ⏸
play       | sí | play | selector audio(audio_delay) | mando | ▶
pausa      | sí | pausa | selector audio(audio_delay) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ▶
retroceso  | sí | - | transporte(bar) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | - | selector audio(audio_delay)+«Es una película: no hay más episodios» | mando | ▶
audio      | sí | - | - | mando | ▶
info       | sí | - | transporte(play) | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | selector audio(audio_delay) | mando | ▶
''');

  // Se abre con la tecla I o desde «Más». OK no tiene nada que activar.
  tabla('panel de información', panelDeInfo, '''
arriba     | sí | - | selector info | mando | ▶
abajo      | sí | - | selector info | mando | ▶
izq        | sí | - | selector info | mando | ▶
der        | sí | - | selector info | mando | ▶
ok         | sí | - | selector info | mando | ▶
okLargo    | sí | - | selector info | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | sí | - | - | mando | ▶
canalMas   | sí | - | selector info | mando | ▶
canalMenos | sí | - | selector info | mando | ▶
guia       | sí | - | selector audio(audio_delay) | mando | ▶
playPausa  | sí | pausa | selector info | mando | ⏸
play       | sí | play | selector info | mando | ▶
pausa      | sí | pausa | selector info | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ▶
retroceso  | sí | - | transporte(bar) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | - | selector info+«Es una película: no hay más episodios» | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | transporte(play) | mando | ▶
letraI     | sí | - | - | mando | ▶
dos        | sí | - | selector info | mando | ▶
''');

  // No hay nodo del mando: el foco está en «Intentar de nuevo». ATRÁS sale a la
  // primera.
  tabla('error', conError, '''
arriba     | sí | - | error | Intentar de nuevo | ▶
abajo      | sí | - | error | Intentar de nuevo | ▶
izq        | sí | - | error | Intentar de nuevo | ▶
der        | sí | - | error | Intentar de nuevo | ▶
ok         | sí | open pelicula.mkv @600s | - | mando | ▶
okLargo    | sí | open pelicula.mkv @600s | - | mando | ▶
atras      | no | dispose | FUERA | ambito | ▶
menu       | no | - | error | Intentar de nuevo | ▶
canalMas   | no | - | error | Intentar de nuevo | ▶
canalMenos | no | - | error | Intentar de nuevo | ▶
guia       | no | - | error | Intentar de nuevo | ▶
playPausa  | no | - | error | Intentar de nuevo | ▶
play       | no | - | error | Intentar de nuevo | ▶
pausa      | no | - | error | Intentar de nuevo | ▶
avance     | no | - | error | Intentar de nuevo | ▶
retroceso  | no | - | error | Intentar de nuevo | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | no | - | error | Intentar de nuevo | ▶
audio      | no | - | error | Intentar de nuevo | ▶
info       | no | - | error | Intentar de nuevo | ▶
letraI     | no | - | error | Intentar de nuevo | ▶
dos        | no | - | error | Intentar de nuevo | ▶
''');

  // La apertura no ha terminado: no hay nodo del mando, solo funciona ATRÁS.
  tabla('cargando', cargando, '''
arriba     | sí | - | - | ambito | ⏸
abajo      | sí | - | - | ambito | ⏸
izq        | sí | - | - | ambito | ⏸
der        | sí | - | - | ambito | ⏸
ok         | no | - | - | ambito | ⏸
okLargo    | no | - | - | ambito | ⏸
atras      | no | dispose | FUERA | ambito | ⏸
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

  // El velo tapa el vídeo: OK es «Reproducir ahora», ATRÁS y STOP salen y ninguna
  // otra tecla actúa a ciegas.
  tabla('prebúfer', prebufer, '''
arriba     | sí | - | prebufer | Reproducir ahora | ▶
abajo      | sí | - | prebufer | Reproducir ahora | ▶
izq        | sí | - | prebufer | Reproducir ahora | ▶
der        | sí | - | prebufer | Reproducir ahora | ▶
ok         | sí | play | - | mando | ▶
okLargo    | sí | play | - | mando | ▶
atras      | no | dispose | FUERA | ambito | ▶
menu       | sí | - | prebufer | Reproducir ahora | ▶
canalMas   | sí | - | prebufer | Reproducir ahora | ▶
canalMenos | sí | - | prebufer | Reproducir ahora | ▶
guia       | sí | - | prebufer | Reproducir ahora | ▶
playPausa  | sí | - | prebufer | Reproducir ahora | ▶
play       | sí | - | prebufer | Reproducir ahora | ▶
pausa      | sí | - | prebufer | Reproducir ahora | ▶
avance     | sí | - | prebufer | Reproducir ahora | ▶
retroceso  | sí | - | prebufer | Reproducir ahora | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | - | prebufer | Reproducir ahora | ▶
audio      | sí | - | prebufer | Reproducir ahora | ▶
info       | sí | - | prebufer | Reproducir ahora | ▶
letraI     | sí | - | prebufer | Reproducir ahora | ▶
dos        | sí | - | prebufer | Reproducir ahora | ▶
''');

  tabla('rebúfer a mitad', rebufer, '''
arriba     | sí | - | rebufer+transporte(play) | mando | ▶
abajo      | sí | - | rebufer+opciones(audio) | mando | ▶
izq        | sí | - | rebufer+transporte(bar) | mando | ▶
der        | sí | - | rebufer+transporte(bar) | mando | ▶
ok         | sí | pausa | rebufer+transporte(play) | mando | ⏸
okLargo    | sí | - | rebufer+opciones(audio) | mando | ▶
atras      | no | dispose | FUERA | ambito | ▶
menu       | sí | - | rebufer+opciones(audio) | mando | ▶
canalMas   | sí | - | rebufer+«Es una película: no hay más episodios» | mando | ▶
canalMenos | sí | - | rebufer+«Es una película: no hay más episodios» | mando | ▶
guia       | sí | - | rebufer+selector audio(audio_delay) | mando | ▶
playPausa  | sí | pausa | rebufer+transporte(play) | mando | ⏸
play       | sí | play | rebufer+transporte(play) | mando | ▶
pausa      | sí | pausa | rebufer+transporte(play) | mando | ⏸
avance     | sí | - | rebufer+transporte(bar) | mando | ▶
retroceso  | sí | - | rebufer+transporte(bar) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | - | rebufer+«Es una película: no hay más episodios» | mando | ▶
audio      | sí | - | rebufer+selector audio(audio_delay) | mando | ▶
info       | sí | - | rebufer+transporte(play) | mando | ▶
letraI     | sí | - | rebufer+selector info | mando | ▶
dos        | sí | - | rebufer+transporte(bar) | mando | ▶
''');
}
