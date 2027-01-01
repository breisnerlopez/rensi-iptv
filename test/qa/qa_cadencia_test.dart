import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_cadencia.dart';

void main() {
  test('qa_mpv: solo la lista cerrada, con valores cortos y limpios', () {
    expect(
        qaMpvOptions('video-sync=display-resample, override-display-fps=60,'
            'interpolation=no,video-timing-offset=0.05'),
        {
          'video-sync': 'display-resample',
          'override-display-fps': '60',
          'interpolation': 'no',
          'video-timing-offset': '0.05',
        });
    expect(qaMpvOptions(''), isEmpty);
    // Como llega por `qa_pref`, que ya parte por comas: con `;`.
    expect(
        qaMpvOptions('video-sync=display-vdrop;override-display-fps=60;'
            'vd-queue-enable=yes;vd-queue-max-samples=3'),
        {
          'video-sync': 'display-vdrop',
          'override-display-fps': '60',
          'vd-queue-enable': 'yes',
          'vd-queue-max-samples': '3',
        });
    expect(qaMpvOptions('ao=audiotrack;autosync=30;mc=0;framedrop=no'), {
      'ao': 'audiotrack',
      'autosync': '30',
      'mc': '0',
      'framedrop': 'no',
    });
    expect(qaMpvOptions('speed=0.96,vo=null,hwdec=no'), isEmpty,
        reason: 'nada fuera de la lista');
    expect(qaMpvOptions('video-sync=a b,video-sync=x;y,video-sync='), isEmpty);
    expect(qaMpvOptions('script=/sdcard/x.lua,video-sync=audio'),
        {'video-sync': 'audio'});
  });

  test('qa_plane_hint: la del vídeo, ninguna o 30', () {
    expect(qaPlaneHint('', 29.97), 29.97);
    expect(qaPlaneHint('off', 29.97), 0);
    expect(qaPlaneHint('30', 29.97), 30);
    expect(qaPlaneHint('otra', 25), 25);
  });

  test('registro de cadencia: contadores y tipos de imagen del segundo',
      () async {
    final lines = <String>[];
    final values = {
      'frame-drop-count': '12',
      'decoder-frame-drop-count': '0',
      'vo-delayed-frame-count': '3',
      'audio-params/samplerate': '48000',
      'audio-out-params/samplerate': '44100',
      'audio-out-params/format': 's16',
      'video-frame-info/picture-type': 'B',
      'time-pos': '1.0',
    };
    final log = QaCadenceLog((n) async => values[n] ?? '', lines.add,
        everyMs: 15);
    await log.look();
    await log.look(); // la misma imagen no cuenta dos veces
    values['time-pos'] = '1.033';
    await log.look();
    values
      ..['time-pos'] = '1.066'
      ..['video-frame-info/picture-type'] = 'P';
    await log.look();
    await log.tick();
    expect(lines.single,
        'RENSI_QA_CAD descarta_vo=12 descarta_dec=0 tarde=3 hz=48000 '
        'hz_salida=44100 formato_salida=s16 tipos=P1B2');
    // El segundo siguiente empieza de cero, y sin dato se dice «-».
    values.remove('audio-params/samplerate');
    await log.tick();
    expect(lines.last, contains('hz=- '));
    expect(lines.last, endsWith('tipos=-'));
    log.close();
    await log.tick();
    expect(lines, hasLength(2));
  });

  test('registro de cadencia: sin mirar tipos no los nombra', () async {
    final lines = <String>[];
    await QaCadenceLog((n) async => '', lines.add).tick();
    expect(lines.single, isNot(contains('tipos')));
  });
}
