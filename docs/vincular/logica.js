// Lógica de la página, sin tocar el documento: se prueba con
// `node --test docs/vincular/prueba/`. En el navegador queda en
// `window.RensiVincular`.
(function (raiz, fabrica) {
  var api = fabrica();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else raiz.RensiVincular = api;
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  var PERMISO = 'https://www.googleapis.com/auth/drive.file';
  var CARPETA = 'application/vnd.google-apps.folder';
  var GOOGLE_DISPOSITIVO = 'https://www.google.com/device';

  // Los códigos de Google son dos grupos de letras («ABCD-EFGH»). Se acepta
  // solo algo con esa forma: lo que llega por la dirección no es de fiar.
  var CODIGO = /^[A-Za-z0-9]{3,10}(?:-[A-Za-z0-9]{3,10})?$/;

  /** Lee `#c=XXXX-XXXX&l=es`. Lo que no tiene la forma esperada se ignora. */
  function leerFragmento(hash) {
    var texto = String(hash || '').replace(/^#/, '');
    var fuera = { codigo: null, idioma: null };
    if (!texto || texto.length > 200) return fuera;
    var partes;
    try {
      partes = new URLSearchParams(texto);
    } catch (e) {
      return fuera;
    }
    var c = (partes.get('c') || '').trim();
    var l = (partes.get('l') || '').trim().toLowerCase();
    return {
      codigo: CODIGO.test(c) ? c : null,
      idioma: /^[a-z]{2}$/.test(l) ? l : null,
    };
  }

  /** El idioma pedido si existe; si no, el primero del navegador que exista. */
  function elegirIdioma(pedido, delNavegador, disponibles, reserva) {
    var hay = function (x) {
      return disponibles.indexOf(x) >= 0;
    };
    if (pedido && hay(pedido)) return pedido;
    var lista = delNavegador || [];
    for (var i = 0; i < lista.length; i++) {
      var corto = String(lista[i] || '').toLowerCase().split('-')[0];
      if (hay(corto)) return corto;
    }
    return reserva || 'en';
  }

  /** La página de Google con el código ya puesto. */
  function direccionGoogle(codigo) {
    return codigo
      ? GOOGLE_DISPOSITIVO + '?user_code=' + encodeURIComponent(codigo)
      : GOOGLE_DISPOSITIVO;
  }

  /**
   * Qué falta en la configuración: lista vacía si se puede abrir el selector.
   * La clave de API se comprueba solo si viene: su ausencia se avisa aparte.
   */
  function faltaConfigurar(cfg) {
    cfg = cfg || {};
    var falta = [];
    if (!/^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$/.test(cfg.clientId || '')) {
      falta.push('clientId');
    }
    if (!/^[0-9]{6,}$/.test(cfg.appId || '')) falta.push('appId');
    if (cfg.apiKey && !/^[A-Za-z0-9_-]{20,}$/.test(cfg.apiKey)) falta.push('apiKey');
    return falta;
  }

  function esCarpeta(d) {
    return d && (d.mimeType === CARPETA || d.type === 'folder');
  }

  var EXT_VIDEO = /\.(mkv|mp4|m4v|avi|mov|webm|ts|m2ts|mpg|mpeg|wmv|flv|3gp|ogv)$/i;
  var EXT_SUBTITULO = /\.(srt|ass|ssa|vtt|sub)$/i;

  function esVideo(d) {
    var tipo = String((d && d.mimeType) || '');
    return (
      !esCarpeta(d) &&
      (tipo.indexOf('video/') === 0 || EXT_VIDEO.test(String((d && d.name) || '')))
    );
  }

  /**
   * Reparte lo que devuelve el selector. Las carpetas no sirven: con este
   * permiso Google entrega la carpeta pero no lo que hay dentro.
   */
  function repartir(docs) {
    var r = { videos: [], subtitulos: [], carpetas: [], otros: [] };
    var vistos = {};
    (docs || []).forEach(function (d) {
      if (!d || !d.id || vistos[d.id]) return;
      vistos[d.id] = true;
      var nombre = String(d.name || '');
      if (esCarpeta(d)) r.carpetas.push(nombre);
      else if (esVideo(d)) r.videos.push(nombre);
      else if (EXT_SUBTITULO.test(nombre)) r.subtitulos.push(nombre);
      else r.otros.push(nombre);
    });
    return r;
  }

  /** Suma lo elegido en varias tandas sin contar dos veces el mismo archivo. */
  function acumular(ids, docs) {
    var todos = ids.slice();
    (docs || []).forEach(function (d) {
      if (d && d.id && !esCarpeta(d) && todos.indexOf(d.id) < 0) todos.push(d.id);
    });
    return todos;
  }

  /** Rellena `{n}` y demás marcadores de un texto. */
  function poner(texto, datos) {
    return String(texto).replace(/\{(\w+)\}/g, function (todo, k) {
      return datos && datos[k] != null ? String(datos[k]) : todo;
    });
  }

  /**
   * Las frases que se enseñan tras elegir: cuántos archivos quedan
   * compartidos, y los avisos (carpetas, nada elegido).
   */
  function resumen(t, reparto, total) {
    var lineas = [];
    var utiles = reparto.videos.length + reparto.subtitulos.length + reparto.otros.length;
    if (utiles > 0) lineas.push(poner(t.hecho, { n: total }));
    else if (reparto.carpetas.length === 0) lineas.push(t.nada);
    if (reparto.carpetas.length > 0) lineas.push(t.carpetas);
    return lineas;
  }

  /** Motivo legible de un fallo de Google, por su código. */
  function motivo(t, error) {
    var tipo = String((error && (error.type || error.error)) || '');
    if (tipo === 'popup_failed_to_open') return t.errorVentana;
    if (tipo === 'popup_closed' || tipo === 'access_denied') return t.errorCancelado;
    return t.errorGoogle;
  }

  return {
    PERMISO: PERMISO,
    leerFragmento: leerFragmento,
    elegirIdioma: elegirIdioma,
    direccionGoogle: direccionGoogle,
    faltaConfigurar: faltaConfigurar,
    esCarpeta: esCarpeta,
    esVideo: esVideo,
    repartir: repartir,
    acumular: acumular,
    poner: poner,
    resumen: resumen,
    motivo: motivo,
  };
});
