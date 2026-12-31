import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Lo que las pantallas de copia de seguridad necesitan y el sistema de diseño
/// aún no trae: iconos propios y un código QR.
abstract final class CopiaIcons {
  static const IconData create = Icons.backup_outlined;
  static const IconData restore = Icons.settings_backup_restore;
  static const IconData weekly = Icons.event_repeat;
  static const IconData saveAs = Icons.drive_folder_upload_outlined;
  static const IconData qr = Icons.qr_code_2;
  static const IconData undo = Icons.undo;
  static const IconData folder = Icons.folder_outlined;
  static const IconData folderUp = Icons.drive_folder_upload_outlined;
  static const IconData file = Icons.insert_drive_file_outlined;
  static const IconData usb = Icons.usb;
  static const IconData phone = Icons.phone_android;
  static const IconData link = Icons.link;
  static const IconData archive = Icons.inventory_2_outlined;
  static const IconData settingsOnly = Icons.tune;
  static const IconData rollback = Icons.history_toggle_off;
}

/// Código QR de medida fija: dentro de un diálogo no sabe calcular la suya.
/// Siempre negro sobre blanco, que es lo que leen todas las cámaras.
class CopiaQr extends StatelessWidget {
  const CopiaQr({super.key, required this.data});

  static const double side = 200;
  final String data;

  @override
  Widget build(BuildContext context) => Container(
        width: side,
        height: side,
        color: Colors.white,
        padding: const EdgeInsets.all(12),
        child: QrImageView(
          data: data,
          size: side - 24,
          padding: EdgeInsets.zero,
          backgroundColor: Colors.white,
        ),
      );
}
