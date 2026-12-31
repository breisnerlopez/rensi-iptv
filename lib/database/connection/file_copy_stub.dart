import 'dart:io';

Future<bool> copyDatabase(
  File database,
  File target, {
  required bool Function(int version) when,
  Future<void> Function()? before,
}) => throw UnsupportedError('Sin SQLite nativo no hay archivo que copiar');

int? freeBytesAt(String path) => null;
