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
import 'package:rensi_iptv/services/alma_recuerdos.dart';

import 'detalle.dart';
import 'juegos/acomodador/juego_acomodador.dart';

/// Cuántas veces hay que pulsar OK sobre la versión para que se abra, y a
/// partir de cuántas se da una pista.
const int salaToques = 5, salaPista = 3;

/// Cuántos títulos del historial dan tema a los niveles.
const int _maxTitulos = 24;

/// Abre el juego. No hace nada con `alma_juegos` apagado o la app cerrada con
/// PIN (`AlmaPieza.juego`). Vuelve cuando se cierra.
Future<void> abrirSala(BuildContext context) async {
  if (!almaPermite(AlmaPieza.juego)) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => const JuegoAcomodador(titulos: titulosDeLaSala),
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
