// «Enviar mi configuración a la TV»: lo que dicen los dos avisos, el del teléfono
// y el de la TV, es lo que de verdad viaja, en los diez idiomas.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/services/backup/backup_collector.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_screen.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';

/// Cómo nombra el aviso cada secreto que viaja. Son nombres propios: iguales en
/// todos los idiomas.
const _secrets = {
  'trakt.tokens': 'Trakt',
  'tmdb.credential': 'TMDB',
  'opensubtitles.api_key': 'OpenSubtitles',
  'parental.pin': 'PIN',
};

/// Secretos que el aviso nombra con una palabra de cada idioma (la última de
/// [_words]): quién soy en mi grupo.
const _named = {'groups.person'};

/// Lo demás, por idioma: contraseñas de las listas, ajustes, cada tabla y el grupo.
const _words = {
  'es': ['listas', 'contraseña', 'ajustes', 'favoritos', 'historial', 'recordatorios', 'grupo'],
  'en': ['playlists', 'passwords', 'settings', 'favorites', 'history', 'reminders', 'group'],
  'fr': ['listes', 'mots de passe', 'réglages', 'favoris', 'historique', 'rappels', 'groupe'],
  'de': ['Listen', 'Passwort', 'Einstellungen', 'Favoriten', 'Verlauf', 'Erinnerungen', 'Gruppe'],
  'pt': ['listas', 'senha', 'definições', 'favoritos', 'histórico', 'lembretes', 'grupo'],
  'ru': ['лейлисты', 'паролями', 'настройки', 'избранное', 'истори', 'напоминания', 'групп'],
  'tr': ['isteler', 'parola', 'ayarlar', 'favori', 'geçmiş', 'hatırlatıcı', 'grup'],
  'hi': ['सूचियाँ', 'पासवर्ड', 'सेटिंग्स', 'पसंदीदा', 'इतिहास', 'रिमाइंडर', 'समूह'],
  'ar': ['قوائم', 'كلمات المرور', 'إعدادات', 'مفضلت', 'سجل', 'تذكيرات', 'المجموعة'],
  'zh': ['播放列表', '密码', '设置', '收藏', '历史记录', '提醒', '群组'],
};

/// Tabla que viaja → su sitio en [_words].
const _tables = {
  'playlists': 0,
  'favorites': 3,
  'watch_histories': 4,
  'reminders': 5,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('todo lo que viaja tiene su nombre en el aviso', () {
    expect({
      for (final s in PrefsRegistry.secrets)
        if (s.scope.travels) s.name,
    }, {..._secrets.keys, ..._named},
        reason: 'un secreto nuevo se dice en los avisos');
    expect({
      for (final t in PrefsRegistry.tables)
        if (t.scope == PrefScope.backup) t.name,
    }, _tables.keys.toSet(), reason: 'una tabla nueva se dice en los avisos');
  });

  test('y viaja de verdad: la copia que se envía lleva esos secretos', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'trakt.tokens': '{}',
      'tmdb.credential': 'clave-inventada',
      'opensubtitles.api_key': 'otra-inventada',
    });
    await getIt.reset();
    final db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    addTearDown(() async {
      await getIt.reset();
      await db.close();
    });
    await ParentalService.instance.setPin('4321');
    final sent = await BackupCollector.payload();
    expect((sent['credentials'] as Map).keys.toSet(), _secrets.keys.toSet());
  });

  for (final locale in AppLocalizations.supportedLocales) {
    test('${locale.languageCode}: los dos avisos lo enumeran todo', () async {
      final loc = await AppLocalizations.delegate.load(locale);
      final words = _words[locale.languageCode]!;
      for (final body in [
        loc.cst_send_config_body,
        loc.cst_config_body('Pixel'),
      ]) {
        for (final w in [...words, ..._secrets.values]) {
          // En árabe «المفضلة» y «مفضلته» solo comparten la raíz.
          final stem = w == 'مفضلت' ? 'مفضل' : w;
          expect(body.toLowerCase(), contains(stem.toLowerCase()));
        }
      }
      expect(loc.cst_config_body('Pixel'), contains('Pixel'));
    });
  }

  // El texto es largo: los botones siguen a mano en el móvil más estrecho y en TV.
  for (final (size, scale) in const [
    (Size(320, 480), 1.3),
    (Size(800, 360), 1.0),
    (Size(960, 540), 1.5),
  ]) {
    testWidgets('caben a $size con letra x$scale', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext context;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: Builder(builder: (c) {
          context = c;
          return const Scaffold();
        }),
      ));
      final loc = AppLocalizations.of(context)!;

      final controller = CastSenderController();
      addTearDown(controller.dispose);
      final sending = confirmSendConfiguration(context, controller);
      await tester.pumpAndSettle();
      expect(find.text(loc.cst_send_config_body), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(loc.cst_cancel));
      await tester.pumpAndSettle();
      await sending;

      final asking = askReceiveConfig(Navigator.of(context), 'Pixel');
      await tester.pumpAndSettle();
      expect(find.text(loc.cst_config_body('Pixel')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(loc.cst_config_reject));
      await tester.pumpAndSettle();
      expect(await asking, isFalse);
    });
  }

  group('la TV dice cómo acabó «Enviar mi configuración»', () {
    Future<NavigatorState> pump(WidgetTester tester, String locale) async {
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: key,
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const Scaffold(body: SizedBox.expand()),
      ));
      return key.currentState!;
    }

    Future<void> dismiss(WidgetTester tester, NavigatorState nav) async {
      ScaffoldMessenger.of(nav.context).clearSnackBars();
      await tester.pumpAndSettle();
    }

    testWidgets('si el vídeo elegido en el teléfono no vale en la TV, lo '
        'avisa', (tester) async {
      for (final locale in ['es', 'en', 'ar', 'zh']) {
        final nav = await pump(tester, locale);
        final loc = AppLocalizations.of(nav.context)!;
        showCastTvMessage(nav, ok: true, videoAdjusted: true);
        await tester.pumpAndSettle();
        expect(find.textContaining(loc.cst_config_done), findsOneWidget);
        expect(find.textContaining(loc.bak_fit_note), findsOneWidget);
        expect(tester.takeException(), isNull, reason: locale);
        // Sigue a la vista pasado el tiempo de un aviso normal.
        await tester.pump(const Duration(seconds: 6));
        expect(find.textContaining(loc.bak_fit_note), findsOneWidget);
        await dismiss(tester, nav);
      }
    });

    testWidgets('sin nada que avisar, o si falló, solo el resultado',
        (tester) async {
      final nav = await pump(tester, 'es');
      final loc = AppLocalizations.of(nav.context)!;
      showCastTvMessage(nav, ok: true);
      await tester.pumpAndSettle();
      expect(find.text(loc.cst_config_done), findsOneWidget);
      expect(find.textContaining(loc.bak_fit_note), findsNothing);
      await dismiss(tester, nav);
      showCastTvMessage(nav, ok: false, videoAdjusted: true);
      await tester.pumpAndSettle();
      expect(find.text(loc.cst_config_failed), findsOneWidget);
      await dismiss(tester, nav);
    });
  });
}
