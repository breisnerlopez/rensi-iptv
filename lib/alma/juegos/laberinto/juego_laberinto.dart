/// «A oscuras»: la pantalla. Las reglas están en `motor.dart`.
///
/// Todo se dibuja por código con los colores del tema: ni imágenes, ni sonido,
/// ni red. Nada de esto existe hasta que la sala de atrás empuja la ruta, y al
/// cerrarla no queda nada: el motor de fotogramas, los avisadores, los nodos
/// de foco y las letras ya medidas se sueltan en `dispose`.
///
/// Tres capas, cada una en su `RepaintBoundary`: los pasillos (se pintan una
/// vez por sesión), las entradas (solo cuando se recoge una) y los actores
/// (cada fotograma: la linterna y hasta cinco Destripes). El
/// marcador es texto normal y solo se rehace cuando cambia un número. En
/// pausa, en la portada y al acabar, el motor de fotogramas está parado: no
/// se pinta nada.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';

import 'motor.dart';

enum _Vista { portada, jugando, pausa, fin }

typedef _Hud = ({
  int nivel,
  String titulo,
  int puntos,
  int cadencia,
  int pilas,
  int silencios,
  Fase fase,
  bool limpio,
});

class JuegoLaberinto extends StatefulWidget {
  const JuegoLaberinto({super.key, this.titulos, this.semilla, this.alVolver});

  /// Los títulos que dan tema a los niveles (ya filtrados por privacidad).
  /// Sin ellos, o si falla, se juega con el tema genérico.
  final Future<List<String>> Function()? titulos;

  /// Al volver de segundo plano (la sala lo usa para cerrar el juego si
  /// enseña títulos y la gracia del PIN venció).
  final void Function(BuildContext context)? alVolver;

  /// Semilla fija, para pruebas.
  final int? semilla;

  @override
  State<JuegoLaberinto> createState() => _JuegoLaberintoState();
}

class _JuegoLaberintoState extends State<JuegoLaberinto>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _pulso = _Pulso();
  final _marcos = ValueNotifier<int>(0);
  final _nivel = ValueNotifier<int>(0);
  final _hud = ValueNotifier<_Hud?>(null);
  final _tablero = FocusNode(debugLabel: 'sin-destripes:tablero');
  final _primero = FocusNode(debugLabel: 'sin-destripes:boton');
  final _letras = _Letras();
  late final AppLifecycleListener _vida;

  Motor? _motor;
  List<String> _titulos = const [];
  int _record = 0;
  _Vista _vista = _Vista.portada;
  Duration _antes = Duration.zero;
  Offset _arrastre = Offset.zero;

  @override
  void initState() {
    super.initState();
    // Creado aquí y parado: no pide fotogramas hasta que empieza la partida.
    _ticker = createTicker(_tick);
    // Si la app se va al fondo, la partida espera.
    _vida = AppLifecycleListener(
        onInactive: _pausar,
        onHide: _pausar,
        onResume: () => widget.alVolver?.call(context));
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final record = await almaLaberintoRecord.read();
      if (mounted) setState(() => _record = record);
    } catch (_) {
      // Sin preferencias: se juega sin marca guardada.
    }
    try {
      final titulos = await widget.titulos?.call() ?? const <String>[];
      if (mounted) _titulos = titulos;
    } catch (_) {
      // Sin historial: tema genérico.
    }
  }

  @override
  void dispose() {
    _vida.dispose();
    _ticker.dispose();
    _pulso.dispose();
    _marcos.dispose();
    _nivel.dispose();
    _hud.dispose();
    _tablero.dispose();
    _primero.dispose();
    _letras.dispose();
    super.dispose();
  }

  // --- La partida -----------------------------------------------------------

  _Hud _hudDe(Motor m) => (
        nivel: m.nivel,
        titulo: m.titulo,
        puntos: m.puntos,
        cadencia: m.cadencia,
        pilas: m.pilas,
        silencios: m.silencios,
        fase: m.fase,
        limpio: m.limpio,
      );

  void _publicar(Motor m) {
    _marcos.value = m.versionMarcos;
    _nivel.value = m.versionNivel;
    _hud.value = _hudDe(m);
  }

  void _tick(Duration ahora) {
    final m = _motor;
    if (m == null) return;
    final dt = (ahora - _antes).inMicroseconds / 1e6;
    _antes = ahora;
    m.avanza(dt.clamp(0.0, 0.05));
    _pulso.late();
    _publicar(m);
    if (m.fase == Fase.fin) _terminar(m);
  }

  void _empezar() {
    final m = Motor(
      semilla: widget.semilla ??
          clock.now().microsecondsSinceEpoch & 0x3fffffff,
      titulos: _titulos,
    );
    _motor = m;
    _publicar(m);
    _seguir();
  }

  void _seguir() {
    setState(() => _vista = _Vista.jugando);
    _antes = Duration.zero;
    if (!_ticker.isActive) _ticker.start();
    _tablero.requestFocus();
  }

  void _pausar() {
    if (_vista != _Vista.jugando || !mounted) return;
    _ticker.stop();
    setState(() => _vista = _Vista.pausa);
    _alBoton();
  }

  void _terminar(Motor m) {
    _ticker.stop();
    if (m.puntos > _record) {
      _record = m.puntos;
      unawaited(almaLaberintoRecord.write(m.puntos).catchError((Object _) {}));
    }
    setState(() => _vista = _Vista.fin);
    _alBoton();
  }

  /// El foco, al botón principal del panel que acaba de salir.
  void _alBoton() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _vista != _Vista.jugando) _primero.requestFocus();
      });

  void _salir() => Navigator.of(context).maybePop();

  // --- Mando y dedo ---------------------------------------------------------

  KeyEventResult _tecla(FocusNode node, KeyEvent event) {
    final m = _motor;
    if (m == null || _vista != _Vista.jugando) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final rumbo = key == LogicalKeyboardKey.arrowUp
        ? Rumbo.arriba
        : key == LogicalKeyboardKey.arrowDown
            ? Rumbo.abajo
            : key == LogicalKeyboardKey.arrowLeft
                ? Rumbo.izquierda
                : key == LogicalKeyboardKey.arrowRight
                    ? Rumbo.derecha
                    : null;
    if (rumbo != null) {
      if (event is! KeyUpEvent) m.girar(rumbo);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (event is KeyDownEvent) m.callar();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _arrastra(DragUpdateDetails d) {
    _arrastre += d.delta;
    if (_arrastre.distance < 18) return;
    final horizontal = _arrastre.dx.abs() > _arrastre.dy.abs();
    _motor?.girar(horizontal
        ? (_arrastre.dx > 0 ? Rumbo.derecha : Rumbo.izquierda)
        : (_arrastre.dy > 0 ? Rumbo.abajo : Rumbo.arriba));
    _arrastre = Offset.zero;
  }

  // --- Lo que se ve ---------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final m = _motor;
    return PopScope(
      // ATRÁS jugando = pausa; en la portada o en un panel, salir.
      canPop: _vista != _Vista.jugando,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _pausar();
      },
      child: RensiScreen(
        child: SafeArea(
          child: m == null || _vista == _Vista.portada
              ? _JuegoPanel(
                  portada: true,
                  titulo: loc.jue_name,
                  lineas: [
                    loc.jue_tagline,
                    RensiMetrics.of(context).isTv
                        ? loc.jue_rules
                        : loc.jue_rules_touch,
                  ],
                  destacado: _record > 0 ? '${loc.jue_best}: $_record' : null,
                  principal: loc.jue_play,
                  onPrincipal: _empezar,
                  boton: _primero,
                  onSalir: _salir,
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    _tableroDe(context, m),
                    if (_vista == _Vista.pausa)
                      _JuegoPanel(
                        titulo: loc.jue_paused,
                        lineas: ['${loc.jue_score}: ${m.puntos}'],
                        principal: loc.dia_continue,
                        onPrincipal: _seguir,
                        boton: _primero,
                        onSalir: _salir,
                      ),
                    if (_vista == _Vista.fin)
                      _JuegoPanel(
                        titulo: loc.jue_over,
                        lineas: ['${loc.jue_score}: ${m.puntos}'],
                        destacado: '${loc.jue_best}: $_record',
                        principal: loc.jue_play,
                        onPrincipal: _empezar,
                        boton: _primero,
                        onSalir: _salir,
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _tableroDe(BuildContext context, Motor m) {
    final metrics = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final jugando = _vista == _Vista.jugando;
    return Padding(
      padding: metrics.isTv
          ? metrics.screenPadding
          : const EdgeInsets.all(RensiSpace.s2),
      child: Column(
        children: [
          _JuegoMarcador(_hud, onPausa: metrics.isTv ? null : _pausar),
          const SizedBox(height: RensiSpace.s2),
          Expanded(
            child: Focus(
              focusNode: _tablero,
              // Fuera del recorrido: en pausa la cruceta se mueve entre los
              // botones del panel y nunca cae aquí.
              skipTraversal: true,
              onKeyEvent: _tecla,
              child: Semantics(
                label: context.loc.jue_name,
                child: ExcludeSemantics(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: jugando ? () => m.callar() : null,
                    onPanStart: (_) => _arrastre = Offset.zero,
                    onPanUpdate: jugando ? _arrastra : null,
                    child: LayoutBuilder(builder: (context, box) {
                      final lab = m.lab;
                      final lado = math
                          .min(box.maxWidth / lab.ancho,
                              box.maxHeight / lab.alto)
                          .floorToDouble();
                      if (lado < 4) return const SizedBox.shrink();
                      _letras.preparar(
                        lado,
                        RensiType.of(context).badge.copyWith(
                              fontSize: lado * 0.26,
                              height: 1,
                              color: c.text2,
                            ),
                      );
                      return Center(
                        child: SizedBox(
                          width: lado * lab.ancho,
                          height: lado * lab.alto,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              RepaintBoundary(
                                child: CustomPaint(
                                  painter: _PintaPistas(m, _nivel,
                                      bloque: c.surface2, pista: c.bg),
                                ),
                              ),
                              RepaintBoundary(
                                child: CustomPaint(
                                  painter: _PintaMarcos(m, _marcos, _letras,
                                      marco: c.surface3, silencio: c.gold),
                                ),
                              ),
                              RepaintBoundary(
                                child: CustomPaint(
                                  painter: _PintaActores(
                                    m,
                                    _pulso,
                                    yo: c.accent,
                                    silencio: c.gold,
                                    // Los destripes, en los tonos neutros
                                    // del texto: no se confunden con el
                                    // linterna, que lleva el acento.
                                    destripes: [c.text, c.text2],
                                  ),
                                ),
                              ),
                              _JuegoAviso(_hud),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Avisa a la capa de actores de que toca pintar.
class _Pulso extends ChangeNotifier {
  void late() => notifyListeners();
}

/// Las letras de las entradas, medidas una vez por tamaño de casilla.
class _Letras {
  final _hechas = <String, TextPainter>{};
  double _lado = 0;
  TextStyle? _estilo;

  void preparar(double lado, TextStyle estilo) {
    if (lado == _lado && estilo == _estilo) return;
    dispose();
    _lado = lado;
    _estilo = estilo;
  }

  TextPainter de(String letra) => _hechas[letra] ??= TextPainter(
        text: TextSpan(text: letra, style: _estilo),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

  void dispose() {
    for (final p in _hechas.values) {
      p.dispose();
    }
    _hechas.clear();
  }
}

// --- Las tres capas ---------------------------------------------------------

/// Las pistas: un bloque redondeado y, encima, los pasillos.
class _PintaPistas extends CustomPainter {
  _PintaPistas(this.m, Listenable nivel,
      {required this.bloque, required this.pista})
      : super(repaint: nivel);

  final Motor m;
  final Color bloque, pista;

  @override
  void paint(Canvas canvas, Size size) {
    final lab = m.lab;
    final lado = size.width / lab.ancho;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(lado * 0.6)),
      Paint()..color = bloque,
    );
    final trazo = Paint()
      ..color = pista
      ..strokeWidth = lado * 0.78
      ..strokeCap = StrokeCap.round;
    for (var y = 0; y < lab.alto; y++) {
      for (var x = 0; x < lab.ancho; x++) {
        if (!lab.abierta(x, y)) continue;
        final centro = Offset((x + 0.5) * lado, (y + 0.5) * lado);
        if (lab.abierta(x + 1, y)) {
          canvas.drawLine(centro, centro + Offset(lado, 0), trazo);
        }
        if (lab.abierta(x, y + 1)) {
          canvas.drawLine(centro, centro + Offset(0, lado), trazo);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PintaPistas old) =>
      old.m != m || old.bloque != bloque || old.pista != pista;
}

/// Las entradas (con su letra) y los silencios que quedan por recoger.
class _PintaMarcos extends CustomPainter {
  _PintaMarcos(this.m, Listenable marcos, this.letras,
      {required this.marco, required this.silencio})
      : super(repaint: marcos);

  final Motor m;
  final _Letras letras;
  final Color marco, silencio;

  @override
  void paint(Canvas canvas, Size size) {
    final lab = m.lab;
    final lado = size.width / lab.ancho;
    final fondo = Paint()..color = marco;
    final aro = Paint()
      ..color = silencio
      ..style = PaintingStyle.stroke
      ..strokeWidth = lado * 0.07;
    final punto = Paint()..color = silencio;
    final medio = lado * 0.22;
    for (var y = 0; y < lab.alto; y++) {
      for (var x = 0; x < lab.ancho; x++) {
        final i = y * lab.ancho + x;
        final que = m.marcos[i];
        if (que == Marco.nada) continue;
        final centro = Offset((x + 0.5) * lado, (y + 0.5) * lado);
        if (que == Marco.silencio) {
          canvas.drawCircle(centro, lado * 0.24, aro);
          canvas.drawCircle(centro, lado * 0.09, punto);
          continue;
        }
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: centro, width: medio * 2, height: medio * 2),
            Radius.circular(lado * 0.08),
          ),
          fondo,
        );
        final letra = letras.de(m.letras[i]);
        letra.paint(
            canvas, centro - Offset(letra.width / 2, letra.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(_PintaMarcos old) =>
      old.m != m || old.marco != marco || old.silencio != silencio;
}

/// La linterna: un círculo de luz con visera, y delante el haz de su
/// linterna. El del tablero y el del emblema de la portada.
void _pintaLinterna(Canvas canvas, Offset centro, double r, double angulo,
    Color color) {
  final pincel = Paint()..color = color.withValues(alpha: 0.28);
  canvas
    ..save()
    ..translate(centro.dx, centro.dy)
    ..rotate(angulo)
    // El haz: un abanico tenue hacia donde mira.
    ..drawArc(Rect.fromCircle(center: Offset.zero, radius: r * 1.9), -0.5, 1,
        true, pincel)
    ..drawCircle(Offset.zero, r * 0.78, pincel..color = color)
    // La visera: una pestaña que asoma por delante.
    ..drawArc(
      Rect.fromCircle(center: Offset.zero, radius: r * 0.92),
      -0.9,
      1.8,
      false,
      pincel
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.3
        ..strokeCap = StrokeCap.round,
    )
    ..restore();
}

/// Un Destripe: un bocadillo de diálogo con patas.
void _pintaDestripe(Canvas canvas, Offset centro, double r, double paso,
    Color color) {
  final pincel = Paint()..color = color;
  final cuerpo = Rect.fromCenter(
      center: centro - Offset(0, r * 0.25), width: r * 2, height: r * 1.3);
  final patas = Paint()
    ..color = color
    ..strokeWidth = r * 0.22
    ..strokeCap = StrokeCap.round;
  // Las patas se alternan al andar.
  for (final lado in const [-1.0, 1.0]) {
    final x = centro.dx + lado * r * 0.45;
    canvas.drawLine(
      Offset(x, cuerpo.bottom),
      Offset(x + lado * paso * r * 0.3, cuerpo.bottom + r * 0.55),
      patas,
    );
  }
  canvas
    ..drawRRect(
        RRect.fromRectAndRadius(cuerpo, Radius.circular(r * 0.45)), pincel)
    // El pico del bocadillo.
    ..drawPath(
      Path()
        ..moveTo(cuerpo.left + r * 0.35, cuerpo.bottom - r * 0.05)
        ..lineTo(cuerpo.left + r * 0.1, cuerpo.bottom + r * 0.4)
        ..lineTo(cuerpo.left + r * 0.85, cuerpo.bottom - r * 0.05)
        ..close(),
      pincel,
    );
}

/// Un arco de trazo redondo: avisos y relojes.
void _pintaArco(Canvas canvas, Offset centro, double radio, double desde,
    double cuanto, double grosor, Color color) {
  canvas.drawArc(
    Rect.fromCircle(center: centro, radius: radio),
    desde,
    cuanto,
    false,
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor
      ..strokeCap = StrokeCap.round,
  );
}

/// La linterna y los Destripes.
class _PintaActores extends CustomPainter {
  _PintaActores(this.m, Listenable pulso,
      {required this.yo, required this.silencio, required this.destripes})
      : super(repaint: pulso);

  final Motor m;
  final Color yo, silencio;
  final List<Color> destripes;

  @override
  void paint(Canvas canvas, Size size) {
    final lado = size.width / m.lab.ancho;
    Offset centro(Actor a) => Offset((a.px + 0.5) * lado, (a.py + 0.5) * lado);

    final quietos = m.hielo > 0 || m.fase != Fase.jugando;
    for (final (i, destripe) in m.destripes.indexed) {
      final color = destripes[i % destripes.length];
      final donde = centro(destripe);
      if (destripe.nace > 0) {
        // Se anuncia: un aro tenue que se cierra donde va a aparecer.
        final falta = (destripe.nace / Motor.anuncio).clamp(0.0, 1.0);
        _pintaArco(canvas, donde, lado * (0.28 + 0.3 * falta), 0, 2 * math.pi,
            lado * 0.05, color.withValues(alpha: 0.5 * (1 - falta) + 0.15));
        continue;
      }
      _pintaDestripe(
        canvas,
        donde,
        lado * 0.3,
        quietos ? 0 : math.sin(m.reloj * 14 + i),
        quietos ? color.withValues(alpha: 0.35) : color,
      );
    }

    final donde = centro(m.yo);
    final destripado = m.fase == Fase.destripado;
    if (destripado) {
      // Te alcanzó un Destripe: un aro gira sobre ti.
      _pintaArco(canvas, donde, lado * 0.46, m.reloj * 9, 4.4, lado * 0.08, yo);
    } else if (m.hielo > 0) {
      // Lo que queda de silencio, alrededor de la linterna.
      _pintaArco(
          canvas,
          donde,
          lado * 0.46,
          -math.pi / 2,
          2 * math.pi * (m.hielo / Motor.hieloSilencio).clamp(0.0, 1.0),
          lado * 0.06,
          silencio);
    }
    _pintaLinterna(
      canvas,
      donde,
      lado * 0.28,
      switch (m.mira) {
        Rumbo.derecha => 0,
        Rumbo.abajo => math.pi / 2,
        Rumbo.izquierda => math.pi,
        Rumbo.arriba => -math.pi / 2,
      },
      destripado ? yo.withValues(alpha: 0.45) : yo,
    );
  }

  @override
  bool shouldRepaint(_PintaActores old) => true;
}

// --- Marcador, avisos y paneles ---------------------------------------------

/// Sesión y título a un lado; puntos, pilas y silencios al otro.
class _JuegoMarcador extends StatelessWidget {
  const _JuegoMarcador(this.hud, {this.onPausa});
  final ValueNotifier<_Hud?> hud;

  /// Solo al tacto: con mando, la pausa es ATRÁS.
  final VoidCallback? onPausa;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return ValueListenableBuilder<_Hud?>(
      valueListenable: hud,
      builder: (context, h, _) {
        if (h == null) return const SizedBox.shrink();
        return Row(
          children: [
            Expanded(
              child: Text('${loc.jue_level('${h.nivel}')} · ${h.titulo}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyStrong.copyWith(color: c.text)),
            ),
            const SizedBox(width: RensiSpace.s4),
            Semantics(
              label: '${loc.jue_score}: ${h.puntos}, ×${h.cadencia}',
              child: ExcludeSemantics(
                child: Text('${h.puntos}  ×${h.cadencia}',
                    style: t.bodyStrong.copyWith(color: c.accentText)),
              ),
            ),
            const SizedBox(width: RensiSpace.s4),
            Semantics(
              label: '${loc.jue_signal}: ${h.pilas}',
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < Motor.pilasMax; i++)
                    Container(
                      width: 4,
                      height: 6.0 + i * 4,
                      margin: const EdgeInsetsDirectional.only(end: 2),
                      decoration: BoxDecoration(
                        color: i < h.pilas ? c.text : c.hairline2,
                        borderRadius: RensiRadius.badgeAll,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: RensiSpace.s4),
            Semantics(
              label: '${loc.jue_buffers}: ${h.silencios}',
              child: Row(
                children: [
                  for (var i = 0; i < Motor.silenciosMax; i++)
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsetsDirectional.only(end: 3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < h.silencios ? c.gold : c.hairline2,
                      ),
                    ),
                ],
              ),
            ),
            if (onPausa != null)
              IconButton(
                onPressed: onPausa,
                tooltip: loc.jue_paused,
                icon: Icon(RensiIcons.pause, color: c.text),
              ),
          ],
        );
      },
    );
  }
}

/// «¡Destripe!» y «¡Sala acomodada!», un momento, sobre el tablero.
class _JuegoAviso extends StatelessWidget {
  const _JuegoAviso(this.hud);
  final ValueNotifier<_Hud?> hud;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return IgnorePointer(
      child: ValueListenableBuilder<_Hud?>(
        valueListenable: hud,
        builder: (context, h, _) {
          final texto = switch (h?.fase) {
            Fase.destripado => loc.jue_cut,
            Fase.acomodada => h!.limpio
                ? '${loc.jue_level_done} ${loc.jue_clean('${Motor.premioLimpio}')}'
                : loc.jue_level_done,
            _ => null,
          };
          if (texto == null) return const SizedBox.shrink();
          return Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                  color: c.surface, borderRadius: RensiRadius.fullAll),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: RensiSpace.s5, vertical: RensiSpace.s2),
                child: Text(texto,
                    textAlign: TextAlign.center,
                    style: t.heading.copyWith(color: c.text)),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// El emblema de la portada: la linterna y su linterna, dentro de un aro.
class _PintaEmblema extends CustomPainter {
  const _PintaEmblema({required this.yo, required this.rueda});
  final Color yo, rueda;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final centro = size.center(Offset.zero);
    _pintaArco(canvas, centro, r * 0.86, -0.6, 4.6, r * 0.16, rueda);
    _pintaLinterna(canvas, centro, r * 0.4, 0, yo);
  }

  @override
  bool shouldRepaint(_PintaEmblema old) => old.yo != yo || old.rueda != rueda;
}

/// Portada, pausa y final: un título, unas líneas y dos botones. La portada
/// ocupa la pantalla y lleva el emblema; las otras dos son una tarjeta sobre
/// el tablero parado.
class _JuegoPanel extends StatelessWidget {
  const _JuegoPanel({
    required this.titulo,
    required this.lineas,
    required this.principal,
    required this.onPrincipal,
    required this.boton,
    required this.onSalir,
    this.destacado,
    this.portada = false,
  });

  final String titulo, principal;
  final List<String> lineas;

  /// La marca, en acento.
  final String? destacado;
  final bool portada;
  final VoidCallback onPrincipal, onSalir;
  final FocusNode boton;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final destacado = this.destacado;
    final contenido = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // En una pantalla baja (móvil apaisado), sin emblema: que «Jugar»
        // quede a la vista.
        if (portada && MediaQuery.sizeOf(context).height >= 480) ...[
          ExcludeSemantics(
            child: SizedBox(
              width: 72,
              height: 72,
              child: CustomPaint(
                  painter: _PintaEmblema(yo: c.accent, rueda: c.text2)),
            ),
          ),
          const SizedBox(height: RensiSpace.s3),
        ],
        Semantics(
          header: true,
          liveRegion: !portada,
          child: Text(titulo,
              textAlign: TextAlign.center,
              style: (portada ? t.display : t.title).copyWith(color: c.text)),
        ),
        for (final (i, linea) in lineas.indexed)
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s2),
            child: Text(linea,
                textAlign: TextAlign.center,
                style: (portada && i > 0 ? t.body : t.bodyLarge)
                    .copyWith(color: portada && i == 0 ? c.text : c.text2)),
          ),
        if (destacado != null)
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s3),
            child: Text(destacado,
                textAlign: TextAlign.center,
                style: t.bodyStrong.copyWith(color: c.accentText)),
          ),
        const SizedBox(height: RensiSpace.s5),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: RensiSpace.s2,
          runSpacing: RensiSpace.s2,
          children: [
            RensiButton.primary(
              label: principal,
              icon: portada ? RensiIcons.play : null,
              autofocus: true,
              focusNode: boton,
              onPressed: onPrincipal,
            ),
            RensiButton(
                label: context.loc.exit_confirm_action, onPressed: onSalir),
          ],
        ),
      ],
    );
    final caja = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(RensiSpace.s4),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: portada ? 520 : RensiPanelWidth.dialog),
          child: portada
              ? contenido
              : DecoratedBox(
                  decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: RensiRadius.containerAll),
                  child: Padding(
                    padding: const EdgeInsets.all(RensiSpace.s5),
                    child: contenido,
                  ),
                ),
        ),
      ),
    );
    return portada ? caja : ColoredBox(color: c.scrim, child: caja);
  }
}
