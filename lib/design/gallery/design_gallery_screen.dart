// Galería del sistema de diseño. Solo para QA: ninguna pantalla enlaza aquí.
// Se abre con el punto de entrada `lib/main_gallery.dart` o apilando
// `DesignGalleryScreen()` desde un enganche de depuración.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

/// Títulos inventados: las capturas de esta pantalla son publicables.
const List<String> _titles = [
  'La costa de sal',
  'Nueve inviernos',
  'El faro apagado',
  'Marea roja',
  'Los hijos del valle',
  'Cuarto menguante',
  'Ruta 40',
  'La última función de verano',
  'Óxido',
  'Un lugar llamado Nunca',
  'Cenizas y miel',
  'Trece relojes',
];

class DesignGalleryScreen extends StatefulWidget {
  const DesignGalleryScreen({super.key, this.initialSection = 0});

  final int initialSection;

  static const List<String> sections = [
    'Botones',
    'Tarjetas',
    'Carriles',
    'Filas',
    'Estados',
    'Capas',
    'Tipografía',
    'Color',
    'Ajustes de vista',
  ];

  @override
  State<DesignGalleryScreen> createState() => _DesignGalleryScreenState();
}

class _DesignGalleryScreenState extends State<DesignGalleryScreen> {
  late int _section = widget.initialSection;

  @override
  Widget build(BuildContext context) => RensiScreen(
        child: Builder(builder: (context) {
          final m = RensiMetrics.of(context);
          final body = KeyedSubtree(
            key: ValueKey('seccion$_section'),
            child: switch (_section) {
              0 => const _Buttons(),
              1 => const _Cards(),
              2 => const _Rails(),
              3 => const _Rows(),
              4 => const _States(),
              5 => const _Overlays(),
              6 => const _TypeSpecimen(),
              7 => const _ColorSpecimen(),
              _ => const _DisplayOptions(),
            },
          );
          void pick(int i) {
            if (i != _section) setState(() => _section = i);
          }

          if (m.isTv) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 216,
                  child: RensiFocusZone(child: RensiFocusMemory(
                    id: 'galeria:indice',
                    child: ListView(
                      padding: EdgeInsetsDirectional.only(
                          start: m.marginH, top: m.marginV, bottom: m.marginV),
                      children: [
                        for (final (i, name)
                            in DesignGalleryScreen.sections.indexed)
                          RensiFocusMemorySlot(
                            itemId: i,
                            child: RensiListRow(
                              key: ValueKey('f:galeria:seccion$i'),
                              title: name,
                              selected: i == _section,
                              autofocus: i == widget.initialSection,
                              onFocusChange: (f) => f ? pick(i) : null,
                              onPressed: () =>
                                  FocusScope.of(context).nextFocus(),
                            ),
                          ),
                      ],
                    ),
                  )),
                ),
                Expanded(child: RensiFocusZone(child: body)),
              ],
            );
          }
          return SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 56 * MediaQuery.textScalerOf(context).scale(1),
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: m.marginH),
                    itemCount: DesignGalleryScreen.sections.length,
                    separatorBuilder: (_, __) => SizedBox(width: m.cardGap),
                    itemBuilder: (_, i) => RensiPill(
                      label: DesignGalleryScreen.sections[i],
                      selected: i == _section,
                      onPressed: () => pick(i),
                    ),
                  ),
                ),
                Expanded(child: body),
              ],
            ),
          );
        }),
      );
}

/// Columna desplazable con el margen de pantalla.
class _Page extends StatelessWidget {
  const _Page({required this.children, this.bleed = false});
  final List<Widget> children;
  final bool bleed;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
          horizontal: bleed ? 0 : m.marginH, vertical: m.marginV),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, w) in children.indexed) ...[
            if (i > 0) SizedBox(height: m.sectionGap),
            w,
          ],
        ],
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: RensiSpace.s2),
        child: Text(text,
            style: RensiType.of(context)
                .caption
                .copyWith(color: RensiColors.of(context).accentText)),
      );
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.children);
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Caption(title),
          Wrap(
            spacing: RensiSpace.s2,
            runSpacing: RensiSpace.s2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: children,
          ),
        ],
      );
}

class _Buttons extends StatefulWidget {
  const _Buttons();
  @override
  State<_Buttons> createState() => _ButtonsState();
}

class _ButtonsState extends State<_Buttons> {
  bool _inList = true;
  int _pill = 0;

  @override
  Widget build(BuildContext context) => _Page(children: [
        _Group('Primario y secundarios', [
          RensiButton.primary(
              label: 'Reanudar · quedan 1 h 12 min',
              icon: RensiIcons.play,
              onPressed: () {}),
          RensiButton(
              label: 'Desde el inicio',
              icon: RensiIcons.restart,
              onPressed: () {}),
          RensiButton(
              label: _inList ? 'En mi lista' : 'Mi lista',
              icon: _inList ? RensiIcons.myListOn : RensiIcons.myList,
              selected: _inList,
              onPressed: () => setState(() => _inList = !_inList)),
        ]),
        _Group('Cargando, deshabilitado, destructivo, texto', [
          RensiButton(label: 'Cargando datos', loading: true, onPressed: () {}),
          const RensiButton(label: 'Deshabilitado', onPressed: null),
          RensiButton.destructive(label: 'Borrar lista', onPressed: () {}),
          RensiButton.text(
              label: 'Ver todo',
              trailingIcon: RensiIcons.chevronEnd,
              onPressed: () {}),
        ]),
        _Group('Solo icono', [
          for (final (icon, label) in const [
            (RensiIcons.previous, 'Anterior'),
            (RensiIcons.back10, 'Atrás 10 segundos'),
            (RensiIcons.forward10, 'Adelante 10 segundos'),
            (RensiIcons.next, 'Siguiente'),
          ])
            RensiIconButton(icon: icon, label: label, onPressed: () {}),
          RensiIconButton(
              icon: RensiIcons.play,
              label: 'Reproducir',
              circle: true,
              size: 56,
              iconSize: 32,
              onPressed: () {}),
          RensiIconButton(
              icon: RensiIcons.favoriteOn,
              label: 'Favorito',
              selected: true,
              onPressed: () {}),
        ]),
        _Group('Píldoras', [
          for (final (i, l)
              in const ['Todas', 'Acción', 'Comedia', 'Ciencia ficción'].indexed)
            RensiPill(
                label: l,
                count: i == 1 ? '128' : null,
                selected: _pill == i,
                onPressed: () => setState(() => _pill = i)),
        ]),
      ]);
}

class _Cards extends StatelessWidget {
  const _Cards();
  @override
  Widget build(BuildContext context) => _Page(children: [
        _Group('Póster: con imagen, sin imagen, nuevo, progreso, visto, favorito', [
          RensiPosterCard(
              title: _titles[0],
              imageProvider: const _PaintedArt(1),
              rating: '7,4',
              onPressed: () {},
              onLongPress: () {}),
          RensiPosterCard(title: _titles[1], rating: '8,1', onPressed: () {}),
          RensiPosterCard(
              title: _titles[7],
              imageProvider: const _PaintedArt(2),
              isNew: true,
              onPressed: () {}),
          RensiPosterCard(
              title: _titles[3],
              imageProvider: const _PaintedArt(3),
              progress: 0.62,
              rating: '6,9',
              onPressed: () {}),
          RensiPosterCard(
              title: _titles[4],
              imageProvider: const _PaintedArt(4),
              watched: true,
              favorite: true,
              badge: '4K',
              onPressed: () {}),
        ]),
        _Group('16:9: con imagen, sin imagen, en vivo, visto', [
          RensiLandscapeCard(
              title: _titles[2],
              subtitle: 'T1 E3 · quedan 34 min',
              imageProvider: const _PaintedArt(5),
              progress: 0.35,
              onPressed: () {}),
          RensiLandscapeCard(
              title: _titles[9],
              subtitle: 'Quedan 1 h 02 min',
              progress: 0.12,
              onPressed: () {}),
          RensiLandscapeCard(
              title: 'Canal Nueve',
              subtitle: 'Noticias del mediodía',
              logo: true,
              isLive: true,
              onPressed: () {}),
          RensiLandscapeCard(
              title: _titles[6],
              subtitle: 'Vista',
              imageProvider: const _PaintedArt(6),
              watched: true,
              onPressed: () {}),
        ]),
      ]);
}

class _Rails extends StatelessWidget {
  const _Rails();
  @override
  Widget build(BuildContext context) => _Page(bleed: true, children: [
        RensiCarousel.landscape(
          id: 'galeria:continuar',
          title: 'Continuar viendo',
          itemCount: 8,
          itemBuilder: (_, i) => RensiLandscapeCard(
            title: _titles[i],
            subtitle: 'T1 E${i + 1} · quedan ${12 + i * 3} min',
            imageProvider: i.isOdd ? null : _PaintedArt(i),
            progress: 0.1 + i * 0.1,
            onPressed: () {},
          ),
        ),
        RensiCarousel.posters(
          id: 'galeria:posteres',
          title: 'Añadido recientemente',
          onSeeAll: () {},
          itemCount: 40,
          itemBuilder: (_, i) => RensiPosterCard(
            title: _titles[i % _titles.length],
            imageProvider: i % 3 == 2 ? null : _PaintedArt(i),
            rating: i.isEven ? '7,${i % 10}' : null,
            onPressed: () {},
          ),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
          RensiSectionTitle(title: 'Cargando'),
          SizedBox(height: RensiSpace.s1),
          RensiSkeletonRail(),
        ]),
      ]);
}

class _Rows extends StatefulWidget {
  const _Rows();
  @override
  State<_Rows> createState() => _RowsState();
}

class _RowsState extends State<_Rows> {
  bool _on = true, _off = false;
  int _step = 10, _radio = 0;

  @override
  Widget build(BuildContext context) => _Page(children: [
        RensiRowGroup(title: 'Reproducción', children: [
          RensiListRow(
              title: 'Idioma preferido',
              icon: RensiIcons.language,
              value: 'Español',
              chevron: true,
              onPressed: () {}),
          RensiListRow.toggle(
              title: 'Reproducir el siguiente episodio',
              subtitle: 'Al terminar, tras una cuenta atrás',
              icon: RensiIcons.next,
              on: _on,
              onChanged: (v) => setState(() => _on = v)),
          RensiListRow.toggle(
              title: 'Reducir animaciones',
              on: _off,
              onChanged: (v) => setState(() => _off = v)),
          RensiListRow.stepper(
              title: 'Salto con la cruceta',
              value: '$_step s',
              onStep: (d) =>
                  setState(() => _step = (_step + d * 5).clamp(5, 60))),
          const RensiListRow(
              title: 'No disponible en esta TV',
              value: 'Desactivado',
              enabled: false,
              onPressed: null),
        ]),
        RensiRowGroup(title: 'Selección', children: [
          RensiListRow(
              title: 'Todas las categorías',
              value: '40 548',
              selected: true,
              onPressed: () {}),
          RensiListRow(
              title:
                  'Una categoría con un nombre larguísimo que no cabe de ninguna manera en una sola línea de la fila de esta lista de ejemplo',
              onPressed: () {}),
          for (final (i, l) in const ['Automático', 'Hardware'].indexed)
            RensiListRow.radio(
                title: l,
                on: _radio == i,
                onPressed: () => setState(() => _radio = i)),
          RensiListRow(
              title: 'Borrar historial',
              icon: RensiIcons.delete,
              destructive: true,
              onPressed: () {}),
        ]),
        const _Group('Progreso: 0, 35, 100 % e indeterminado', [
          RensiProgressBar(value: 0, width: 160),
          RensiProgressBar(value: 0.35, width: 160),
          RensiProgressBar(value: 1, width: 160),
          RensiProgressBar(value: null, width: 160, height: 4),
        ]),
      ]);
}

class _States extends StatefulWidget {
  const _States();
  @override
  State<_States> createState() => _StatesState();
}

class _StatesState extends State<_States> {
  bool _error = false;
  @override
  Widget build(BuildContext context) => _error
      ? RensiStateView.error(
          message: 'La lista no respondió a tiempo.',
          onAction: () => setState(() => _error = false),
          onSecondary: () {},
          autofocus: false,
        )
      : RensiStateView.empty(
          icon: RensiIcons.myList,
          title: 'Tu lista está vacía',
          message: 'Guarda películas y series para encontrarlas aquí.',
          actionLabel: 'Explorar películas',
          onAction: () {},
          secondaryLabel: 'Ver el estado de error',
          onSecondary: () => setState(() => _error = true),
          autofocus: false,
        );
}

class _Overlays extends StatelessWidget {
  const _Overlays();
  @override
  Widget build(BuildContext context) => _Page(children: [
        _Group('Se abren en su propia capa; ATRÁS las cierra', [
          RensiButton(
              label: 'Diálogo',
              onPressed: () => showRensiDialog<bool>(context,
                      title: '¿Salir de Rensi?',
                      message: 'Lo que estabas viendo queda guardado.',
                      actions: const [
                        RensiDialogAction(
                            label: 'Salir',
                            value: true,
                            style: RensiButtonStyle.primary),
                        RensiDialogAction(label: 'Cancelar', value: false),
                      ])),
          RensiButton(
              label: 'Diálogo destructivo',
              onPressed: () => showRensiDialog<bool>(context,
                      title: '¿Borrar esta lista?',
                      message:
                          'Se borran también su historial y sus favoritos. No se puede deshacer.',
                      actions: const [
                        RensiDialogAction(
                            label: 'Borrar',
                            value: true,
                            style: RensiButtonStyle.destructive),
                        RensiDialogAction(label: 'Cancelar', value: false),
                      ])),
          RensiButton(
              label: 'Panel de opciones',
              onPressed: () => showRensiChoice<int>(context,
                      title: 'Idioma del audio',
                      current: 1,
                      options: const [
                        (0, 'Español · estéreo'),
                        (1, 'Español · 5.1'),
                        (2, 'Inglés · estéreo'),
                        (3, 'Portugués · estéreo'),
                      ])),
          Builder(
            builder: (context) => RensiButton(
                label: 'Menú contextual',
                onPressed: () => showRensiMenu<String>(context,
                        title: _titles[0],
                        items: const [
                          RensiMenuItem(
                              label: 'Reproducir',
                              value: 'play',
                              icon: RensiIcons.play),
                          RensiMenuItem(
                              label: 'Marcar como vista',
                              value: 'seen',
                              icon: RensiIcons.watched),
                          RensiMenuItem(
                              label: 'Quitar del historial',
                              value: 'del',
                              icon: RensiIcons.delete,
                              destructive: true),
                        ])),
          ),
          RensiButton(
              label: 'Aviso',
              onPressed: () => RensiToast.show(context, 'Guardada en Mi lista',
                  icon: RensiIcons.myListOn)),
          RensiButton(
              label: 'Aviso de error',
              onPressed: () => RensiToast.show(
                  context, 'No se pudo conectar con la lista',
                  isError: true)),
        ]),
        _Group('Degradados sobre vídeo', [
          SizedBox(
            width: 320,
            height: 180,
            child: Stack(fit: StackFit.expand, children: const [
              Image(image: _PaintedArt(8), fit: BoxFit.cover),
              RensiVideoScrim(),
            ]),
          ),
        ]),
      ]);
}

class _TypeSpecimen extends StatelessWidget {
  const _TypeSpecimen();
  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    return _Page(children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final MapEntry(key: name, value: s)
              in RensiType.of(context).all.entries)
            // Enfocable para poder recorrerla con la cruceta.
            RensiFocusable(
              onPressed: null,
              isButton: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: RensiSpace.s2, vertical: RensiSpace.s1),
                child: Text(
                  '$name ${s.fontSize!.round()} · La costa de sal, 2026',
                  style: name == 'badge' ? s.copyWith(color: c.gold) : s,
                ),
              ),
            ),
        ],
      ),
    ]);
  }
}

class _ColorSpecimen extends StatelessWidget {
  const _ColorSpecimen();
  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    Widget swatch(String name, Color bg, Color fg) => RensiFocusable(
          kind: RensiFocusKind.ring,
          radius: RensiRadius.control,
          isButton: false,
          onPressed: null,
          child: Container(
            width: 128,
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.all(RensiSpace.s2),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: RensiRadius.controlAll,
              border: Border.all(color: c.hairline),
            ),
            child: Text('$name\n${_hex(bg)}',
                style: t.caption.copyWith(color: fg)),
          ),
        );
    return _Page(children: [
      _Group('Penumbra', [
        swatch('bg', c.bg, c.text),
        swatch('surfaceLow', c.surfaceLow, c.text),
        swatch('surface', c.surface, c.text),
        swatch('surface2', c.surface2, c.text),
        swatch('surface3', c.surface3, c.text),
      ]),
      _Group('Luz', [
        swatch('focus', c.focus, c.onFocus),
        swatch('focus / 2', c.focus, c.onFocus2),
        swatch('focus / acento', c.focus, c.onFocusAccent),
      ]),
      _Group('Brasa', [
        swatch('accent', c.accent, c.bg),
        swatch('accentInk', c.accentInk, c.onAccent),
        swatch('accentText', c.surface, c.accentText),
      ]),
      _Group('Avisos', [
        swatch('gold', c.surface, c.gold),
        swatch('liveInk', c.liveInk, Colors.white),
        swatch('errorInk', c.errorInk, Colors.white),
        swatch('errorText', c.surface, c.errorText),
        swatch('ok', c.ok, c.bg),
      ]),
    ]);
  }

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

class _DisplayOptions extends StatelessWidget {
  const _DisplayOptions();
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: RensiDisplay.instance,
        builder: (context, _) {
          final d = RensiDisplay.instance;
          return _Page(children: [
            RensiRowGroup(title: 'Tamaño del texto (TV)', children: [
              for (final s in RensiDisplay.textScales)
                RensiListRow.radio(
                    title: '${(s * 100).round()} %',
                    on: d.tvTextScale == s,
                    onPressed: () => d.setTvTextScale(s)),
            ]),
            RensiRowGroup(children: [
              RensiListRow.toggle(
                  title: 'Reducir animaciones',
                  on: d.reduceMotion,
                  onChanged: d.setReduceMotion),
            ]),
          ]);
        },
      );
}

/// Imagen dibujada, para enseñar tarjetas «con carátula» sin red ni arte ajeno.
@immutable
class _PaintedArt extends ImageProvider<_PaintedArt> {
  const _PaintedArt(this.seed);
  final int seed;

  @override
  Future<_PaintedArt> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_PaintedArt key, ImageDecoderCallback decode) {
    const size = Size(240, 360);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final hue = (seed * 47) % 360.0;
    final sky = HSLColor.fromAHSL(1, hue, 0.35, 0.42).toColor();
    final land = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.4, 0.14).toColor();
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.linear(
              Offset.zero, const Offset(0, 360), [sky, land]));
    canvas.drawCircle(Offset(60.0 + (seed * 31) % 130, 110), 34,
        Paint()..color = const Color(0xCCF2D9B8));
    for (var i = 0; i < 3; i++) {
      final base = 200.0 + i * 45;
      final path = Path()..moveTo(0, 360);
      for (var x = 0; x <= 240; x += 40) {
        path.lineTo(
            x.toDouble(), base + ((x ~/ 40 * 53 + seed * 29 + i * 17) % 50) - 25);
      }
      path
        ..lineTo(240, 360)
        ..close();
      canvas.drawPath(
          path, Paint()..color = land.withValues(alpha: 0.45 + i * 0.25));
    }
    final image =
        recorder.endRecording().toImageSync(size.width.toInt(), size.height.toInt());
    return OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: image)));
  }

  @override
  bool operator ==(Object other) => other is _PaintedArt && other.seed == seed;

  @override
  int get hashCode => seed.hashCode;
}
