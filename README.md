<div align="center">

<img src="docs/marca/logo.png" alt="Rensi IPTV" width="112" />

# Rensi IPTV

**Tus listas IPTV como un catálogo de cine, en la TV y en el móvil.**

[![Última versión](https://img.shields.io/github/v/release/breisnerlopez/rensi-iptv?label=versi%C3%B3n&color=B04C2E)](https://github.com/breisnerlopez/rensi-iptv/releases/latest)
[![Licencia](https://img.shields.io/badge/licencia-MIT-332C25)](LICENSE)

**Español** · [English](README.en.md)

</div>

Rensi es un reproductor de código abierto para **Android TV, Google TV y Android**.
Abre tus listas Xtream Codes y M3U y las ordena con carátulas, fichas y «Continuar
viendo». Se maneja entera con el mando de la TV y entera con el dedo.

> **Rensi no incluye contenido.** Reproduce las listas que tú añades; no trae,
> aloja ni vende canales, películas ni series.

<img src="docs/screenshots/tv-inicio.png" alt="Inicio en la TV" />

| | |
|:---:|:---:|
| <img src="docs/screenshots/tv-peliculas.png" alt="Películas" /> | <img src="docs/screenshots/tv-en-vivo.png" alt="TV en vivo" /> |

*Capturas con un catálogo inventado: ninguno de esos títulos ni canales existe.*

## Qué hace

**En la TV y en el móvil**
- Listas **Xtream Codes** y **M3U/M3U8**, varias a la vez.
- Películas, series y TV en vivo, con búsqueda en todas las listas.
- Carátulas, sinopsis, reparto y notas de **TMDb**.
- **Continuar viendo**, historial y **Mi lista** comunes a todas tus fuentes.
- Reproductor con **libmpv** y decodificación por hardware; audio, subtítulos,
  velocidad y formato de imagen a mano.
- Guía de programación y avisos de programas.
- **Copia de seguridad** en un archivo cifrado con tu contraseña.

**Pensado para la TV**
- Todo se alcanza con cruceta, OK y ATRÁS. Los botones del mando se pueden cambiar.
- Filas propias y «Seguir viendo» en el inicio de Google TV.

**Pensado para el móvil**
- **Envía a tu TV** por tu red, sin cuentas ni nube: se empareja una vez con un PIN.
- **Descargas** para ver sin conexión.

**Opcional, si tú lo conectas**
- **Trakt**, para llevar la cuenta de lo que ves.
- **Google Drive**, para tu copia de seguridad y tus propios vídeos. Es una función
  avanzada: Google avisa de «app no verificada» y limita el total de cuentas.

Sin telemetría ni anuncios. [Política de privacidad](docs/PRIVACIDAD.md).

## Instalar

Descarga el APK de [Releases](https://github.com/breisnerlopez/rensi-iptv/releases/latest):
`arm64-v8a` para móviles, `armeabi-v7a` para la mayoría de televisores. Android 7.0 o
posterior.

- Paso a paso, con TV, **Obtainium** y ADB: [docs/ayuda/instalar.md](docs/ayuda/instalar.md)
- Todavía no está en Google Play. Google está empezando a exigir la verificación de
  desarrolladores para las apps de fuera de la tienda; ahí se explica qué cambia.
  Instalar por ADB seguirá funcionando.

Huella SHA-256 del certificado con el que se firman los APK:

```
3D:D8:EB:6F:F9:8D:78:BA:57:F1:D2:29:C8:66:51:02:B4:C4:48:3A:46:6E:9D:AF:FF:CE:73:7D:50:3C:F4:A9
```

## Empezar

1. Abre Rensi y elige **Xtream** (servidor, usuario y contraseña) o **M3U**
   (dirección o archivo).
2. Espera a que se lea la lista. Ya puedes explorar.

¿Dudas? [Ayuda](docs/ayuda/README.md).

## Idiomas

Español e inglés, revisados. Alemán, árabe, chino, francés, hindi, portugués, ruso y
turco son **traducción automática**: [se agradecen correcciones](CONTRIBUTING.md).

## Desarrollo

Flutter, con Drift (SQLite), media_kit (libmpv) y una parte nativa en Kotlin para el
plano de vídeo y el inicio de Google TV.

```bash
tool/bootstrap.sh
flutter run
flutter build apk --release --split-per-abi
```

Más en [CONTRIBUTING.md](CONTRIBUTING.md), [docs/QA.md](docs/QA.md) y
[CASTING_ARCHITECTURE.md](CASTING_ARCHITECTURE.md).

## Créditos y servicios de terceros

- **[TMDB](https://www.themoviedb.org/)** (carátulas y fichas): «This product uses the
  TMDB API but is not endorsed or certified by TMDB.»
- **[Trakt](https://trakt.tv/)** (opcional): «Rensi IPTV uses Trakt but is not endorsed
  or certified by Trakt.»
- **Google Drive**, **OpenSubtitles** (opcionales) y **GitHub** (actualizaciones).

Qué se envía a cada uno y cuándo: [política de privacidad](docs/PRIVACIDAD.md)
([English](PRIVACY_POLICY.md)).

## Licencia

Rensi se publica bajo la [licencia MIT](LICENSE). Es una bifurcación de
[Another IPTV Player](https://github.com/bsogulcan/another-iptv-player), de
[@bsogulcan](https://github.com/bsogulcan), cuyo aviso de copyright se conserva.

Los programas y fuentes de terceros, con sus licencias y su código, están en
[NOTICE](NOTICE) y dentro de la app, en Acerca de → Licencias. libmpv y FFmpeg se
distribuyen bajo la LGPL.

Rensi no está afiliado a ningún proveedor de IPTV. Eres responsable de tener derecho a
ver lo que reproduces. Para una reclamación,
[abre una incidencia](https://github.com/breisnerlopez/rensi-iptv/issues).

La integración con Trakt es opcional y está apagada hasta que conectas tu cuenta. **Rensi IPTV uses Trakt but is not endorsed or certified by Trakt.**

Qué datos salen del aparato, a quién y cuándo: [Política de privacidad](docs/PRIVACIDAD.md) · [Privacy policy](PRIVACY_POLICY.md).
