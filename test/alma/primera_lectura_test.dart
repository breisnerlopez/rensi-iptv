// Los interruptores son los buenos desde el primer fotograma: se leen junto
// con las preferencias que la app ya carga antes de pintar
// (`RensiDisplay.load()`), sin que `main` nombre nada de esto.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => AlmaSwitches.debugSet(AlmaSwitches.off));

  test('la carga del arranque deja leídos los interruptores guardados',
      () async {
    SharedPreferences.setMockInitialValues(
        {'alma_detalles': false, 'alma_juegos': false});
    AlmaSwitches.debugSet(AlmaSwitches.off);
    await RensiDisplay.instance.load();
    expect(AlmaSwitches.now,
        const AlmaSwitches(detalles: false, sorpresas: true, juegos: false));
    expect(Alma.permite(AlmaPieza.hora), isFalse);
    expect(Alma.permite(AlmaPieza.sorpresa), isTrue);
  });

  test('sin nada guardado, los de fábrica, ya en el primer pintado', () async {
    SharedPreferences.setMockInitialValues({});
    AlmaSwitches.debugSet(AlmaSwitches.off);
    await RensiDisplay.instance.load();
    expect(AlmaSwitches.now.detalles, isTrue);
    expect(Alma.permite(AlmaPieza.hora), isTrue);
    expect(Alma.permite(AlmaPieza.titulo), isTrue);
  });

  test('si los interruptores no se pueden leer, el arranque sigue con los de '
      'fábrica', () async {
    SharedPreferences.setMockInitialValues({'alma_detalles': false});
    AlmaSwitches.debugSet(AlmaSwitches.off);
    AlmaSwitches.debugReadError = StateError('preferencias ilegibles');
    addTearDown(() => AlmaSwitches.debugReadError = null);
    // No lanza: un fallo aquí no puede tumbar el arranque.
    await RensiDisplay.instance.load();
    expect(AlmaSwitches.now, AlmaSwitches.deFabrica);
    expect(AlmaSwitches.now.detalles, isTrue);
  });

  test('los puntos de entrada llaman a esa carga antes de pintar', () {
    // `main` no nombra «alma» (estructura_test), así que la lectura depende de
    // que siga llamando a RensiDisplay.load() antes de runApp.
    for (final ruta in ['lib/main.dart', 'lib/main_tv.dart']) {
      final texto = File(ruta).readAsStringSync();
      final carga = texto.indexOf('RensiDisplay.instance.load()');
      final pinta = texto.indexOf('runApp(');
      expect(carga, greaterThan(0), reason: ruta);
      expect(pinta, greaterThan(carga), reason: ruta);
    }
  });
}
