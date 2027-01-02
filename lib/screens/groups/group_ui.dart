import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

/// Qué se estaba haciendo cuando falló: el mismo motivo se explica distinto.
enum GroupTask {
  /// Poner al día el grupo en segundo plano.
  sync,

  /// Crear un grupo, crear o anular un código, unirse.
  signUp,

  /// Unirse: un «ya no eres miembro» aquí es un veto.
  join,

  /// Quitar a alguien, traspasar o borrar.
  manage,

  /// Salir: un «no eres quien lleva el grupo» aquí es «traspásalo antes».
  leave,
}

/// Frase para cada motivo de fallo: qué pasó y qué se puede hacer. Nunca un
/// texto genérico, y nunca el nombre del servicio.
String groupErrorText(
  BuildContext context,
  GroupError e, {
  GroupTask task = GroupTask.sync,
  DateTime? now,
  DateTime? until,
}) {
  final l = context.loc;
  // Cuándo vuelve: lo sabe el servicio; si no, la medianoche del Pacífico.
  String hour() => groupTime(
      context, until ?? groupQuotaRenewal(now ?? DateTime.now()));
  return switch (e) {
    GroupError.notConfigured => l.grupos_err_not_configured,
    GroupError.offline => l.grupos_err_offline,
    GroupError.server || GroupError.invalidResponse => l.grupos_err_server,
    GroupError.tooLarge => l.grupos_err_too_large,
    GroupError.quota => switch (task) {
        GroupTask.signUp || GroupTask.join => l.grupos_err_quota_signup,
        GroupTask.manage ||
        GroupTask.leave =>
          l.grupos_err_quota_manage(hour()),
        GroupTask.sync => l.grupos_err_quota(hour()),
      },
    GroupError.gone => l.grupos_err_gone,
    GroupError.expelled => task == GroupTask.join
        ? l.grupos_err_banned
        : l.grupos_err_expelled,
    GroupError.badCode => l.grupos_err_bad_code,
    GroupError.codeExpired => l.grupos_err_code_expired,
    GroupError.full => l.grupos_err_full(GroupService.maxMembers),
    GroupError.notOwner => task == GroupTask.leave
        ? l.grupos_err_leave_owner
        : l.grupos_err_not_owner,
    GroupError.tooManyDevices =>
      l.grupos_err_too_many_devices(GroupService.maxDevicesPerMember),
    GroupError.alreadyOwner => l.grupos_err_already_owner,
    GroupError.banned => l.grupos_err_banned,
  };
}

/// Cuándo vuelve el servicio tras agotarse el límite del día: la medianoche
/// del Pacífico, en la hora de este aparato.
///
/// Solo para cuando el servicio aún no lo sabe (`GroupService.quotaUntil`).
DateTime groupQuotaRenewal(DateTime now) {
  final utc = now.toUtc();
  // Horario de verano de EE. UU.: del segundo domingo de marzo al primero de
  // noviembre, a las 2:00 locales (10:00 y 9:00 UTC).
  DateTime sunday(int year, int month, int nth) {
    final first = DateTime.utc(year, month, 1);
    final toSunday = (DateTime.sunday - first.weekday) % 7;
    return DateTime.utc(year, month, 1 + toSunday + 7 * (nth - 1));
  }

  bool summer(DateTime t) {
    final start = sunday(t.year, 3, 2).add(const Duration(hours: 10));
    final end = sunday(t.year, 11, 1).add(const Duration(hours: 9));
    return !t.isBefore(start) && t.isBefore(end);
  }

  final pacific = utc.subtract(Duration(hours: summer(utc) ? 7 : 8));
  final day = DateTime.utc(pacific.year, pacific.month, pacific.day + 1);
  // El desfase es el de ESA medianoche, no el de ahora: la noche del cambio
  // de hora no coinciden. El cambio es a las 2:00, así que solo vale uno.
  final inSummer = day.add(const Duration(hours: 7));
  final midnight =
      summer(inSummer) ? inSummer : day.add(const Duration(hours: 8));
  return midnight.toLocal();
}

String groupTime(BuildContext context, DateTime date) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

/// «hace 2 h»: la antigüedad de lo último que se supo del grupo.
String groupAge(AppLocalizations l, Duration age) {
  if (age.inMinutes < 1) return l.grupos_age_now;
  if (age.inHours < 1) return l.grupos_age_minutes(age.inMinutes);
  if (age.inDays < 1) return l.grupos_age_hours(age.inHours);
  return l.grupos_age_days(age.inDays);
}

/// «Caduca en 47 h».
String groupExpiry(AppLocalizations l, Duration left) {
  if (left.inHours >= 1) return l.grupos_expires_hours(left.inHours);
  final minutes = left.inMinutes < 1 ? 1 : left.inMinutes;
  return l.grupos_expires_minutes(minutes);
}

/// Dice algo en voz alta a quien usa lector de pantalla.
void groupAnnounce(BuildContext context, String message) {
  // ignore: deprecated_member_use
  SemanticsService.announce(message, Directionality.of(context));
}

/// Pantalla con título. En el móvil lleva flecha de volver; en TV vuelve ATRÁS.
class GroupPage extends StatelessWidget {
  const GroupPage({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => RensiScreen(
        child: _FocusKeeper(child: Builder(builder: (context) {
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
                          maxLines: 2,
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
        })),
      );
}

/// Con el mando, nunca un foco muerto: cuando lo que tenía el foco desaparece
/// (una espera, un aviso que sustituye a los botones), pasa a lo primero que
/// se pueda pulsar. Lo que pide el foco al aparecer (`autofocus`) va antes.
class _FocusKeeper extends StatefulWidget {
  const _FocusKeeper({required this.child});
  final Widget child;

  @override
  State<_FocusKeeper> createState() => _FocusKeeperState();
}

class _FocusKeeperState extends State<_FocusKeeper> {
  bool _pending = false;

  void _later() {
    if (_pending) return;
    _pending = true;
    // Dos fotogramas: el primero deja actuar a `autofocus`.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pending = false;
        if (mounted) _check();
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  void _check() {
    if (MediaQuery.maybeNavigationModeOf(context) !=
        NavigationMode.directional) {
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final primary = FocusManager.instance.primaryFocus;
    final scope = FocusScope.of(context);
    // Vivo: en algo de esta pantalla que se puede pulsar, o escribiendo.
    if (primary != null &&
        primary.context != null &&
        (scope.traversalDescendants.contains(primary) ||
            primary.context!.widget is EditableText ||
            primary.context!.findAncestorWidgetOfExactType<EditableText>() !=
                null)) {
      return;
    }
    for (final node in scope.traversalDescendants) {
      if (node.canRequestFocus && !node.skipTraversal) {
        node.requestFocus();
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _later();
    return widget.child;
  }
}

/// Lista de filas centrada y con ancho legible.
class GroupList extends StatelessWidget {
  const GroupList({super.key, required this.children, this.controller});

  final List<Widget> children;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    // Todo construido desde el principio, no según se desplaza: así la
    // cruceta y el lector de pantalla llegan a cada fila.
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: SingleChildScrollView(
          controller: controller,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        ),
      ),
    );
  }
}

/// Espera con rótulo: ninguna pasa de un segundo sin decir qué se hace.
class GroupBusy extends StatelessWidget {
  const GroupBusy({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Center(
        child: Semantics(
          liveRegion: true,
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
        ),
      );
}

/// Un aviso dentro de la pantalla: texto, nunca solo color. Con [error] se
/// lee en voz alta al aparecer.
class GroupNotice extends StatelessWidget {
  const GroupNotice(this.text,
      {super.key, this.error = false, this.icon, this.live = true});

  final String text;
  final bool error;
  final IconData? icon;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Semantics(
      liveRegion: live,
      container: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: RensiSpace.s3),
        padding: const EdgeInsets.all(RensiSpace.s3),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: RensiRadius.containerAll,
          border: Border.all(color: error ? c.error : c.hairline),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: RensiSpace.s3),
            child: ExcludeSemantics(
              child: Icon(
                icon ?? (error ? RensiIcons.error : RensiIcons.info),
                size: 24,
                color: error ? c.errorText : c.text2,
              ),
            ),
          ),
          Expanded(
            child: Text(text,
                style: t.bodyLarge
                    .copyWith(color: error ? c.errorText : c.text)),
          ),
        ]),
      ),
    );
  }
}

/// El código de invitación, lo más grande de la pantalla: bloques de
/// cuatro, siempre de izquierda a derecha y leído carácter a carácter.
///
/// Incompleto, enseña los huecos que faltan. Si no cabe a su tamaño (un
/// teléfono estrecho), se encoge entero.
class GroupCodeView extends StatelessWidget {
  const GroupCodeView(this.code, {super.key, this.size, this.live = false});

  final String code;

  /// Alto de letra; por defecto 52 en TV y 40 en el resto.
  final double? size;

  /// Anuncia cada cambio (mientras se escribe).
  final bool live;

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final font = size ?? (m.isTv ? 52.0 : 40.0);
    final chars = code.split('');
    final style = RensiType.of(context)
        .bodyLarge
        .copyWith(
          fontSize: font,
          height: 1.15,
          color: c.text,
          fontFeatures: const [FontFeature.tabularFigures()],
        )
        .weight(700);
    Widget cell(int i) => Container(
          width: font * 0.82,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 3,
                color: i < chars.length
                    ? c.text2
                    : i == chars.length
                        ? c.accent
                        : c.hairline2,
              ),
            ),
          ),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(i < chars.length ? chars[i] : ' ', style: style),
        );
    final complete = chars.length >= GroupCode.length;
    final spoken = chars.join(' ');
    return Semantics(
      label: complete
          ? spoken
          : chars.isEmpty
              ? l.grupos_code_progress(0, GroupCode.length)
              : '$spoken. ${l.grupos_code_progress(chars.length, GroupCode.length)}',
      liveRegion: live,
      child: ExcludeSemantics(
        // El código no se invierte en los idiomas de derecha a izquierda.
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            // A tamaño fijo: ya es lo más grande de la pantalla, y ampliado
            // dejaría de caber entero.
            child: MediaQuery.withNoTextScaling(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < GroupCode.length; i++) ...[
                  if (i > 0 && i % 4 == 0) SizedBox(width: font * 0.45),
                  cell(i),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inicial del miembro en un círculo. Todos iguales: nada depende del color.
class GroupInitial extends StatelessWidget {
  const GroupInitial(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = name.trim();
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 40,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.surface3,
            shape: BoxShape.circle,
            border: Border.all(color: c.hairline2),
          ),
          child: Center(
            child: t.isEmpty
                ? Icon(RensiIcons.person, size: 22, color: c.text2)
                : MediaQuery.withNoTextScaling(
                    child: Text(
                      t.characters.first.toUpperCase(),
                      style: RensiType.of(context)
                          .heading
                          .copyWith(color: c.text),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// La casilla «Compartir lo que veo» de crear y unirse. Apagada, la actividad
/// no sale de este aparato ni la primera vez.
class GroupShareToggle extends StatelessWidget {
  const GroupShareToggle({super.key, required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    return RensiListRow.toggle(
      title: l.grupos_share_toggle,
      subtitle: on ? l.grupos_share_toggle_on : l.grupos_share_toggle_off,
      subtitleLines: 3,
      on: on,
      onChanged: onChanged,
    );
  }
}

/// «Qué ven los demás de ti», tal cual se enseña antes de crear o unirse.
class GroupPrivacyText extends StatelessWidget {
  const GroupPrivacyText({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    Widget line(String s) => Padding(
          padding: const EdgeInsets.only(top: RensiSpace.s2),
          child: Text(s, style: t.bodyLarge.copyWith(color: c.text2)),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(l.grupos_privacy_title, style: t.heading),
        ),
        line(l.grupos_privacy_seen),
        line(l.grupos_privacy_never),
        line(l.grupos_privacy_pause),
      ],
    );
  }
}

/// Diálogo con «Qué ven los demás de ti».
Future<void> showGroupPrivacy(BuildContext context) {
  final l = context.loc;
  return showRensiDialog<bool>(
    context,
    title: l.grupos_privacy_title,
    message: [
      l.grupos_privacy_seen,
      l.grupos_privacy_never,
      l.grupos_privacy_pause,
    ].join('\n\n'),
    actions: [
      RensiDialogAction(label: l.grupos_understood, value: true),
    ],
  );
}
