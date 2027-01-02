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
// Límites: 8 personas y 16 aparatos por grupo, 4 aparatos por persona, un
// grupo creado por identidad, 200 kB por documento, una escritura por minuto
// en cada documento (cada 5 segundos en «Ver a la vez») —borrarlo para
// volver a crearlo espera lo mismo—, invitaciones de 7 días como mucho (10
// minutos las que sirven para añadir un aparato propio).
service cloud.firestore {
  match /databases/{db}/documents {

    function signedIn() { return request.auth != null; }
    function me() { return request.auth.uid; }
    function groupDoc(g) { return /databases/$(db)/documents/groups/$(g); }
    function memberDoc(g, u) {
      return /databases/$(db)/documents/groups/$(g)/members/$(u);
    }
    function personDoc(g, p) {
      return /databases/$(db)/documents/groups/$(g)/persons/$(p);
    }
    function inviteDoc(i) { return /databases/$(db)/documents/invites/$(i); }
    function ownerDoc(u) { return /databases/$(db)/documents/owners/$(u); }
    function isMember(g) { return signedIn() && exists(memberDoc(g, me())); }
    function isOwner(g) {
      return signedIn() && get(groupDoc(g)).data.owner == me();
    }
    // Mi persona en el grupo: la etiqueta de mi cabecera.
    function myPerson(g) { return get(memberDoc(g, me())).data.p; }
    // Entro en esta misma escritura: no estaba y quedo dentro.
    function entering(g) {
      return !exists(memberDoc(g, me())) && existsAfter(memberDoc(g, me()));
    }
    // Los contadores del grupo se mueven justo así en esta misma escritura, y
    // su número de cambios avanza: nadie entra ni sale sin que conste.
    function countMoves(g, devices, persons) {
      return getAfter(groupDoc(g)).data.n == get(groupDoc(g)).data.n + devices
        && getAfter(groupDoc(g)).data.pn == get(groupDoc(g)).data.pn + persons
        && getAfter(groupDoc(g)).data.gen == get(groupDoc(g)).data.gen + 1;
    }
    function validHead(d) {
      return d.keys().hasOnly(['blob', 'at', 'inv', 'v', 'p'])
        && d.blob is bytes && d.blob.size() <= 4096
        && d.at == request.time
        && d.inv is string && d.inv.size() <= 64
        && d.p is string && d.p.size() >= 16 && d.p.size() <= 64
        && d.v is int;
    }
    function validPart(d) {
      return d.keys().hasOnly(['blob', 'at', 'v'])
        && d.blob is bytes && d.blob.size() <= 200000
        && d.at == request.time
        && d.v is int;
    }
    function validWatch(d) {
      return d.keys().hasOnly(['blob', 'at', 'v'])
        && d.blob is bytes && d.blob.size() <= 2048
        && d.at == request.time
        && d.v is int;
    }
    function validPerson(d) {
      return d.keys().hasOnly(['n', 'h', 'i', 'proof'])
        && d.n is int && d.h is string && d.h.size() == 64 && d.i is int;
    }
    // No más de una escritura por minuto en el mismo documento.
    function notTooSoon() {
      return request.time >= resource.data.at + duration.value(1, 'm');
    }
    // Las partes de cada aparato: avances (.p), lista (.l) y claves (.k).
    function isMyPart(d) {
      return d == me() + '.p' || d == me() + '.l' || d == me() + '.k';
    }
    function isPart(d) { return d.matches('.*[.][plk]'); }
    // El aparato que sale en esta misma escritura: el grupo lo apunta, su
    // cabecera existía y deja de existir.
    function leavingNow(g) {
      return getAfter(groupDoc(g)).data.gen == get(groupDoc(g)).data.gen + 1
        && exists(memberDoc(g, getAfter(groupDoc(g)).data.out))
        && !existsAfter(memberDoc(g, getAfter(groupDoc(g)).data.out));
    }
    // Al salir un aparato, su persona pierde uno; si era el último, la persona
    // desaparece y el grupo cuenta una menos.
    function personShrinks(g, p) {
      return (get(personDoc(g, p)).data.n > 1
          && getAfter(personDoc(g, p)).data.n == get(personDoc(g, p)).data.n - 1
          && countMoves(g, -1, 0))
        || (get(personDoc(g, p)).data.n <= 1
          && !existsAfter(personDoc(g, p))
          && countMoves(g, -1, -1));
    }

    // Qué grupo creó cada identidad: uno a la vez.
    match /owners/{u} {
      allow get: if signedIn() && u == me();
      // Al crear el grupo, al recibirlo de quien lo creó o al recoger uno que
      // se quedó sin dueño: siempre quien queda como dueño.
      allow create: if signedIn()
        && request.resource.data.keys().hasOnly(['g'])
        && request.resource.data.g is string
        && getAfter(groupDoc(request.resource.data.g)).data.owner == u
        && (u == me() || get(groupDoc(request.resource.data.g)).data.owner == me());
      // Se libera al borrar el grupo o al dejar de ser su dueño; y quien
      // recoge un grupo sin dueño retira el apunte del anterior.
      allow delete: if signedIn() && (
        (u == me()
          && (!existsAfter(groupDoc(resource.data.g))
            || getAfter(groupDoc(resource.data.g)).data.owner != me()))
        || (u != me()
          && getAfter(groupDoc(resource.data.g)).data.owner == me())
      );
    }

    // Invitaciones. Su identificador sale del código y no se puede adivinar:
    // se leen de una en una y nunca se listan.
    match /invites/{i} {
      allow get: if signedIn();
      allow create: if signedIn()
        && request.resource.data.keys().hasOnly(['g', 'k', 'exp', 'by', 'p'])
        && request.resource.data.by == me()
        && request.resource.data.g is string
        && request.resource.data.k is bytes
        && request.resource.data.k.size() <= 160
        && request.resource.data.exp is timestamp
        && request.resource.data.exp > request.time
        && (
          // Para gente nueva: solo quien creó el grupo.
          (!('p' in request.resource.data)
            && isOwner(request.resource.data.g)
            && request.resource.data.exp <= request.time + duration.value(7, 'd'))
          // Para otro aparato mío: cualquier miembro, atada a su persona y
          // de vida corta.
          || (request.resource.data.p == myPerson(request.resource.data.g)
            && request.resource.data.exp <= request.time + duration.value(10, 'm'))
        );
      allow delete: if signedIn() && (
        resource.data.by == me()
        // La general de quien llevaba antes el grupo: la anula quien lo
        // lleva ahora.
        || (!('p' in resource.data) && isOwner(resource.data.g))
        // La de aparato se gasta al usarla: la borra quien entra con ella.
        || ('p' in resource.data && entering(resource.data.g)
          && getAfter(memberDoc(resource.data.g, me())).data.inv == i)
      );
    }

    match /groups/{g} {
      // El identificador es aleatorio de 128 bits y el nombre va cifrado:
      // quien lo lee ya conoce el grupo. Nunca se listan.
      allow get: if signedIn();
      allow create: if signedIn()
        && request.resource.data.keys().hasOnly(['owner', 'meta', 'n', 'pn', 'gen', 'created'])
        && request.resource.data.owner == me()
        && request.resource.data.n == 1
        && request.resource.data.pn == 1
        && request.resource.data.gen == 1
        && request.resource.data.meta is bytes
        && request.resource.data.meta.size() <= 2048
        && request.resource.data.created == request.time
        && getAfter(ownerDoc(me())).data.g == g
        // Entro con él: si aún tuviera aquí una cabecera, no es un grupo nuevo.
        && entering(g);
      allow update: if signedIn()
        && request.resource.data.gen == resource.data.gen + 1
        && (
          // Entra o sale un aparato: solo cambian los contadores.
          (request.resource.data.diff(resource.data).affectedKeys().hasOnly(['n', 'pn', 'gen', 'out'])
            && request.resource.data.n is int && request.resource.data.pn is int
            && request.resource.data.n <= 16 && request.resource.data.pn <= 8
            && request.resource.data.pn >= 1 && request.resource.data.n >= request.resource.data.pn
            && (
              // Entro: nada más que los contadores.
              (request.resource.data.diff(resource.data).affectedKeys().hasOnly(['n', 'pn', 'gen'])
                && request.resource.data.n == resource.data.n + 1
                && request.resource.data.pn >= resource.data.pn
                && request.resource.data.pn <= resource.data.pn + 1
                && entering(g))
              // Sale un aparato, y se dice cuál: quién puede quitarlo lo
              // comprueba el borrado de su cabecera.
              || (request.resource.data.n == resource.data.n - 1
                && request.resource.data.pn <= resource.data.pn
                && request.resource.data.pn >= resource.data.pn - 1
                && request.resource.data.out is string
                && request.resource.data.out.size() <= 128
                && exists(memberDoc(g, request.resource.data.out))
                && !existsAfter(memberDoc(g, request.resource.data.out)))
            ))
          // Cambia de manos: solo cambia el dueño, que tiene que ser miembro y
          // quedar apuntado como dueño de este grupo y de ningún otro. Se
          // apunta cuándo (`since`): quien lo recibe tiene 45 días para dar
          // señal antes de que nadie pueda recogerlo.
          || (request.resource.data.diff(resource.data).affectedKeys().hasOnly(['owner', 'gen', 'since'])
            && request.resource.data.since == request.time
            && exists(memberDoc(g, request.resource.data.owner))
            && getAfter(ownerDoc(request.resource.data.owner)).data.g == g
            && (
              // Lo traspasa quien lo tiene.
              (resource.data.owner == me() && request.resource.data.owner != me()
                && !existsAfter(ownerDoc(me())))
              // O lo recoge un miembro porque se quedó sin dueño: su cabecera
              // ya no está, o lleva 45 días sin dar señal y hace al menos
              // otros tantos que el grupo es suyo.
              || (request.resource.data.owner == me()
                && (!exists(memberDoc(g, resource.data.owner))
                  || (get(memberDoc(g, resource.data.owner)).data.at
                        < request.time - duration.value(45, 'd')
                    && (!('since' in resource.data)
                      || resource.data.since
                          < request.time - duration.value(45, 'd')))))
            ))
          // Quien lo lleva vuelve a cifrar el nombre (tras cambiar la clave),
          // no más de una vez por minuto.
          || (request.resource.data.diff(resource.data).affectedKeys().hasOnly(['meta', 'gen', 'mt'])
            && resource.data.owner == me()
            && request.resource.data.meta is bytes
            && request.resource.data.meta.size() <= 2048
            && request.resource.data.mt == request.time
            && (!('mt' in resource.data)
              || request.time >= resource.data.mt + duration.value(1, 'm')))
        );
      // Solo cuando ya no queda nadie más, y llevándose su cabecera: un grupo
      // borrado no deja dentro aparatos que luego no se contarían, ni a quien
      // lo borra como miembro de uno nuevo con ese identificador.
      allow delete: if signedIn() && resource.data.owner == me()
        && resource.data.n == 1
        // Ese único aparato soy yo (no otro, con quien lo lleva ya fuera)…
        && exists(memberDoc(g, me()))
        && !existsAfter(memberDoc(g, me()));

      // Cada persona del grupo y cuántos aparatos tiene. `h` es el candado de
      // su sitio: quien restaura una copia lo abre una vez (`proof`) y deja
      // otro puesto.
      match /persons/{p} {
        // La etiqueta la conocen los miembros (va en cada cabecera). Lo que
        // hay aquí no es secreto: cuántos aparatos tiene y un candado que
        // solo abre quien tiene su semilla.
        allow get: if signedIn();
        // Persona nueva: con quien crea el grupo o con quien entra.
        allow create: if signedIn()
          && validPerson(request.resource.data)
          && request.resource.data.n == 1
          && !('proof' in request.resource.data)
          && entering(g)
          && getAfter(memberDoc(g, me())).data.p == p;
        allow update: if signedIn()
          && validPerson(request.resource.data)
          && (
            // Otro aparato suyo entra con una invitación de aparato.
            (request.resource.data.diff(resource.data).affectedKeys().hasOnly(['n'])
              && request.resource.data.n == resource.data.n + 1
              && request.resource.data.n <= 4
              && entering(g)
              && getAfter(memberDoc(g, me())).data.p == p
              && get(inviteDoc(getAfter(memberDoc(g, me())).data.inv)).data.p == p)
            // Recupera su sitio: abre el candado y pone el siguiente.
            || (request.resource.data.n == resource.data.n + 1
              && request.resource.data.n <= 4
              && request.resource.data.i == resource.data.i + 1
              && request.resource.data.proof is string
              && hashing.sha256(request.resource.data.proof).toHexString().lower() == resource.data.h
              && entering(g)
              && getAfter(memberDoc(g, me())).data.p == p)
            // Sale uno de sus aparatos.
            || (request.resource.data.diff(resource.data).affectedKeys().hasOnly(['n'])
              && request.resource.data.n == resource.data.n - 1
              && request.resource.data.n >= 1
              && leavingNow(g)
              && get(memberDoc(g, getAfter(groupDoc(g)).data.out)).data.p == p)
          );
        // Se va su último aparato, o el grupo ya no existe (o se borra en
        // esta misma escritura).
        allow delete: if signedIn() && (
          (resource.data.n <= 1 && leavingNow(g)
            && get(memberDoc(g, getAfter(groupDoc(g)).data.out)).data.p == p)
          || !exists(groupDoc(g))
          || !existsAfter(groupDoc(g))
        );
      }

      // Los documentos de cada aparato: {uid} es su cabecera (existe mientras
      // es miembro), {uid}.p sus avances, {uid}.l su lista y {uid}.k las
      // claves que reparte. Solo los escribe su dueño; los leen los miembros.
      match /members/{d} {
        allow read: if isMember(g);

        // Cabecera.
        allow create: if signedIn() && d == me()
          && validHead(request.resource.data)
          && (
            // Quien crea el grupo entra con él, como su primera persona.
            (!exists(groupDoc(g)) && getAfter(groupDoc(g)).data.owner == me()
              && getAfter(personDoc(g, request.resource.data.p)).data.n == 1)
            // Los demás, con una invitación viva de ESTE grupo, de alguien
            // que sigue dentro, y sin veto.
            || (get(inviteDoc(request.resource.data.inv)).data.g == g
              && get(inviteDoc(request.resource.data.inv)).data.exp > request.time
              && exists(memberDoc(g, get(inviteDoc(request.resource.data.inv)).data.by))
              && !exists(/databases/$(db)/documents/groups/$(g)/banned/$(me()))
              && (
                // Invitación de aparato: entro como esa persona y la gasto.
                ('p' in get(inviteDoc(request.resource.data.inv)).data
                  && get(inviteDoc(request.resource.data.inv)).data.p == request.resource.data.p
                  && !existsAfter(inviteDoc(request.resource.data.inv))
                  && getAfter(personDoc(g, request.resource.data.p)).data.n
                      == get(personDoc(g, request.resource.data.p)).data.n + 1
                  && countMoves(g, 1, 0))
                // Invitación general (vale la de quien lleva el grupo AHORA;
                // la de quien lo llevó antes, no): persona nueva…
                || (!('p' in get(inviteDoc(request.resource.data.inv)).data)
                  && get(inviteDoc(request.resource.data.inv)).data.by == get(groupDoc(g)).data.owner
                  && !exists(personDoc(g, request.resource.data.p))
                  && getAfter(personDoc(g, request.resource.data.p)).data.n == 1
                  && countMoves(g, 1, 1))
                // …o una que vuelve a su sitio (lo prueba en su documento).
                || (!('p' in get(inviteDoc(request.resource.data.inv)).data)
                  && get(inviteDoc(request.resource.data.inv)).data.by == get(groupDoc(g)).data.owner
                  && exists(personDoc(g, request.resource.data.p))
                  && getAfter(personDoc(g, request.resource.data.p)).data.i
                      == get(personDoc(g, request.resource.data.p)).data.i + 1
                  && countMoves(g, 1, 0))
              ))
          );
        allow update: if signedIn() && d == me()
          && validHead(request.resource.data)
          && request.resource.data.inv == resource.data.inv
          && request.resource.data.p == resource.data.p
          && notTooSoon();

        // Avances, lista y claves: solo mientras soy miembro.
        allow create: if signedIn() && isMyPart(d) && isMember(g)
          && validPart(request.resource.data);
        allow update: if signedIn() && isMyPart(d) && isMember(g)
          && validPart(request.resource.data)
          && notTooSoon();

        allow delete: if signedIn() && (
          // Mis partes: al salir (mi cabecera se va en esta misma escritura)
          // o respetando el ritmo, para que borrar y volver a crear no sea
          // una forma de escribir sin espera.
          (isMyPart(d)
            && (!existsAfter(memberDoc(g, me())) || notTooSoon()))
          // El grupo ya se borró: cada cual retira lo que quede.
          || (!exists(groupDoc(g)) && (d == me() || exists(memberDoc(g, me()))))
          // Borro el grupo (solo quedo yo) y, con él, mi cabecera.
          || (d == me() && !existsAfter(groupDoc(g)))
          // Las partes de otro: quien creó el grupo, o quien retira un
          // aparato que ya no está.
          || (isPart(d) && !isMyPart(d)
            && (get(groupDoc(g)).data.owner == me()
              || (isMember(g) && !existsAfter(memberDoc(g, d.split('[.]')[0])))))
          // Una cabecera: salgo yo, quito otro aparato mío, o lo quita quien
          // creó el grupo; consta en los contadores, y es la única que sale
          // en esta escritura.
          || (!isPart(d)
            && getAfter(groupDoc(g)).data.out == d
            && (d == me()
              || get(groupDoc(g)).data.owner == me()
              || myPerson(g) == resource.data.p)
            && personShrinks(g, resource.data.p))
        );
      }

      // «Ver a la vez»: por dónde va cada aparato mientras ve algo. Aparte de
      // lo demás para que solo lo lea quien lo pide.
      match /watch/{u} {
        allow read: if isMember(g);
        allow create: if signedIn() && u == me() && isMember(g)
          && validWatch(request.resource.data);
        allow update: if signedIn() && u == me() && isMember(g)
          && validWatch(request.resource.data)
          && request.time >= resource.data.at + duration.value(5, 's');
        // El mío; el de un aparato que sale o ya no está; o lo que quede de
        // un grupo borrado.
        allow delete: if signedIn() && (
          (u == me()
            && (resource == null
              || !existsAfter(memberDoc(g, me()))
              || request.time >= resource.data.at + duration.value(5, 's')))
          || !exists(groupDoc(g))
          || (isMember(g) && !existsAfter(memberDoc(g, u)))
        );
      }

      // Quitados: no vuelven a entrar con esa identidad.
      match /banned/{u} {
        // Cada cual puede saber si está vetado: así se le dice por qué no
        // entra.
        allow get: if signedIn() && u == me();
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

## 8. La página del enlace de invitación (opcional)

Sirve para que «Compartir invitación» mande un enlace `https` además del código: quien lo abre en el móvil
ve el código en grande, los pasos para teclearlo en la tele, un botón para copiarlo y otro para abrir la app.
Sin esta página todo funciona igual, pegando o tecleando el código.

- La página es la carpeta `docs/invitar/` entera (`index.html`, `estilo.css`, `logica.js`, `app.js`,
  `textos.js`). No carga nada de fuera, no guarda nada y el código va detrás de `#`, que el navegador no
  envía a ningún servidor. Los detalles están en `docs/invitar/README.md`.
- Se publica como la de Drive, en GitHub Pages: copia esa carpeta al sitio
  (por ejemplo `https://TU-USUARIO.github.io/TU-SITIO/invitar/`).
- Mándanos esa dirección: entra al compilar como `GRUPOS_INVITE_URL`. Tampoco es un secreto. Sin ese valor la
  app comparte solo el código.
- Comprobación: abre la dirección seguida de `#K7QM-2XRD-9ABC` y debe verse ese código con el botón «Copiar».
- **No la publiques todavía**: se publica cuando el motor de grupos esté aprobado.

## 9. Limpieza (opcional, sin prisa)

- **Invitaciones caducadas.** **Firestore** › **Time-to-live (TTL)** › **Create policy**: *Collection group*
  `invites`, *Timestamp field* `exp`. Firestore borra cada invitación alrededor de un día después de caducar.
  No cambia nada en la app.
- **Grupos abandonados** (todos desinstalaron sin salir): no ocupan casi nada (caben más de 20 000 en el plan
  gratuito). Cada 3–6 meses se pueden limpiar con la sesión de administración: se borra un grupo cuando la
  cabecera de quien lo lleva (`groups/{g}/members/{owner}`, campo `at`) no existe o tiene más de 180 días;
  con él, sus subcolecciones y `owners/{owner}`. Lo hacemos nosotros si nos lo pides.
- **No** actives el borrado automático de cuentas anónimas: borraría identidades en uso.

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
