# Marca de Rensi: cómo se generan los recursos

| Qué | Dónde |
|---|---|
| Trazos (fuente vectorial) | `tool/marca/fuentes/*.svg` |
| Composición y tamaños | `tool/marca/generador.dart` |
| Escribir los archivos | `flutter test test/marca/generar_marca.dart` |
| Comprobar que están al día | `flutter test test/marca/` (va en la suite) |

Los SVG salen de las fuentes de la app (`assets/fonts`, SIL OFL 1.1) con
`tool/marca/extraer_trazos.py`; solo hay que repetirlo si cambia el dibujo.
No hay más herramientas ni recursos de terceros.

**Identidad.** Monograma «R + trazo corto» en crema `#F2EBE3` sobre terracota
`#B04C2E`; logotipo «Rensi» en Bricolage 700; fondo `#0C0A09`; sin lema.

**Variante QA.** Verde azulado `#1F6F78` y «QA» bajo el monograma, en icono,
arranque y banner. Vive en `android/app/src/qa/res` y no entra en la app real.

**Por qué cada formato.** Icono adaptativo (también monocromo), arranque e icono
de notificación son vectores: un archivo para todas las densidades. El icono en
PNG solo lo usan Android 7.0 y 7.1; el banner es PNG porque hay lanzadores de TV
que no aceptan un vector.

**Alternativa.** `docs/marca/alternativas/` tiene el monograma con el trazo de
puntas rectas. Para adoptarlo: `monograma-recto` como valor por defecto en
`Marca(...)` y volver a generar.

**Fuera de alcance.** `native/ios` es la app nativa del proyecto original, conserva
su icono y no se distribuye con Rensi.
