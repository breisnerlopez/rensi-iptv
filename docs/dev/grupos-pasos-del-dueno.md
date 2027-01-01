# Firebase para los grupos: pasos del dueño

Para hacerlo **desde el teléfono**, en unos 15 minutos. No hace falta tarjeta, dominio ni instalar nada.
Al final hay que mandarnos **dos valores** (no son secretos).

Los nombres de botones van como salen en la consola **en inglés**, que es lo que he podido comprobar hoy en la
documentación oficial (la consola se reorganizó: Firestore está ahora en «Databases & Storage» y Authentication
en «Security»). Entre paréntesis, cómo suele salir en español; si tu consola lo dice con otras palabras, fíate
del sitio y del icono. Si en el teléfono se ve apretado: menú del navegador › «Sitio de escritorio».

## 1. Crear el proyecto

1. Abre <https://console.firebase.google.com> y entra con tu cuenta de Google.
2. Pulsa **Create a new Firebase project** (Crear un proyecto nuevo de Firebase). Si ya tienes proyectos, la
   tarjeta se llama **Add project** (Agregar proyecto).
3. Nombre del proyecto: `rensi-grupos` (o el que quieras). Debajo aparece el **Project ID** con un lápiz: se
   puede editar ahora y **nunca más**. Apúntalo.
4. Acepta las condiciones y pulsa **Continue** (Continuar).
5. Si ofrece **Gemini in Firebase** o **Google Analytics**: **desactívalos**. No se usan.
6. Pulsa **Create project** (Crear proyecto) y, cuando termine, **Continue**.

No pulses nada que diga **Upgrade** (Actualizar) ni «Blaze»: el plan gratuito se llama **Spark** y es el que
viene puesto. Abajo a la izquierda debe leerse «Spark».

## 2. Crear la base de datos

1. Menú de la izquierda (en el teléfono, las tres rayas ☰): **Databases & Storage** › **Firestore**
   (Bases de datos y almacenamiento › Firestore).
2. Pulsa **Create database** (Crear base de datos).
3. Si pregunta la edición, elige **Standard**. Si pregunta el identificador, déjalo en **(default)**: es la
   única base gratuita del proyecto.
4. **Location** (Ubicación): elige **`us-east1 (South Carolina)`**. Mira el apartado «Región» de abajo.
   **No se puede cambiar después.**
5. Reglas iniciales: elige **Production mode** (Modo de producción). Deniega todo hasta que pegues las reglas.
6. Pulsa **Create** (Crear).

## 3. Activar el acceso anónimo

1. Menú de la izquierda: **Security** › **Authentication** (Seguridad › Authentication).
2. Pulsa **Get started** (Comenzar).
3. Pestaña **Sign-in method** (Método de acceso).
4. En la lista, pulsa **Anonymous** (Anónimo), activa el interruptor **Enable** (Habilitar) y **Save**
   (Guardar).

No actives ningún otro método. La app no pide correo ni cuenta a nadie.

## 4. Pegar las reglas

1. Vuelve a **Databases & Storage** › **Firestore** y abre la pestaña **Rules** (Reglas).
2. Borra todo lo que haya en el editor.
3. Copia el bloque de abajo **entero** y pégalo.
4. Pulsa **Publish** (Publicar).

```
rules_version = '2';

// Reglas de Firestore para los grupos de Rensi IPTV.
// Se pegan enteras en Firestore > Rules (Reglas) y se publican.
//
// El servicio solo guarda bloques cifrados: estas reglas deciden QUIÉN puede
// leer o escribir cada documento y CUÁNTO, nunca qué hay dentro.
//
// Límites: 8 miembros por grupo, un grupo creado por identidad, 200 kB por
// documento, una escritura por minuto en cada documento, invitaciones de
// 7 días como mucho.
service cloud.firestore {
  match /databases/{db}/documents {

    function signedIn() { return request.auth != null; }
    function me() { return request.auth.uid; }
    function groupDoc(g) { return /databases/$(db)/documents/groups/$(g); }
    function memberDoc(g, u) {
      return /databases/$(db)/documents/groups/$(g)/members/$(u);
    }
    function ownerDoc(u) { return /databases/$(db)/documents/owners/$(u); }
    function isMember(g) { return signedIn() && exists(memberDoc(g, me())); }
    function isOwner(g) {
      return signedIn() && get(groupDoc(g)).data.owner == me();
    }
    // El contador de miembros del grupo sube o baja justo uno en esta misma
    // escritura, y su número de cambios avanza: así nadie entra ni sale sin
    // que conste.
    function countMoves(g, step) {
      return getAfter(groupDoc(g)).data.n == get(groupDoc(g)).data.n + step
        && getAfter(groupDoc(g)).data.gen == get(groupDoc(g)).data.gen + 1;
    }
    function validHead(d) {
      return d.keys().hasOnly(['blob', 'at', 'inv', 'v'])
        && d.blob is bytes && d.blob.size() <= 4096
        && d.at == request.time
        && d.inv is string && d.inv.size() <= 64
        && d.v is int;
    }
    function validPart(d) {
      return d.keys().hasOnly(['blob', 'at', 'v'])
        && d.blob is bytes && d.blob.size() <= 200000
        && d.at == request.time
        && d.v is int;
    }
    // No más de una escritura por minuto en el mismo documento.
    function notTooSoon() {
      return request.time >= resource.data.at + duration.value(1, 'm');
    }
    // Las dos partes de cada miembro: avances (.p) y lista (.l).
    function isMyPart(d) { return d == me() + '.p' || d == me() + '.l'; }

    // Qué grupo creó cada identidad: uno a la vez.
    match /owners/{u} {
      allow get: if signedIn() && u == me();
      allow create: if signedIn() && u == me()
        && request.resource.data.keys().hasOnly(['g'])
        && request.resource.data.g is string
        && getAfter(groupDoc(request.resource.data.g)).data.owner == me();
      // Solo se libera borrando el grupo.
      allow delete: if signedIn() && u == me()
        && !existsAfter(groupDoc(resource.data.g));
    }

    // Invitaciones. Su identificador sale del código y no se puede adivinar:
    // se leen de una en una y nunca se listan.
    match /invites/{i} {
      allow get: if signedIn();
      allow create: if signedIn()
        && request.resource.data.keys().hasOnly(['g', 'k', 'exp', 'by'])
        && request.resource.data.by == me()
        && request.resource.data.g is string
        && isOwner(request.resource.data.g)
        && request.resource.data.k is bytes
        && request.resource.data.k.size() <= 128
        && request.resource.data.exp is timestamp
        && request.resource.data.exp > request.time
        && request.resource.data.exp <= request.time + duration.value(7, 'd');
      allow delete: if signedIn() && resource.data.by == me();
    }

    match /groups/{g} {
      // El identificador es aleatorio de 128 bits y el nombre va cifrado:
      // quien lo lee ya conoce el grupo. Nunca se listan.
      allow get: if signedIn();
      allow create: if signedIn()
        && request.resource.data.keys().hasOnly(['owner', 'meta', 'n', 'gen', 'created'])
        && request.resource.data.owner == me()
        && request.resource.data.n == 1
        && request.resource.data.gen == 1
        && request.resource.data.meta is bytes
        && request.resource.data.meta.size() <= 2048
        && request.resource.data.created == request.time
        && getAfter(ownerDoc(me())).data.g == g
        && existsAfter(memberDoc(g, me()));
      // Lo único que cambia es el contador de miembros y su número de cambios.
      allow update: if signedIn()
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly(['n', 'gen'])
        && request.resource.data.n is int
        && request.resource.data.gen == resource.data.gen + 1
        && (
          // Entro: no estaba y quedo dentro. Máximo 8.
          (request.resource.data.n == resource.data.n + 1
            && request.resource.data.n <= 8
            && !exists(memberDoc(g, me()))
            && existsAfter(memberDoc(g, me())))
          // Salgo: estaba y ya no estoy.
          || (request.resource.data.n == resource.data.n - 1
            && exists(memberDoc(g, me()))
            && !existsAfter(memberDoc(g, me())))
          // Quien creó el grupo quita a alguien.
          || (resource.data.owner == me()
            && request.resource.data.n == resource.data.n - 1
            && request.resource.data.n >= 1)
        );
      allow delete: if signedIn() && resource.data.owner == me();

      // Los documentos de cada miembro: {uid} es su cabecera (existe mientras
      // es miembro), {uid}.p sus avances y {uid}.l su lista. Solo los escribe
      // su dueño; los leen los miembros.
      match /members/{d} {
        allow read: if isMember(g);

        // Cabecera.
        allow create: if signedIn() && d == me()
          && validHead(request.resource.data)
          && (
            // Quien crea el grupo entra con él.
            (!exists(groupDoc(g)) && getAfter(groupDoc(g)).data.owner == me())
            // Los demás, con una invitación viva de ESTE grupo y sin veto.
            || (get(/databases/$(db)/documents/invites/$(request.resource.data.inv)).data.g == g
              && get(/databases/$(db)/documents/invites/$(request.resource.data.inv)).data.exp > request.time
              && !exists(/databases/$(db)/documents/groups/$(g)/banned/$(me()))
              && countMoves(g, 1))
          );
        allow update: if signedIn() && d == me()
          && validHead(request.resource.data)
          && request.resource.data.inv == resource.data.inv
          && notTooSoon();

        // Avances y lista: solo mientras soy miembro.
        allow create: if signedIn() && isMyPart(d) && isMember(g)
          && validPart(request.resource.data);
        allow update: if signedIn() && isMyPart(d) && isMember(g)
          && validPart(request.resource.data)
          && notTooSoon();

        allow delete: if signedIn() && (
          // Mis partes, cuando quiera.
          isMyPart(d)
          // El grupo ya se borró: cada cual retira lo que quede.
          || (!exists(groupDoc(g)) && (d == me() || exists(memberDoc(g, me()))))
          // Las partes de otro: solo quien creó el grupo.
          || (d != me() && d.matches('.*[.][pl]') && get(groupDoc(g)).data.owner == me())
          // Una cabecera: salgo yo, o me quita quien creó el grupo; y consta.
          || (!d.matches('.*[.][pl]')
            && (d == me() || get(groupDoc(g)).data.owner == me())
            && countMoves(g, -1))
        );
      }

      // Quitados: no vuelven a entrar con esa identidad.
      match /banned/{u} {
        allow read, delete: if isOwner(g);
        allow create: if isOwner(g)
          && request.resource.data.keys().hasOnly(['at'])
          && request.resource.data.at == request.time;
      }
    }
  }
}
```

(El mismo texto está en `docs/dev/grupos.rules`.)

## 5. Registrar la app y copiar los dos valores

1. Arriba a la izquierda, el engranaje ⚙ › **Project settings** (Configuración del proyecto), pestaña
   **General**.
2. Baja hasta **Your apps** (Tus apps) y pulsa el icono **Web** (`</>`).
3. **App nickname** (Sobrenombre de la app): `rensi`. **No** marques «Firebase Hosting».
4. Pulsa **Register app** (Registrar app).
5. Aparece un bloque `firebaseConfig`. Solo importan dos líneas:
   - `projectId: "…"` → el **ID del proyecto**
   - `apiKey: "AIza…"` → la **clave de API web**
6. Pulsa **Continue to console** (Ir a la consola).

Si cierras sin copiarlos, siguen en ⚙ › **Project settings** › **General**: arriba, **Project ID** y
**Web API Key**; abajo, en **Your apps**, el mismo bloque.

**Mándanos esos dos valores**, tal cual. No son secretos (van dentro de cualquier app que use Firebase y no
dan acceso a nada que las reglas no permitan), pero no se suben al repositorio: entran al compilar.

## 6. Comprobar que quedó bien

- Abajo a la izquierda pone **Spark**.
- **Firestore** › **Data** (Datos): la base existe y está vacía. Arriba se lee la ubicación `us-east1`.
- **Firestore** › **Rules**: la primera línea es `rules_version = '2';` y hay fecha de publicación de hoy.
- **Authentication** › **Sign-in method**: «Anonymous» figura como **Enabled** (Habilitado).
- Prueba de reglas, opcional: en **Rules**, abre **Rules Playground** (Zona de pruebas de reglas), tipo
  `get`, ruta `/groups/prueba`, con «Authenticated» apagado → debe salir **denegado**; encendido → permitido.

Con los dos valores compilamos la app de pruebas y comprobamos el resto nosotros: crear un grupo, invitar y
unirse desde un segundo aparato. Entonces aparecerán documentos en **Data** (ilegibles: van cifrados) y
usuarios en **Authentication** › **Users**.

## 7. Ver el uso y la cuota

- **Firestore** › pestaña **Usage** (Uso): lecturas, escrituras y borrados de hoy y de los últimos días.
- ⚙ › **Usage and billing** (Uso y facturación): el resumen de todo el proyecto frente al plan Spark.
- El límite gratuito es **por día**: 50 000 lecturas, 20 000 escrituras, 20 000 borrados; 1 GiB guardado y
  10 GiB de salida de red al mes. Se renueva hacia la medianoche de la hora del Pacífico: las **02:00 o
  03:00 de Lima**, según la época del año.
- Si un día se agota, la app sigue funcionando con lo que tiene cada aparato, avisa de que la
  sincronización seguirá al día siguiente y no se pierde nada.
- La app lleva además su propio contador en Ajustes › Diagnóstico.

## Región: `us-east1` (Carolina del Sur)

- **No se puede cambiar después** de crear la base (documentación oficial de ubicaciones). Cambiar de región
  sería un proyecto nuevo y grupos nuevos.
- El plan gratuito **no depende de la región**: la documentación de cuotas lo ata a la base `(default)` del
  proyecto y no excluye ninguna ubicación.
- Por qué esta, para dueño y usuarios en Perú:
  - La salida internacional de Perú va sobre todo por cable hacia la costa este de EE. UU.; desde Lima ronda
    los 80–100 ms. Las regiones de Sudamérica son `southamerica-west1` (Santiago, la más cercana, ~40–60 ms)
    y `southamerica-east1` (São Paulo). Para esta función la diferencia no se nota: la app consulta cada
    pocos minutos y cada operación son pocas peticiones.
  - Si algún día se pasa a pago, las regiones de EE. UU. han estado siempre en el tramo más barato y las de
    Sudamérica en el más caro. **No he podido ver hoy el precio por región** (la página oficial solo me
    enseña la columna por defecto: 0,03 $ por 100 000 lecturas y 0,09 $ por 100 000 escrituras): conviene
    mirarlo en <https://cloud.google.com/firestore/pricing> eligiendo la región antes de pulsar «Create».
  - Es una región sencilla (no multirregión): suficiente, y la más barata de su zona.
- Si prefieres la mínima latencia y te da igual el precio futuro: `southamerica-west1 (Santiago)`.
- Las latencias son estimaciones mías, no medidas desde Lima.

## Qué NO hay que hacer

- No dar tarjeta ni pasar a Blaze.
- No elegir «Test mode»: deja la base abierta a cualquiera durante 30 días.
- No activar Hosting, Analytics, Functions ni Storage.
- No compartir el acceso a la consola: quien entra puede borrar la base (no leerla: va cifrada).
