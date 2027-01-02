/// La puerta pequeña de «Detalles con alma»: solo los interruptores. Es lo
/// único que importa quien corre ANTES del primer fotograma
/// (`RensiDisplay.load()`), para no arrastrar al arranque la fachada entera
/// con su regla de privacidad, el filtro de Inicio y la base de datos.
///
/// Las pantallas y las piezas importan `alma.dart`, no esto.
/// Lo vigila `test/alma/estructura_test.dart`.
library;

export 'interruptores.dart' show AlmaSwitches;
