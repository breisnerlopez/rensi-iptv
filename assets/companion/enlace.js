// La conexión de la página con la TV: conseguir el pase (QR o código de 6
// cifras), abrir el canal de órdenes, notar las caídas y volver sola.
//
//   POST /api/v1/pair  {s | code, name}   → pase (cookie que la página no ve)
//   GET  /api/v1/me                       → {role, commands, tv?} · 401 · 404
//   GET  /api/v1/ws                       → {i, m, a} ⇄ {i, ok, e?, r?} · {ev, d}
//   POST /api/v1/leave                    → la TV olvida este navegador
//
// Un solo canal por pestaña. No toca el documento y recibe de fuera la red y
// el reloj: se prueba con Node (`test/companion_page/`). En el navegador queda
// en `window.RensiEnlace`.
// Contrato: docs/dev/servicio-de-control.md § «Puerta HTTP».
(function (raiz, fabrica) {
  var api = fabrica();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else raiz.RensiEnlace = api;
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  // Versión de estos archivos. La misma que `version.json`: si la TV sirve
  // otra, esta página abierta es de antes de actualizar y debe recargarse.
  var VERSION = 1;

  var FASE = {
    arranque: 'arranque',
    emparejando: 'emparejando',
    // Hace falta escanear o escribir el código. `motivo` dice por qué.
    codigo: 'codigo',
    conectando: 'conectando',
    lista: 'lista',
    // Se cayó hace poco y se está volviendo.
    reconectando: 'reconectando',
    // Lleva caída más de lo que se tarda en volver: se dice, y se sigue.
    perdida: 'perdida',
    // La TV tiene apagada la función.
    apagada: 'apagada',
    // La TV sirve otra versión de la página.
    anticuada: 'anticuada',
    // La TV reconoce el pase pero no abre el canal: ya atiende a demasiados.
    llena: 'llena',
    // El usuario se desconectó a propósito.
    fuera: 'fuera',
  };

  var MOTIVO = {
    nuevo: 'nuevo',         // nunca tuvo pase
    olvidado: 'olvidado',   // lo tuvo: la TV lo olvidó o caducó
    caducado: 'caducado',   // el código o el QR ya no valen
    mal: 'mal',             // código equivocado
    freno: 'freno',         // demasiados intentos
    sin_red: 'sin_red',     // no se llegó a la TV al emparejar
    fallo: 'fallo',
  };

  var ERROR = { inalcanzable: 'unreachable', tarde: 'timeout' };

  // Esperas entre reintentos (ms). El primero es inmediato.
  var ESPERAS = [0, 400, 800, 1500, 3000, 5000];

  /** Lee `#s=<secreto>` del QR. Solo letras, cifras, `-` y `_`. */
  function leerSecreto(hash) {
    var texto = String(hash || '').replace(/^#/, '');
    if (!texto || texto.length > 200) return null;
    var partes = texto.split('&');
    for (var i = 0; i < partes.length; i++) {
      var par = /^s=([A-Za-z0-9_-]{16,64})$/.exec(partes[i]);
      if (par) return par[1];
    }
    return null;
  }

  /** Deja solo las cifras del código (se puede escribir con espacios). */
  function limpiarCodigo(texto) {
    return String(texto || '').replace(/[^0-9]/g, '').slice(0, 6);
  }

  /**
   * `entorno`:
   * - `fetch`, `WebSocket`: los del navegador.
   * - `lugar`: `{protocol, host}` (de `location`).
   * - `poner(fn, ms)` / `quitar(id)`: temporizadores. `ahora()`: ms.
   * - `recuerdo`: `{leer(), guardar(), borrar()}`: una marca de «este
   *   navegador ya tuvo pase» (no es el pase: ese no lo ve la página).
   * - `version`: la de la página (por defecto la de este archivo).
   */
  function crear(entorno) {
    var e = entorno;
    var version = e.version == null ? VERSION : e.version;
    var poner = e.poner, quitar = e.quitar;
    var ahora = e.ahora || function () { return Date.now(); };

    var estado = { fase: FASE.arranque, motivo: null, papel: null, ordenes: null, tv: '' };
    var oyentes = [], oyentesDeAvisos = [];
    var ws = null, abierto = false;
    var siguiente = 1;
    var pendientes = Object.create(null); // i → {hecho, reloj}; sin prototipo: el `i` lo dice la TV
    var rechazos = 0;          // canales seguidos que la TV no abrió teniendo pase
    var abiertoDesde = null;   // cuándo abrió el canal que hay
    var dormido = false;       // pestaña oculta: no se reintenta
    var tardes = 0;            // órdenes seguidas sin respuesta
    var intento = 0;
    var caidaDesde = null;
    var relojDeVuelta = null;
    var credenciales = null;   // lo último con lo que se intentó emparejar
    var turno = 0;             // invalida lo que estuviera en marcha

    function foto() {
      return {
        fase: estado.fase, motivo: estado.motivo, papel: estado.papel,
        ordenes: estado.ordenes, tv: estado.tv,
      };
    }

    function pasar(fase, motivo) {
      var m = motivo || null;
      if (estado.fase === fase && estado.motivo === m) return;
      estado.fase = fase;
      estado.motivo = m;
      var f = foto();
      oyentes.slice().forEach(function (o) { o(f); });
    }

    function apuntar(r) {
      if (!r || typeof r !== 'object') return;
      if (typeof r.role === 'string') estado.papel = r.role;
      if (Array.isArray(r.commands)) {
        estado.ordenes = r.commands.filter(function (x) { return typeof x === 'string'; });
      }
      if (typeof r.tv === 'string') estado.tv = r.tv.slice(0, 40);
    }

    /** Petición que nunca lanza: `{estado, json}`; estado 0 = no se llegó. */
    function pedir(ruta, opciones, tope) {
      return new Promise(function (hecho) {
        var acabado = false;
        var reloj = poner(function () { fin({ estado: 0, json: null }); }, tope || 4000);
        function fin(r) {
          if (acabado) return;
          acabado = true;
          quitar(reloj);
          hecho(r);
        }
        var o = opciones || {};
        o.credentials = 'same-origin';
        o.cache = 'no-store';
        var p;
        try {
          p = e.fetch(ruta, o);
        } catch (err) {
          return fin({ estado: 0, json: null });
        }
        Promise.resolve(p).then(function (res) {
          return Promise.resolve(res.json ? res.json() : null).catch(function () { return null; })
            .then(function (json) { fin({ estado: res.status, json: json }); });
        }).catch(function () { fin({ estado: 0, json: null }); });
      });
    }

    /** Qué hay al otro lado: 'pase', 'sin_pase', 'apagada', 'anticuada' o 'sin_red'. */
    function sondear() {
      return Promise.all([pedir('/api/v1/me'), pedir('/version.json')]).then(function (r) {
        var me = r[0], v = r[1];
        if (v.estado === 200 && v.json && typeof v.json.v === 'number' && v.json.v !== version) {
          return 'anticuada';
        }
        if (me.estado === 200 && me.json && me.json.ok) {
          apuntar(me.json.r);
          return 'pase';
        }
        if (me.estado === 401) return 'sin_pase';
        // Apagada, la TV contesta 404 a todo: tampoco sirve la página.
        if (me.estado === 404 && v.estado === 404) return 'apagada';
        return 'sin_red';
      });
    }

    function soltarSocket() {
      var viejo = ws;
      ws = null;
      abierto = false;
      if (viejo) {
        viejo.onopen = viejo.onmessage = viejo.onclose = viejo.onerror = null;
        try { viejo.close(); } catch (err) { /* ya estaba cerrado */ }
      }
      var ids = Object.keys(pendientes);
      var lista = pendientes;
      pendientes = Object.create(null);
      tardes = 0;
      for (var i = 0; i < ids.length; i++) {
        quitar(lista[ids[i]].reloj);
        lista[ids[i]].hecho({ ok: false, e: ERROR.inalcanzable, r: {} });
      }
    }

    function sinPase() {
      var tuvo = e.recuerdo.leer();
      e.recuerdo.borrar();
      estado.papel = null;
      estado.ordenes = null;
      pasar(FASE.codigo, tuvo ? MOTIVO.olvidado : MOTIVO.nuevo);
    }

    function programar() {
      if (relojDeVuelta != null || dormido) return;
      if (caidaDesde == null) caidaDesde = ahora();
      var espera = ESPERAS[Math.min(intento, ESPERAS.length - 1)];
      intento++;
      var miTurno = turno;
      relojDeVuelta = poner(function () {
        relojDeVuelta = null;
        if (miTurno === turno) conectar();
      }, espera);
    }

    function marcarCaida() {
      if (caidaDesde == null) caidaDesde = ahora();
      // Pasados 5 s sin volver se dice claro; antes, «Reconectando…».
      pasar(ahora() - caidaDesde >= 5000 ? FASE.perdida : FASE.reconectando);
    }

    function caer() {
      // La espera creciente solo vuelve a cero tras un canal que aguantó: uno
      // que abre y se cae enseguida, una y otra vez, no debe martillear a la TV.
      if (abiertoDesde != null && ahora() - abiertoDesde >= 5000) intento = 0;
      abiertoDesde = null;
      soltarSocket();
      if (estado.fase === FASE.fuera || estado.fase === FASE.codigo ||
          estado.fase === FASE.anticuada) return;
      if (estado.fase !== FASE.apagada && estado.fase !== FASE.llena) marcarCaida();
      programar();
    }

    function conectar() {
      var miTurno = ++turno;
      if (estado.fase === FASE.arranque || estado.fase === FASE.emparejando) pasar(FASE.conectando);
      return sondear().then(function (que) {
        if (miTurno !== turno) return;
        if (que === 'anticuada') { soltarSocket(); return pasar(FASE.anticuada); }
        if (que === 'sin_pase') { soltarSocket(); return sinPase(); }
        if (que === 'apagada') {
          soltarSocket();
          pasar(FASE.apagada);
          // Se sigue mirando, despacio: si la encienden, vuelve sola.
          intento = ESPERAS.length - 1;
          return programar();
        }
        if (que === 'sin_red') {
          marcarCaida();
          return programar();
        }
        abrir(miTurno);
      });
    }

    function abrir(miTurno) {
      soltarSocket();
      var url = (e.lugar.protocol === 'https:' ? 'wss://' : 'ws://') + e.lugar.host + '/api/v1/ws';
      var s;
      try {
        s = new e.WebSocket(url);
      } catch (err) {
        marcarCaida();
        return programar();
      }
      ws = s;
      var tope = poner(function () { if (ws === s && !abierto) cerrado(true); }, 4000);
      function cerrado(porTiempo) {
        quitar(tope);
        if (ws !== s || miTurno !== turno) return;
        // Con pase reconocido (`/me` dijo 200) y el canal rechazado dos veces
        // seguidas, no es que la TV no esté: es que no le caben más.
        // (Que no abra a tiempo no es un rechazo: es la red, y se trata como caída.)
        if (!abierto && porTiempo !== true && ++rechazos >= 2) {
          soltarSocket();
          pasar(FASE.llena);
          intento = ESPERAS.length - 1;
          return programar();
        }
        caer();
      }
      s.onopen = function () {
        if (ws !== s) return;
        quitar(tope);
        abierto = true;
        rechazos = 0;
        abiertoDesde = ahora();
        caidaDesde = null;
        tardes = 0;
        e.recuerdo.guardar();
        pasar(FASE.lista);
      };
      s.onmessage = function (m) {
        if (ws !== s) return;
        var j;
        try { j = JSON.parse(m.data); } catch (err) { return; }
        if (!j || typeof j !== 'object') return;
        if (typeof j.ev === 'string') {
          var d = j.d && typeof j.d === 'object' ? j.d : {};
          oyentesDeAvisos.slice().forEach(function (o) { o(j.ev, d); });
          return;
        }
        if (typeof j.i !== 'number') return;
        var p = pendientes[j.i];
        if (!p) return;
        delete pendientes[j.i];
        quitar(p.reloj);
        tardes = 0;
        p.hecho({
          ok: j.ok === true,
          e: typeof j.e === 'string' ? j.e : (j.ok === true ? null : 'failed'),
          r: j.r && typeof j.r === 'object' ? j.r : {},
        });
      };
      s.onclose = cerrado;
      s.onerror = function () { /* después llega `close` */ };
    }

    /**
     * Pide una orden. Nunca lanza ni se queda colgada: `{ok, e, r}`; sin
     * conexión `e` es `unreachable`, y sin respuesta en `tope` ms, `timeout`.
     * `paciente`: una orden que espera a una persona (el OK en la TV) o a la
     * lista del proveedor; que tarde no significa que la TV se haya ido.
     * Con `'latido'`, al revés: si no contesta, la TV no está.
     */
    function llamar(orden, argumentos, tope, paciente) {
      return new Promise(function (hecho) {
        if (!ws || !abierto || estado.fase !== FASE.lista) {
          return hecho({ ok: false, e: ERROR.inalcanzable, r: {} });
        }
        var i = siguiente++;
        var s = ws;
        var reloj = poner(function () {
          if (!pendientes[i]) return;
          delete pendientes[i];
          hecho({ ok: false, e: ERROR.tarde, r: {} });
          // Dos seguidas sin respuesta: la TV no está, aunque el socket no lo
          // sepa todavía (dormida, otra wifi).
          // El latido (la pregunta periódica, que siempre se contesta al
          // momento) basta con que falle una vez.
          if (paciente === 'latido') { if (ws === s) caer(); return; }
          if (!paciente && ws === s && ++tardes >= 2) caer();
        }, tope || 2000);
        pendientes[i] = { hecho: hecho, reloj: reloj };
        try {
          s.send(JSON.stringify({ i: i, m: orden, a: argumentos || {} }));
        } catch (err) {
          delete pendientes[i];
          quitar(reloj);
          hecho({ ok: false, e: ERROR.inalcanzable, r: {} });
          if (ws === s) caer();
        }
      });
    }

    function emparejar(cred) {
      credenciales = cred;
      var miTurno = ++turno;
      if (relojDeVuelta != null) { quitar(relojDeVuelta); relojDeVuelta = null; }
      soltarSocket();
      pasar(FASE.emparejando);
      var cuerpo = { name: String(cred.nombre || '').slice(0, 24) };
      if (cred.secreto) cuerpo.s = cred.secreto; else cuerpo.code = cred.codigo;
      return pedir('/api/v1/pair', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(cuerpo),
      }, 6000).then(function (r) {
        if (miTurno !== turno) return;
        if (r.estado === 200 && r.json && r.json.ok) {
          credenciales = null;
          apuntar(r.json.r);
          e.recuerdo.guardar();
          intento = 0;
          caidaDesde = null;
          pasar(FASE.conectando);
          return abrir(miTurno);
        }
        if (r.estado === 404) { credenciales = null; return pasar(FASE.apagada); }
        if (r.estado === 0) return pasar(FASE.codigo, MOTIVO.sin_red);
        credenciales = null;
        if (r.estado === 429) return pasar(FASE.codigo, MOTIVO.freno);
        var codigo = r.json && r.json.e;
        if (cred.secreto) {
          // Un QR viejo en un navegador que ya tiene pase: se entra con el pase.
          return sondear().then(function (que) {
            if (miTurno !== turno) return;
            if (que === 'pase') { pasar(FASE.conectando); return abrir(miTurno); }
            if (que === 'anticuada') return pasar(FASE.anticuada);
            e.recuerdo.borrar();
            pasar(FASE.codigo, MOTIVO.caducado);
          });
        }
        pasar(FASE.codigo, codigo === 'code' ? MOTIVO.mal
          : codigo === 'expired' ? MOTIVO.caducado : MOTIVO.fallo);
      });
    }

    function despertar() {
      var f = estado.fase;
      dormido = false;
      if (f === FASE.reconectando || f === FASE.perdida || f === FASE.apagada ||
          f === FASE.llena || f === FASE.arranque) {
        if (relojDeVuelta != null) { quitar(relojDeVuelta); relojDeVuelta = null; }
        rechazos = 0;
        intento = Math.max(intento, 1);
        return conectar();
      }
      return Promise.resolve();
    }

    return {
      get estado() { return foto(); },
      alCambiar: function (o) { oyentes.push(o); },
      alAviso: function (o) { oyentesDeAvisos.push(o); },

      /** Arranca: con el secreto del QR empareja; sin él, entra con el pase. */
      empezar: function (secreto, nombre) {
        if (secreto) return emparejar({ secreto: secreto, nombre: nombre });
        return conectar();
      },
      conCodigo: function (codigo, nombre) {
        return emparejar({ codigo: limpiarCodigo(codigo), nombre: nombre });
      },
      /** Repite el último emparejado que no llegó a la TV. */
      repetir: function () {
        if (credenciales) return emparejar(credenciales);
        return despertar();
      },
      get puedeRepetir() { return credenciales != null; },
      llamar: llamar,
      /** ¿Tiene este pase la orden? Si la TV no dijo cuáles, se supone que sí. */
      puede: function (orden) {
        return !estado.ordenes || estado.ordenes.indexOf(orden) >= 0;
      },
      /** Reintenta ya (volvió la pantalla, volvió la red, pulsó Reintentar). */
      despertar: despertar,
      /** Pestaña oculta: se deja de reintentar hasta `despertar`/`comprobar`. */
      dormir: function () {
        dormido = true;
        if (relojDeVuelta != null) { quitar(relojDeVuelta); relojDeVuelta = null; }
      },
      /**
       * Comprueba que la TV sigue ahí (al volver de tener el teléfono
       * bloqueado): si no contesta en 1 s se da por caída y se reconecta.
       */
      comprobar: function () {
        dormido = false;
        if (estado.fase !== FASE.lista) return despertar();
        var s = ws;
        return llamar('player.state', {}, 1000, true).then(function (r) {
          if ((r.e === ERROR.tarde || r.e === ERROR.inalcanzable) && s && ws === s) caer();
        });
      },
      /** La TV olvida este navegador. */
      salir: function () {
        turno++;
        if (relojDeVuelta != null) { quitar(relojDeVuelta); relojDeVuelta = null; }
        soltarSocket();
        credenciales = null;
        e.recuerdo.borrar();
        estado.papel = null;
        estado.ordenes = null;
        pasar(FASE.fuera);
        return pedir('/api/v1/leave', { method: 'POST' }).then(function () {});
      },
    };
  }

  return {
    VERSION: VERSION, FASE: FASE, MOTIVO: MOTIVO, ERROR: ERROR,
    leerSecreto: leerSecreto, limpiarCodigo: limpiarCodigo, crear: crear,
  };
});
