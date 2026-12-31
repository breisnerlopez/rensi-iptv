import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/adult_content.dart';

void main() {
  for (final name in [
    'XXX', 'xxx', 'VOD | XXX', 'XXX_VOD', '[XXX] HD', 'Adult', 'ADULTS',
    'For Adults', 'Adultos', 'ADÚLTOS', 'Adulte', 'Adultos +18', '+18', '18+',
    '+ 18', 'Canales 18 +', 'ES|ADULTOS', 'Porn', 'Pornô', 'PORNO HD', //
    'Erótico', 'Cine erotico', 'Érotique', 'Erotik', 'Yetişkin', 'YETİŞKİN',
    'Erwachsene', 'FSK 18', 'X-Rated', 'Hentai', '🔞', 'Для взрослых', '成人',
    'للكبار فقط', 'वयस्क', 'Adu\u0301lto',
  ]) {
    test('"$name" is for adults', () => expect(isAdultCategory(name), isTrue));
  }

  for (final name in [
    null, '', 'Cine', 'Deportes', 'Adult Swim', 'US | Adult Swim HD',
    'Young Adult', 'Adultery', 'Essex', 'Sexta', 'XXL', 'Canal 180', '+180',
    'Films 2018+', 'Top 18', 'Kids', 'Infantil', 'Documentales', //
  ]) {
    test('"$name" is not', () => expect(isAdultCategory(name), isFalse));
  }

  test('a title needs more than a category to be left out', () {
    expect(isAdultTitle('Some XXX parody'), isTrue);
    expect(isAdultTitle('Pornography 2'), isTrue);
    for (final film in ['Young Adult', 'Sex Education', 'Adult World']) {
      expect(isAdultTitle(film), isFalse, reason: film);
    }
  });
}
