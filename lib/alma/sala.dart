/// La sala de atrás: la única puerta a los juegos. Es el ÚNICO archivo que
/// nombra uno (`lib/alma/juegos/`), y solo lo importa Ajustes (la fila de la
/// versión): ni el arranque, ni Inicio, ni el reproductor, ni `alma.dart`
/// llegan aquí (`test/alma/estructura_test.dart`).
///
/// Nada se prepara por adelantado: el juego se construye cuando se empuja su
/// ruta y se tira entero cuando se cierra. Aquí no hay estado, temporizadores
/// ni oyentes.
///
/// **Sin biblioteca diferida a propósito.** El APK se instala entero, uno por
/// arquitectura, sin módulos que se descarguen después: un `import … deferred`
/// se compila dentro del mismo `libapp.so` y no ahorra nada. El «no ocupa
/// hasta que se abre» se consigue por construcción: el código del juego son
/// páginas del archivo que el sistema solo trae a memoria si se ejecutan, y
/// sus objetos no existen hasta que alguien entra.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/services/alma_recuerdos.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import 'detalle.dart';
import 'juegos/laberinto/juego_laberinto.dart';

/// Cuántas veces hay que pulsar OK sobre la versión para que se abra, y a
/// partir de cuántas se da una pista.
const int salaToques = 5, salaPista = 3;

/// Cuántos títulos del historial dan tema a los niveles.
const int _maxTitulos = 24;

/// ¿Se puede abrir la sala ahora? No con `alma_juegos` apagado o la app
/// cerrada con PIN (`AlmaPieza.juego`), ni con algo reproduciéndose (también
/// en ventana flotante), ni con un envío en marcha: la TV que recibe o el
/// teléfono que envía. Un juego no se cruza con lo que se está viendo.
bool salaDisponible(BuildContext context) =>
    almaPermite(AlmaPieza.juego) &&
    !PlayerState.isPlayerActive &&
    !CastEvents.sessionActive &&
    !(Provider.of<CastSenderController?>(context, listen: false)?.isCasting ??
        false);

/// Abre el juego, si [salaDisponible]. Vuelve cuando se cierra.
///
/// El juego escribe títulos del historial: si hay PIN, lo pide antes (el
/// mismo diálogo y la misma gracia que el resto de la app). Quien no lo da
/// juega igual, con las palabras propias del juego y sin un solo título.
Future<void> abrirSala(BuildContext context) async {
  if (!salaDisponible(context)) return;
  final conTitulos = almaPermite(AlmaPieza.titulo) &&
      await showParentalPinDialog(context);
  if (!context.mounted || !salaDisponible(context)) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => JuegoLaberinto(
      titulos: conTitulos ? titulosDeLaSala : () async => const [],
      // Con títulos a la vista: si al volver de segundo plano el PIN ya no
      // vale, se cierra.
      alVolver: conTitulos ? AlmaRecuerdos.cerrarSiCaduco : null,
    ),
  ));
}

/// Cuántas filas del historial se miran para encontrarlos.
const int _ultimas = 200;

/// Los títulos que dan tema al juego: lo último visto en este aparato que se
/// puede nombrar (`AlmaPrivacy`), una vez cada uno. Solo texto: el juego no
/// carga carátulas.
///
/// Ninguno con «Pequeños detalles» apagado (`AlmaPieza.titulo`): quien no
/// quiere que la app nombre lo que ve, tampoco lo ve escrito en el juego, que
/// entonces monta sus propias palabras.
Future<List<String>> titulosDeLaSala() async {
  if (!almaPermite(AlmaPieza.titulo)) return const [];
  final rows = await AlmaRecuerdos.load(recientes: _ultimas);
  rows.sort((a, b) => b.at.compareTo(a.at));
  final vistos = <String>{};
  return [
    for (final r in rows)
      if (!r.byHand && vistos.add(r.key)) r.title,
  ].take(_maxTitulos).toList();
}
