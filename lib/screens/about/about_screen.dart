import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/screens/about/licenses_screen.dart';
import 'package:url_launcher/url_launcher.dart';

/// Direcciones públicas de Rensi.
abstract final class RensiLinks {
  static const source = 'https://github.com/breisnerlopez/rensi-iptv';
  static const origin = 'https://github.com/bsogulcan/another-iptv-player';
  static const privacy =
      'https://breisnerlopez.github.io/rensi-iptv/privacy.html';
}

/// «Acerca de»: versión, origen del proyecto, licencias y avisos obligatorios.
/// Se lee y se recorre entera con el mando; en TV, los enlaces salen como QR.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key, this.version});

  /// Solo para tests; por defecto, la del paquete instalado.
  final String? version;

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  late String _version = widget.version ?? '';

  @override
  void initState() {
    super.initState();
    if (widget.version == null) _readVersion();
  }

  Future<void> _readVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _version = '${info.version} (${info.buildNumber})');
      }
    } catch (_) {
      // Sin versión la pantalla sigue sirviendo.
    }
  }

  Future<void> _open(String title, String url) async {
    if (!RensiMetrics.of(context).isTv) {
      try {
        if (await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        )) {
          return;
        }
      } catch (_) {
        // Sin navegador: se enseña la dirección.
      }
      if (!mounted) return;
    }
    await showRensiDialog<void>(
      context,
      title: title,
      message: context.loc.mar_scan,
      content: Column(
        children: [
          _LinkQr(url),
          const SizedBox(height: RensiSpace.s3),
          Builder(
            builder: (context) => Text(
              url,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              style: RensiType.of(
                context,
              ).label.copyWith(color: RensiColors.of(context).text),
            ),
          ),
        ],
      ),
      actions: [RensiDialogAction(label: context.loc.dis_close, value: null)],
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final brand = _Brand(version: _version);
    final rows = [
      RensiListRow(
        key: const ValueKey('f:acerca:licencias'),
        icon: RensiIcons.info,
        title: loc.mar_licenses,
        subtitle: loc.mar_licenses_help,
        chevron: true,
        autofocus: true,
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const LicensesScreen())),
      ),
      for (final (key, icon, title, help, url) in [
        (
          'origen',
          RensiIcons.person,
          loc.mar_origin,
          loc.mar_origin_help,
          RensiLinks.origin,
        ),
        (
          'codigo',
          RensiIcons.share,
          loc.mar_source,
          loc.mar_source_help,
          RensiLinks.source,
        ),
        (
          'privacidad',
          RensiIcons.lock,
          loc.mar_privacy,
          loc.mar_privacy_help,
          RensiLinks.privacy,
        ),
      ])
        RensiListRow(
          key: ValueKey('f:acerca:$key'),
          icon: icon,
          title: title,
          subtitle: help,
          onPressed: () => _open(title, url),
        ),
    ];

    if (m.isTv) {
      return RensiScreen(
        child: Padding(
          padding: m.screenPadding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 352, child: SingleChildScrollView(child: brand)),
              const SizedBox(width: RensiSpace.s6),
              Expanded(child: ListView(children: rows)),
            ],
          ),
        ),
      );
    }
    return RensiScreen(
      appBar: AppBar(title: Text(loc.about)),
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: EdgeInsets.symmetric(vertical: m.marginV),
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: m.marginH),
                  child: brand,
                ),
                const SizedBox(height: RensiSpace.s5),
                ...rows,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.version});
  final String version;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Image.asset(
            'assets/logo_foreground.png',
            width: 80,
            height: 80,
            filterQuality: FilterQuality.medium,
          ),
        ),
        const SizedBox(height: RensiSpace.s3),
        Text(
          kRensiQa ? 'Rensi QA' : 'Rensi IPTV',
          style: t.title.copyWith(color: c.text),
        ),
        if (version.isNotEmpty)
          Text(
            loc.mar_version(version),
            style: t.body.copyWith(color: c.text2),
          ),
        const SizedBox(height: RensiSpace.s4),
        Text(loc.mar_no_content, style: t.bodyLarge.copyWith(color: c.text)),
        for (final notice in [
          loc.mar_tmdb_notice,
          loc.mar_trakt_notice,
          loc.mar_opensubtitles_notice,
        ])
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s3),
            child: Text(notice, style: t.label.copyWith(color: c.text2)),
          ),
      ],
    );
  }
}

/// QR oscuro sobre crema con los cuatro módulos de margen que piden los
/// lectores.
class _LinkQr extends StatelessWidget {
  const _LinkQr(this.url);
  final String url;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.dark();
    return QrImageView(
      data: url,
      size: 200,
      padding: const EdgeInsets.all(20),
      backgroundColor: c.focus,
      eyeStyle: QrEyeStyle(eyeShape: QrEyeShape.square, color: c.onFocus),
      dataModuleStyle: QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: c.onFocus,
      ),
    );
  }
}
