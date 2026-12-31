import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/design/design.dart';

/// Iconos que aún no están en [RensiIcons].
abstract final class DriveIcons {
  static const folder = Icons.folder_outlined;
  static const folderOpen = Icons.folder_open_outlined;
  static const sync = Icons.sync_rounded;
}

/// Fondo tras el vídeo: negro puro, para que las bandas no se vean.
const Color driveVideoBackground = Colors.black;

/// Código para teclear en otro aparato: lo más grande de la pantalla.
class DriveUserCode extends StatelessWidget {
  const DriveUserCode(this.code, {super.key});
  final String code;

  @override
  Widget build(BuildContext context) => Semantics(
        // Letra a letra: leído como palabra no se entiende.
        label: code.split('').join(' '),
        child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              code,
              style: RensiType.of(context).bodyLarge.copyWith(
                    fontSize: 44,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 4,
                  ),
            ),
          ),
        ),
      );
}

/// QR oscuro sobre crema con el margen de 4 módulos que piden los lectores.
class DriveQr extends StatelessWidget {
  const DriveQr({
    super.key,
    required this.data,
    required this.label,
    this.size = 200,
  });

  final String data;

  /// Descripción para el lector de pantalla.
  final String label;
  final double size;

  static const _paper = Color(0xFFF2EBE3);
  static const _ink = Color(0xFF14100D);

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        image: true,
        child: ExcludeSemantics(
          child: Container(
            width: size,
            height: size,
            decoration: const BoxDecoration(
              color: _paper,
              borderRadius: RensiRadius.containerAll,
            ),
            // ~29 módulos de lado: 4 de margen son 4/37 del total.
            padding: EdgeInsets.all(size * 4 / 37),
            child: QrImageView(
              data: data,
              padding: EdgeInsets.zero,
              eyeStyle: const QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: _ink,
              ),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: _ink,
              ),
            ),
          ),
        ),
      );
}
