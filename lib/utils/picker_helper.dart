import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/file_browser_screen.dart';
import 'package:rensi_iptv/services/shared_files.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// A file the user picked through [pickFileBytes], normalised to a small
/// bytes-plus-name record so every caller can hand the result straight to
/// the import pipeline regardless of which channel produced it.
class PickedFileBytes {
  const PickedFileBytes({required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;
}

/// Si en este aparato se puede elegir un archivo cualquiera: hay selector de
/// documentos, o el explorador propio ve todos los archivos. En la mayoría de
/// las TV con Android 11 o posterior, ninguna de las dos cosas.
Future<bool> hasFileChoice() async =>
    await SharedFiles.instance.hasSystemPicker() == true ||
    await SharedFiles.instance.seesEveryFile();

/// Picks a file and returns its bytes + display name.
///
/// - En la TV, y donde no haya selector de documentos: [FileBrowserScreen], que
///   recorre las carpetas con el mando. El selector de algunas TV existe pero no
///   funciona, así que allí se ofrece dentro del explorador y no en su lugar.
/// - En los demás: file_picker, con FileType.any + withData (no necesita
///   permiso de almacenamiento).
///
/// Returns null when the user cancels at either layer.
Future<PickedFileBytes?> pickFileBytes({
  required BuildContext context,
  required String title,
  required List<String> extensions,
}) async {
  final system = await SharedFiles.instance.hasSystemPicker();
  if (!context.mounted) return null;
  final browse = system == null || ResponsiveHelper.isTelevisionDevice
      ? ResponsiveHelper.isDesktopOrTV(context)
      : !system;
  if (!browse) return _pickWithSystem();

  final picked = await Navigator.of(context).push<PickedFileBytes?>(
    MaterialPageRoute(
      builder: (_) => FileBrowserScreen(
        title: title,
        extensions: extensions,
        systemPicker: system == true ? _pickWithSystem : null,
      ),
    ),
  );
  return picked;
}

Future<PickedFileBytes?> _pickWithSystem() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.any,
    allowMultiple: false,
    withData: true,
  );
  if (result == null || result.files.isEmpty) return null;
  final file = result.files.single;
  final bytes = file.bytes;
  if (bytes == null) return null;
  return PickedFileBytes(bytes: bytes, name: file.name);
}

/// Lee [file] entero, o lanza si Android no deja.
Future<PickedFileBytes> readPickedFile(File file) async => PickedFileBytes(
      bytes: await file.readAsBytes(),
      name: file.path.split(Platform.pathSeparator).last,
    );
