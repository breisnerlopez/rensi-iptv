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
}
