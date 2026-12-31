// Estados de partida de las tablas estado × tecla. Cada función abre el
// reproductor real y lo deja, por el camino del usuario, en ese estado.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import '../../../helpers/player/player_bench.dart';

/// Película suelta reproduciéndose, sin capas (min 10 de 60).
Future<void> peliculaReproduciendo(PlayerBench b) => b.reproduce(pelicula());

/// Serie: episodio 2 de 3 reproduciéndose, sin capas.
Future<void> serieReproduciendo(PlayerBench b) {
  final e = episodios();
  return b.reproduce(e[1], cola: e);
}

/// Directo: se abrió el canal 1 de 3.
Future<void> directoReproduciendo(PlayerBench b) {
  final c = canales();
  return b.reproduce(c[0], cola: c);
}

/// El motor pasa por pausa y vuelve a reproducir, sin teclas.
Future<void> pausaYVuelve(PlayerBench b) async {
  b.motor.emitePlaying(false);
  await b.asienta();
  b.motor.emitePlaying(true);
  await b.asienta();
}

Future<void> _pulsa(PlayerBench b, Tecla k) async {
  await b.pulsa(k);
  b.motor.ordenes.clear();
}

/// Abre una capa por el bus de eventos, el mismo camino que usan las teclas y los
/// botones táctiles: así el estado de partida no depende de qué tecla la abre.
Future<void> _abre(PlayerBench b, String evento) async {
  EventBus().emit(evento, true);
  await b.asienta();
  b.motor.ordenes.clear();
}

/// El motor queda en pausa (sin pasar por ninguna tecla, para que el estado de
/// partida no dependa de qué tecla pausa).
Future<void> _enPausa(PlayerBench b) async {
  b.motor.emitePlaying(false);
  // Un «parado» solo cuenta como pausa si se sostiene medio segundo.
  await b.avanza(const Duration(milliseconds: 600));
}

/// En TV, una película en pausa muestra el transporte.
Future<void> peliculaPausada(PlayerBench b) async {
  await peliculaReproduciendo(b);
  await _enPausa(b);
  expect(b.capas(), ['transporte(play)']);
}

Future<void> seriePausada(PlayerBench b) async {
  await serieReproduciendo(b);
  await _enPausa(b);
  expect(b.capas(), ['transporte(play)']);
}

/// En pausa, con el foco en el botón «Siguiente episodio».
Future<void> seriePausadaEnSiguiente(PlayerBench b) async {
  await seriePausada(b);
  await _pulsa(b, Tecla.der);
  await _pulsa(b, Tecla.der);
  expect(b.capas(), ['transporte(next)']);
}

/// El directo en pausa enseña el canal y cómo volver al directo.
Future<void> directoPausado(PlayerBench b) async {
  await directoReproduciendo(b);
  await _enPausa(b);
  expect(b.capas(), ['banner']);
}

/// Barra abierta sin tocar la reproducción.
Future<void> peliculaConTransporte(PlayerBench b) async {
  await peliculaReproduciendo(b);
  await _pulsa(b, Tecla.arriba);
  expect(b.capas(), ['transporte(play)']);
}

Future<void> directoConBanner(PlayerBench b) async {
  await directoReproduciendo(b);
  await _pulsa(b, Tecla.play);
  expect(b.capas(), ['banner']);
}

/// Una pulsación de DER sin que haya pasado el retardo de 700 ms.
Future<void> peliculaConSaltoPendiente(PlayerBench b) async {
  await peliculaReproduciendo(b);
  await b.pulsa(Tecla.der);
  expect(b.motor.ordenes, isEmpty);
}

Future<void> listaDeCanales(PlayerBench b) async {
  await directoReproduciendo(b);
  await _abre(b, 'toggle_channel_list');
  expect(b.capas(), ['selector channels(item_0)']);
}

Future<void> listaDeEpisodios(PlayerBench b) async {
  await serieReproduciendo(b);
  await _abre(b, 'toggle_channel_list');
  expect(b.capas(), ['selector episodes(item_1)']);
}

/// Selector de audio abierto desde las opciones.
Future<void> panelDePistas(PlayerBench b) async {
  await peliculaReproduciendo(b);
  await _pulsa(b, Tecla.menu);
  await _pulsa(b, Tecla.ok);
  expect(b.capas(), ['selector audio(audio_delay)']);
}

Future<void> panelDeInfo(PlayerBench b) async {
  await peliculaReproduciendo(b);
  await _pulsa(b, Tecla.letraI);
  expect(b.capas(), ['selector info']);
}

Future<void> numeroEnCurso(PlayerBench b) async {
  await directoReproduciendo(b);
  await _pulsa(b, Tecla.dos);
  expect(b.capas(), ['numero 2']);
}

/// Con «Confirmar al salir» y el primer ATRÁS dado.
Future<void> salidaArmada(PlayerBench b) async {
  await UserPreferences.setPlayerExitConfirm(true);
  await peliculaReproduciendo(b);
  await _pulsa(b, Tecla.atras);
  expect(b.capas(), ['«Pulsa atrás de nuevo para salir»']);
}

Future<void> conError(PlayerBench b) async {
  await peliculaReproduciendo(b);
  b.motor.emiteError('Decoder crashed');
  await b.asienta();
  expect(b.capas(), ['error']);
}

/// Se paró a rellenar el búfer a mitad de la reproducción. Antes hace falta una
/// pausa y vuelta: ver «rebúfer a mitad» en `capas_test.dart`.
Future<void> rebufer(PlayerBench b) async {
  await peliculaReproduciendo(b);
  await pausaYVuelve(b);
  b.motor.emiteBuffering(true);
  await b.asienta();
  expect(b.capas(), ['rebufer']);
}

/// Velo «Preparando…» visible; en TV el vídeo ya corre por debajo.
Future<void> prebufer(PlayerBench b) async {
  await b.abre(pelicula());
  b.motor.arranca();
  await b.asienta();
  b.motor.ordenes.clear();
  expect(b.capas(), ['prebufer']);
}

/// La apertura no termina: solo la rueda «Preparando…».
Future<void> cargando(PlayerBench b) async {
  b.motor.aperturaColgada = Completer<void>();
  await b.abre(pelicula());
  b.motor.ordenes.clear();
  expect(b.capas(), isEmpty);
}

/// Tarjeta «Conexión demasiado lenta»: 8 s REALES con la caché vacía y una
/// velocidad MEDIDA que no alcanza. Tarda; por eso sus recorridos encadenan teclas.
Future<void> conexionLenta(PlayerBench b) => _aviso(b,
    cache: '0', velocidad: '50000', segundos: 8, capa: 'conexion-lenta');

/// Tarjeta «El servidor está tardando en responder»: mpv no llega a dar ninguna
/// medida en 25 s REALES. Sin medidas no se culpa a la conexión.
Future<void> sinRespuesta(PlayerBench b) =>
    _aviso(b, cache: '', velocidad: '', segundos: 25, capa: 'sin-respuesta');

Future<void> _aviso(PlayerBench b,
    {required String cache,
    required String velocidad,
    required int segundos,
    required String capa}) async {
  b.motor.propiedades['demuxer-cache-duration'] = cache;
  b.motor.propiedades['cache-speed'] = velocidad;
  await b.abre(pelicula());
  await b.esperaReal(Duration(milliseconds: segundos * 1000 + 100));
  // Cuatro medidas para fiarse de la media y dos seguidas por debajo.
  await b.avanza(const Duration(milliseconds: 2600));
  b.motor.ordenes.clear();
  expect(b.capas(), [capa]);
}
