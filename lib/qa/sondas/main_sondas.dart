// Punto de entrada de las compilaciones QA que llevan las sondas del plano de
// vídeo. `main` es el de la app; `sondaMain` lo arranca SondaFlutterActivity.
//
// Compilar: rensi-qa-build <árbol> -- -Ptarget=lib/qa/sondas/main_sondas.dart
import 'package:rensi_iptv/main.dart' as app;
import 'package:rensi_iptv/qa/sondas/sonda_app.dart';

Future<void> main() => app.main();

@pragma('vm:entry-point')
Future<void> sondaMain() => runSonda();
