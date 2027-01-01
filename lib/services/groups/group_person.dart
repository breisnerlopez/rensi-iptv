import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:rensi_iptv/repositories/prefs/grupos_prefs.dart';

/// Quién soy en los grupos, con independencia del aparato: una semilla
/// secreta. De ella salen la etiqueta con la que el servicio junta mis
/// aparatos en un solo miembro y las pruebas de un solo uso con las que
/// vuelvo a mi sitio tras restaurar una copia.
///
/// La semilla viaja en la copia de seguridad. La clave del grupo no: quien
/// restaura vuelve a entrar con un código, y entra como la misma persona.
class GroupPerson {
  GroupPerson(this.seed) : assert(seed.length == 32);

  final Uint8List seed;

  String _derive(String label) =>
      Hmac(sha256, seed).convert(utf8.encode(label)).toString();

  /// La etiqueta que ve el servicio. No dice quién soy ni permite hacerse
  /// pasar por mí.
  late final String id = _derive('rensi-persona-id').substring(0, 32);

  /// Lo que abre el candado número [index].
  String proof(int index) => _derive('rensi-persona-prueba|$index');

  /// El candado número [index]: lo que el servicio guarda y compara.
  String lock(int index) =>
      sha256.convert(utf8.encode(proof(index))).toString();

  String encode() => base64Encode(seed);

  static GroupPerson? tryDecode(String? raw) {
    try {
      final seed = base64Decode(raw!.trim());
      return seed.length == 32 ? GroupPerson(seed) : null;
    } catch (_) {
      return null;
    }
  }
}

/// Dónde se guarda la semilla. En la app, con los secretos que viajan en la
/// copia.
class GroupPersonStore {
  const GroupPersonStore();
  Future<String?> read() => groupPerson.read();
  Future<void> write(String value) => groupPerson.write(value);
}
