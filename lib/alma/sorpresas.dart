/// «Sorpresas»: guiños ligados al historial y al calendario. Nunca estorban:
/// son datos para una línea que ya existe (la de la ficha) o para filas de
/// «Tu año». Ninguna se pinta sola, roba el foco ni sale sobre el vídeo.
///
/// Cálculos puros: el reloj llega por parámetro; nada de aquí consulta ni
/// espera. Quien pregunta si tocan es `Alma.permite(AlmaPieza.sorpresa)`
/// (interruptor `alma_huevos`; la app cerrada con PIN las calla).
library;

import 'package:flutter/foundation.dart';

import 'anio.dart';

/// Un recuerdo con fecha.
@immutable
class AlmaRecuerdo {
  const AlmaRecuerdo(this.row);
  final AlmaVisto row;
}

/// Lo que «Tu año» enseña en su grupo de sorpresas. Solo lo que el historial
/// sostiene: no dice cuál fue «el primero» ni «el n.º 100» (una fila por
/// título, con su última vez: el orden de verdad no se guarda).
@immutable
class AlmaSorpresas {
  const AlmaSorpresas({this.first, this.milestone = 0, this.owl});

  /// El recuerdo más antiguo que queda en el historial (por su última vez).
  final AlmaRecuerdo? first;

  /// El último hito superado (100, 250…): hay MÁS de tantos títulos
  /// distintos en el historial. 0 si ninguno.
  final int milestone;

  /// Lo último que se puso de madrugada (de 2:00 a 4:59).
  final AlmaRecuerdo? owl;

  bool get isEmpty => first == null && milestone == 0 && owl == null;

  /// Los hitos que se celebran.
  static const List<int> milestones = [100, 250, 500, 1000, 2500, 5000];

  /// La madrugada de los búhos: de las 2:00 a las 4:59.
  static bool owlHour(DateTime t) => t.hour >= 2 && t.hour < 5;

  /// Los años que hace HOY de [then]; 0 si hoy no es el aniversario.
  /// El 29 de febrero solo cumple en año bisiesto.
  static int anniversary(DateTime then, DateTime now) =>
      then.month == now.month && then.day == now.day && now.year > then.year
          ? now.year - then.year
          : 0;

  /// De [rows] (las de `AlmaRecuerdos`, ya filtradas). Lo marcado a mano no
  /// cuenta. [now], hora local.
  static AlmaSorpresas of(Iterable<AlmaVisto> rows, DateTime now) {
    AlmaVisto? first, owl;
    final distinct = <String>{};
    for (final r in rows) {
      if (r.byHand || r.title.trim().isEmpty || r.at.isAfter(now)) continue;
      // Una serie cuenta una vez.
      distinct.add(r.key);
      if (first == null || r.at.isBefore(first.at)) first = r;
      if (owlHour(r.at) && (owl == null || r.at.isAfter(owl.at))) owl = r;
    }
    if (first == null) return const AlmaSorpresas();
    var milestone = 0;
    for (final n in milestones) {
      if (distinct.length > n) milestone = n;
    }
    return AlmaSorpresas(
      first: AlmaRecuerdo(first),
      milestone: milestone,
      owl: owl == null ? null : AlmaRecuerdo(owl),
    );
  }
}

/// «Tu año», ya calculado: los periodos, el resumen de cada uno y las
/// sorpresas. Se prepara una vez al abrir la pantalla (fuera del hilo de
/// interfaz si el historial es grande: `AlmaRecuerdos.anio`); después la
/// pantalla solo consulta.
class AlmaAnioDatos {
  const AlmaAnioDatos({
    this.periods = const {},
    this.resumenes = const {},
    this.sorpresas = const AlmaSorpresas(),
  });

  /// Año → sus meses, del más reciente al más antiguo.
  final Map<int, List<int>> periods;

  /// Por [clave].
  final Map<int, AlmaAnio> resumenes;
  final AlmaSorpresas sorpresas;

  /// Con menos películas y episodios terminados que esto no hay resumen:
  /// cuatro cifras sueltas no son «tu año».
  static const int minimo = 10;

  static int clave(int year, int? month) => year * 100 + (month ?? 0);

  AlmaAnio? resumen(int year, [int? month]) => resumenes[clave(year, month)];

  /// [sorpresas] a falso: sin ellas (`alma_huevos` apagado).
  static AlmaAnioDatos preparar(List<AlmaVisto> rows, DateTime now,
      {required bool sorpresas}) {
    if (AlmaAnios.terminados(rows) < minimo) return const AlmaAnioDatos();
    final periods = AlmaAnios.periods(rows);
    // Una pasada reparte las filas por año; cada resumen mira solo las suyas.
    final porAnio = <int, List<AlmaVisto>>{};
    for (final r in rows) {
      final done = r.done;
      if (done != null) (porAnio[done.year] ??= []).add(r);
    }
    final resumenes = <int, AlmaAnio>{};
    for (final e in periods.entries) {
      final suyas = porAnio[e.key] ?? const [];
      for (final month in [null, ...e.value]) {
        final r = AlmaAnios.resumen(suyas, e.key, month: month);
        if (r != null) resumenes[clave(e.key, month)] = r;
      }
    }
    return AlmaAnioDatos(
      periods: periods,
      resumenes: resumenes,
      sorpresas:
          sorpresas ? AlmaSorpresas.of(rows, now) : const AlmaSorpresas(),
    );
  }
}
