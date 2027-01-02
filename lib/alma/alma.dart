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

import 'detalle.dart';

export 'anio.dart';
export 'detalle.dart' show AlmaDetalle, AlmaPieza, AlmaVisible;
export 'fresca.dart' show AlmaFresca;
export 'fondo_seguro.dart' show AlmaPrivacy;
export 'interruptores.dart' show AlmaSwitches;
export 'hechos.dart';
export 'reloj.dart' show AlmaReloj;
export 'sorpresas.dart';

/// Cuándo acaba algo que se empieza (o se sigue) ahora.
@immutable
class AlmaEnd {
  const AlmaEnd(this.at, this.time, {required this.tomorrow, required this.form});

  /// Instante en que acaba, hora local.
  final DateTime at;

  /// La hora ya escrita en el formato del aparato («23:47», «11:47 PM»).
  final String time;

  /// Acaba ya en el día siguiente.
  final bool tomorrow;

  /// `one` si [time] es la una («a la 1:05»), `other` si no («a las 2:05»):
  /// el argumento `hour` de los textos con hora. Ver [Alma.hourForm].
  final String form;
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
///
/// **La compuerta va dentro.** Cada frase pregunta a [Alma.permite] y
/// devuelve null si no toca: las horas ([end], [endsAt]) como
/// [AlmaPieza.hora]; lo demás ([episodesLeft], [leftOff], [seenAgo]) como
/// [AlmaPieza.titulo]. La hora de fin que ya existía en la cabecera del
/// reproductor de TV no usa esta clase y sale siempre.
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

  /// ¿Se enseña ahora una pieza de esta clase? El ÚNICO punto de consulta de
  /// las tres reglas (interruptores, bloqueo de la app, cabecera de TV): ver
  /// [almaPermite]. Las frases de esta clase ya lo preguntan; úsalo para lo
  /// que pintes por tu cuenta (o envuélvelo en [AlmaDetalle]).
  static bool permite(AlmaPieza pieza) => almaPermite(pieza);

  final AppLocalizations loc;
  final String Function(DateTime t) _hora;
  final DateTime Function()? _now;

  /// El reloj, en hora local: el inyectado o, si no, `clock.now()`.
  DateTime now() => (_now ?? clock.now)().toLocal();

  /// Una hora del día en el formato del aparato.
  String hora(DateTime t) => _hora(t);

  bool get _titulos => almaPermite(AlmaPieza.titulo);

  // --- El reloj -------------------------------------------------------------

  /// Más allá de esto, la duración es un dato roto, no un plan.
  static const Duration _maxEnd = Duration(hours: 48);

  /// Cuándo acaba lo que dura aún [remaining] a velocidad [speed]. Null si no
  /// queda nada, si la velocidad no es un número positivo, si acabaría pasado
  /// mañana (dato que no es de fiar) o si los detalles están apagados. Nunca
  /// lanza, le llegue lo que le llegue.
  AlmaEnd? end(Duration remaining, {double speed = 1}) {
    if (!almaPermite(AlmaPieza.hora)) return null;
    if (remaining <= Duration.zero) return null;
    if (!speed.isFinite || speed <= 0) return null;
    // En double: un cociente enorme no se puede redondear a entero.
    final micros = remaining.inMicroseconds / speed;
    if (!micros.isFinite || micros < 1 || micros > _maxEnd.inMicroseconds) {
      return null;
    }
    final from = now();
    final at = from.add(Duration(microseconds: micros.round()));
    final days = _calendarDays(from, at);
    if (days < 0 || days > 1) return null;
    final time = _hora(at);
    return AlmaEnd(at, time, tomorrow: days == 1, form: hourForm(time));
  }

  /// «Termina a las 23:47» · «Termina a la 1:05» · «Termina mañana a las
  /// 0:12». Null cuando [end] lo es.
  String? endsAt(Duration remaining, {double speed = 1}) {
    final e = end(remaining, speed: speed);
    if (e == null) return null;
    return e.tomorrow
        ? loc.alma_ends_tomorrow(e.time, e.form)
        : loc.rep_ends_at(e.time, e.form);
  }

  /// `one` si la hora escrita es la una («1:05», «01:05», «1:05 PM»): en
  /// español y portugués cambia el artículo («a la 1:05», no «a las 1:05»).
  /// Es el segundo argumento de los textos con hora (`rep_ends_at`…). Las
  /// piezas no escriben su propia expresión regular: usan esto, [horaForma] o
  /// [AlmaEnd.form].
  static String hourForm(String time) =>
      _laUna.hasMatch(time) ? 'one' : 'other';
  static final _laUna = RegExp(r'^\D*0?1(?!\d)');

  /// [hourForm] de un instante, con el formato de hora del aparato.
  String horaForma(DateTime t) => hourForm(_hora(t));

  /// A partir de aquí, una duración es un dato roto.
  static const Duration _maxDuration = Duration(hours: 1000);

  /// «1 h 34 min» · «2 h» · «38 min». Null sin duración o con una imposible
  /// (mil horas o más). Redondea al minuto; lo que no llega a un minuto
  /// cuenta como uno. Solo da formato: no mira interruptores.
  String? duration(Duration d) {
    if (d <= Duration.zero || d >= _maxDuration) return null;
    final total = (d.inSeconds / 60).round().clamp(1, 60000);
    final h = total ~/ 60, m = total % 60;
    if (h == 0) return loc.alma_dur_m(m);
    return m == 0 ? loc.alma_dur_h(h) : loc.alma_dur_hm(h, m);
  }

  // --- Tu serie -------------------------------------------------------------

  /// «Te quedan 2 episodios · 1 h 34 min». Sin [total] fiable (null, cero o
  /// imposible), solo el recuento. Null si no queda ninguno o con los detalles
  /// apagados.
  String? episodesLeft(int n, {Duration? total}) {
    if (n <= 0 || !_titulos) return null;
    final time = total == null ? null : duration(total);
    return time == null
        ? loc.alma_eps_left(n)
        : loc.alma_eps_left_time(n, time);
  }

  // --- Tu memoria -----------------------------------------------------------

  /// Hace cuánto fue [then]. Null si es del futuro (reloj cambiado). Es un
  /// dato, no una frase: no mira interruptores.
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
  /// Null si fue hace menos de 12 horas (lo tiene fresco), en el futuro o con
  /// los detalles apagados.
  String? leftOff(DateTime lastWatched) {
    if (!_titulos) return null;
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
  /// mano sin fecha). Null si es del futuro o con los detalles apagados.
  String? seenAgo(DateTime watchedAt) {
    if (!_titulos) return null;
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
