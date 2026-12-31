import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Hace que la app crea que está (o no) en una TV.
Future<void> pretendTelevision(bool tv) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('info.breisner.rensi.iptv/pip');
  messenger.setMockMethodCallHandler(
      channel, (c) async => c.method == 'isTelevision' ? tv : null);
  await ResponsiveHelper.initTelevisionFlag();
  messenger.setMockMethodCallHandler(channel, null);
}
