# Contribuir a Rensi IPTV

Se agradecen incidencias y pull requests, en español o en inglés.

## Incidencias

Di qué dispositivo y versión de Android usas y los pasos para repetir el fallo.
**No pegues nunca** la dirección de tu servidor, tu usuario, tu contraseña ni el
enlace de una lista: las incidencias son públicas.

## Preparar el proyecto

Flutter 3.35.7 y JDK 17.

```bash
git clone https://github.com/breisnerlopez/rensi-iptv.git
cd rensi-iptv
tool/bootstrap.sh          # textos, dependencias y código generado
flutter analyze --no-fatal-warnings --no-fatal-infos
flutter test
```

- **Sin una lista real:** `python3 scripts/fake_panel.py` levanta un panel Xtream
  con un catálogo inventado. Ver [docs/QA.md](docs/QA.md).
- **Textos:** se escriben en `lib/l10n/src/<flujo>/<idioma>.arb`; los `app_*.arb` se
  generan. Hacen falta español e inglés; los otros ocho idiomas son traducción
  automática y corregirlos es una gran ayuda.
- **Pantallas de TV:** todo debe poder hacerse con cruceta, OK y ATRÁS, y llevar un
  test que lo recorra con teclas. Colores, medidas y foco salen de `lib/design/`.
- **Iconos y banner:** se generan. Ver [tool/marca/README.md](tool/marca/README.md).
- **Capturas publicables:** solo con el catálogo de demostración
  (`tool/marca/panel_demo.py`), nunca con una lista de verdad.

## Pull requests

Una rama por cambio, commits pequeños y una descripción de qué cambia y cómo lo
has comprobado.

## Servicios de terceros

La API de **TMDb** es gratuita solo para uso **no comercial** y pide atribución. Si
distribuyes una versión modificada, usa tus propias claves y respeta las
condiciones de TMDb, Trakt y Google.

## Licencia

Lo que aportes se publica bajo la [licencia MIT](LICENSE) del proyecto. Rensi es
una bifurcación de [Another IPTV Player](https://github.com/bsogulcan/another-iptv-player);
las incidencias de Rensi van en este repositorio, no en el suyo.
