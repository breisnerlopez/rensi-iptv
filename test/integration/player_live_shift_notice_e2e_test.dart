import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_host.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Con poco sitio libre (lo que finge `qa_pref qa_free_mb=900` en una TV) el
// retroceso se queda en el último minuto. Eso se DICE en pantalla, una vez:
// visto en la TV de 65, el aviso se daba antes de que el canal se viera y se
// perdía (la protección del disco funcionaba, pero nadie sabía por qué).
void main() {
  preparaCortes();

  testWidgets('poco espacio (900 MB libres): el canal se ve, el retroceso '
      'queda en memoria y el aviso SALE en pantalla', (t) async {
    final root = await t.runAsync(
        () async => Directory.systemTemp.createTempSync('aviso_sitio'));
    LiveShiftSession.directoryOverride = () async => root!;
    // Lo mismo que devuelve `liveShiftFreeBytes` con `qa_free_mb=900`.
    LiveShiftSession.freeSpaceOverride = (_) async => 900 * 1024 * 1024;
    LiveShiftHost.debugResetNotices();
    addTearDown(() {
      LiveShiftSession.directoryOverride = null;
      LiveShiftSession.freeSpaceOverride = null;
      LiveShiftHost.debugResetNotices();
      liveShiftLimit.value = null;
      if (root!.existsSync()) root.deleteSync(recursive: true);
    });
    final avisos = {
      for (final l in AppLocalizations.supportedLocales)
        lookupAppLocalizations(l).ret_no_space,
    };
    bool enPantalla() =>
        avisos.any((texto) => find.text(texto).evaluate().isNotEmpty);
    // En la TV tiene que salir por el aviso del PROPIO reproductor, encima
    // del vídeo, y no por el de la página de debajo.
    bool enElReproductor() => avisos.any((texto) => find
        .descendant(
            of: find.byKey(const ValueKey('player_toast')),
            matching: find.text(texto))
        .evaluate()
        .isNotEmpty);

    final d = ConRafaga(t, rafaga: 10);
    addTearDown(d.proveedor.para);
    await d.abre();
    expect(enPantalla(), isFalse, reason: 'aún no hay canal que ver');
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    expect(liveShiftLimit.value, LiveShiftLimit.noSpace);
    await d.hasta(enPantalla, 15);
    expect(enPantalla(), isTrue, reason: 'el aviso de poco espacio se ve');
    expect(enElReproductor(), isTrue,
        reason: 'por el aviso del reproductor, con el canal ya a la vista');
    expect(d.posicion.inSeconds, greaterThanOrEqualTo(2));
    expect(d.error(), isFalse);
    expect(
        await t.runAsync(() async =>
            root!.listSync(recursive: true).whereType<File>().toList()),
        isEmpty,
        reason: 'nada a disco');
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
