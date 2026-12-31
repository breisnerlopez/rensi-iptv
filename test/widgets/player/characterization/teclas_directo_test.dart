// Tabla estado × tecla en TV: canales en directo.
// Formato de las filas: ver `tabla.dart`. Las capas son las de
// `lib/widgets/player/controls`.
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';
import 'tabla.dart';

void main() {
  setUpAll(PlayerBench.prepara);

  // Se abrió el canal 1 de 3; el zapping da la vuelta. Sin salto en el tiempo:
  // avance y retroceso no se consumen.
  tabla('directo reproduciendo', directoReproduciendo, '''
arriba     | sí | open canal2.ts | banner | mando | ▶
abajo      | sí | open canal3.ts | banner | mando | ▶
izq        | sí | - | selector channels(item_0) | mando | ▶
der        | sí | - | «Aún no has visto otro canal» | mando | ▶
ok         | sí | - | opciones(audio) | mando | ▶
okLargo    | sí | - | «Añadido a tu lista» | mando | ▶
atras      | no | dispose | FUERA | ambito | ▶
menu       | sí | - | opciones(audio) | mando | ▶
canalMas   | sí | open canal2.ts | banner | mando | ▶
canalMenos | sí | open canal3.ts | banner | mando | ▶
guia       | sí | - | selector channels(item_0) | mando | ▶
playPausa  | sí | pausa | banner | mando | ⏸
play       | sí | play | banner | mando | ▶
pausa      | sí | pausa | banner | mando | ⏸
avance     | no | - | - | mando | ▶
retroceso  | no | - | - | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | open canal2.ts | banner | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | opciones(audio) | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | numero 2 | mando | ▶
''');

  // OK, play y play/pausa vuelven al directo reabriendo el canal.
  tabla('directo en pausa', directoPausado, '''
arriba     | sí | open canal2.ts | banner | mando | ▶
abajo      | sí | open canal3.ts | banner | mando | ▶
izq        | sí | - | selector channels(item_0) | mando | ⏸
der        | sí | - | banner+«Aún no has visto otro canal» | mando | ⏸
ok         | sí | open canal1.ts | banner | mando | ▶
okLargo    | sí | open canal1.ts | banner | mando | ▶
atras      | sí | - | - | mando | ⏸
menu       | sí | - | opciones(go_live) | mando | ⏸
canalMas   | sí | open canal2.ts | banner | mando | ▶
canalMenos | sí | open canal3.ts | banner | mando | ▶
guia       | sí | - | selector channels(item_0) | mando | ⏸
playPausa  | sí | open canal1.ts | banner | mando | ▶
play       | sí | open canal1.ts | banner | mando | ▶
pausa      | sí | - | banner | mando | ⏸
avance     | no | - | banner | mando | ⏸
retroceso  | no | - | banner | mando | ⏸
stop       | sí | dispose | FUERA | ambito | ⏸
siguiente  | sí | open canal2.ts | banner | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ⏸
info       | sí | - | opciones(go_live) | mando | ⏸
letraI     | sí | - | selector info | mando | ⏸
dos        | sí | - | banner+numero 2 | mando | ⏸
''');

  tabla('directo con banner', directoConBanner, '''
arriba     | sí | open canal2.ts | banner | mando | ▶
abajo      | sí | open canal3.ts | banner | mando | ▶
izq        | sí | - | selector channels(item_0) | mando | ▶
der        | sí | - | banner+«Aún no has visto otro canal» | mando | ▶
ok         | sí | - | opciones(audio) | mando | ▶
okLargo    | sí | - | banner+«Añadido a tu lista» | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | sí | - | opciones(audio) | mando | ▶
canalMas   | sí | open canal2.ts | banner | mando | ▶
canalMenos | sí | open canal3.ts | banner | mando | ▶
guia       | sí | - | selector channels(item_0) | mando | ▶
playPausa  | sí | pausa | banner | mando | ⏸
play       | sí | play | banner | mando | ▶
pausa      | sí | pausa | banner | mando | ⏸
avance     | no | - | banner | mando | ▶
retroceso  | no | - | banner | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | open canal2.ts | banner | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | opciones(audio) | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | banner+numero 2 | mando | ▶
''');

  // Se tecleó «2». OK lo confirma; cualquier otra función lo descarta.
  tabla('directo con número en curso', numeroEnCurso, '''
arriba     | sí | open canal2.ts | banner | mando | ▶
abajo      | sí | open canal3.ts | banner | mando | ▶
izq        | sí | - | selector channels(item_0) | mando | ▶
der        | sí | - | «Aún no has visto otro canal» | mando | ▶
ok         | sí | open canal2.ts | banner | mando | ▶
okLargo    | sí | open canal2.ts | banner | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | sí | - | opciones(audio) | mando | ▶
canalMas   | sí | open canal2.ts | banner | mando | ▶
canalMenos | sí | open canal3.ts | banner | mando | ▶
guia       | sí | - | selector channels(item_0) | mando | ▶
playPausa  | sí | pausa | banner | mando | ⏸
play       | sí | play | banner | mando | ▶
pausa      | sí | pausa | banner | mando | ⏸
avance     | no | - | numero 2 | mando | ▶
retroceso  | no | - | numero 2 | mando | ▶
stop       | sí | dispose | FUERA | ambito | ▶
siguiente  | sí | open canal2.ts | banner | mando | ▶
audio      | sí | - | selector audio(audio_delay) | mando | ▶
info       | sí | - | opciones(audio) | mando | ▶
letraI     | sí | - | selector info | mando | ▶
dos        | sí | - | numero 22 | mando | ▶
''');
}
