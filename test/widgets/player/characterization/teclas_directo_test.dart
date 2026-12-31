// Tabla estado × tecla en TV: canales en directo.
// Formato de las filas: ver `tabla.dart`. Describe lo que hace HOY el
// reproductor, también lo que parece un defecto.
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';
import 'tabla.dart';

void main() {
  setUpAll(PlayerBench.prepara);

  // CARACTERIZACIÓN: cambiará con «controles»
  // Se abrió el canal 1 de 3. El primer cambio de canal abre el canal DOS veces:
  // `open` emite completed=false y el oyente de `completed` del directo reabre
  // ante cualquier evento. Es un defecto, pero es lo que hace hoy.
  // ABAJO/CH▼ en el primer canal se consumen sin efecto (no hay vuelta circular).
  tabla('directo reproduciendo', directoReproduciendo, '''
arriba     | sí | open canal2.ts, open canal2.ts | - | mando | ▶
abajo      | sí | - | - | mando | ▶
izq        | sí | - | - | mando | ▶
der        | sí | - | - | mando | ▶
ok         | sí | - | mini-barra | mando | ▶
okLargo    | sí | - | ajustes | cerrar | ▶
atras      | no | - | aviso-salir | mando | ▶
menu       | sí | - | lista 1 / 3 | mando | ▶
canalMas   | sí | open canal2.ts, open canal2.ts | - | mando | ▶
canalMenos | sí | - | - | mando | ▶
guia       | no | - | - | mando | ▶
playPausa  | sí | alternar | - | mando | ⏸
play       | sí | alternar | - | mando | ⏸
pausa      | sí | alternar | - | mando | ⏸
avance     | sí | - | - | mando | ▶
retroceso  | sí | - | - | mando | ▶
stop       | no | - | - | mando | ▶
siguiente  | no | - | - | mando | ▶
audio      | sí | - | ajustes | cerrar | ▶
info       | sí | - | lista 1 / 3 | mando | ▶
letraI     | sí | - | info | cerrar | ▶
dos        | sí | - | numero 2 | mando | ▶
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  // Sin panel de pausa: solo queda la imagen congelada.
  tabla('directo en pausa', directoPausado, '''
arriba     | sí | open canal2.ts, open canal2.ts | - | mando | ▶
abajo      | sí | - | - | mando | ⏸
izq        | sí | - | - | mando | ⏸
der        | sí | - | - | mando | ⏸
ok         | sí | alternar | - | mando | ▶
okLargo    | sí | - | ajustes | cerrar | ⏸
atras      | no | - | aviso-salir | mando | ⏸
menu       | sí | - | lista 1 / 3 | mando | ⏸
canalMas   | sí | open canal2.ts, open canal2.ts | - | mando | ▶
canalMenos | sí | - | - | mando | ⏸
guia       | no | - | - | mando | ⏸
playPausa  | sí | alternar | mini-barra | mando | ▶
play       | sí | alternar | mini-barra | mando | ▶
pausa      | sí | alternar | mini-barra | mando | ▶
avance     | sí | - | - | mando | ⏸
retroceso  | sí | - | - | mando | ⏸
stop       | no | - | - | mando | ⏸
siguiente  | no | - | - | mando | ⏸
audio      | sí | - | ajustes | cerrar | ⏸
info       | sí | - | lista 1 / 3 | mando | ⏸
letraI     | sí | - | info | cerrar | ⏸
dos        | sí | - | numero 2 | mando | ⏸
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  tabla('directo con mini barra', directoConMiniBarra, '''
arriba     | sí | open canal2.ts, open canal2.ts | mini-barra | mando | ▶
abajo      | sí | - | mini-barra | mando | ▶
izq        | sí | - | mini-barra | mando | ▶
der        | sí | - | mini-barra | mando | ▶
ok         | sí | alternar | - | mando | ⏸
okLargo    | sí | - | mini-barra+ajustes | cerrar | ▶
atras      | no | - | mini-barra+aviso-salir | mando | ▶
menu       | sí | - | mini-barra+lista 1 / 3 | mando | ▶
canalMas   | sí | open canal2.ts, open canal2.ts | mini-barra | mando | ▶
canalMenos | sí | - | mini-barra | mando | ▶
guia       | no | - | mini-barra | mando | ▶
playPausa  | sí | alternar | - | mando | ⏸
play       | sí | alternar | - | mando | ⏸
pausa      | sí | alternar | - | mando | ⏸
avance     | sí | - | mini-barra | mando | ▶
retroceso  | sí | - | mini-barra | mando | ▶
stop       | no | - | mini-barra | mando | ▶
siguiente  | no | - | mini-barra | mando | ▶
audio      | sí | - | mini-barra+ajustes | cerrar | ▶
info       | sí | - | mini-barra+lista 1 / 3 | mando | ▶
letraI     | sí | - | mini-barra+info | cerrar | ▶
dos        | sí | - | mini-barra+numero 2 | mando | ▶
''', cambiaConControles: true);

  // CARACTERIZACIÓN: cambiará con «controles»
  // Se tecleó «2». OK lo confirma; las flechas siguen cambiando de canal.
  tabla('directo con número en curso', numeroEnCurso, '''
arriba     | sí | open canal2.ts, open canal2.ts | numero 2 | mando | ▶
abajo      | sí | - | numero 2 | mando | ▶
izq        | sí | - | numero 2 | mando | ▶
der        | sí | - | numero 2 | mando | ▶
ok         | sí | open canal2.ts, open canal2.ts | - | mando | ▶
okLargo    | sí | open canal2.ts, open canal2.ts | - | mando | ▶
atras      | sí | - | - | mando | ▶
menu       | sí | - | numero 2+lista 1 / 3 | mando | ▶
canalMas   | sí | open canal2.ts, open canal2.ts | numero 2 | mando | ▶
canalMenos | sí | - | numero 2 | mando | ▶
guia       | no | - | numero 2 | mando | ▶
playPausa  | sí | alternar | numero 2 | mando | ⏸
play       | sí | alternar | numero 2 | mando | ⏸
pausa      | sí | alternar | numero 2 | mando | ⏸
avance     | sí | - | numero 2 | mando | ▶
retroceso  | sí | - | numero 2 | mando | ▶
stop       | no | - | numero 2 | mando | ▶
siguiente  | no | - | numero 2 | mando | ▶
audio      | sí | - | numero 2+ajustes | cerrar | ▶
info       | sí | - | numero 2+lista 1 / 3 | mando | ▶
letraI     | sí | - | numero 2+info | cerrar | ▶
dos        | sí | - | numero 22 | mando | ▶
''', cambiaConControles: true);
}
