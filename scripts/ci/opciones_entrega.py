"""Prepara las opciones de `flutter build` para build-android.yml (a mano) y release.yml.

Lee NOMBRE, NUMERO y las claves de servicios del entorno. Deja en GITHUB_ENV la variable
OPCIONES_ENTREGA y, si hay alguna clave, un JSON para --dart-define-from-file fuera del árbol.
Las claves que falten se omiten: la app compila igual y ese servicio sale sin configurar.
Nunca escribe un valor en el registro, solo qué nombres están.
"""
import json
import os
import re
import sys

SERVICIOS = (
    "TRAKT_CLIENT_ID", "TMDB_DEFAULT_KEY", "GOOGLE_API_KEY",
    "GOOGLE_OAUTH_TV_CLIENT_ID", "GOOGLE_OAUTH_TV_CLIENT_SECRET",
    "GOOGLE_OAUTH_DESKTOP_CLIENT_ID", "GOOGLE_OAUTH_DESKTOP_CLIENT_SECRET",
    "OPENSUBTITLES_API_KEY",
    # No es un secreto: la dirección pública de la página «vincular» (variable
    # del repositorio). Sin ella no se ofrece vincular Drive con código y QR.
    "DRIVE_LINK_PAGE_URL",
)


def opciones(env, archivo):
    nombre, numero = env.get("NOMBRE", "").strip(), env.get("NUMERO", "").strip()
    out = []
    if nombre:
        if not re.fullmatch(r"\d{1,6}\.\d{1,6}\.\d{1,6}(-[0-9A-Za-z]+(\.[0-9A-Za-z]+)*)?", nombre):
            raise ValueError("nombre de versión no válido: se espera 2.24.0 o 2.24.0-rc.1")
        out.append("--build-name=" + nombre)
    if numero:
        # Con un APK por procesador Flutter suma 1000, 2000… y el actualizador lee N = código % 1000.
        if not re.fullmatch(r"[1-9]\d{0,2}", numero):
            raise ValueError("número de compilación no válido: se espera de 1 a 999")
        out.append("--build-number=" + numero)
    claves = {k: env[k].strip() for k in SERVICIOS if env.get(k, "").strip()}
    if claves:
        out.append("--dart-define-from-file=" + archivo)
    return out, claves


def main():
    archivo = os.path.join(os.environ["RUNNER_TEMP"], "servicios.json")
    try:
        out, claves = opciones(os.environ, archivo)
    except ValueError as e:
        sys.exit("::error::%s" % e)
    if claves:
        with open(os.open(archivo, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf8") as f:
            json.dump(claves, f)
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf8") as f:
        f.write("OPCIONES_ENTREGA=%s\n" % " ".join(out))
    lineas = ["| Servicio | En este APK |", "|---|---|"]
    lineas += ["| %s | %s |" % (k, "sí" if k in claves else "no: sin valor") for k in SERVICIOS]
    print("\n".join(lineas))
    resumen = os.environ.get("GITHUB_STEP_SUMMARY")
    if resumen:
        with open(resumen, "a", encoding="utf8") as f:
            f.write("\n".join(lineas) + "\n")


if __name__ == "__main__":
    main()
