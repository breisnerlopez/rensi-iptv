// Tabla estado × tecla en TV: películas y series.
// Formato de las filas: ver `tabla.dart`. Las capas son las de
// `lib/widgets/player/controls`.
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';
import 'tabla.dart';

void main() {
  setUpAll(PlayerBench.prepara);

  // OK pausa, ABAJO y MENU abren las opciones, ATRÁS sale. Las flechas laterales
  // preparan el salto: se confirma a los 700 ms o con OK.
  tabla('película reproduciendo', peliculaReproduciendo, '''
arriba     | sí | - | transporte(play) | mando | ▶
abajo      | sí | - | opciones(audio) | mando | ▶
izq        | sí | - | transporte(bar) | mando | ▶
der        | sí | - | transporte(bar) | mando | ▶
ok         | sí | pausa | transporte(play) | mando | ⏸
okLargo    | sí | - | opciones(audio) | mando | ▶
atras      | no | dispose | FUERA | ambito | ▶
menu       | sí | - | opciones(audio) | mando | ▶
canalMas   | sí | - | «Es una película: no hay más episodios» | mando | ▶
canalMenos | sí | - | «Es una película: no hay más episodios» | mando | ▶
guia       | sí | - | selector audio(audio_delay) | mando | ▶
playPausa  | sí | pausa | transporte(play) | mando | ⏸
play       | sí | play | transporte(play) | mando | ▶
pausa      | sí | pausa | transporte(play) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ▶
retroceso  | sí | - | transporte(bar) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | - | «Es una película: no hay más episodios» | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | transporte(play) | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | transporte(bar) | mando | ▶
''');

  // Se abrió el episodio 2 de 3. CH▲/CH▼ y «siguiente» cambian de episodio y lo
  // dicen.
  tabla('serie reproduciendo', serieReproduciendo, '''
arriba     | sí | - | transporte(play) | mando | ▶
abajo      | sí | - | opciones(audio) | mando | ▶
izq        | sí | - | transporte(bar) | mando | ▶
der        | sí | - | transporte(bar) | mando | ▶
ok         | sí | pausa | transporte(play) | mando | ⏸
okLargo    | sí | - | opciones(audio) | mando | ▶
atras      | no | dispose | FUERA | ambito | ▶
menu       | sí | - | opciones(audio) | mando | ▶
canalMas   | sí | jump 3/3 | «Reproduciendo Episodio 3» | mando | ▶
canalMenos | sí | jump 1/3 | «Reproduciendo Episodio 1» | mando | ▶
guia       | sí | - | selector audio(audio_delay) | mando | ▶
playPausa  | sí | pausa | transporte(play) | mando | ⏸
play       | sí | play | transporte(play) | mando | ▶
pausa      | sí | pausa | transporte(play) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ▶
retroceso  | sí | - | transporte(bar) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | jump 3/3 | «Reproduciendo Episodio 3» | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | transporte(play) | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | transporte(bar) | mando | ▶
''');

  // Una pausa que no vino del mando también enseña la barra. «Play» y «pausa»
  // hacen lo que dicen; ATRÁS la cierra y sigue en pausa.
  tabla('película en pausa', peliculaPausada, '''
arriba     | sí | - | transporte(bar) | mando | ⏸
abajo      | sí | - | opciones(audio) | mando | ⏸
izq        | sí | - | transporte(back10) | mando | ⏸
der        | sí | - | transporte(fwd10) | mando | ⏸
ok         | sí | play | transporte(play) | mando | ▶
okLargo    | sí | play | transporte(play) | mando | ▶
atras      | sí | - | - | mando | ⏸
menu       | sí | - | opciones(audio) | mando | ⏸
canalMas   | sí | - | transporte(play)+«Es una película: no hay más episodios» | mando | ⏸
canalMenos | sí | - | transporte(play)+«Es una película: no hay más episodios» | mando | ⏸
guia       | sí | - | selector audio(audio_delay) | mando | ⏸
playPausa  | sí | play | transporte(play) | mando | ▶
play       | sí | play | transporte(play) | mando | ▶
pausa      | sí | - | transporte(play) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ⏸
retroceso  | sí | - | transporte(bar) | mando | ⏸
stop       | sí | dispose | FUERA | ambito | ⏸
siguiente  | sí | - | transporte(play)+«Es una película: no hay más episodios» | mando | ⏸
audio      | sí | - | selector audio(audio_delay) | mando | ⏸
info       | sí | - | transporte(play) | mando | ⏸
letraI     | sí | - | selector info | mando | ⏸
dos        | sí | - | transporte(bar) | mando | ⏸
''');

  tabla('serie en pausa', seriePausada, '''
arriba     | sí | - | transporte(bar) | mando | ⏸
abajo      | sí | - | opciones(audio) | mando | ⏸
izq        | sí | - | transporte(back10) | mando | ⏸
der        | sí | - | transporte(fwd10) | mando | ⏸
ok         | sí | play | transporte(play) | mando | ▶
okLargo    | sí | play | transporte(play) | mando | ▶
atras      | sí | - | - | mando | ⏸
menu       | sí | - | opciones(audio) | mando | ⏸
canalMas   | sí | jump 3/3 | transporte(play)+«Reproduciendo Episodio 3» | mando | ▶
canalMenos | sí | jump 1/3 | transporte(play)+«Reproduciendo Episodio 1» | mando | ▶
guia       | sí | - | selector audio(audio_delay) | mando | ⏸
playPausa  | sí | play | transporte(play) | mando | ▶
play       | sí | play | transporte(play) | mando | ▶
pausa      | sí | - | transporte(play) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ⏸
retroceso  | sí | - | transporte(bar) | mando | ⏸
stop       | sí | dispose | FUERA | ambito | ⏸
siguiente  | sí | jump 3/3 | transporte(play)+«Reproduciendo Episodio 3» | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ⏸
info       | sí | - | transporte(play) | mando | ⏸
letraI     | sí | - | selector info | mando | ⏸
dos        | sí | - | transporte(bar) | mando | ⏸
''');

  // Tras cambiar de episodio el foco vuelve a «pausa»: otro OK no salta otro más.
  tabla('serie en pausa, foco en «Siguiente episodio»', seriePausadaEnSiguiente, '''
arriba     | sí | - | transporte(bar) | mando | ⏸
abajo      | sí | - | opciones(audio) | mando | ⏸
izq        | sí | - | transporte(fwd10) | mando | ⏸
der        | sí | - | transporte(restart) | mando | ⏸
ok         | sí | jump 3/3 | transporte(play)+«Reproduciendo Episodio 3» | mando | ▶
okLargo    | sí | jump 3/3 | transporte(play)+«Reproduciendo Episodio 3» | mando | ▶
atras      | sí | - | - | mando | ⏸
menu       | sí | - | opciones(audio) | mando | ⏸
canalMas   | sí | jump 3/3 | transporte(play)+«Reproduciendo Episodio 3» | mando | ▶
canalMenos | sí | jump 1/3 | transporte(next)+«Reproduciendo Episodio 1» | mando | ▶
guia       | sí | - | selector audio(audio_delay) | mando | ⏸
playPausa  | sí | play | transporte(next) | mando | ▶
play       | sí | play | transporte(next) | mando | ▶
pausa      | sí | - | transporte(next) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ⏸
retroceso  | sí | - | transporte(bar) | mando | ⏸
stop       | sí | dispose | FUERA | ambito | ⏸
siguiente  | sí | jump 3/3 | transporte(play)+«Reproduciendo Episodio 3» | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ⏸
info       | sí | - | transporte(play) | mando | ⏸
letraI     | sí | - | selector info | mando | ⏸
dos        | sí | - | transporte(bar) | mando | ⏸
''');

  tabla('película con la barra abierta', peliculaConTransporte, '''
arriba     | sí | - | transporte(bar) | mando | ▶
abajo      | sí | - | opciones(audio) | mando | ▶
izq        | sí | - | transporte(back10) | mando | ▶
der        | sí | - | transporte(fwd10) | mando | ▶
ok         | sí | pausa | transporte(play) | mando | ⏸
okLargo    | sí | pausa | transporte(play) | mando | ⏸
atras      | sí | - | - | mando | ▶
menu       | sí | - | opciones(audio) | mando | ▶
canalMas   | sí | - | transporte(play)+«Es una película: no hay más episodios» | mando | ▶
canalMenos | sí | - | transporte(play)+«Es una película: no hay más episodios» | mando | ▶
guia       | sí | - | selector audio(audio_delay) | mando | ▶
playPausa  | sí | pausa | transporte(play) | mando | ⏸
play       | sí | play | transporte(play) | mando | ▶
pausa      | sí | pausa | transporte(play) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ▶
retroceso  | sí | - | transporte(bar) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | - | transporte(play)+«Es una película: no hay más episodios» | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | transporte(play) | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | transporte(bar) | mando | ▶
''');

  // Se pulsó DER y el salto aún no se ha confirmado: OK lo confirma, ATRÁS lo
  // anula.
  tabla('película con salto pendiente', peliculaConSaltoPendiente, '''
arriba     | sí | - | transporte(bar) | mando | ▶
abajo      | sí | seek 610s, play | transporte(play) | mando | ▶
izq        | sí | - | transporte(bar) | mando | ▶
der        | sí | - | transporte(bar) | mando | ▶
ok         | sí | seek 610s, play | transporte(bar) | mando | ▶
okLargo    | sí | seek 610s, play | transporte(bar) | mando | ▶
atras      | sí | - | transporte(bar) | mando | ▶
menu       | sí | seek 610s, play | opciones(audio) | mando | ▶
canalMas   | sí | - | transporte(bar)+«Es una película: no hay más episodios» | mando | ▶
canalMenos | sí | - | transporte(bar)+«Es una película: no hay más episodios» | mando | ▶
guia       | sí | seek 610s, play | selector audio(audio_delay) | mando | ▶
playPausa  | sí | seek 610s, play, pausa | transporte(bar) | mando | ⏸
play       | sí | play | transporte(bar) | mando | ▶
pausa      | sí | seek 610s, play, pausa | transporte(bar) | mando | ⏸
avance     | sí | - | transporte(bar) | mando | ▶
retroceso  | sí | - | transporte(bar) | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | - | transporte(bar)+«Es una película: no hay más episodios» | mando | ▶
audio      | sí | seek 610s, play | selector audio(audio_delay) | mando | ▶
info       | sí | - | transporte(play) | mando | ▶
letraI     | sí | seek 610s, play | selector info | mando | ▶
dos        | sí | - | transporte(bar) | mando | ▶
''');

  // Solo con «Confirmar al salir»: un ATRÁS previo hace < 3 s.
  tabla('película con salida armada', salidaArmada, '''
arriba     | sí | - | transporte(play)+«Pulsa atrás de nuevo para salir» | mando | ▶
abajo      | sí | - | opciones(audio)+«Pulsa atrás de nuevo para salir» | mando | ▶
izq        | sí | - | transporte(bar)+«Pulsa atrás de nuevo para salir» | mando | ▶
der        | sí | - | transporte(bar)+«Pulsa atrás de nuevo para salir» | mando | ▶
ok         | sí | pausa | transporte(play)+«Pulsa atrás de nuevo para salir» | mando | ⏸
okLargo    | sí | - | opciones(audio)+«Pulsa atrás de nuevo para salir» | mando | ▶
atras      | no | dispose | FUERA | ambito | ▶
menu       | sí | - | opciones(audio)+«Pulsa atrás de nuevo para salir» | mando | ▶
canalMas   | sí | - | «Es una película: no hay más episodios» | mando | ▶
canalMenos | sí | - | «Es una película: no hay más episodios» | mando | ▶
guia       | sí | - | selector audio(audio_delay)+«Pulsa atrás de nuevo para salir» | mando | ▶
playPausa  | sí | pausa | transporte(play)+«Pulsa atrás de nuevo para salir» | mando | ⏸
play       | sí | play | transporte(play)+«Pulsa atrás de nuevo para salir» | mando | ▶
pausa      | sí | pausa | transporte(play)+«Pulsa atrás de nuevo para salir» | mando | ⏸
avance     | sí | - | transporte(bar)+«Pulsa atrás de nuevo para salir» | mando | ▶
retroceso  | sí | - | transporte(bar)+«Pulsa atrás de nuevo para salir» | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | - | «Es una película: no hay más episodios» | mando | ▶
audio      | sí | - | selector audio(audio_delay)+«Pulsa atrás de nuevo para salir» | mando | ▶
info       | sí | - | transporte(play)+«Pulsa atrás de nuevo para salir» | mando | ▶
letraI     | sí | - | selector info+«Pulsa atrás de nuevo para salir» | mando | ▶
dos        | sí | - | transporte(bar)+«Pulsa atrás de nuevo para salir» | mando | ▶
''');
}
