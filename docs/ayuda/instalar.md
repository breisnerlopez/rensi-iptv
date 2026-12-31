# Instalar y actualizar

Los APK firmados están en [Releases](https://github.com/breisnerlopez/rensi-iptv/releases/latest).

| Archivo | Para |
|---|---|
| `…-arm64-v8a-…` | Casi cualquier móvil o tableta |
| `…-armeabi-v7a-…` | La mayoría de televisores y sticks |
| `…-x86_64-…` | Emuladores |

Si uno dice «aplicación no instalada», prueba el otro. Hace falta Android 7.0 o
posterior.

## En el móvil

Descarga el APK, ábrelo y permite a tu navegador «instalar aplicaciones
desconocidas» cuando lo pida.

## En la TV

- **Con una app de descargas** de las que hay en la tienda de tu TV: escribe en
  ella la dirección de Releases, descarga e instala.
- **Con ADB, desde un ordenador en la misma red:**
  1. En la TV: Ajustes → Sistema → Información → pulsa OK siete veces sobre
     «Compilación del SO». Después, en Opciones para desarrolladores, activa la
     depuración USB o inalámbrica.
  2. En el ordenador:
     ```bash
     adb connect DIRECCIÓN-DE-LA-TV:5555
     adb install -r rensi-iptv-android-armeabi-v7a-VERSIÓN.apk
     ```
  3. Al acabar, desactiva la depuración.

## Actualizar

Rensi avisa cuando hay una versión nueva y la instala si tú aceptas.

### Con Obtainium

[Obtainium](https://github.com/ImranR98/Obtainium) instala y actualiza apps desde
sus páginas de origen. Añade `https://github.com/breisnerlopez/rensi-iptv` y, si te
da a elegir, el APK de tu arquitectura.

Instala siempre encima, sin desinstalar: al desinstalar se borran tus listas y tu
historial. Haz antes una copia de seguridad si vas a cambiar de aparato.

## La verificación de desarrolladores de Android

Google empezó el 30 de septiembre de 2026 a exigir que las apps vengan de un
desarrollador verificado, de momento en ciertas tiendas y cuatro países (Brasil,
Indonesia, Singapur y Tailandia), y anuncia que lo ampliará a todo el mundo
durante 2027. Según su
[documentación](https://developer.android.com/developer-verification/guides/faq)
(consultada el 31 de diciembre de 2026):

- Hoy no afecta a instalar un APK a mano.
- Cuando llegue a tu país, una app sin registrar se podrá instalar tras activar una
  sola vez el «flujo avanzado» del sistema, que incluye un día de espera.
- **Instalar por ADB seguirá funcionando** sin esa espera.

Rensi todavía no está registrada. Si cambia, se dirá en las notas de versión.
