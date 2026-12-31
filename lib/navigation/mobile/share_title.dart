import 'package:flutter/widgets.dart';
import 'package:share_plus/share_plus.dart';

/// Comparte una película o serie: nombre, año y su página en TMDb. NUNCA la
/// dirección del vídeo, que en Xtream lleva dentro el usuario y la contraseña.
Future<void> shareTitle(
  BuildContext context, {
  required String title,
  int? year,
  required bool series,
  int? tmdbId,
}) async {
  // iPad y tabletas anclan ahí la hoja de compartir.
  final box = context.findRenderObject();
  await SharePlus.instance.share(ShareParams(
    text: shareText(title: title, year: year, series: series, tmdbId: tmdbId),
    subject: title,
    sharePositionOrigin: box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null,
  ));
}

@visibleForTesting
String shareText({
  required String title,
  int? year,
  required bool series,
  int? tmdbId,
}) {
  final kind = series ? 'tv' : 'movie';
  final link = tmdbId != null
      ? Uri.https('www.themoviedb.org', '/$kind/$tmdbId')
      : Uri.https('www.themoviedb.org', '/search/$kind', {'query': title});
  return '${year == null ? title : '$title ($year)'}\n$link';
}
