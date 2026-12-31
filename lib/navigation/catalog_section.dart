import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/screens/catalog/catalog_screen.dart';

/// El catálogo como sección del armazón: pone el fondo y el `Material` que
/// [CatalogScreen] no trae, y nada más.
class CatalogSection extends StatelessWidget {
  const CatalogSection({super.key, required this.section})
      : assert(section == AppSection.movies || section == AppSection.series);

  final AppSection section;

  @override
  Widget build(BuildContext context) => Material(
        color: RensiColors.of(context).bg,
        child: CatalogScreen(
          kind: section == AppSection.movies
              ? CatalogKind.movies
              : CatalogKind.series,
        ),
      );
}
