import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/drive/drive_consent_server.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';

/// Frase para cada motivo de fallo: qué pasó y qué se puede hacer.
String driveErrorText(AppLocalizations l, DriveError e) => switch (e) {
      DriveError.notConfigured => l.drv_err_not_configured,
      DriveError.notConnected || DriveError.reconnect => l.drv_err_reconnect,
      DriveError.denied => l.drv_err_denied,
      DriveError.codeExpired => l.drv_err_code_expired,
      DriveError.missingScope => l.drv_err_missing_scope,
      DriveError.offline => l.drv_err_offline,
      DriveError.rateLimited => l.drv_err_rate_limited,
      DriveError.storageFull => l.drv_err_storage_full,
      DriveError.downloadQuota => l.drv_err_download_quota,
      DriveError.notFound => l.drv_err_not_found,
      DriveError.forbidden => l.drv_err_forbidden,
      DriveError.apiDisabled ||
      DriveError.server ||
      DriveError.invalidResponse ||
      DriveError.cancelled =>
        l.drv_err_server,
    };

String driveBytes(int bytes) {
  if (bytes < 1000) return '$bytes B';
  const units = ['kB', 'MB', 'GB', 'TB'];
  var v = bytes / 1000;
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return '${v < 10 ? v.toStringAsFixed(1) : v.round()} ${units[i]}';
}

/// «hoy, 21:14» para lo reciente; fecha y hora para lo demás.
String driveDate(BuildContext context, DateTime date, {DateTime? now}) {
  final m = MaterialLocalizations.of(context);
  final time = m.formatTimeOfDay(
    TimeOfDay.fromDateTime(date),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  final days = DateUtils.dateOnly(now ?? DateTime.now())
      .difference(DateUtils.dateOnly(date))
      .inDays;
  if (days == 0) return context.loc.drv_today_at(time);
  return '${m.formatMediumDate(date)}, $time';
}

DriveConsentTexts driveConsentTexts(BuildContext context) {
  final l = context.loc;
  return DriveConsentTexts(
    title: l.drv_page_title,
    intro: l.drv_page_intro,
    codeLabel: l.drv_page_code_label,
    stepOne: l.drv_page_step_one,
    openGoogle: l.drv_continue_with_google,
    warning: l.drv_unverified_note,
    stepTwo: l.drv_page_step_two,
    pasteHint: l.drv_page_paste_hint,
    send: l.drv_page_send,
    success: l.drv_page_success,
    wrongCode: l.drv_page_wrong_code,
    wrongAddress: l.drv_page_wrong_address,
    failed: l.drv_page_failed,
    rtl: Directionality.of(context) == TextDirection.rtl,
  );
}

/// Pantalla con título. En el móvil lleva flecha de volver; en TV vuelve ATRÁS.
class DrivePage extends StatelessWidget {
  const DrivePage({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => RensiScreen(
        child: Builder(builder: (context) {
          final m = RensiMetrics.of(context);
          return SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                      m.marginH, m.marginV, m.marginH, RensiSpace.s3),
                  child: Row(children: [
                    if (!m.isTv)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                            end: RensiSpace.s2),
                        child: RensiIconButton(
                          icon: RensiIcons.back,
                          label: MaterialLocalizations.of(context)
                              .backButtonTooltip,
                          filled: false,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RensiType.of(context).title,
                        ),
                      ),
                    ),
                  ]),
                ),
                Expanded(child: child),
              ],
            ),
          );
        }),
      );
}

/// Lista de filas de ajuste centrada y con ancho legible.
class DriveSettingsList extends StatelessWidget {
  const DriveSettingsList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
          children: children,
        ),
      ),
    );
  }
}

/// QR oscuro sobre crema con el margen de 4 módulos que piden los lectores.
class DriveQr extends StatelessWidget {
  const DriveQr({super.key, required this.data, this.size = 200});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: context.loc.drv_qr_label,
        image: true,
        child: ExcludeSemantics(
          child: Container(
            width: size,
            height: size,
            decoration: const BoxDecoration(
              color: Color(0xFFF2EBE3),
              borderRadius: RensiRadius.containerAll,
            ),
            // ~29 módulos de lado: 4 de margen son 4/37 del total.
            padding: EdgeInsets.all(size * 4 / 37),
            child: QrImageView(
              data: data,
              padding: EdgeInsets.zero,
              eyeStyle: const QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: Color(0xFF14100D),
              ),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: Color(0xFF14100D),
              ),
            ),
          ),
        ),
      );
}

/// Indicador de espera que sigue siendo legible a tres metros.
class DriveBusy extends StatelessWidget {
  const DriveBusy({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const RensiLoadingDots(),
          const SizedBox(height: RensiSpace.s4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s5),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: RensiType.of(context).bodyLarge,
            ),
          ),
        ]),
      );
}
