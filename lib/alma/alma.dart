/// «Detalles con alma»: la única puerta. Desde fuera de `lib/alma/` solo se
/// importa este archivo (lo vigila `test/alma/estructura_test.dart`).
///
/// [Alma] no tiene widgets, temporizadores, oyentes ni E/S: funciones puras
/// que devuelven una frase, o null cuando no toca decir nada («mejor un hueco
/// que una frase falsa»). El único widget de los cimientos es la compuerta
/// [AlmaDetalle], sin estado. Los juegos viven en `lib/alma/juegos/` y nada de
/// este archivo los alcanza: solo los nombra `lib/alma/sala.dart`.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

export 'detalle.dart' show AlmaDetalle, AlmaPieza, AlmaVisible;
export 'fondo_seguro.dart' show AlmaPrivacy;
export 'interruptores.dart' show AlmaSwitches;
export 'reloj.dart' show AlmaReloj;

/// Cuándo acaba algo que se empieza (o se sigue) ahora.
@immutable
class AlmaEnd {
  const AlmaEnd(this.at, this.time, {required this.tomorrow});

  /// Instante en que acaba, hora local.
  final DateTime at;

  /// La hora ya escrita en el formato del aparato («23:47», «11:47 PM»).
  final String time;

  /// Acaba ya en el día siguiente.
  final bool tomorrow;
}

enum AlmaAgoUnit { today, yesterday, days, weeks, months, years }

/// Hace cuánto pasó algo, en la unidad en que se dice.
@immutable
class AlmaAgo {
  const AlmaAgo(this.unit, this.n, this.days);
  final AlmaAgoUnit unit;

  /// Cuántas unidades (1 en [AlmaAgoUnit.today] y [AlmaAgoUnit.yesterday]).
  final int n;

  /// Días de calendario transcurridos.
  final int days;
}

/// Las frases de los detalles. Una por pantalla y pintado:
/// `final alma = Alma.of(context);`. En pruebas, el constructor con [now] y
/// [hora] fijos (o `withClock` del paquete `clock`).
@immutable
class Alma {
  const Alma({
    required this.loc,
    required String Function(DateTime t) hora,
    DateTime Function()? now,
  })  : _hora = hora,
        _now = now;

  /// Con el idioma y el formato de hora (12/24 h) del aparato: el mismo
  /// `formatTimeOfDay` que usa la cabecera del reproductor.
  factory Alma.of(BuildContext context, {DateTime Function()? now}) {
    final material = MaterialLocalizations.of(context);
    final h24 = MediaQuery.alwaysUse24HourFormatOf(context);
    return Alma(
      loc: AppLocalizations.of(context)!,
      hora: (t) => material.formatTimeOfDay(
        TimeOfDay.fromDateTime(t),
        alwaysUse24HourFormat: h24,
      ),
      now: now,
    );
  }

  final AppLocalizations loc;
  final String Function(DateTime t) _hora;
  final DateTime Function()? _now;

  /// El reloj: el inyectado o, si no, `clock.now()`.
  DateTime now() => (_now ?? clock.now)();

  /// Una hora del día en el formato del aparato.
  String hora(DateTime t) => _hora(t);

  // --- El reloj -------------------------------------------------------------

  /// Cuándo acaba lo que dura aún [remaining] a velocidad [speed]. Null si no
  /// queda nada, o si acabaría pasado mañana (dato que no es de fiar).
  AlmaEnd? end(Duration remaining, {double speed = 1}) {
    if (remaining <= Duration.zero) return null;
    final s = speed.isFinite && speed > 0 ? speed : 1.0;
    final from = now();
    final at = from
        .add(Duration(microseconds: (remaining.inMicroseconds / s).round()));
    final days = _calendarDays(from, at);
    if (days > 1) return null;
    return AlmaEnd(at, _hora(at), tomorrow: days == 1);
  }

  /// «Termina a las 23:47» · «Termina mañana a las 0:12».
  String? endsAt(Duration remaining, {double speed = 1}) {
    final e = end(remaining, speed: speed);
    if (e == null) return null;
    return e.tomorrow ? loc.alma_ends_tomorrow(e.time) : loc.rep_ends_at(e.time);
  }

  /// «1 h 34 min» · «2 h» · «38 min». Null sin duración. Redondea al minuto;
  /// lo que no llega a un minuto cuenta como uno.
  String? duration(Duration d) {
    if (d <= Duration.zero) return null;
    final total = (d.inSeconds / 60).round().clamp(1, 1 << 31);
    final h = total ~/ 60, m = total % 60;
    if (h == 0) return loc.alma_dur_m(m);
    return m == 0 ? loc.alma_dur_h(h) : loc.alma_dur_hm(h, m);
  }

  // --- Tu serie -------------------------------------------------------------

  /// «Te quedan 2 episodios · 1 h 34 min». Sin [total] fiable (null o cero),
  /// solo el recuento. Null si no queda ninguno.
  String? episodesLeft(int n, {Duration? total}) {
    if (n <= 0) return null;
    final time = total == null ? null : duration(total);
    return time == null
        ? loc.alma_eps_left(n)
        : loc.alma_eps_left_time(n, time);
  }

  // --- Tu memoria -----------------------------------------------------------

  /// Hace cuánto fue [then]. Null si es del futuro (reloj cambiado).
  AlmaAgo? ago(DateTime then) {
    final at = then.toLocal(), from = now();
    if (at.isAfter(from)) return null;
    final days = _calendarDays(at, from);
    if (days == 0) return AlmaAgo(AlmaAgoUnit.today, 1, days);
    if (days == 1) return AlmaAgo(AlmaAgoUnit.yesterday, 1, days);
    if (days < 14) return AlmaAgo(AlmaAgoUnit.days, days, days);
    if (days < 60) return AlmaAgo(AlmaAgoUnit.weeks, days ~/ 7, days);
    final years = _fullYears(at, from);
    if (years >= 1) return AlmaAgo(AlmaAgoUnit.years, years, days);
    return AlmaAgo(AlmaAgoUnit.months, (days ~/ 30).clamp(2, 11), days);
  }

  /// «Lo dejaste el martes por la noche» · «Lo dejaste anoche» · «Lo dejaste
  /// hace 3 semanas». [lastWatched] es la última vez que se vio sin acabarlo.
  /// Null si fue hace menos de 12 horas (lo tiene fresco) o en el futuro.
  String? leftOff(DateTime lastWatched) {
    final at = lastWatched.toLocal();
    final a = ago(at);
    if (a == null || now().difference(at) < const Duration(hours: 12)) {
      return null;
    }
    final part = _part(at.hour);
    return switch (a.unit) {
      AlmaAgoUnit.today => loc.alma_left_today(part),
      AlmaAgoUnit.yesterday => loc.alma_left_yesterday(part),
      AlmaAgoUnit.days => a.days < 7
          ? loc.alma_left_weekday('d${at.weekday}', part).trim()
          : loc.alma_left_days(a.n),
      AlmaAgoUnit.weeks => loc.alma_left_weeks(a.n),
      AlmaAgoUnit.months => loc.alma_left_months(a.n),
      AlmaAgoUnit.years => loc.alma_left_years(a.n),
    };
  }

  /// «La viste ayer» · «La viste hace un año». Para una PELÍCULA vista hasta
  /// el final en [watchedAt] (fecha real: quien llama descarta lo marcado a
  /// mano sin fecha). Null si es del futuro.
  String? seenAgo(DateTime watchedAt) {
    final a = ago(watchedAt);
    if (a == null) return null;
    return switch (a.unit) {
      AlmaAgoUnit.today => loc.alma_seen_today,
      AlmaAgoUnit.yesterday => loc.alma_seen_yesterday,
      AlmaAgoUnit.days => loc.alma_seen_days(a.n),
      AlmaAgoUnit.weeks => loc.alma_seen_weeks(a.n),
      AlmaAgoUnit.months => loc.alma_seen_months(a.n),
      AlmaAgoUnit.years => loc.alma_seen_years(a.n),
    };
  }

  // --------------------------------------------------------------------------

  /// Días de calendario de [a] a [b] (por fecha local, sin que el cambio de
  /// hora de verano cuente de más o de menos).
  static int _calendarDays(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day)
          .difference(DateTime.utc(a.year, a.month, a.day))
          .inDays;

  static int _fullYears(DateTime a, DateTime b) {
    final before =
        b.month < a.month || (b.month == a.month && b.day < a.day) ? 1 : 0;
    return b.year - a.year - before;
  }

  /// Momento del día: madrugada 0–5, mañana 6–11, tarde 12–17, atardecer
  /// 18–20, noche 21–23. Cada idioma lo dice a su manera en el ARB.
  static String _part(int hour) => hour < 6
      ? 'dawn'
      : hour < 12
          ? 'morning'
          : hour < 18
              ? 'afternoon'
              : hour < 21
                  ? 'evening'
                  : 'night';
}
