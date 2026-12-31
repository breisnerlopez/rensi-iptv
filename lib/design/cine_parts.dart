import 'package:flutter/material.dart';

/// Lo que va encima del vídeo no sigue el tema: siempre claro sobre oscuro.
const Color cineOnVideo = Colors.white;

/// Borde de los subtítulos: el que contrasta con el color de la letra.
Color subtitleOutlineColor(Color text) =>
    text.computeLuminance() < .2 ? Colors.white : Colors.black;

const IconData cineLess = Icons.remove_rounded;
const IconData cineMore = Icons.add_rounded;
