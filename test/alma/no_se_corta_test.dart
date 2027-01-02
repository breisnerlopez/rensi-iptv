// El ayudante `expectNoSeCorta` muerde, y las frases de los cimientos caben en
// una línea de tarjeta de TV en los 10 idiomas, 12/24 h y letra grande.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';

import 'no_se_corta.dart';

void main() {
  final ahora = DateTime(2027, 1, 8, 23, 30);

  Widget frases(BuildContext context, {double ancho = 720}) {
    final alma = Alma.of(context, now: () => ahora);
    return SizedBox(
      width: ancho,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final f in [
          alma.endsAt(const Duration(hours: 2, minutes: 17)),
          alma.endsAt(const Duration(minutes: 12), speed: 1.5),
          alma.episodesLeft(11, total: const Duration(hours: 9, minutes: 47)),
          alma.leftOff(DateTime(2027, 1, 5, 22, 15)),
          alma.leftOff(DateTime(2027, 1, 7, 3, 0)),
          alma.leftOff(DateTime(2026, 8, 1)),
          alma.seenAgo(DateTime(2025, 1, 3)),
        ])
          Text(f!, maxLines: 1, overflow: TextOverflow.ellipsis),
      ]),
    );
  }

  testWidgets('las frases de los cimientos caben en una línea', (tester) async {
    await expectNoSeCorta(tester, builder: frases);
  });

  testWidgets('el ayudante caza un texto que se corta', (tester) async {
    Object? fallo;
    try {
      await expectNoSeCorta(tester,
          builder: (context) => frases(context, ancho: 90));
    } on TestFailure catch (e) {
      fallo = e;
    }
    expect(fallo, isNotNull, reason: 'a 90 px de ancho tenía que cortarse');
    expect('$fallo', contains('se corta'));
  });

  testWidgets('y un desbordamiento', (tester) async {
    Object? fallo;
    try {
      await expectNoSeCorta(tester,
          locales: const [Locale('de')],
          builder: (context) => SizedBox(
                width: 60,
                child: Row(children: [
                  Text(Alma.of(context, now: () => ahora)
                      .endsAt(const Duration(hours: 1))!),
                ]),
              ));
    } on TestFailure catch (e) {
      fallo = e;
    }
    expect(fallo, isNotNull);
  });
}
