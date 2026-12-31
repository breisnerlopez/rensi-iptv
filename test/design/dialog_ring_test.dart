import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/screens/backup/backup_widgets.dart';
import 'package:rensi_iptv/screens/trakt/trakt_review_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

import '../fakes/trakt_harness.dart';
import '../integration/harness.dart';

/// El foco de los botones, visto en una TV real de 55": UN borde (o una placa),
/// entero y dentro del diálogo. `CAPTURAS_FOCO=<carpeta>` guarda cada foco.
void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() async {
    RensiDisplay.instance.debugSet();
    await tearDownHarness();
  });

  const size = Size(960, 540);
  final cream = RensiColors.dark().focus;
  final folder = Platform.environment['CAPTURAS_FOCO'];

  bool isCream(ByteData px, int width, Offset p) {
    final at = (p.dy.round() * width + p.dx.round()) * 4;
    if (at < 0 || at + 3 >= px.lengthInBytes) return false;
    bool near(int i, double want) =>
        (px.getUint8(at + i) - want * 255).abs() < 45;
    return near(0, cream.r) && near(1, cream.g) && near(2, cream.b);
  }

  /// Cuántas franjas crema se cruzan de [from] a [to].
  int bands(ByteData px, int width, Offset from, Offset to) {
    var n = 0;
    var inside = false;
    final steps = ((to - from).distance * 2).ceil();
    for (var i = 0; i <= steps; i++) {
      final now = isCream(px, width, Offset.lerp(from, to, i / steps)! * 2);
      if (now && !inside) n++;
      inside = now;
    }
    return n;
  }

  /// Comprueba el foco actual.
  Future<void> check(WidgetTester t, String name) async {
    final node = FocusManager.instance.primaryFocus!;
    final context = node.context!;
    var box = context.findRenderObject()! as RenderBox;
    final rect = node.rect;
    final ringed =
        context.findAncestorWidgetOfExactType<FocusHighlight>() != null;
    final painted = ringed
        ? rect.inflate(RensiFocusSpec.ringWidth + RensiFocusSpec.ringEdge)
        : rect;

    RenderObject outermost = box;
    if (ringed) {
      context.visitAncestorElements((e) {
        if (e.widget is! FocusHighlight) return true;
        outermost = e.findRenderObject()!;
        return false;
      });
      // El anillo, pegado al botón por los cuatro lados.
      final ring = outermost as RenderBox;
      final outer = ring.localToGlobal(Offset.zero) & ring.size;
      expect(outer.deflate(RensiFocusSpec.ringWidth), rectMoreOrLessEquals(rect),
          reason: name);
    }

    // Dentro de la pantalla y de todo lo que recorte.
    expect((Offset.zero & size).contains(painted.topLeft), isTrue, reason: name);
    expect((Offset.zero & size).contains(painted.bottomRight), isTrue,
        reason: name);
    var child = outermost;
    for (RenderObject? up = child.parent; up != null; up = child.parent) {
      final clip = up.describeApproximatePaintClip(child);
      if (clip != null) {
        final global = MatrixUtils.transformRect(up.getTransformTo(null), clip)
            .inflate(0.01);
        final own = rect.inflate(ringed ? RensiFocusSpec.ringWidth : 0);
        expect(global.contains(own.topLeft) && global.contains(own.bottomRight),
            isTrue,
            reason: '$name: $own recortado por $global ($up)');
      }
      child = up;
    }

    // Dentro del diálogo, con margen.
    Rect? surface;
    context.visitAncestorElements((e) {
      final w = e.widget;
      final dialog = switch (w) {
        Material(:final shape?) =>
          shape is RoundedRectangleBorder &&
              shape.borderRadius == RensiRadius.containerAll,
        DecoratedBox(:final decoration) => decoration is BoxDecoration &&
            decoration.borderRadius == RensiRadius.containerAll,
        _ => false,
      };
      if (!dialog) return true;
      box = e.findRenderObject()! as RenderBox;
      surface = box.localToGlobal(Offset.zero) & box.size;
      return false;
    });
    if (surface case final s?) {
      expect(s.deflate(8).contains(painted.topLeft), isTrue,
          reason: '$name: $painted en $s');
      expect(s.deflate(8).contains(painted.bottomRight), isTrue,
          reason: '$name: $painted en $s');
    }

    // El texto del botón, entero.
    void texts(RenderObject o) {
      if (o is RenderParagraph) {
        expect(o.didExceedMaxLines, isFalse,
            reason: '$name: «${o.text.toPlainText()}» cortado');
      }
      o.visitChildren(texts);
    }

    texts(context.findRenderObject()!);

    // Un solo borde por cada lado.
    await t.runAsync(() async {
      final boundary = harnessBoundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final px = (await image.toByteData())!;
      final c = rect.center;
      final sides = {
        'izquierda': (Offset(rect.left - 7, c.dy), Offset(rect.left + 8, c.dy)),
        'derecha': (Offset(rect.right + 6, c.dy), Offset(rect.right - 8, c.dy)),
        'arriba': (Offset(c.dx, rect.top - 7), Offset(c.dx, rect.top + 7)),
        'abajo': (Offset(c.dx, rect.bottom + 6), Offset(c.dx, rect.bottom - 7)),
      };
      if (folder != null) {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$folder/$name.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      }
      for (final MapEntry(:key, value: (from, to)) in sides.entries) {
        expect(bands(px, image.width, from, to), 1, reason: '$name: $key');
      }
      image.dispose();
    });
  }

  /// Abre con [open] y recorre todos los botones con la cruceta.
  Future<void> walk(
    WidgetTester t,
    String name,
    void Function(BuildContext) open, {
    String lang = 'es',
    double scale = 1,
    int? expected,
  }) async {
    RensiDisplay.instance.debugSet(tvTextScale: scale);
    late BuildContext root;
    await pumpScreen(
      t,
      Builder(builder: (context) {
        root = context;
        return const Scaffold(body: SizedBox.expand());
      }),
      size: size,
      locale: Locale(lang),
    );
    open(root);
    await t.pumpAndSettle();
    final seen = <FocusNode>{};
    Future<void> visit() async {
      final node = FocusManager.instance.primaryFocus!;
      if (node is FocusScopeNode || !seen.add(node)) return;
      await check(t, '$name-$lang-${scale}x-${seen.length}');
    }

    await visit();
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowRight,
    ]) {
      for (var i = 0; i < 4; i++) {
        await t.sendKeyEvent(key);
        await t.pumpAndSettle();
        await visit();
      }
    }
    if (expected != null) expect(seen, hasLength(expected), reason: name);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }

  const looks = [('es', 1.0), ('de', 1.0), ('de', 1.3), ('pt', 1.3)];

  group('un solo borde de foco:', () {
    for (final (kind, button) in [
      ('contorno', (VoidCallback f) => OutlinedButton(onPressed: f, child: const Text('Uno'))),
      ('relleno', (VoidCallback f) => FilledButton(onPressed: f, child: const Text('Uno'))),
      ('elevado', (VoidCallback f) => ElevatedButton(onPressed: f, child: const Text('Uno'))),
      ('texto', (VoidCallback f) => TextButton(onPressed: f, child: const Text('Uno'))),
    ]) {
      testWidgets('botón de Material ($kind) dentro de FocusHighlight',
          (t) async {
        await walk(t, 'material-$kind', (context) {
          showDialog<void>(
            context: context,
            builder: (_) => AlertDialog(
              title: const Text('Título'),
              actions: [FocusHighlight(child: button(() {}))],
            ),
          );
        }, expected: 1);
      });
    }
  });

  final dialogs = <String, (int, void Function(BuildContext))>{
    'trakt-desconectar': (2, (c) => _trakt(c, c.loc.trk_disconnect_q, c.loc.trk_disconnect_body, c.loc.trk_cancel, c.loc.trk_disconnect)),
    'trakt-pendientes': (2, (c) => _trakt(c, c.loc.trk_held_q(3), c.loc.trk_held_body, c.loc.trk_held_discard, c.loc.trk_review_send)),
    'trakt-desmarcar': (3, (c) => showRensiDialog<bool?>(c, title: c.loc.trk_unmark_q, message: c.loc.trk_unmark_body(2), actions: [
          RensiDialogAction(label: c.loc.trk_unmark_here, value: false, autofocus: true),
          RensiDialogAction(label: c.loc.trk_unmark_both, value: true, style: RensiButtonStyle.destructive),
          RensiDialogAction(label: c.loc.trk_cancel, value: null),
        ])),
    'drive-desconectar': (2, (c) => _rensi(c, c.loc.drv_disconnect_title, c.loc.drv_disconnect_body, c.loc.drv_cancel, c.loc.drv_disconnect)),
    'drive-revocar': (2, (c) => _rensi(c, c.loc.drv_revoke_title, c.loc.drv_revoke_body, c.loc.drv_cancel, c.loc.drv_revoke_confirm)),
    'salir': (2, (c) => _rensi(c, c.loc.exit_confirm_title, c.loc.exit_confirm_message, c.loc.cancel, c.loc.exit_confirm_action)),
    'copia-restaurar': (2, (c) => confirmBackupAction(c, title: c.loc.bak_restore, body: c.loc.bak_upgrade_failed_body, action: c.loc.bak_restore)),
    'actualizacion': (2, (c) => _rensi(c, c.loc.bak_upgrade_failed_title, c.loc.bak_upgrade_failed_body, c.loc.bak_continue, c.loc.bak_upgrade_report)),
    'quitar-historial': (2, (c) => confirmRemoveFromHistory(c)),
    'recibir-configuracion': (2, (c) => askReceiveConfig(Navigator.of(c), 'Teléfono del salón')),
    'pin-nuevo': (13, (c) => showNewParentalPinDialog(c)),
  };
  for (final MapEntry(key: name, value: (count, open)) in dialogs.entries) {
    testWidgets('$name: el foco cabe entero en el diálogo', (t) async {
      for (final (lang, scale) in looks) {
        await walk(t, name, open,
            lang: lang, scale: scale, expected: name == 'pin-nuevo' ? null : count);
      }
    });
  }

  testWidgets('diálogo tras vincular Trakt: cada opción, con uno y con varios',
      (t) async {
    TraktConfig.debugClientId = 'app';
    addTearDown(() => TraktConfig.debugClientId = null);
    for (final ids in [1, 5]) {
      final db = harnessDb;
      final h = TraktHarness(db: db);
      h.server.enforceRates = false;
      await t.runAsync(() async {
        for (var i = 0; i < ids; i++) {
          await seedMovie(db, 'm$ids$i', 'Título $i', tmdb: ids * 1000 + i);
          await WatchHistoryService().saveWatchHistory(historyRow('m$ids$i',
              0.4, h.clock.value.subtract(Duration(days: 9 + i))));
        }
        await h.connect();
      });
      expect(h.service.plan.isEmpty, isFalse);
      for (final (lang, scale) in looks) {
        await walk(
          t,
          'trakt-revisar-$ids',
          (c) => Navigator.of(c).push(MaterialPageRoute<void>(
              builder: (_) => TraktReviewScreen(service: h.service))),
          lang: lang,
          scale: scale,
          expected: 4,
        );
      }
    }
  });

}

void _trakt(BuildContext c, String title, String body, String no, String yes) =>
    showDialog<bool>(
      context: c,
      builder: (_) => AlertDialog(title: Text(title), content: Text(body), actions: [
        TraktButton(label: no, autofocus: true, onPressed: () {}),
        TraktButton(label: yes, primary: true, onPressed: () {}),
      ]),
    );

void _rensi(BuildContext c, String title, String body, String no, String yes) =>
    showRensiDialog<bool>(c, title: title, message: body, actions: [
      RensiDialogAction(label: no, value: false, autofocus: true),
      RensiDialogAction(label: yes, value: true, style: RensiButtonStyle.destructive),
    ]);
