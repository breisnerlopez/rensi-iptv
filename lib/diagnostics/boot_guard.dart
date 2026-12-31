import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Detecta el bucle de cierres: arranques seguidos que no llegaron a
/// funcionar. A partir de [threshold], la app entra en modo seguro.
///
/// Guarda su cuenta en un archivo propio, no en las preferencias ni en la base
/// de datos: cualquiera de las dos puede ser la causa del cierre.
///
/// Un arranque queda «abierto» en [begin] y se cierra con [markHealthy] (llevaba
/// un rato en marcha) o [markLeft] (la persona salió), pero solo si antes llegó a
/// su primera pantalla ([markShown]): uno colgado no se cierra nunca. Si el
/// siguiente [begin] lo encuentra abierto, falló.
class BootGuard {
  BootGuard(this.file, {this.threshold = 3});

  final File file;
  final int threshold;

  Map<String, dynamic> _state = {};

  int get failures => (_state['failures'] as num?)?.toInt() ?? 0;
  bool get shouldEnterSafeMode => failures >= threshold;

  /// Aleatoria por instalación; la usa el tachado de servidores.
  String get salt => _state['salt'] as String? ?? '';

  void load() {
    try {
      _state = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      _state = {}; // No existe, o quedó a medias.
    }
    if (salt.isEmpty) {
      final r = Random.secure();
      _state['salt'] = List.generate(
        12,
        (_) => r.nextInt(36).toRadixString(36),
      ).join();
    }
  }

  /// El arranque anterior no terminó bien. Tras [load] y antes de [begin].
  bool get previousUnfinished => _state['open'] == true;

  /// Llegó a pintar una pantalla que se puede usar.
  bool get _shown => _state['shown'] != false;

  void markShown() {
    if (_shown) return;
    _state['shown'] = true;
    _save();
  }

  /// Del modo seguro a la app: otra vez sin pantalla útil. Si se cuelga, cuenta.
  void markReopening() {
    _state['shown'] = false;
    _state['open'] = true;
    _save();
  }

  /// Apunta un arranque nuevo. [deliberate]: Android dice que el final anterior
  /// fue a propósito (cerrada por la persona, actualizada…), así que no cuenta.
  /// Una versión distinta empieza de cero: puede traer el arreglo.
  void begin({required String version, bool deliberate = false}) {
    // Quien cierra a mano una app que no llegó a pintarse la cerró por eso.
    final failed = previousUnfinished && !(deliberate && _shown);
    final sameVersion = _state['version'] == version;
    _state['failures'] = failed && sameVersion ? failures + 1 : 0;
    _state['version'] = version;
    _state['open'] = true;
    _state['shown'] = false;
    _save();
  }

  void markHealthy() {
    if (!_shown) return;
    _state['failures'] = 0;
    markLeft();
  }

  void markLeft() {
    if (_state['open'] == false || !_shown) return;
    _state['open'] = false;
    _save();
  }

  void _save() {
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(_state), flush: true);
    } catch (_) {
      // Sin disco no hay modo seguro, pero la app arranca.
    }
  }
}
