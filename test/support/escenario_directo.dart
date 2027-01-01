// Lo común de la batería de regresión del directo (test/regresion_directo/):
// el canal del proveedor simulado abierto en el PlayerWidget de verdad, con el
// libmpv de verdad y el relevo local, y lo que se mide mientras se ve.
//
// Cómo se añade un escenario: docs/dev/REGRESION-DIRECTO.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:meta/meta.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/plane_hookup.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';

import '../integration/live_cut_support.dart' show lineas, preparaCortes;
import '../integration/live_server_support.dart';
import '../integration/player_e2e_support.dart';
import 'proveedor_simulado.dart';

export '../integration/live_cut_support.dart' show lineas;
export 'proveedor_simulado.dart';

/// Modo largo: `RENSI_SOAK=1`. Cada escenario dura [minutosLargo] en vez de
/// unos segundos, y no entra en la suite normal (`tool/regresion_directo.sh`).
final bool largo = Platform.environment['RENSI_SOAK'] == '1';

/// Minutos por escenario en modo largo: `RENSI_SOAK_MIN` (10 de fábrica; de 10
/// a 30 es lo previsto, y menos vale para probar el propio modo).
final int minutosLargo =
    (int.tryParse(Platform.environment['RENSI_SOAK_MIN'] ?? '') ?? 10)
        .clamp(1, 120);

/// Lo que dura algo: [rapido] segundos en la suite normal; en modo largo,
/// [largoS] (o todo el escenario).
double dura(double rapido, [double? largoS]) =>
    largo ? (largoS ?? minutosLargo * 60.0) : rapido;

/// Lo más que puede estar la imagen parada sin que la pantalla lo diga, en
/// segundos. No es «lo que hoy tarda»: sale del criterio. El dueño pide que
/// nunca quede congelada SIN MÁS; la app se entera de que la imagen no avanza
/// mirándola cada 2 s y lo da por cierto a la segunda mirada seguida (4 s:
/// menos que eso es un tirón, y avisar en cada uno sería peor). A esos 4 s se
/// suma medio segundo, que es cada cuánto mira esta batería, y otro medio de
/// holgura para una máquina cargada.
const sinDecirlo = 5.0;

/// Con el canal entregando (tirones, cortes que se empalman…) el colchón lo
/// cubre todo y la imagen no tiene por qué pararse: como mucho, el hipo de un
/// empalme o de un cambio de formato.
const sinMotivo = 2.0;

/// Lo que se ha visto mientras se miraba el canal ([CanalSimulado.mira]).
class Medida {
  /// Segundos mirando y lo que ha avanzado la imagen en ese rato.
  double segundos = 0, avance = 0;

  /// El mayor salto hacia atrás de la posición (una recarga la devuelve a
  /// cero; un empalme que repite, unos segundos).
  double atras = 0;

  /// Lo más que ha estado la imagen sin avanzar, y lo más que lo ha estado SIN
  /// que la pantalla lo dijera («Reintentando…» o el error). Lo segundo es el
  /// criterio del dueño: congelada sin más, nunca.
  double parada = 0, paradaSinAviso = 0;

  /// Segundos con «Reintentando…» en pantalla, y veces que ha salido.
  double conAviso = 0;
  int avisos = 0;

  /// Cuadros de vídeo que dice el motor haber pasado (-1: no lo dice).
  int cuadros = -1;

  /// El ritmo más bajo al que ha ido el motor (1 = a su velocidad).
  double ritmo = 1;

  Map<String, Object> resumen() => {
        'segundos': segundos.round(),
        'avance_s': _d(avance),
        'atras_s': _d(atras),
        'parada_max_s': _d(parada),
        'parada_sin_aviso_max_s': _d(paradaSinAviso),
        'avisos': avisos,
        'con_aviso_s': _d(conAviso),
        'cuadros': cuadros,
        'ritmo_min': ritmo,
      };
}

double _d(double v) => (v * 10).round() / 10;

/// Cadencia medida ([CanalSimulado.cadencia]).
class Cadencia {
  /// Pasos de imagen vistos enteros, y cuántos de ellos saltaron una.
  int vistos = 0, huecos = 0, lecturas = 0;

  /// Parte de los pasos que son huecos: 0 = regular.
  double get irregular => vistos == 0 ? 1 : huecos / vistos;

  @override
  String toString() => '$huecos huecos en $vistos pasos ($lecturas lecturas)';
}

/// Un canal (o varios) del [proveedor] simulado en el reproductor de verdad.
class CanalSimulado extends DirectoDePrueba {
  CanalSimulado(super.tester, this.proveedor,
      {this.canales = 1, this.tvConPlano = false, this.pistaTarda = 0});

  /// Como en una TV MediaTek: la imagen va directa al plano de vídeo. El
  /// reproductor y el relevo son los de verdad; lo simulado es el lado nativo
  /// del plano (aquí no hay Android): contesta que engancha y mpv decodifica
  /// de verdad hacia una salida nula.
  final bool tvConPlano;

  /// Segundos que tarda el reproductor en saber la cadencia de la pista de
  /// vídeo DESPUÉS de que el relevo haya dado la cabecera (1,4 en la TV).
  final double pistaTarda;

  /// Llamadas al lado nativo del plano, por nombre.
  final plano = <String>[];

  final ProveedorSimulado proveedor;

  /// Canales en la lista (para zapear): `…/1`, `…/2`…
  final int canales;

  /// Todo lo medido desde que se abrió.
  final total = Medida();

  @override
  ContentItem contenido(String base) => liveItem(proveedor.url('1'), 'Uno');

  @override
  List<ContentItem> cola(ContentItem item, String base) => [
        item,
        for (var i = 2; i <= canales; i++)
          liveItem(proveedor.url('$i'), 'Canal $i'),
      ];

  /// Donde guarda el retroceso en directo (encendido de fábrica): una carpeta
  /// de esta prueba, que se borra al acabar.
  late final Directory raiz;

  /// Abre el proveedor y el reproductor, y espera a que haya imagen.
  Future<void> empieza({double imagen = 2, int espera = 30}) async {
    raiz = (await tester.runAsync(() async =>
        Directory.systemTemp.createTempSync('regresion_directo')))!;
    LiveShiftSession.directoryOverride = () async => raiz;
    addTearDown(() {
      LiveShiftSession.directoryOverride = null;
      if (raiz.existsSync()) raiz.deleteSync(recursive: true);
    });
    await tester.runAsync(proveedor.abre);
    addTearDown(proveedor.cierra);
    if (tvConPlano) _ponPlano();
    await abre();
    // media_kit deja el vídeo apagado hasta que alguien lo pinta, y aquí no
    // hay pantalla: se enciende desde el principio con una salida nula, para
    // que se decodifique de verdad y se puedan contar los cuadros.
    await hasta(() => sonido.motor != null, 10);
    if (tvConPlano) {
      _enciende();
    } else {
      unawaited(mpv.setProperty('vo', 'null'));
      unawaited(mpv.setProperty('vid', 'auto'));
    }
    if (imagen <= 0) return; // un canal que no va a abrir
    await hasta(() => posicion.inMilliseconds >= imagen * 1000, espera);
    expect(posicion.inMilliseconds, greaterThanOrEqualTo(imagen * 1000),
        reason: 'el canal abre y hay imagen');
  }

  NativePlayer get mpv => sonido.motor!.platform as NativePlayer;

  void _ponPlano() {
    final m = tester.binding.defaultBinaryMessenger;
    const aparato = MethodChannel('info.breisner.rensi.iptv/pip');
    VideoDecoderService.resetForTests();
    m.setMockMethodCallHandler(
        aparato,
        (c) async => switch (c.method) {
              'deviceInfo' => const {
                  'isTelevision': true,
                  'socManufacturer': 'Mediatek'
                },
              'isTelevision' => true,
              _ => null,
            });
    const codec = StandardMethodCodec();
    var muestras = 0;
    m.setMockMethodCallHandler(MpvPlaneController.channel, (c) async {
      plano.add(c.method);
      switch (c.method) {
        case 'disponible':
          return true;
        case 'abrir':
          final handle = (c.arguments as Map)['handle'];
          // Lo que hace el lado nativo al enganchar: la salida (aquí nula)
          // y la pista de vídeo encendida.
          if (sonido.motor != null) _enciende();
          scheduleMicrotask(() => m.handlePlatformMessage(
              MpvPlaneController.channel.name,
              codec.encodeMethodCall(
                  MethodCall('enganchado', {'handle': handle, 'ok': true})),
              (_) {}));
          return {'ancho': 1920, 'alto': 1080};
        case 'muestra':
          return {'codigo': 0, 'luma': 90, 'huella': 'f${++muestras}'};
        case 'leer':
          // Lo que diría el plano de una TV que decodifica bien; lo demás,
          // lo que dice el mpv de verdad.
          const fijo = {
            'vo-configured': 'yes',
            'hwdec-current': 'mediacodec',
          };
          final out = <String, String>{};
          for (final n in (c.arguments as Map)['nombres'] as List) {
            var v = fijo[n];
            if (v == null) {
              try {
                v = await _lee(n as String);
              } catch (_) {
                v = '';
              }
            }
            out[n as String] = v;
          }
          return out;
      }
      return null;
    });
    // La cabecera del relevo llega antes de que el reproductor tenga la
    // pista: su `container-fps` sale vacío hasta [pistaTarda] s después.
    final desde = Stopwatch();
    Future<String> lee(Player p, String nombre) {
      if (nombre == 'container-fps' && pistaTarda > 0) {
        if (!desde.isRunning && lineas('campos ').isNotEmpty) desde.start();
        if (desde.elapsedMilliseconds < pistaTarda * 1000) {
          sinPista++;
          return Future.value('');
        }
      }
      // La lectura de verdad: se quita el desvío solo para esta llamada.
      MpvProperties.readOverride = null;
      final f = MpvProperties.read(p, nombre);
      MpvProperties.readOverride = lee;
      return f;
    }

    MpvProperties.readOverride = lee;
    addTearDown(() {
      MpvProperties.readOverride = null;
      m.setMockMethodCallHandler(MpvPlaneController.channel, null);
      MpvPlaneController.resetForTests();
      resetPlaneHookupForTests();
      VideoDecoderService.resetForTests();
      VideoDecoderSession.resetForTests();
    });
  }

  /// Lecturas de `container-fps` contestadas en vacío (ver [pistaTarda]).
  int sinPista = 0;

  /// Las líneas `cadencia remedio=…` y `cadencia reancla=…` del registro.
  List<String> remedio() => [
        for (final l in LiveEvents.instance.lines)
          if (l.contains(' cadencia remedio=') ||
              l.contains(' cadencia reancla='))
            l.substring(l.indexOf('cadencia ')),
      ];

  /// Mide la cadencia con la que el motor presenta las imágenes durante
  /// [segundos]: lee sin parar la marca de la imagen en pantalla (`time-pos`)
  /// y cuenta los pasos de una imagen a la siguiente. Regular: cada paso es
  /// de 1/[fps]. Un «hueco» es un paso de dos o más (una imagen se ha pisado:
  /// salió con la misma hora que la anterior).
  ///
  /// Solo cuentan los pasos vistos enteros (lecturas seguidas a menos de
  /// 12 ms): lo que la máquina cargada no alcanza a mirar, no se juzga.
  Future<Cadencia> cadencia(double segundos, {double fps = 29.97}) async {
    final c = Cadencia();
    final reloj = Stopwatch()..start();
    var antes = Duration.zero;
    double? valor;
    var seguido = false;
    while (reloj.elapsedMilliseconds < segundos * 1000) {
      await tester.runAsync(() async {
        final tramo = Stopwatch()..start();
        var ultima = tramo.elapsedMicroseconds;
        while (tramo.elapsedMilliseconds < 250) {
          final v = double.tryParse(await _lee('time-pos'));
          final ahora = tramo.elapsedMicroseconds;
          if (ahora - ultima > 12000) seguido = false;
          ultima = ahora;
          c.lecturas++;
          if (v != null && v != valor) {
            if (valor != null && seguido) {
              final pasos = (v - valor!) * fps;
              c.vistos++;
              if (pasos > 1.5 || pasos <= 0) c.huecos++;
            }
            valor = v;
            seguido = true;
          }
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      });
      seguido = false;
      final ahora = reloj.elapsed;
      await tester.pump(ahora - antes);
      antes = ahora;
    }
    return c;
  }

  /// Una propiedad de mpv.
  Future<String> texto(String propiedad) async =>
      await tester.runAsync(() => _lee(propiedad)) ?? '';

  void _enciende() {
    unawaited(mpv.setProperty('vo', 'null', waitForInitialization: false));
    unawaited(mpv.setProperty('vid', 'auto', waitForInitialization: false));
  }

  // Con el plano no hay controlador de textura que esperar (media_kit
  // esperaría para siempre al que no se va a crear).
  Future<String> _lee(String propiedad) =>
      mpv.getProperty(propiedad, waitForInitialization: !tvConPlano);

  Future<double> numero(String propiedad) async =>
      double.tryParse(await texto(propiedad)) ?? -1;

  /// ¿Está «Reintentando…» en pantalla?
  /// Y se VE: pintado, con tamaño, y sin nada encima que lo apague (fuera de
  /// escena, transparente u oculto). No vale `hitTestable`: el aviso pequeño
  /// va dentro de un `IgnorePointer` (no debe robar el mando) y daría falso.
  bool reintentando() =>
      find.textContaining('Reintentando').evaluate().any(_seVe);

  static bool _seVe(Element e) {
    final caja = e.renderObject;
    if (caja is! RenderBox || !caja.attached || !caja.hasSize) return false;
    if (caja.size.isEmpty) return false;
    var visible = true;
    e.visitAncestorElements((a) {
      final w = a.widget;
      if ((w is Offstage && w.offstage) ||
          (w is Opacity && w.opacity == 0) ||
          (w is AnimatedOpacity && w.opacity == 0) ||
          (w is FadeTransition && w.opacity.value == 0) ||
          (w is Visibility && !w.visible)) {
        visible = false;
      }
      return visible;
    });
    return visible;
  }

  /// Todo lo que se lee en pantalla.
  String pantalla() => [
        for (final e in find.byType(Text).evaluate())
          (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText(),
      ].whereType<String>().join('\n');

  /// Todo lo que queda apuntado: registro del directo, registro general y lo
  /// que saldría en «Enviar diagnóstico».
  String apuntado() => [
        ...LiveEvents.instance.lines,
        for (final e in DiagnosticLog.instance.entries) e.toText(),
        jsonEncode(ProviderResponses.instance.export()),
      ].join('\n');

  /// Ni en pantalla ni apuntado hay nada de la cuenta (usuario, clave) ni, en
  /// lo que se cuenta de la respuesta del proveedor, de su dirección.
  void sinDatosPrivados() {
    final todo = '${pantalla()}\n${apuntado()}'.toLowerCase();
    for (final no in [ProveedorSimulado.usuario, ProveedorSimulado.clave]) {
      expect(todo, isNot(contains(no.toLowerCase())),
          reason: 'dato privado a la vista: $no');
    }
    final respuestas = [
      pantalla(),
      for (final l in apuntado().split('\n'))
        if (l.contains('respuesta')) l,
      jsonEncode(ProviderResponses.instance.export()),
    ].join('\n').toLowerCase();
    for (final no in ['127.0.0.1', ':${proveedor.puerto}', 'location']) {
      expect(respuestas, isNot(contains(no)),
          reason: 'la dirección del proveedor, a la vista: $no');
    }
  }

  /// La imagen no tiene por qué avanzar (el usuario la ha parado).
  bool enPausa = false;

  /// Mira el canal [segundos] (o hasta [listo]), midiendo dos veces por
  /// segundo. Devuelve lo de este rato; lo acumula también en [total].
  /// [cada]: lo que hace la prueba mientras tanto (se le pasa el segundo).
  Future<Medida> mira(double segundos,
      {bool Function()? listo, void Function(double t)? cada}) async {
    final m = Medida();
    final reloj = Stopwatch()..start();
    final cuadros0 = await numero('estimated-frame-number');
    var antes = Duration.zero;
    var ultima = posicion;
    final primera = ultima;
    var quieta = 0.0, quietaCallada = 0.0, muestra = 0.0;
    var avisaba = reintentando();
    var muestras = 0;
    while (reloj.elapsedMilliseconds < segundos * 1000 &&
        !(listo?.call() ?? false)) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      final ahora = reloj.elapsed;
      await tester.pump(ahora - antes);
      antes = ahora;
      final t = ahora.inMilliseconds / 1000;
      cada?.call(t);
      if (t - muestra < 0.5) continue;
      final paso = t - muestra;
      muestra = t;
      final p = posicion;
      final dicho = reintentando() || error();
      // El ritmo, cada segundo (leerlo cuesta una vuelta al motor).
      if (++muestras % 2 == 0) {
        final v = await numero('speed');
        if (v > 0 && v < m.ritmo) m.ritmo = v;
      }
      if (reintentando()) {
        m.conAviso += paso;
        if (!avisaba) m.avisos++;
      }
      avisaba = reintentando();
      if (p < ultima) {
        final salto = (ultima - p).inMilliseconds / 1000;
        if (salto > m.atras) m.atras = salto;
      }
      if (enPausa || p > ultima + const Duration(milliseconds: 50)) {
        quieta = quietaCallada = 0;
      } else {
        quieta += paso;
        quietaCallada = dicho ? 0 : quietaCallada + paso;
      }
      if (quieta > m.parada) m.parada = quieta;
      if (quietaCallada > m.paradaSinAviso) m.paradaSinAviso = quietaCallada;
      ultima = p;
    }
    m.segundos = reloj.elapsedMilliseconds / 1000;
    m.avance = (posicion - primera).inMilliseconds / 1000;
    final cuadros1 = await numero('estimated-frame-number');
    final alFinal = await numero('speed');
    if (alFinal > 0 && alFinal < m.ritmo) m.ritmo = alFinal;
    if (m.ritmo < total.ritmo) total.ritmo = m.ritmo;
    m.cuadros =
        cuadros0 < 0 || cuadros1 < 0 ? -1 : (cuadros1 - cuadros0).round();
    total
      ..segundos += m.segundos
      ..avance += m.avance
      ..conAviso += m.conAviso
      ..avisos += m.avisos
      ..cuadros = m.cuadros < 0 ? total.cuadros : (total.cuadros < 0 ? 0 : total.cuadros) + m.cuadros;
    if (m.atras > total.atras) total.atras = m.atras;
    if (m.parada > total.parada) total.parada = m.parada;
    if (m.paradaSinAviso > total.paradaSinAviso) {
      total.paradaSinAviso = m.paradaSinAviso;
    }
    return m;
  }

  /// Lo que se pide siempre: la imagen no salta atrás, no se queda parada sin
  /// decirlo más de [parada] segundos, nunca hay dos conexiones a la vez con
  /// el proveedor ni más de [porMinuto] llegadas en un minuto (7: la del canal
  /// y el tope de 6 del vigilante de silencio) y, con [sinRecarga], el canal
  /// no se vuelve a abrir desde cero. Y el directo va SIEMPRE a 1,00×: nunca
  /// más despacio para ganar colchón.
  void cumple(Medida m,
      {double parada = sinMotivo,
      bool sinRecarga = true,
      int porMinuto = 7}) {
    expect(m.atras, lessThanOrEqualTo(0.5), reason: 'la imagen no salta atrás');
    expect(m.paradaSinAviso, lessThanOrEqualTo(parada),
        reason: 'imagen parada sin decirlo en pantalla (criterio del dueño)');
    expect(proveedor.maxALaVez, lessThanOrEqualTo(1),
        reason: 'nunca dos conexiones a la vez con el proveedor');
    expect(proveedor.rechazadas, 0, reason: 'ni una rechazada por el límite');
    expect(proveedor.maxPorMinuto, lessThanOrEqualTo(porMinuto),
        reason: 'conexiones por minuto acotadas');
    if (sinRecarga) {
      expect(recargas, 0, reason: 'sin recarga completa del canal');
      expect(lineas('fin_de_flujo'), isEmpty);
    }
    expect(error(), isFalse, reason: 'sin pantalla de error');
    siempreASuRitmo(m);
    seVe(m);
  }

  /// «La imagen avanza» es la IMAGEN: si la posición (que la lleva el sonido)
  /// ha avanzado, el vídeo tiene que haber pasado sus cuadros. Un vídeo
  /// congelado con el sonido siguiendo no vale. Solo se puede contar en un
  /// rato sin saltos (una recarga o un retroceso reinician la cuenta).
  void seVe(Medida m) {
    if (m.avance < 1 || m.atras > 0.5) return;
    expect(m.cuadros, greaterThanOrEqualTo((m.avance * 25 * 0.8).floor()),
        reason: 'la posición avanza ${m.avance.toStringAsFixed(1)} s pero el '
            'vídeo no pasa sus cuadros: imagen congelada con el sonido '
            'siguiendo');
  }

  /// El directo se ve siempre a 1,00×.
  void siempreASuRitmo([Medida? m]) {
    expect((m ?? total).ritmo, closeTo(1.0, 0.001),
        reason: 'el directo va siempre a 1,00× (nunca 0,96)');
    expect(lineas('ritmo 0.'), isEmpty, reason: 'nadie ha bajado el ritmo');
  }

  /// Lo medido y lo contado, para el resumen del escenario.
  Map<String, Object?> cuenta() => {
        ...total.resumen(),
        ...proveedor.resumen(),
        'recargas': recargas,
        'empalmes': empalmes,
        'cortes_por_silencio': lineas('relevo silencio')
            .where((l) => l.contains('umbral='))
            .length,
      };

  /// Recargas enteras del canal (el reproductor lo abre otra vez desde cero).
  int get recargas => lineas('reapertura n=').length;

  /// Veces que el relevo ha repuesto la conexión con el proveedor.
  int get empalmes => lineas('relevo empalme').length;

  /// Lo que se ha descartado por repetido y lo que ha faltado, sumando todos
  /// los empalmes, en milisegundos.
  ({int descartado, int hueco, int exactos}) get cosido {
    var descartado = 0, hueco = 0, exactos = 0;
    for (final l in lineas('relevo empalme')) {
      descartado += _campo(l, 'descartado_ms');
      hueco += _campo(l, 'hueco_ms');
      if (l.contains('modo=exacto')) exactos++;
    }
    return (descartado: descartado, hueco: hueco, exactos: exactos);
  }

  static int _campo(String linea, String nombre) =>
      int.tryParse(RegExp('$nombre=(-?\\d+)').firstMatch(linea)?[1] ?? '') ?? 0;

  /// Comprueba que en todo el escenario el canal fue a 1,00×, cierra el
  /// reproductor y comprueba que no queda nada abierto con el proveedor ni en
  /// disco.
  Future<void> termina() async {
    siempreASuRitmo();
    await disposePlayerCleanly(tester);
    await hasta(() => proveedor.aLaVez == 0, 5);
    expect(proveedor.aLaVez, 0,
        reason: 'al cerrar no queda ninguna conexión con el proveedor');
    await hasta(() => raiz.listSync().isEmpty, 3);
    expect(raiz.listSync(), isEmpty,
        reason: 'al cerrar no queda nada del retroceso en disco');
  }
}

/// Descriptores abiertos por este proceso que son enchufes de red (Linux; -1
/// donde no se puede saber). Para ver que zapear no deja servidores ni
/// conexiones sueltos.
int enchufesAbiertos() {
  final List<FileSystemEntity> todos;
  try {
    todos = Directory('/proc/self/fd').listSync(followLinks: false);
  } catch (_) {
    return -1;
  }
  var n = 0;
  for (final f in todos) {
    try {
      if (f is Link && f.targetSync().startsWith('socket:')) n++;
    } catch (_) {
      // El del propio listado, que ya se cerró.
    }
  }
  return n;
}

/// Una comprobación que HOY falla porque la app no cumple, y se sabe. No se
/// tapa ni se quita: se ejecuta, tiene que fallar, y queda en el resumen del
/// escenario como `FALLO CONOCIDO` con su [explicacion]. El día que la app lo
/// arregle, la prueba falla diciendo que hay que quitar la marca.
///
/// Solo envuelve ESA comprobación: todo lo demás del escenario se sigue
/// exigiendo.
void falloConocido(Map<String, Object?> resumen, String explicacion,
    void Function() comprobacion) {
  try {
    comprobacion();
  } on TestFailure catch (e) {
    resumen['fallo_conocido'] = explicacion;
    resumen['fallo_conocido_detalle'] =
        '${e.message}'.split('\n').map((l) => l.trim()).take(4).join(' ');
    // ignore: avoid_print
    print('FALLO CONOCIDO: $explicacion');
    return;
  }
  fail('Estaba marcado como fallo conocido y ya no falla: quita la marca '
      '(falloConocido). Era: $explicacion');
}

/// Un escenario de la batería: una prueba con el reproductor de verdad que, al
/// acabar (bien o mal), deja su resumen en una línea `REGRESION <nombre> {…}`
/// y en `build/regresion_directo/<nombre>.json`.
///
/// Cada escenario va en SU archivo: dos libmpv seguidos en el mismo proceso a
/// veces no llegan a abrir.
///
/// [soloLargoDesde]: el escenario necesita esos minutos de reloj de verdad y
/// no se puede comprimir; en la suite normal (y en un modo largo más corto)
/// queda como omitido, con el motivo a la vista.
@isTest
void escenario(
  String nombre,
  String descripcion,
  Future<void> Function(WidgetTester t, Map<String, Object?> resumen) cuerpo, {
  int limiteRapido = 150,
  int? soloLargoDesde,
}) {
  if (soloLargoDesde != null && (!largo || minutosLargo < soloLargoDesde)) {
    test('[$nombre] $descripcion', () {},
        skip: 'solo en modo largo con $soloLargoDesde min o más: '
            'tool/regresion_directo.sh --largo $soloLargoDesde $nombre');
    return;
  }
  preparaCortes();
  setUp(ProviderResponses.instance.clear);
  testWidgets('[$nombre] $descripcion', (t) async {
    final resumen = <String, Object?>{};
    final reloj = Stopwatch()..start();
    Object? fallo;
    try {
      await cuerpo(t, resumen);
    } catch (e) {
      fallo = e;
      rethrow;
    } finally {
      final todo = <String, Object?>{
        'escenario': nombre,
        'modo': largo ? 'largo' : 'rapido',
        'resultado': fallo != null
            ? 'FALLO'
            : resumen.containsKey('fallo_conocido')
                ? 'FALLO CONOCIDO'
                : 'BIEN',
        'duracion_s': reloj.elapsed.inSeconds,
        ...resumen,
        if (fallo != null)
          'fallo': '$fallo'.split('\n').take(6).join(' ').trim(),
      };
      // ignore: avoid_print
      print('REGRESION $nombre ${jsonEncode(todo)}');
      try {
        final carpeta = Directory('build/regresion_directo')
          ..createSync(recursive: true);
        File('${carpeta.path}/$nombre.json')
            .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(todo));
      } catch (_) {}
    }
  },
      timeout: Timeout(Duration(
          seconds: largo ? minutosLargo * 60 + 600 : limiteRapido)));
}
