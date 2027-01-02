// La página del móvil que maneja la TV: escribir en el campo que tiene el foco,
// buscar y «Ver en la TV», manejar lo que se ve, cruceta de respaldo.
//
// Solo nombra órdenes del registro de la TV (docs/dev/servicio-de-control.md);
// la TV resuelve. Ningún texto vive aquí: salen de `/i18n/<idioma>.json`.
// No guarda en el navegador más que el idioma elegido y una marca de «ya tuve
// pase» (el pase mismo es una cookie que la página no puede leer).
(function () {
  'use strict';

  var Textos = window.RensiTextos;
  var Enlace = window.RensiEnlace;
  var FASE = Enlace.FASE, MOTIVO = Enlace.MOTIVO;
  var doc = document;

  // Tiempos (ms). Los mismos que la app del móvil.
  var SONDEO = 1500;          // preguntar qué se ve y qué campo hay
  var LATIDO = 2500;          // lo mismo cuando la TV ya avisa de los cambios
  var RAPIDA = 2000;          // una orden normal
  var LENTA = 8000;           // abrir un título, buscar
  var PASAR = 30000;          // pasar a la otra TV (ella tarda hasta unos 20 s)
  var PREGUNTA = 65000;       // espera al OK en la TV (ella corta a los 60 s)
  var PAUSA_AL_ESCRIBIR = 250;
  var RETENER = 1200;         // tras pulsar, lo que diga la TV puede ser de antes
  var CARATULAS = 'https://image.tmdb.org/';
  var VELOCIDADES = [50, 75, 100, 125, 150, 200];
  var MAX_TEXTO = 4096;       // lo que la TV acepta en un campo; más no cabe en una trama
  var MAX_LISTA = 200;        // filas que se pintan de una respuesta, diga lo que diga la TV
  var REPETIR_TECLA = 280;    // flecha mantenida: unas 3,5 por segundo (el tope es 300/min)

  var T = null;               // textos cargados
  var enlace = null;
  var fase = FASE.arranque, motivo = null;
  var tapa = null;            // 'locked' | 'off': la TV contesta eso a todo
  var panel = null;
  var estuvoLista = false;    // ya se llegó a conectar en esta visita
  var primeraVez = true;      // aún no se eligió pestaña según lo que hay en la TV
  var suscrito = false;
  var relojSondeo = null, sondeando = false;

  var campo = null;           // el campo de la TV: {label, kind, secret, max, submit}
  var campoSabido = false;
  var pendiente = null;       // texto por enviar
  var pendienteDe = '';       // para qué campo era ese texto
  var ultimoCortado = null;   // texto con el que se cortó la conexión al mandarlo
  var enviando = false;
  var escribiendoHasta = 0;

  var video = null;           // lo que se ve en la TV
  var videoSabido = false;
  var videoEn = 0;            // cuándo se supo `video.pos`
  var retenidoHasta = 0;
  var arrastrando = false;
  var huellaDeAviso = '';
  var pasando = false;        // hay un «pasar a la otra TV» en marcha
  var esperaPin = null;       // {nombre, hasta}: la otra TV pide su PIN; el final llega por aviso
  var pasarApagado = false;   // la TV dijo que «enviar entre aparatos» está apagado

  var busqueda = { turno: 0, q: '', reloj: null, grupos: [] };
  var biblioteca = { seguir: null, despues: null, fallo: null, cargada: false };
  var pila = [];              // hojas abiertas una sobre otra (volver con «atrás»)

  function $(id) { return doc.getElementById(id); }

  function crear(etiqueta, atributos, hijos) {
    var n = doc.createElement(etiqueta);
    var a = atributos || {};
    Object.keys(a).forEach(function (k) {
      if (a[k] == null || a[k] === false) return;
      if (k === 'texto') n.textContent = a[k];
      else if (k === 'clase') n.className = a[k];
      else if (k === 'pulsar') n.addEventListener('click', a[k]);
      else n.setAttribute(k, a[k] === true ? '' : a[k]);
    });
    (hijos || []).forEach(function (h) { if (h) n.appendChild(h); });
    return n;
  }

  /** Una lista que viene de la TV: solo objetos, con tope, con textos acotados. */
  function limpios(lista) {
    if (!Array.isArray(lista)) return [];
    var fuera = [];
    for (var i = 0; i < lista.length && fuera.length < MAX_LISTA; i++) {
      var x = lista[i];
      if (!x || typeof x !== 'object' || Array.isArray(x)) continue;
      ['title', 'st', 'lang', 'id'].forEach(function (k) {
        if (x[k] != null && typeof x[k] !== 'string') delete x[k];
        else if (typeof x[k] === 'string' && x[k].length > 300) x[k] = x[k].slice(0, 300);
      });
      fuera.push(x);
    }
    return fuera;
  }

  function vaciar(n) { while (n.firstChild) n.removeChild(n.firstChild); }
  // Por el atributo: la propiedad `hidden` no existe en un <svg>.
  function ver(n, si) {
    if (si) n.removeAttribute('hidden');
    else n.setAttribute('hidden', '');
  }
  function t(clave, valores) { return T ? T.t(clave, valores) : ''; }
  function ahora() { return Date.now(); }

  function guardado(clave) {
    try { return window.localStorage.getItem(clave); } catch (e) { return null; }
  }
  function guardar(clave, valor) {
    try {
      if (valor == null) window.localStorage.removeItem(clave);
      else window.localStorage.setItem(clave, valor);
    } catch (e) { /* navegación privada: se vive sin ello */ }
  }

  // ── Notas (lo que se dice al pulsar) ──────────────────────────────────────

  var relojNota = null;

  /** Dónde se lee una nota: en la hoja abierta (lo de debajo queda inerte). */
  function sitio(clase, id) {
    var abierta = abierto($('hoja')) ? $('hoja') : (abierto($('video')) ? $('video') : null);
    return abierta ? abierta.querySelector('.' + clase) : $(id);
  }

  function limpiarNotas() {
    ['nota', 'alerta'].forEach(function (id) { $(id).textContent = ''; });
    ['hoja', 'video'].forEach(function (id) {
      $(id).querySelector('.hoja-nota').textContent = '';
      $(id).querySelector('.hoja-alerta').textContent = '';
    });
  }

  function decir(texto, esError) {
    if (relojNota != null) clearTimeout(relojNota);
    limpiarNotas();
    if (!texto) return;
    var donde = esError ? sitio('hoja-alerta', 'alerta') : sitio('hoja-nota', 'nota');
    donde.textContent = texto;
    relojNota = setTimeout(limpiarNotas, esError ? 6000 : 3500);
  }

  /** La frase de un código de error de la TV. */
  function fraseDe(codigo, donde) {
    var claves = {
      unreachable: 'err_unreachable', timeout: 'err_unreachable',
      parental: 'err_parental_detail', locked: 'err_locked',
      not_found: 'err_not_found', other_source: 'err_other_source',
      no_source: 'no_source', busy: 'err_busy',
      in_player: donde === 'tecla' ? 'err_back_in_player' : 'err_in_player',
      nothing: 'err_nothing', live: 'err_live', last: 'err_last',
      no_field: 'err_no_field', rate: 'err_rate', off: 'err_off',
      unknown: 'err_outdated', unsupported: 'err_outdated',
      forbidden: 'err_forbidden', secret: 'secret_app_only',
    };
    return t(claves[codigo] || 'err_failed');
  }

  function fallo(r, donde) { decir(fraseDe(r.e, donde), true); }

  /** Al abrir un título, `rate` es otro tope (el de abrir), con su frase. */
  function falloAlAbrir(r) {
    decir(r.e === 'rate' ? t('err_rate_open') : r.e === 'parental' ? t('err_parental_detail') : fraseDe(r.e), true);
  }

  // ── Órdenes ───────────────────────────────────────────────────────────────

  function pedir(orden, argumentos, tope, paciente) {
    return enlace.llamar(orden, argumentos, tope || RAPIDA, paciente);
  }

  /** «Ver en la TV»: único sitio que sabe con qué orden. */
  function verEnLaTv(ref, pos) {
    var a = { ref: ref };
    if (pos > 0) a.pos = Math.floor(pos);
    return pedir('item.watch', a, LENTA, true);
  }

  /** «Detener»: cierra lo que se ve en la TV. */
  function detenerEnLaTv() { return pedir('player.stop', {}, LENTA, true); }

  // ── Pantalla de estado (todo lo que no es «conectado») ────────────────────

  function aviso(o) {
    ver($('app'), false);
    cerrarHojas();
    var m = $('aviso');
    var cambia = m.hasAttribute('hidden') || $('aviso-titulo').textContent !== (o.titulo || '');
    ver(m, true);
    ver($('aviso-rueda'), !!o.rueda);
    ver($('aviso-icono'), !o.rueda);
    $('aviso-titulo').textContent = o.titulo || '';
    $('aviso-texto').textContent = o.texto || '';
    $('aviso-ayuda').textContent = o.ayuda || '';
    ver($('codigo-form'), !!o.codigo);
    $('codigo-error').textContent = o.errorDeCodigo || '';
    $('codigo').setAttribute('aria-invalid', o.errorDeCodigo ? 'true' : 'false');
    var b = $('aviso-boton');
    ver(b, !!o.boton);
    b.textContent = o.boton || '';
    b.onclick = o.alPulsar || null;
    // Que el lector de pantalla lea el estado nuevo.
    if (cambia && !o.rueda) $('aviso-titulo').focus();
  }

  function sinWifi() { return window.navigator && window.navigator.onLine === false; }

  function pintarFase() {
    if (!T) return;
    doc.body.setAttribute('data-fase', fase);
    // «Reconectando…» sobre la app solo si ya se estuvo dentro; al abrir con la
    // TV sin contestar no se enseña una app vacía.
    var conectado = fase === FASE.lista || (fase === FASE.reconectando && estuvoLista);
    if (conectado && !tapa) {
      ver($('aviso'), false);
      ver($('app'), true);
      pintarConexion();
      return;
    }
    if (conectado && tapa === 'locked') {
      return aviso({ titulo: t('locked_title'), texto: t('err_locked') });
    }
    if (fase === FASE.apagada || (conectado && tapa === 'off')) {
      return aviso({
        titulo: t('off_title'), texto: t('off_body'),
        boton: t('retry'), alPulsar: reintentar,
      });
    }
    if (fase === FASE.arranque || fase === FASE.emparejando || fase === FASE.conectando ||
        fase === FASE.reconectando) {
      return aviso({ rueda: true, titulo: t('connecting') });
    }
    if (fase === FASE.perdida) {
      return aviso({
        titulo: sinWifi() ? t('no_wifi_title') : t('no_tv_title'),
        texto: sinWifi() ? t('no_wifi') : t('no_tv'),
        boton: t('retry'), alPulsar: reintentar,
      });
    }
    if (fase === FASE.llena) {
      return aviso({
        titulo: t('full_title'), texto: t('full_body'),
        boton: t('retry'), alPulsar: reintentar,
      });
    }
    if (fase === FASE.anticuada) {
      return aviso({
        titulo: t('stale_title'), texto: t('stale_body'),
        boton: t('reload'), alPulsar: function () { window.location.reload(); },
      });
    }
    if (fase === FASE.fuera) {
      return aviso({ titulo: t('left_title'), texto: t('left_body'), codigo: true, ayuda: t('code_help') });
    }
    // Hace falta escanear o escribir el código.
    if (motivo === MOTIVO.sin_red) {
      return aviso({
        titulo: sinWifi() ? t('no_wifi_title') : t('no_tv_title'),
        texto: sinWifi() ? t('no_wifi') : t('no_tv'),
        boton: t('retry'), alPulsar: function () { enlace.repetir(); },
      });
    }
    var titulos = {}, cuerpos = {};
    titulos[MOTIVO.olvidado] = 'forgotten_title'; cuerpos[MOTIVO.olvidado] = 'forgotten_body';
    titulos[MOTIVO.caducado] = 'expired_title'; cuerpos[MOTIVO.caducado] = 'expired_body';
    aviso({
      titulo: t(titulos[motivo] || 'pair_title'),
      texto: t(cuerpos[motivo] || 'pair_body'),
      codigo: true,
      ayuda: t('code_help'),
      errorDeCodigo: motivo === MOTIVO.mal ? t('code_wrong')
        : motivo === MOTIVO.freno ? t('code_rate')
        : motivo === MOTIVO.fallo ? t('err_failed') : '',
    });
  }

  function reintentar() {
    tapa = null;
    if (fase === FASE.lista) { pintarFase(); return sondear(); }
    aviso({ rueda: true, titulo: t('connecting') });
    enlace.despertar().then(function () {
      // Si sigue sin estar, que se vuelva a decir; si ya está entrando, lo
      // pinta el cambio de fase.
      if (fase !== FASE.conectando && fase !== FASE.lista) pintarFase();
    });
  }

  function pintarConexion() {
    var e = enlace.estado;
    var bien = fase === FASE.lista;
    $('conexion').className = 'conexion' + (bien ? '' : ' mal');
    $('conexion-texto').textContent = bien
      ? (e.tv ? t('connected_to', { device: e.tv }) : t('connected'))
      : t('reconnecting');
    ver($('visita'), e.papel === 'guest');
    // Lo que este pase no tiene no se enseña: nada de botones que no hacen nada.
    ver($('tab-mando'), enlace.puede('nav.key'));
    if (panel === 'mando' && !enlace.puede('nav.key')) mostrar('buscar');
  }

  // ── Pestañas ──────────────────────────────────────────────────────────────

  function mostrar(cual) {
    panel = cual;
    ['escribir', 'buscar', 'mando'].forEach(function (p) {
      ver($('panel-' + p), p === cual);
      var boton = $('tab-' + p);
      if (p === cual) boton.setAttribute('aria-current', 'page');
      else boton.removeAttribute('aria-current');
    });
    if (cual === 'escribir') ver($('tab-escribir-marca'), false);
    if (cual === 'buscar' && !biblioteca.cargada) cargarBiblioteca();
  }

  // ── Sondeo y avisos de la TV ──────────────────────────────────────────────

  function suscribir() {
    if (suscrito || doc.hidden || !enlace.puede('events.subscribe') || enlace.estado.papel === 'guest') return;
    pedir('events.subscribe', { topics: ['player', 'text', 'notice'] }).then(function (r) {
      suscrito = r.ok && !doc.hidden;
      ritmo();
    });
  }

  function alConectar() {
    suscrito = false;
    suscribir();
    ritmo();
    if (pendiente != null) {
      // Lo escrito sin conexión solo se manda si la TV sigue en ese campo.
      var guardado_ = pendiente, de = pendienteDe;
      pendiente = null;
      pedir('text.state').then(function (c) {
        if (c.ok && c.r.field && !c.r.secret && huellaDeCampo({ kind: c.r.kind || 'text', label: typeof c.r.label === 'string' ? c.r.label : '' }) === de) {
          if (pendiente == null) { pendiente = guardado_; pendienteDe = de; }
          enviarTexto();
        } else {
          $('escribir-espera').textContent = '';
          if (c.ok) tomarCampo(c.r);
        }
        sondear();
      });
    } else {
      sondear();
    }
    if (panel === 'buscar') {
      biblioteca.cargada = false;
      if (!busqueda.q) cargarBiblioteca();
    }
  }

  function ritmo() {
    if (relojSondeo != null) clearInterval(relojSondeo);
    relojSondeo = null;
    if (fase !== FASE.lista || doc.hidden) return;
    // Con avisos de la TV basta con comprobar de vez en cuando que sigue ahí.
    // No más espaciado: una TV que se va tiene que notarse antes de 5 s.
    relojSondeo = setInterval(sondear, suscrito ? LATIDO : SONDEO);
  }

  function escribiendo() {
    return pendiente != null || enviando || ahora() < escribiendoHasta;
  }

  function sondear() {
    if (fase !== FASE.lista || sondeando || doc.hidden) return;
    sondeando = true;
    pedir('player.state', {}, RAPIDA, 'latido').then(function (r) {
      tomarTapa(r);
      if (r.ok) tomarVideo(r.r);
      else if (r.e === 'nothing') tomarVideo(null);
      // Mientras se escribe manda el móvil: no se pisa con lo que diga la TV.
      if (escribiendo() || fase !== FASE.lista) return null;
      return pedir('text.state').then(function (c) {
        if (c.ok && !escribiendo()) tomarCampo(c.r);
      });
    }).then(function () {
      sondeando = false;
      if (primeraVez && fase === FASE.lista && videoSabido) {
        primeraVez = false;
        // Se abre por donde hace falta: teclado si la TV espera texto.
        mostrar(campo ? 'escribir' : 'buscar');
      }
    });
  }

  /** La TV contesta `locked` u `off` a todo: se dice a pantalla completa. */
  function tomarTapa(r) {
    var nueva = r.e === 'locked' ? 'locked' : r.e === 'off' ? 'off' : null;
    if (!nueva && (r.e === 'unreachable' || r.e === 'timeout')) return;
    if (nueva !== tapa) {
      tapa = nueva;
      if (tapa) { videoSabido = true; }
      pintarFase();
    }
  }

  function alAviso(tema, d) {
    if (tema === 'player') {
      if (Object.keys(d).length === 0 || d.code === 'nothing') {
        tomarVideo(null);
      } else if (video && ahora() >= retenidoHasta) {
        if (typeof d.playing === 'boolean' && !d.buffering) video.code = d.playing ? 'playing' : 'paused';
        if (typeof d.pos === 'number') { video.pos = d.pos; videoEn = ahora(); }
        pintarVideo();
      }
      // El aviso trae lo esencial; lo demás (siguiente, guardado) se pregunta
      // solo si cambió algo más que la posición (llega uno por segundo).
      var huella = String(d.code) + '|' + JSON.stringify(d.ref || null);
      if (huella !== huellaDeAviso) { huellaDeAviso = huella; sondear(); }
    } else if (tema === 'text') {
      if (!escribiendo()) tomarCampo(d);
    } else if (tema === 'notice' && d.kind === 'handoff' && esperaPin) {
      // Cómo acabó el «pide el PIN» de la otra TV.
      var nombre = typeof d.name === 'string' && d.name ? d.name.slice(0, 40) : esperaPin.nombre;
      if (d.code === 'moved') {
        yaPaso(nombre);
        sondear();
      } else if (d.code === 'parental_timeout') {
        esperaPin = null;
        var e = $('hoja-pasar-estado');
        if (e) e.textContent = '';
        decir(t('move_pin_timeout', { device: nombre }), true);
      }
    }
  }

  // ── Escribir ──────────────────────────────────────────────────────────────

  function tomarCampo(d) {
    var nuevo = d && d.field ? {
      label: typeof d.label === 'string' ? d.label : '',
      kind: d.kind || 'text',
      secret: d.secret === true,
      max: typeof d.max === 'number' ? d.max : 0,
      submit: d.submit === true,
      value: typeof d.value === 'string' ? d.value : '',
    } : null;
    var habia = !!campo;
    campo = nuevo;
    campoSabido = true;
    pintarEscribir(true);
    if (nuevo && !habia && panel !== 'escribir' && !primeraVez) {
      // Aparece un campo en la TV mientras se está en otra pestaña: se avisa
      // sin mover a nadie de donde está.
      ver($('tab-escribir-marca'), true);
      decir(t('write_field_ready'));
    }
    if (!nuevo) ver($('tab-escribir-marca'), false);
  }

  function pintarEscribir(deLaTv) {
    var hay = !!campo, clave = hay && campo.secret;
    ver($('escribir-vacio'), campoSabido && !hay);
    ver($('escribir-campo'), hay && !clave);
    ver($('escribir-clave'), clave);
    if (!clave) olvidarClave();
    if (!hay) return;
    var rotulo = campo.label ? t('write_field', { field: campo.label }) : t('write_field_plain');
    if (clave) {
      $('clave-rotulo').textContent = rotulo;
      var puede = enlace.puede('text.offer') && enlace.estado.ordenes != null;
      ver($('clave-form'), puede);
      ver($('clave-solo-app'), !puede);
      return;
    }
    $('escribir-rotulo').textContent = rotulo;
    var entrada = $('texto');
    var modos = { number: 'numeric', url: 'url', search: 'search', text: 'text' };
    entrada.setAttribute('inputmode', modos[campo.kind] || 'text');
    entrada.setAttribute('enterkeyhint', campo.kind === 'search' ? 'search' : (campo.submit ? 'done' : 'enter'));
    entrada.setAttribute('autocapitalize', campo.kind === 'text' ? 'sentences' : 'none');
    entrada.setAttribute('maxlength', String(campo.max > 0 && campo.max < MAX_TEXTO ? campo.max : MAX_TEXTO));
    if (deLaTv && !escribiendo() && entrada.value !== campo.value) entrada.value = campo.value;
    ver($('texto-borrar'), entrada.value !== '');
    ver($('texto-aceptar'), campo.submit);
    // Una dirección de lista suele llevar usuario y clave: se avisa.
    ver($('escribir-aviso'), campo.kind === 'url');
  }

  function huellaDeCampo(c) { return c ? c.kind + '|' + c.label : ''; }

  function alEscribir() {
    var entrada = $('texto');
    var tope = campo && campo.max > 0 && campo.max < MAX_TEXTO ? campo.max : MAX_TEXTO;
    if (entrada.value.length > tope) entrada.value = entrada.value.slice(0, tope);
    pendiente = entrada.value.replace(/[\u0000-\u001f\u007f]/g, ' ');
    pendienteDe = huellaDeCampo(campo);
    escribiendoHasta = ahora() + 2000;
    ver($('texto-borrar'), entrada.value !== '');
    enviarTexto();
  }

  /** Manda SIEMPRE el texto entero, de una en una: la última gana. */
  function enviarTexto() {
    if (enviando || pendiente == null) return Promise.resolve();
    if (fase !== FASE.lista) {
      $('escribir-espera').textContent = t('write_waiting');
      return Promise.resolve();
    }
    var valor = pendiente;
    pendiente = null;
    enviando = true;
    return pedir('text.set', { value: valor }).then(function (r) {
      enviando = false;
      escribiendoHasta = ahora() + 2000;
      var espera = PAUSA_AL_ESCRIBIR;
      if (r.ok) {
        ultimoCortado = null;
        $('escribir-espera').textContent = '';
        // La TV devuelve lo que quedó (puede recortar): si nadie tecleó más,
        // el móvil enseña eso mismo.
        if (pendiente == null && typeof r.r.value === 'string' && r.r.value !== $('texto').value) {
          $('texto').value = r.r.value;
        }
      } else if (r.e === 'unreachable' && valor === ultimoCortado) {
        // Dos veces seguidas se cortó la conexión justo con este texto: no se
        // insiste con él (la TV no lo admite).
        ultimoCortado = null;
        pendiente = null;
        fallo({ e: 'failed' });
      } else if (r.e === 'unreachable' || r.e === 'timeout' || r.e === 'rate') {
        // No llegó: se guarda para mandarlo en cuanto se pueda.
        if (r.e === 'unreachable') ultimoCortado = valor;
        if (pendiente == null) pendiente = valor;
        if (r.e !== 'rate') $('escribir-espera').textContent = t('write_waiting');
        espera = 1000;
      } else if (r.e === 'no_field') {
        pendiente = null;
        tomarCampo(null);
        fallo(r);
      } else {
        pendiente = null;
        fallo(r);
        sondear();
      }
      return new Promise(function (hecho) { setTimeout(hecho, espera); }).then(enviarTexto);
    });
  }

  function aceptarTexto() {
    // Primero lo que falte por llegar, luego el «Intro».
    var esperar = enviando || pendiente != null
      ? new Promise(function (hecho) { setTimeout(hecho, 400); }).then(enviarTexto)
      : Promise.resolve();
    esperar.then(function () { return pedir('text.submit'); }).then(function (r) {
      if (!r.ok) return fallo(r);
      decir(t('write_submitted'));
      sondear();
    });
  }

  /** La clave no se queda escrita en la página ni a la vista. */
  function olvidarClave() {
    $('clave').value = '';
    $('clave').setAttribute('type', 'password');
    $('clave-ver').checked = false;
    $('clave-estado').textContent = '';
    $('clave-enviar').disabled = false;
  }

  function enviarClave(ev) {
    ev.preventDefault();
    var entrada = $('clave'), boton = $('clave-enviar'), estado = $('clave-estado');
    var valor = entrada.value;
    if (!valor) { entrada.focus(); return; }
    if (valor.length > MAX_TEXTO) valor = valor.slice(0, MAX_TEXTO);
    boton.disabled = true;
    estado.textContent = t('secret_confirm');
    pedir('text.offer', { value: valor }, PREGUNTA, true).then(function (r) {
      // Aceptada, rechazada o sin respuesta: la clave se borra de la página.
      olvidarClave();
      if (r.ok) {
        decir(t('secret_done'));
        return;
      }
      var claves = { rejected: 'secret_rejected', timeout: 'secret_timeout', busy: 'secret_busy', bad: 'secret_empty' };
      decir(claves[r.e] ? t(claves[r.e]) : fraseDe(r.e), true);
    });
  }

  // ── Títulos: filas, hojas y acciones ──────────────────────────────────────

  function claseDe(item) {
    return { vod: 'kind_movie', show: 'kind_show', live: 'kind_channel', episode: 'kind_episode' }[item.kind] || '';
  }

  function codigoDeEpisodio(item) {
    var r = item.ref || {};
    return r.s != null && r.e != null ? t('episode_code', { season: r.s, episode: r.e }) : '';
  }

  function subtitulo(item) {
    var partes = [t(claseDe(item))];
    if (item.st) partes.push(item.st);
    var c = codigoDeEpisodio(item);
    if (c) partes.push(c);
    return partes.filter(Boolean).join(' · ');
  }

  function caratula(item) {
    var caja = crear('span', { clase: 'cartel', 'aria-hidden': 'true' });
    var letra = crear('span', { clase: 'cartel-letra', texto: String(item.title || item.st || '').trim().charAt(0).toUpperCase() });
    caja.appendChild(letra);
    var url = typeof item.img === 'string' ? item.img : '';
    // Solo del catálogo público; cualquier otra dirección no se pide nunca.
    if (url.indexOf(CARATULAS) === 0 && url.length <= 300 && !/[?#\s"'<>\\]/.test(url)) {
      var img = crear('img', {
        src: url.replace(/\/t\/p\/[a-z0-9]+\//, '/t/p/w154/'),
        alt: '', loading: 'lazy', decoding: 'async', referrerpolicy: 'no-referrer',
      });
      img.addEventListener('error', function () { if (img.parentNode) img.parentNode.removeChild(img); });
      caja.appendChild(img);
    }
    return caja;
  }

  function fila(item, alPulsar) {
    var titulo = item.title || item.st || t(claseDe(item));
    var textos = crear('span', { clase: 'fila-textos' }, [
      crear('span', { clase: 'fila-titulo', texto: titulo }),
      crear('span', { clase: 'fila-sub', texto: subtitulo(item) }),
    ]);
    if (item.dur > 0 && item.pos > 0) {
      var visto = Math.max(1, Math.min(100, Math.round(item.pos * 100 / item.dur)));
      var barra = crear('span', { clase: 'avance', 'aria-hidden': 'true' }, [crear('span', { clase: 'avance-hecho a' + Math.round(visto / 5) * 5 })]);
      textos.appendChild(barra);
      textos.appendChild(crear('span', { clase: 'solo-lector', texto: t('progress', { percent: visto }) }));
    }
    return crear('li', {}, [
      crear('button', { type: 'button', clase: 'fila', pulsar: alPulsar, 'aria-haspopup': 'dialog' }, [caratula(item), textos]),
    ]);
  }

  function lista(items, alPulsar) {
    return crear('ul', { clase: 'lista' }, items.map(function (it) {
      return fila(it, function () { alPulsar(it); });
    }));
  }

  // Hojas: un diálogo con pila, para volver de un episodio a su lista.

  // Por el atributo y no por la propiedad: en un navegador sin `<dialog>` la
  // hoja se abre igual (sin fondo modal) y tiene que poder cerrarse.
  function abierto(d) { return d.hasAttribute('open'); }

  function abrirDialogo(d) {
    if (abierto(d)) return;
    if (typeof d.showModal === 'function') d.showModal();
    else d.setAttribute('open', '');
  }

  function cerrarDialogo(d) {
    if (!abierto(d)) return;
    if (typeof d.close === 'function') d.close();
    else d.removeAttribute('open');
  }

  function pintarHoja() {
    var h = pila[pila.length - 1];
    if (!h) return cerrarDialogo($('hoja'));
    $('hoja-titulo').textContent = h.titulo;
    ver($('hoja-atras'), pila.length > 1);
    var cuerpo = $('hoja-cuerpo');
    vaciar(cuerpo);
    h.pintar(cuerpo);
    abrirDialogo($('hoja'));
    $('hoja-titulo').focus();
  }

  function abrirHoja(titulo, pintar, encima) {
    if (!encima) pila = [];
    pila.push({ titulo: titulo, pintar: pintar });
    limpiarNotas();
    pintarHoja();
  }

  function atrasEnHoja() {
    pila.pop();
    limpiarNotas();
    pintarHoja();
  }

  function cerrarHojas() {
    pila = [];
    cerrarDialogo($('hoja'));
    cerrarDialogo($('video'));
  }

  function botones(cuerpo) {
    return cuerpo.querySelectorAll('button');
  }

  function ocupar(cuerpo, si) {
    var b = botones(cuerpo);
    for (var i = 0; i < b.length; i++) b[i].disabled = si;
  }

  /** La hoja de un título: ver, ficha, ver después, episodios. */
  function abrirTitulo(item, encima) {
    abrirHoja(item.title || item.st || t(claseDe(item)), function (cuerpo) {
      var marca = crear('p', { clase: 'tenue', texto: subtitulo(item) });
      cuerpo.appendChild(marca);
      var esSerie = item.kind === 'show';
      var clave = esSerie ? { show: item.show } : { ref: item.ref };

      function ver_(pos) {
        ocupar(cuerpo, true);
        decir(t('opening'));
        verEnLaTv(item.ref, pos).then(function (r) {
          ocupar(cuerpo, false);
          if (!r.ok) return falloAlAbrir(r);
          retenidoHasta = 0;
          // Solo si esta hoja sigue a la vista (pudo abrirse otra entretanto).
          if (marca.parentNode) cerrarHojas();
          decir(t('opened'));
          sondear();
        });
      }

      if (esSerie) {
        cuerpo.appendChild(crear('button', {
          type: 'button', clase: 'boton primario', texto: t('episodes'),
          pulsar: function () { abrirEpisodios(item); },
        }));
      } else if (item.pos > 0 && item.kind !== 'live') {
        cuerpo.appendChild(crear('button', {
          type: 'button', clase: 'boton primario',
          texto: t('resume_at', { time: Textos.reloj(item.pos) }),
          pulsar: function () { ver_(item.pos); },
        }));
        cuerpo.appendChild(crear('button', {
          type: 'button', clase: 'boton', texto: t('restart'),
          pulsar: function () { ver_(0); },
        }));
      } else {
        cuerpo.appendChild(crear('button', {
          type: 'button', clase: 'boton primario', texto: t('watch'),
          pulsar: function () { ver_(0); },
        }));
      }

      if (enlace.puede('item.detail') && enlace.estado.papel !== 'guest') {
        cuerpo.appendChild(crear('button', {
          type: 'button', clase: 'boton', texto: t('detail'),
          pulsar: function () {
            ocupar(cuerpo, true);
            pedir('item.detail', clave, LENTA, true).then(function (r) {
              ocupar(cuerpo, false);
              if (!r.ok) return fallo(r);
              decir(t('detail_opened'));
            });
          },
        }));
      }

      if (enlace.puede('library.save') && enlace.estado.papel !== 'guest' &&
          (item.kind === 'vod' || esSerie)) {
        var guardar_ = crear('button', { type: 'button', clase: 'boton' });
        var pintarGuardar = function () {
          guardar_.textContent = item.saved ? t('unsave') : t('save');
          guardar_.setAttribute('aria-pressed', item.saved ? 'true' : 'false');
        };
        pintarGuardar();
        guardar_.addEventListener('click', function () {
          guardar_.disabled = true;
          pedir('library.save', Object.assign({ on: !item.saved }, clave)).then(function (r) {
            guardar_.disabled = false;
            if (!r.ok) return fallo(r);
            item.saved = r.r.saved === true;
            pintarGuardar();
            decir(item.saved ? t('saved') : t('unsaved'));
            biblioteca.cargada = false;
            if (!busqueda.q) cargarBiblioteca();
          });
        });
        cuerpo.appendChild(guardar_);
        if (item.saved == null) {
          pedir('library.saved', clave).then(function (r) {
            if (r.ok) { item.saved = r.r.saved === true; pintarGuardar(); }
          });
        }
      }
    }, encima);
  }

  function abrirEpisodios(serie) {
    abrirHoja(serie.title || t('episodes'), function (cuerpo) {
      var estado = crear('p', { clase: 'tenue', role: 'status', texto: t('episodes_loading') });
      cuerpo.appendChild(estado);
      pedir('search.episodes', { show: serie.show }, LENTA, true).then(function (r) {
        if (!estado.parentNode) return; // esa hoja ya no está a la vista
        estado.textContent = '';
        if (!r.ok) return fallo(r);
        var items = limpios(r.r.items).filter(function (it) { return it.ref && typeof it.ref === 'object'; });
        if (items.length === 0) { estado.textContent = t('episodes_none'); return; }
        var temporadas = [], porNumero = {};
        items.forEach(function (it) {
          var s = it.ref && it.ref.s != null ? it.ref.s : 0;
          if (!porNumero[s]) { porNumero[s] = []; temporadas.push(s); }
          if (!it.st) it.st = serie.title || '';
          porNumero[s].push(it);
        });
        temporadas.forEach(function (s) {
          if (temporadas.length > 1 || s > 0) {
            cuerpo.appendChild(crear('h3', { texto: t('season_n', { n: s }) }));
          }
          cuerpo.appendChild(crear('ul', { clase: 'lista' }, porNumero[s].map(function (it) {
            var n = it.ref && it.ref.e != null ? it.ref.e : null;
            var titulo = it.title || (n != null ? t('episode_n', { n: n }) : t('kind_episode'));
            var visible = Object.assign({}, it, { title: titulo });
            return fila(visible, function () { abrirTitulo(visible, true); });
          })));
        });
      });
    }, true);
  }

  // ── Buscar, «Seguir viendo» y «Ver después» ───────────────────────────────

  var GRUPOS = [['vod', 'movies'], ['show', 'shows'], ['live', 'channels']];

  function alTeclearBusqueda() {
    var q = $('q').value.trim();
    ver($('q-borrar'), $('q').value !== '');
    if (busqueda.reloj != null) clearTimeout(busqueda.reloj);
    if (q === busqueda.q) return;
    if (q.length < 2) {
      busqueda.q = '';
      busqueda.turno++;
      pintarBusquedaVacia();
      return;
    }
    busqueda.reloj = setTimeout(function () { buscar(q); }, 350);
  }

  function pintarBusquedaVacia() {
    vaciar($('resultados'));
    $('buscar-estado').textContent = '';
    ver($('buscar-fallo'), false);
    ver($('biblioteca'), true);
    if (!biblioteca.cargada) cargarBiblioteca();
  }

  function falloDeBusqueda(codigo, alReintentar) {
    var sinLista = codigo === 'no_source';
    $('buscar-fallo-titulo').textContent = sinLista ? t('no_source_title')
      : (codigo === 'unreachable' || codigo === 'timeout') ? t('err_unreachable') : t('load_failed_title');
    $('buscar-fallo-texto').textContent = sinLista ? t('no_source')
      : (codigo === 'unreachable' || codigo === 'timeout') ? t('no_tv') : fraseDe(codigo);
    ver($('buscar-reintentar'), !sinLista);
    $('buscar-reintentar').onclick = alReintentar;
    ver($('buscar-fallo'), true);
  }

  function buscar(q) {
    var turno = ++busqueda.turno;
    busqueda.q = q;
    ver($('biblioteca'), false);
    ver($('buscar-fallo'), false);
    $('buscar-estado').textContent = t('searching');
    Promise.all(GRUPOS.map(function (g) {
      return pedir('search.query', { q: q, type: g[0], limit: 12 }, LENTA, true);
    })).then(function (rs) {
      if (turno !== busqueda.turno) return;
      var caja = $('resultados');
      vaciar(caja);
      var total = 0, error = null;
      rs.forEach(function (r, i) {
        if (!r.ok) { error = error || r.e; return; }
        var items = limpios(r.r.items);
        if (items.length === 0) return;
        total += items.length;
        caja.appendChild(grupo(q, GRUPOS[i], items, r.r.more === true, turno));
      });
      if (total === 0 && error) {
        $('buscar-estado').textContent = '';
        return falloDeBusqueda(error, function () { buscar(q); });
      }
      if (total === 0) {
        $('buscar-estado').textContent = '';
        $('buscar-fallo-titulo').textContent = t('results_none_title');
        $('buscar-fallo-texto').textContent = t('results_none', { query: q });
        ver($('buscar-reintentar'), false);
        ver($('buscar-fallo'), true);
        return;
      }
      $('buscar-estado').textContent = t('results_count', { count: total });
    });
  }

  function grupo(q, g, items, mas, turno) {
    var ul = lista(items, function (it) { abrirTitulo(it); });
    var seccion = crear('section', { clase: 'grupo' }, [crear('h2', { texto: t(g[1]) }), ul]);
    var cuantos = items.length;
    function ponerMas() {
      var boton = crear('button', { type: 'button', clase: 'boton', texto: t('more') });
      boton.addEventListener('click', function () {
        boton.disabled = true;
        pedir('search.query', { q: q, type: g[0], offset: cuantos, limit: 20 }, LENTA, true).then(function (r) {
          if (turno !== busqueda.turno) return;
          if (!r.ok) { boton.disabled = false; return fallo(r); }
          var nuevos = limpios(r.r.items);
          cuantos += nuevos.length;
          var primero = null;
          nuevos.forEach(function (it) {
            var li = fila(it, function () { abrirTitulo(it); });
            if (!primero) primero = li;
            ul.appendChild(li);
          });
          seccion.removeChild(boton);
          // El foco sigue en lo recién traído, no se pierde con el botón.
          if (primero) primero.querySelector('button').focus();
          if (r.r.more === true && nuevos.length > 0) ponerMas();
        });
      });
      seccion.appendChild(boton);
    }
    if (mas) ponerMas();
    return seccion;
  }

  function cargarBiblioteca() {
    biblioteca.cargada = true;
    var caja = $('biblioteca');
    if (enlace.estado.papel === 'guest' || !enlace.puede('library.continue')) {
      vaciar(caja);
      caja.appendChild(crear('p', { clase: 'tenue centrado', texto: t('guest_hint') }));
      return;
    }
    if (fase !== FASE.lista) { biblioteca.cargada = false; return; }
    Promise.all([
      pedir('library.continue', { limit: 20 }, LENTA, true),
      pedir('library.later', { limit: 40 }, LENTA, true),
    ]).then(function (rs) {
      biblioteca.seguir = rs[0].ok ? limpios(rs[0].r.items) : null;
      biblioteca.despues = rs[1].ok ? limpios(rs[1].r.items) : null;
      biblioteca.fallo = !rs[0].ok ? rs[0].e : (!rs[1].ok ? rs[1].e : null);
      if (biblioteca.fallo === 'unreachable' || biblioteca.fallo === 'timeout') biblioteca.cargada = false;
      pintarBiblioteca();
    });
  }

  function pintarBiblioteca() {
    var caja = $('biblioteca');
    vaciar(caja);
    if (biblioteca.fallo === 'no_source') {
      caja.appendChild(crear('div', { clase: 'vacio' }, [
        crear('h2', { texto: t('no_source_title') }),
        crear('p', { texto: t('no_source') }),
      ]));
      return;
    }
    if (biblioteca.seguir == null && biblioteca.despues == null) {
      if (!biblioteca.fallo) return;
      caja.appendChild(crear('div', { clase: 'vacio' }, [
        crear('h2', { texto: t('load_failed_title') }),
        crear('p', { texto: fraseDe(biblioteca.fallo) }),
        crear('button', { type: 'button', clase: 'boton', texto: t('retry'), pulsar: cargarBiblioteca }),
      ]));
      return;
    }
    [['continue', biblioteca.seguir, 'continue_empty'], ['later', biblioteca.despues, 'later_empty']].forEach(function (s) {
      if (s[1] == null) return;
      var seccion = crear('section', { clase: 'grupo' }, [crear('h2', { texto: t(s[0]) })]);
      if (s[1].length === 0) seccion.appendChild(crear('p', { clase: 'tenue', texto: t(s[2]) }));
      else seccion.appendChild(lista(s[1], function (it) { abrirTitulo(it); }));
      caja.appendChild(seccion);
    });
  }

  // ── Lo que se ve en la TV ─────────────────────────────────────────────────

  function tomarVideo(d) {
    videoSabido = true;
    if (!d) {
      if (video) {
        video = null;
        var abierta = abierto($('video'));
        // La hoja de un vídeo que ya no está se cierra, y se dice por qué
        // (en la página: la hoja cerrada ya no se lee).
        // (Mientras se pasa a otra TV es lo esperado: lo dirá su respuesta.)
        if (esperaPin && ahora() < esperaPin.hasta) {
          // Pusieron el PIN allí y ya se ve: aquí se ha parado.
          yaPaso(esperaPin.nombre);
        } else if (abierta && !pasando) { cerrarHojas(); decir(t('err_nothing')); }
        pintarVideo();
      }
      return;
    }
    var antes = video;
    var nuevo = {
      code: d.code || 'playing', pos: Number(d.pos) || 0, dur: Number(d.dur) || 0,
      live: d.live === true, rate: Number(d.rate) || 1,
      title: d.title || '', st: d.st || '', s: d.s, e: d.e,
      next: d.next === true, ref: d.ref || null,
      saved: typeof d.saved === 'boolean' ? d.saved : null,
    };
    // Justo después de pulsar, lo que diga la TV puede ser de antes.
    if (antes && ahora() < retenidoHasta) {
      nuevo.code = antes.code;
      nuevo.pos = antes.pos;
      nuevo.rate = antes.rate;
      if (antes.saved != null) nuevo.saved = antes.saved;
    } else {
      videoEn = ahora();
    }
    video = nuevo;
    pintarVideo();
  }

  function posicionAhora() {
    if (!video) return 0;
    var pos = video.pos;
    if (video.code === 'playing' && !video.live) pos += (ahora() - videoEn) * video.rate;
    if (video.dur > 0) pos = Math.min(pos, video.dur);
    return Math.max(0, pos);
  }

  function tituloDeVideo() {
    if (!video) return '';
    return video.title || video.st || t('now_private');
  }

  function pintarVideo() {
    ver($('ahora'), !!video);
    if (!video) return;
    var pausado = video.code === 'paused';
    var rotulo = pausado ? t('play') : t('pause');
    var icono = pausado ? '#i-play' : '#i-pausa';
    $('ahora-titulo').textContent = tituloDeVideo();
    $('ahora-abrir').setAttribute('aria-label', t('now_open_item', { title: tituloDeVideo() }));
    $('ahora-pausa').setAttribute('aria-label', rotulo);
    $('ahora-pausa-icono').setAttribute('href', icono);
    $('v-pausa').setAttribute('aria-label', rotulo);
    $('v-pausa-icono').setAttribute('href', icono);
    $('video-titulo').textContent = tituloDeVideo();
    var sub = [];
    if (video.title && video.st) sub.push(video.st);
    if (video.s != null && video.e != null) sub.push(t('episode_code', { season: video.s, episode: video.e }));
    $('video-sub').textContent = sub.join(' · ');
    $('video-estado').textContent = video.code === 'buffering' ? t('buffering') : (video.live ? t('live') : '');
    var miembro = enlace.estado.papel !== 'guest';
    var conBarra = !video.live && video.dur > 0;
    ver($('video-tiempo'), conBarra);
    ver($('v-menos'), !video.live);
    ver($('v-mas'), !video.live);
    ver($('v-siguiente'), video.next);
    ver($('v-audio'), miembro && enlace.puede('player.tracks'));
    ver($('v-subs'), miembro && enlace.puede('player.tracks'));
    ver($('v-velocidad'), miembro && !video.live && enlace.puede('player.speed'));
    // Solo si la TV dijo que sabe hacerlo: sin las dos órdenes no hay botón.
    ver($('v-pasar'), miembro && !pasarApagado && enlace.puede('handoff.targets') && enlace.puede('handoff.send'));
    ver($('v-detener'), miembro && enlace.puede('player.stop'));
    var guardable = miembro && !!video.ref && video.saved != null && enlace.puede('library.save');
    ver($('v-guardar'), guardable);
    if (guardable) {
      $('v-guardar').textContent = video.saved ? t('unsave') : t('save');
      $('v-guardar').setAttribute('aria-pressed', video.saved ? 'true' : 'false');
    }
    pintarTiempo();
  }

  /** `conVoz`: también lo que oye el lector (no en cada tic: lo repetiría). */
  function pintarTiempo(conVoz) {
    if (!video || video.live || !(video.dur > 0)) return;
    var barra = $('barra');
    barra.max = String(video.dur);
    var pos = arrastrando ? Number(barra.value) : posicionAhora();
    if (!arrastrando) barra.value = String(Math.floor(pos));
    $('video-pos').textContent = Textos.reloj(pos);
    $('video-dur').textContent = Textos.reloj(video.dur);
    if (!conVoz && barra.hasAttribute('aria-valuetext')) return;
    barra.setAttribute('aria-valuetext', t('position_value', {
      position: Textos.reloj(pos), total: Textos.reloj(video.dur),
    }));
  }

  function retener() { retenidoHasta = ahora() + RETENER; }

  function alternar() {
    if (!video) return;
    var reproducir = video.code === 'paused';
    // Se pinta ya: el dedo no espera a la TV. Si falla, se deshace y se dice.
    video.pos = posicionAhora();
    videoEn = ahora();
    video.code = reproducir ? 'playing' : 'paused';
    retener();
    pintarVideo();
    pedir('player.toggle', { play: reproducir }).then(function (r) {
      if (r.ok) return;
      retenidoHasta = 0;
      if (video) { video.code = reproducir ? 'paused' : 'playing'; pintarVideo(); }
      fallo(r);
      sondear();
    });
  }

  function saltar(argumentos) {
    if (!video) return;
    var destino = argumentos.pos != null ? argumentos.pos : posicionAhora() + argumentos.by;
    if (video.dur > 0) destino = Math.min(destino, video.dur);
    video.pos = Math.max(0, destino);
    videoEn = ahora();
    retener();
    pintarTiempo(true);
    pedir('player.seek', argumentos).then(function (r) {
      if (r.ok) {
        if (video && typeof r.r.pos === 'number') { video.pos = r.r.pos; videoEn = ahora(); }
        return;
      }
      retenidoHasta = 0;
      fallo(r);
      sondear();
    });
  }

  function siguiente() {
    $('v-siguiente').disabled = true;
    pedir('player.next', {}, LENTA, true).then(function (r) {
      $('v-siguiente').disabled = false;
      if (!r.ok) return fallo(r);
      retenidoHasta = 0;
      sondear();
    });
  }

  function opcion(texto, elegida, alPulsar) {
    return crear('li', {}, [crear('button', {
      type: 'button', clase: 'opcion', 'aria-pressed': elegida ? 'true' : 'false',
      texto: texto, pulsar: alPulsar,
    })]);
  }

  /** Lista de una sola elección dentro de una hoja. */
  function elegir(cuerpo, nombre, opciones, alElegir) {
    var ul = crear('ul', { clase: 'lista', 'aria-label': nombre });
    opciones.forEach(function (o) {
      ul.appendChild(opcion(o.texto, o.elegida, function () {
        var todos = ul.querySelectorAll('button');
        ocupar(ul, true);
        alElegir(o).then(function (r) {
          ocupar(ul, false);
          if (!r.ok) return fallo(r);
          for (var k = 0; k < todos.length; k++) todos[k].setAttribute('aria-pressed', 'false');
          todos[opciones.indexOf(o)].setAttribute('aria-pressed', 'true');
          decir(t('selected_item', { name: o.texto }));
        });
      }));
    });
    cuerpo.appendChild(ul);
  }

  function abrirPistas(cual) {
    var esAudio = cual === 'audio';
    abrirHoja(t(esAudio ? 'audio' : 'subtitles'), function (cuerpo) {
      var estado = crear('p', { clase: 'tenue', role: 'status', texto: t('tracks_loading') });
      cuerpo.appendChild(estado);
      pedir('player.tracks').then(function (r) {
        if (!estado.parentNode) return; // esa hoja ya no está a la vista
        estado.textContent = '';
        if (!r.ok) return fallo(r);
        var pistas = limpios(esAudio ? r.r.audio : r.r.subs).filter(function (p) { return typeof p.id === 'string'; });
        if (esAudio && pistas.length < 2) {
          estado.textContent = t('audio_none');
          if (pistas.length === 0) return;
        }
        if (!esAudio && pistas.length === 0) { estado.textContent = t('subs_none'); return; }
        var opciones = pistas.map(function (p, i) {
          return { id: p.id, texto: Textos.nombreDePista(p, i + 1, T), elegida: p.sel === true };
        });
        if (!esAudio) {
          opciones.unshift({
            id: '', texto: t('subs_off'),
            elegida: !pistas.some(function (p) { return p.sel === true; }),
          });
        }
        elegir(cuerpo, t(esAudio ? 'audio' : 'subtitles'), opciones, function (o) {
          return pedir(esAudio ? 'player.audio' : 'player.subtitle', { id: o.id });
        });
      });
    }, false);
  }

  function nombreDeVelocidad(x) {
    if (x === 100) return t('speed_normal');
    var n = x / 100;
    var numero;
    try { numero = new Intl.NumberFormat(T.idioma, { maximumFractionDigits: 2, numberingSystem: 'latn' }).format(n); } catch (e) { numero = String(n); }
    return t('speed_x', { n: numero });
  }

  function abrirVelocidad() {
    abrirHoja(t('speed'), function (cuerpo) {
      var actual = video ? Math.round(video.rate * 100) : 100;
      elegir(cuerpo, t('speed'), VELOCIDADES.map(function (x) {
        return { x: x, texto: nombreDeVelocidad(x), elegida: x === actual };
      }), function (o) {
        return pedir('player.speed', { x: o.x }).then(function (r) {
          if (r.ok && video) { video.pos = posicionAhora(); videoEn = ahora(); video.rate = o.x / 100; retener(); }
          return r;
        });
      });
    }, false);
  }

  function confirmarDetener() {
    abrirHoja(t('stop_title'), function (cuerpo) {
      cuerpo.appendChild(crear('p', { texto: t('stop_body') }));
      cuerpo.appendChild(crear('button', {
        type: 'button', clase: 'boton peligro', texto: t('stop'),
        pulsar: function () {
          ocupar(cuerpo, true);
          detenerEnLaTv().then(function (r) {
            ocupar(cuerpo, false);
            if (!r.ok && r.e !== 'nothing') return fallo(r);
            cerrarHojas();
            tomarVideo(null);
            decir(t('stopped'));
            sondear();
          });
        },
      }));
      cuerpo.appendChild(crear('button', { type: 'button', clase: 'boton', texto: t('cancel'), pulsar: cerrarHojas }));
    }, false);
  }

  function yaPaso(nombre) {
    esperaPin = null;
    cerrarHojas();
    video = null;
    retenidoHasta = 0;
    pintarVideo();
    decir(t('moved', { device: nombre }));
  }

  /** «Pasar a la otra TV»: lo hace la TV (ella ve a las otras); aquí se elige. */
  function abrirPasar() {
    abrirHoja(t('move_title'), function (cuerpo) {
      var estado = crear('p', { id: 'hoja-pasar-estado', clase: 'tenue', role: 'status', texto: t('tracks_loading') });
      cuerpo.appendChild(estado);
      pedir('handoff.targets', {}, LENTA, true).then(function (r) {
        if (!estado.parentNode) return;
        estado.textContent = '';
        if (r.e === 'off') {
          pasarApagado = true;
          pintarVideo();
          estado.textContent = t('move_off');
          return;
        }
        var destinos = r.ok ? limpios(r.r.items).filter(function (d) {
          return typeof d.id === 'string' && d.id && typeof d.name === 'string' && d.name;
        }) : [];
        if (r.e === 'none' || (r.ok && destinos.length === 0)) { estado.textContent = t('move_none'); return; }
        if (!r.ok) return fallo(r);
        destinos.forEach(function (d) {
          var nombre = d.name.slice(0, 40);
          cuerpo.appendChild(crear('button', {
            type: 'button', clase: 'boton primario', texto: t('move_to', { device: nombre }),
            pulsar: function () {
              ocupar(cuerpo, true);
              estado.textContent = t('moving', { device: nombre });
              pasando = true;
              pedir('handoff.send', { id: d.id }, PASAR, true).then(function (s) {
                pasando = false;
                ocupar(cuerpo, false);
                estado.textContent = '';
                if (s.ok) {
                  yaPaso(nombre);
                  return sondear();
                }
                if (s.e === 'parental') {
                  // Se sigue allí, con su mando: la TV espera 90 s y avisa del final.
                  esperaPin = { nombre: nombre, hasta: ahora() + 95000 };
                  suscribir();
                  if (estado.parentNode) estado.textContent = t('move_parental', { device: nombre });
                  else decir(t('move_parental', { device: nombre }));
                  return;
                }
                if (!estado.parentNode) return;
                var propias = {
                  no_source: 'move_no_source', unreachable: 'move_unreachable',
                  timeout: 'move_unreachable', failed: 'move_failed', cannot_move: 'move_cannot', off: 'move_off',
                };
                decir(propias[s.e] ? t(propias[s.e], { device: nombre }) : fraseDe(s.e), true);
                if (s.e === 'off') { pasarApagado = true; pintarVideo(); }
              });
            },
          }));
        });
      });
    }, false);
  }

  function guardarVideo() {
    if (!video || !video.ref) return;
    var poner = !video.saved;
    $('v-guardar').disabled = true;
    pedir('library.save', { ref: video.ref, on: poner }).then(function (r) {
      $('v-guardar').disabled = false;
      if (!r.ok) return fallo(r);
      if (video) { video.saved = r.r.saved === true; retener(); pintarVideo(); }
      decir(r.r.saved === true ? t('saved') : t('unsaved'));
      biblioteca.cargada = false;
    });
  }

  // ── Cruceta ───────────────────────────────────────────────────────────────

  var repeticion = null;

  function tecla(cual) {
    if (window.navigator && typeof window.navigator.vibrate === 'function') {
      try { window.navigator.vibrate(8); } catch (e) { /* sin vibración */ }
    }
    return pedir('nav.key', { key: cual }).then(function (r) {
      if (!r.ok) { soltarTecla(); fallo(r, 'tecla'); }
      else if (cual === 'ok' || cual === 'back') sondear();
    });
  }

  function soltarTecla() {
    if (repeticion != null) { clearTimeout(repeticion); clearInterval(repeticion); }
    repeticion = null;
  }

  function prepararCruceta() {
    var teclas = doc.querySelectorAll('[data-tecla]');
    var repetibles = { up: 1, down: 1, left: 1, right: 1 };
    var porPuntero = false;
    Array.prototype.forEach.call(teclas, function (b) {
      var cual = b.getAttribute('data-tecla');
      // Mantener pulsada una flecha la repite (recorrer una lista larga).
      b.addEventListener('pointerdown', function () {
        if (!repetibles[cual]) return;
        porPuntero = true;
        soltarTecla();
        tecla(cual);
        repeticion = setTimeout(function () {
          repeticion = setInterval(function () { tecla(cual); }, REPETIR_TECLA);
        }, 450);
      });
      ['pointerup', 'pointerleave', 'pointercancel'].forEach(function (e) {
        b.addEventListener(e, function () {
          soltarTecla();
          // Si el clic de este toque no llega (el dedo se fue fuera), que el
          // siguiente clic, venga de donde venga, cuente.
          setTimeout(function () { porPuntero = false; }, 400);
        });
      });
      b.addEventListener('click', function () {
        // El toque ya mandó la tecla al bajar el dedo; el teclado y el lector
        // de pantalla llegan solo por aquí.
        if (porPuntero && repetibles[cual]) { porPuntero = false; return; }
        tecla(cual);
      });
    });
  }

  // ── Menú, idioma, salir ───────────────────────────────────────────────────

  function selectorDeIdioma(select) {
    vaciar(select);
    Textos.IDIOMAS.forEach(function (i) {
      var o = crear('option', { value: i[0], texto: i[1], lang: i[0] });
      if (T && i[0] === T.idioma) o.selected = true;
      select.appendChild(o);
    });
    select.value = T ? T.idioma : select.value;
    select.onchange = function () { cambiarIdioma(select.value); };
  }

  function abrirMenu() {
    abrirHoja(t('menu_title'), function (cuerpo) {
      var e = enlace.estado;
      cuerpo.appendChild(crear('p', { texto: e.tv ? t('connected_to', { device: e.tv }) : t('connected') }));
      if (e.papel === 'guest') cuerpo.appendChild(crear('p', { clase: 'tenue', texto: t('guest_info') }));
      cuerpo.appendChild(crear('p', { clase: 'tenue', texto: t('plain_warning') }));
      cuerpo.appendChild(crear('p', { clase: 'tenue', texto: t('more_in_app') }));
      var select = crear('select', { id: 'idioma-menu', clase: 'idioma' });
      cuerpo.appendChild(crear('p', { clase: 'idioma-fila' }, [
        crear('label', { for: 'idioma-menu', texto: t('language') }), select,
      ]));
      selectorDeIdioma(select);
      cuerpo.appendChild(crear('button', {
        type: 'button', clase: 'boton peligro', texto: t('leave'),
        pulsar: function () {
          abrirHoja(t('leave_title'), function (c) {
            c.appendChild(crear('p', { texto: t('leave_body') }));
            c.appendChild(crear('button', {
              type: 'button', clase: 'boton peligro', texto: t('leave'),
              pulsar: function () { cerrarHojas(); enlace.salir(); },
            }));
            c.appendChild(crear('button', { type: 'button', clase: 'boton', texto: t('cancel'), pulsar: atrasEnHoja }));
          }, true);
        },
      }));
    }, false);
  }

  function ponerTextos(textos) {
    T = textos;
    doc.documentElement.setAttribute('lang', T.idioma);
    doc.documentElement.setAttribute('dir', T.sentido);
    Textos.aplicar(doc, T);
    selectorDeIdioma($('idioma-aviso'));
  }

  function pedirJson(ruta) {
    return window.fetch(ruta, { cache: 'no-store', credentials: 'same-origin' }).then(function (r) {
      return r.ok ? r.json() : null;
    });
  }

  function cambiarIdioma(idioma) {
    return Textos.cargar(idioma, pedirJson).then(function (textos) {
      if (!textos) return decir(fraseDe('unreachable'), true);
      guardar('rensi.idioma', idioma);
      var menu = pila.length > 0;
      ponerTextos(textos);
      // Lo que ya estaba pintado se vuelve a pintar en el idioma nuevo.
      pintarFase();
      pintarEscribir(false);
      pintarVideo();
      if (biblioteca.seguir || biblioteca.despues || biblioteca.fallo) pintarBiblioteca();
      if (busqueda.q) buscar(busqueda.q);
      if (menu) { cerrarHojas(); abrirMenu(); }
    });
  }

  // ── Arranque ──────────────────────────────────────────────────────────────

  function nombreDeEsteMovil() {
    var ua = String((window.navigator && window.navigator.userAgent) || '');
    if (/iPhone/.test(ua)) return t('name_iphone');
    if (/iPad/.test(ua)) return t('name_ipad');
    if (/Android/.test(ua)) return t('name_android');
    return t('name_browser');
  }

  function alCambiarFase(e) {
    var antes = fase;
    fase = e.fase;
    motivo = e.motivo;
    if (fase === FASE.lista && antes !== FASE.lista) {
      estuvoLista = true;
      pasarApagado = false;
      esperaPin = null;
      tapa = null;
      pintarFase();
      alConectar();
    } else {
      if (fase !== FASE.lista) ritmo();
      if (fase !== FASE.lista && fase !== FASE.reconectando) {
        // Sin pase o sin TV: lo que se sabía ya no vale.
        video = null; videoSabido = false; campo = null; campoSabido = false;
        primeraVez = true; biblioteca.cargada = false;
        pintarVideo();
        pintarEscribir(false);
      }
      if (fase !== FASE.lista) olvidarClave();
      if (fase === FASE.codigo || fase === FASE.fuera || fase === FASE.anticuada) {
        // Otro pase será otra visita: lo que quedó por mandar no le toca.
        pendiente = null;
        $('texto').value = '';
        $('escribir-espera').textContent = '';
      }
      pintarFase();
    }
  }

  function alVolver() {
    if (doc.hidden) {
      ritmo();
      soltarTecla();
      olvidarClave();
      // Oculta no escucha (la TV manda un aviso por segundo) ni reintenta.
      if (suscrito) { suscrito = false; pedir('events.unsubscribe', {}); }
      enlace.dormir();
      return;
    }
    // Volver de tener el teléfono bloqueado: se comprueba ya, sin esperar al
    // siguiente sondeo, y se reconecta si hace falta.
    enlace.comprobar().then(function () {
      if (fase !== FASE.lista) return;
      suscribir();
      ritmo();
      sondear();
    });
  }

  function cablear() {
    $('codigo-form').addEventListener('submit', function (ev) {
      ev.preventDefault();
      var codigo = Enlace.limpiarCodigo($('codigo').value);
      if (codigo.length !== 6) {
        $('codigo-error').textContent = t('code_short');
        $('codigo').setAttribute('aria-invalid', 'true');
        $('codigo').focus();
        return;
      }
      $('codigo').value = '';
      enlace.conCodigo(codigo, nombreDeEsteMovil());
    });

    Array.prototype.forEach.call(doc.querySelectorAll('.pestana'), function (b) {
      b.addEventListener('click', function () { primeraVez = false; mostrar(b.getAttribute('data-panel')); });
    });
    $('ir-buscar').addEventListener('click', function () { mostrar('buscar'); $('q').focus(); });
    $('abrir-menu').addEventListener('click', abrirMenu);

    $('texto').addEventListener('input', alEscribir);
    $('texto').addEventListener('keydown', function (ev) {
      if (ev.key === 'Enter' && campo && campo.submit) { ev.preventDefault(); aceptarTexto(); }
    });
    $('texto-borrar').addEventListener('click', function () {
      $('texto').value = '';
      alEscribir();
      $('texto').focus();
    });
    $('texto-aceptar').addEventListener('click', aceptarTexto);
    $('clave-form').addEventListener('submit', enviarClave);
    $('clave-ver').addEventListener('change', function () {
      $('clave').setAttribute('type', $('clave-ver').checked ? 'text' : 'password');
    });

    $('buscar-form').addEventListener('submit', function (ev) {
      ev.preventDefault();
      var q = $('q').value.trim();
      if (busqueda.reloj != null) clearTimeout(busqueda.reloj);
      if (q.length >= 2) buscar(q);
      $('q').blur();
    });
    $('q').addEventListener('input', alTeclearBusqueda);
    $('q-borrar').addEventListener('click', function () {
      $('q').value = '';
      alTeclearBusqueda();
      $('q').focus();
    });

    $('ahora-abrir').addEventListener('click', function () {
      if (!video) return;
      limpiarNotas();
      abrirDialogo($('video'));
      pintarTiempo(true);
      $('video-titulo').focus();
    });
    $('ahora-pausa').addEventListener('click', alternar);
    $('v-pausa').addEventListener('click', alternar);
    $('v-menos').addEventListener('click', function () { saltar({ by: -10000 }); });
    $('v-mas').addEventListener('click', function () { saltar({ by: 10000 }); });
    $('v-siguiente').addEventListener('click', siguiente);
    $('v-audio').addEventListener('click', function () { abrirPistas('audio'); });
    $('v-subs').addEventListener('click', function () { abrirPistas('subs'); });
    $('v-velocidad').addEventListener('click', abrirVelocidad);
    $('v-detener').addEventListener('click', confirmarDetener);
    $('v-guardar').addEventListener('click', guardarVideo);
    $('v-pasar').addEventListener('click', abrirPasar);
    $('video-cerrar').addEventListener('click', function () { cerrarDialogo($('video')); });
    $('barra').addEventListener('input', function () { arrastrando = true; pintarTiempo(true); });
    $('barra').addEventListener('focus', function () { pintarTiempo(true); });
    $('barra').addEventListener('change', function () {
      var pos = Number($('barra').value) || 0;
      arrastrando = false;
      saltar({ pos: pos });
    });

    $('hoja-cerrar').addEventListener('click', function () { pila = []; cerrarDialogo($('hoja')); });
    $('hoja-atras').addEventListener('click', atrasEnHoja);
    // El aviso de cierre llega después: si ya se abrió otra hoja, es suya.
    $('hoja').addEventListener('close', function () { if (!abierto($('hoja'))) pila = []; });
    // Tocar fuera de la hoja la cierra.
    ['hoja', 'video'].forEach(function (id) {
      $(id).addEventListener('click', function (ev) {
        if (ev.target !== $(id) || typeof $(id).getBoundingClientRect !== 'function') return;
        // Solo el fondo: el relleno y los huecos de la hoja también son «ella».
        var c = $(id).getBoundingClientRect();
        var dentro = ev.clientX >= c.left && ev.clientX <= c.right && ev.clientY >= c.top && ev.clientY <= c.bottom;
        if (dentro) return;
        if (id === 'hoja') pila = [];
        cerrarDialogo($(id));
      });
    });

    prepararCruceta();

    doc.addEventListener('visibilitychange', alVolver);
    window.addEventListener('pageshow', function (ev) { if (ev.persisted) alVolver(); });
    window.addEventListener('online', function () { enlace.despertar(); });
    window.addEventListener('offline', function () { pintarFase(); });
    setInterval(function () { if (abierto($('video'))) pintarTiempo(); }, 500);
  }

  function sinTextos(idioma) {
    // Ni los textos llegaron: la TV se fue justo al abrir. Un solo botón.
    var b = $('aviso-boton');
    ver($('aviso-rueda'), false);
    ver(b, true);
    b.textContent = Textos.REINTENTAR[idioma] || Textos.REINTENTAR[Textos.RESPALDO];
    b.onclick = function () { window.location.reload(); };
    b.focus();
  }

  function arrancar() {
    // El secreto del QR viene tras `#`: se lee y se quita de la barra en el
    // acto, para que no quede en el historial ni se comparta con la dirección.
    var secreto = Enlace.leerSecreto(window.location.hash);
    if (window.location.hash) {
      try { window.history.replaceState(null, '', window.location.pathname); } catch (e) { /* sin historial */ }
    }
    var idioma = Textos.elegir(window.navigator.languages || [window.navigator.language], guardado('rensi.idioma'));
    doc.documentElement.setAttribute('lang', idioma);
    doc.documentElement.setAttribute('dir', Textos.sentido(idioma));

    Textos.cargar(idioma, pedirJson).then(function (textos) {
      if (!textos) return sinTextos(idioma);
      ponerTextos(textos);
      enlace = Enlace.crear({
        fetch: function (ruta, o) { return window.fetch(ruta, o); },
        WebSocket: window.WebSocket,
        lugar: window.location,
        poner: function (f, ms) { return setTimeout(f, ms); },
        quitar: function (id) { clearTimeout(id); },
        ahora: ahora,
        recuerdo: {
          leer: function () { return guardado('rensi.pase') === '1'; },
          guardar: function () { guardar('rensi.pase', '1'); },
          borrar: function () { guardar('rensi.pase', null); },
        },
      });
      enlace.alCambiar(alCambiarFase);
      enlace.alAviso(alAviso);
      cablear();
      mostrar('buscar');
      pintarFase();
      enlace.empezar(secreto, nombreDeEsteMovil());
    });
  }

  if (doc.readyState === 'loading') doc.addEventListener('DOMContentLoaded', arrancar);
  else arrancar();
})();
