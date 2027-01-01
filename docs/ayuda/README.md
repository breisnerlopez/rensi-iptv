# Ayuda de Rensi IPTV

Rensi es un reproductor: **no incluye contenido**. Tú añades las listas de tu proveedor.

## Empezar

1. Abre Rensi y elige idioma. En la TV puedes elegir también el tamaño del texto.
2. Elige cómo traer tu lista:
   - **Configurar con el teléfono**: conecta el teléfono a la misma red que la TV, escanea el código QR (o escribe la
     dirección que aparece) y rellena el formulario. El código de cuatro cifras se ve en la TV.
   - **Restaurar una copia**: desde un archivo, una memoria USB o una dirección web. También puedes subirla desde la
     página del teléfono.
   - **Escribir con el mando**: Xtream (dirección, usuario y contraseña) o M3U (una sola dirección).

## El mando

Con las flechas, OK y Atrás se usa toda la aplicación. Mantén OK para ver más opciones de lo que tienes seleccionado.
La lista completa de botones está en **Ajustes → Ayuda → El mando**.

## Si algo va mal

- **Se para a cada rato**: Ajustes → Diagnóstico → Red → «Probar velocidad». Mide la conexión con tu proveedor.
- **Imagen negra, verde o rota**: pon el decodificador de vídeo en «Automático»; si ya lo está, prueba «Software».
- **Faltan títulos**: actualiza la lista y mira Diagnóstico → Listas por si la cuenta ha caducado.
- **Rensi no se abre**: tras tres intentos fallidos seguidos aparece una pantalla con arreglos. Tus listas no se borran.

## Actualizaciones

Rensi mira si hay una versión nueva en GitHub y avisa; nunca instala nada sin preguntar. La primera vez, Android pide
permitir que Rensi instale aplicaciones. Si tu TV no lo permite, descarga el APK de
[Releases](https://github.com/breisnerlopez/rensi-iptv/releases) y ejecuta en un ordenador:

```
adb connect <dirección de la TV>
adb install -r <archivo descargado>
```

Usa `armeabi-v7a` en televisores de 32 bits y `arm64-v8a` en el resto. En Diagnóstico → Aparato se ve cuál es el tuyo.

## Enviar un informe

Diagnóstico → Sacar el informe. Puedes pasarlo al teléfono, guardarlo en Descargas o en una memoria USB, o abrir en
GitHub un informe breve ya escrito. Rensi no envía nada por su cuenta, y el informe va sin direcciones, usuarios,
contraseñas ni nombres de tus listas. Aun así, léelo antes de publicarlo.

## Más páginas

- [Instalar y actualizar](instalar.md): móvil, TV, Obtainium y ADB
- [Enviar del móvil a la TV](enviar-a-la-tv.md)
- [Google Drive](google-drive.md): copia de seguridad y tus vídeos
- [Trakt](trakt.md)
- [El asistente](asistente.md)
- [TV en vivo y guía](tv-en-vivo.md)
- [Si algo no se ve bien](problemas.md)
