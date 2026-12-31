import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';

/// El índice en memoria: el disco real no avanza con el reloj de los tests.
class MemoryIndexStore extends DriveIndexStore {
  MemoryIndexStore();
  (DateTime?, List<DriveVideo>) data = (null, const []);
  @override
  Future<(DateTime?, List<DriveVideo>)> read() async => data;
  @override
  Future<void> write(DateTime at, List<DriveVideo> videos) async =>
      data = (at, videos);
  @override
  Future<void> clear() async => data = (null, const []);
}

/// Lo mismo para lo que recuerda la sincronización.
class MemorySyncStore extends DriveSyncStore {
  MemorySyncStore();
  DriveSyncMemory data = const DriveSyncMemory();
  @override
  Future<DriveSyncMemory> read() async => data;
  @override
  Future<void> write(DriveSyncMemory m) async => data = m;
  @override
  Future<void> clear() async => data = const DriveSyncMemory();
}
