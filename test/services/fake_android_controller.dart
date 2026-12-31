import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' show VideoParams;

class _Lock {
  Future<void> _last = Future.value();
  Future<void> synchronized(Future<void> Function() body) =>
      _last = _last.then((_) => body());
}

/// Lo que se usa de AndroidVideoController, que media_kit no exporta.
class FakeAndroidController {
  final wid = ValueNotifier<int?>(null);
  final rect = ValueNotifier<Rect?>(const Rect.fromLTWH(0, 0, 1920, 1080));
  final lock = _Lock();
  final waitUntilFirstFrameRenderedCompleter = Completer<void>();
  StreamSubscription<VideoParams>? videoParamsSubscription;
  void widListener() {}
}
