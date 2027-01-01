import 'dart:math';

/// El día de la cuota del servicio: va de medianoche a medianoche en la hora
/// del Pacífico, que es cuando Firestore renueva lo gratuito.
abstract final class GroupQuotaDay {
  /// Segundo domingo de marzo y primer domingo de noviembre, a las 2:00 de
  /// allí: entre ambos, el Pacífico va a UTC−7; el resto del año, a UTC−8.
  static int _offsetHours(DateTime utc) {
    DateTime sunday(int month, int nth) {
      final first = DateTime.utc(utc.year, month, 1);
      final day = 1 + (DateTime.sunday - first.weekday) % 7 + 7 * (nth - 1);
      return DateTime.utc(utc.year, month, day);
    }

    final start = sunday(3, 2).add(const Duration(hours: 10)); // 2:00 PST
    final end = sunday(11, 1).add(const Duration(hours: 9)); // 2:00 PDT
    return !utc.isBefore(start) && utc.isBefore(end) ? -7 : -8;
  }

  static DateTime _pacific(DateTime at) {
    final utc = at.toUtc();
    return utc.add(Duration(hours: _offsetHours(utc)));
  }

  /// `2027-01-10`: el día de cuota en que cae [at].
  static String of(DateTime at) {
    final p = _pacific(at);
    return '${p.year}-${'${p.month}'.padLeft(2, '0')}-'
        '${'${p.day}'.padLeft(2, '0')}';
  }

  /// Cuándo se renueva la cuota después de [at] (instante, en UTC).
  static DateTime renewalAfter(DateTime at) {
    final p = _pacific(at);
    final next = DateTime.utc(p.year, p.month, p.day + 1);
    // La medianoche de allí, con el desfase que haya ESE día.
    var utc = next.add(const Duration(hours: 8));
    if (_offsetHours(utc) == -7) utc = next.add(const Duration(hours: 7));
    return utc;
  }

  /// Cuándo volver a intentarlo tras agotarse: la renovación más un margen al
  /// azar, para que no lleguen todos los aparatos en el mismo segundo.
  static DateTime retryAfter(DateTime at, Random random) => renewalAfter(at)
      .add(Duration(minutes: 5, seconds: random.nextInt(20 * 60)));
}

/// Lo que ha gastado ESTE aparato en un día de cuota. El total del servicio
/// solo se ve en su consola.
class GroupUsage {
  const GroupUsage({this.day = '', this.reads = 0, this.writes = 0});

  final String day;
  final int reads, writes;

  GroupUsage plus(String today, {int reads = 0, int writes = 0}) =>
      today == day
          ? GroupUsage(
              day: day,
              reads: this.reads + reads,
              writes: this.writes + writes,
            )
          : GroupUsage(day: today, reads: reads, writes: writes);

  /// El gasto de [today]: cero si lo apuntado es de otro día.
  GroupUsage on(String today) =>
      today == day ? this : GroupUsage(day: today);

  Map<String, dynamic> toJson() => {'day': day, 'r': reads, 'w': writes};

  static GroupUsage parse(Object? j) => j is Map
      ? GroupUsage(
          day: '${j['day'] ?? ''}',
          reads: j['r'] is int ? j['r'] as int : 0,
          writes: j['w'] is int ? j['w'] as int : 0,
        )
      : const GroupUsage();
}

/// Cuánto puede gastar un aparato al día. Con esto ninguno, ni uno con un
/// fallo, se come la cuota de todos.
class GroupBudget {
  const GroupBudget({
    this.reads = 50,
    this.writes = 8,
    this.hardFactor = 3,
  });

  /// Lo normal de un día. Pasado esto, la app deja de consultar sola.
  final int reads, writes;

  /// Tope absoluto, también para lo que pide el usuario: [hardFactor] veces.
  final int hardFactor;

  bool allowsAuto(GroupUsage u) => u.reads < reads;
  bool allowsRead(GroupUsage u) => u.reads < reads * hardFactor;
  bool allowsAutoWrite(GroupUsage u) => u.writes < writes;
  bool allowsWrite(GroupUsage u) => u.writes < writes * hardFactor;
}
