// Idiomas de la página: elegir el del teléfono, cargar su juego de textos
// (`/i18n/<idioma>.json`) y componer frases con huecos y plurales.
// Sin tocar el documento salvo en `aplicar`: se prueba con Node
// (`test/companion_page/`). En el navegador queda en `window.RensiTextos`.
(function (raiz, fabrica) {
  var api = fabrica();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else raiz.RensiTextos = api;
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  // Los diez idiomas de la app, con su nombre en el propio idioma (es un
  // dato, no un texto que se traduzca).
  var IDIOMAS = [
    ['es', 'Español'],
    ['en', 'English'],
    ['fr', 'Français'],
    ['de', 'Deutsch'],
    ['pt', 'Português'],
    ['ru', 'Русский'],
    ['tr', 'Türkçe'],
    ['ar', 'العربية'],
    ['hi', 'हिन्दी'],
    ['zh', '中文'],
  ];
  var CODIGOS = IDIOMAS.map(function (i) { return i[0]; });
  var DERECHA_A_IZQUIERDA = { ar: true };
  var RESPALDO = 'en';

  // Lo único que la página sabe decir sin haber cargado sus textos: el botón
  // de volver a intentarlo cuando ni eso llega.
  var REINTENTAR = {
    es: 'Reintentar', en: 'Retry', fr: 'Réessayer', de: 'Erneut versuchen',
    pt: 'Tentar de novo', ru: 'Повторить', tr: 'Yeniden dene',
    ar: 'إعادة المحاولة', hi: 'फिर कोशिश करें', zh: '重试',
  };

  /** El idioma a usar: el guardado, o el primero del teléfono que tengamos. */
  function elegir(preferidos, guardado) {
    if (guardado && CODIGOS.indexOf(guardado) >= 0) return guardado;
    var lista = Array.isArray(preferidos) ? preferidos : [preferidos];
    for (var i = 0; i < lista.length; i++) {
      var c = String(lista[i] || '').toLowerCase().split(/[-_]/)[0];
      if (CODIGOS.indexOf(c) >= 0) return c;
    }
    return RESPALDO;
  }

  function sentido(idioma) {
    return DERECHA_A_IZQUIERDA[idioma] ? 'rtl' : 'ltr';
  }

  /** Dónde cierra la llave abierta en `desde`. -1 si no cierra. */
  function cierre(texto, desde) {
    var hondo = 0;
    for (var i = desde; i < texto.length; i++) {
      if (texto[i] === '{') hondo++;
      else if (texto[i] === '}' && --hondo === 0) return i;
    }
    return -1;
  }

  /** Las ramas de un plural: `=0{…} one{…} other{…}`. */
  function ramas(texto) {
    var fuera = {};
    var i = 0;
    while (i < texto.length) {
      while (i < texto.length && /\s/.test(texto[i])) i++;
      var abre = texto.indexOf('{', i);
      if (abre < 0) break;
      var fin = cierre(texto, abre);
      if (fin < 0) break;
      fuera[texto.slice(i, abre).trim()] = texto.slice(abre + 1, fin);
      i = fin + 1;
    }
    return fuera;
  }

  function categoria(idioma, n) {
    try {
      return new Intl.PluralRules(idioma).select(n);
    } catch (e) {
      return n === 1 ? 'one' : 'other';
    }
  }

  /**
   * Rellena `{hueco}` y `{n, plural, =0{…} one{…} other{…}}` (la forma de los
   * `.arb` de la app). Un hueco sin valor se queda vacío: nunca se enseña una
   * llave.
   */
  function componer(plantilla, valores, idioma) {
    var texto = String(plantilla == null ? '' : plantilla);
    var datos = valores || {};
    var fuera = '';
    var i = 0;
    while (i < texto.length) {
      var abre = texto.indexOf('{', i);
      if (abre < 0) { fuera += texto.slice(i); break; }
      fuera += texto.slice(i, abre);
      var fin = cierre(texto, abre);
      if (fin < 0) { fuera += texto.slice(abre + 1); break; }
      var dentro = texto.slice(abre + 1, fin);
      var plural = /^\s*([\w]+)\s*,\s*plural\s*,([\s\S]*)$/.exec(dentro);
      if (plural) {
        var n = Number(datos[plural[1]]) || 0;
        var opciones = ramas(plural[2]);
        var elegida = opciones['=' + n];
        if (elegida == null) elegida = opciones[categoria(idioma || RESPALDO, n)];
        if (elegida == null) elegida = opciones.other || '';
        fuera += componer(elegida, datos, idioma);
      } else {
        var v = datos[dentro.trim()];
        fuera += v == null ? '' : String(v);
      }
      i = fin + 1;
    }
    return fuera;
  }

  /**
   * Un juego de textos ya cargado. `t(clave, valores)` nunca lanza: si falta
   * la clave en el idioma usa el de respaldo, y si tampoco está, ''.
   */
  function crear(idioma, propios, respaldo) {
    var a = propios || {};
    var b = respaldo || {};
    function t(clave, valores) {
      var plantilla = a[clave];
      var con = idioma;
      if (plantilla == null) { plantilla = b[clave]; con = RESPALDO; }
      if (plantilla == null) return '';
      return componer(plantilla, valores, con);
    }
    return { idioma: idioma, sentido: sentido(idioma), t: t, tiene: function (c) { return a[c] != null || b[c] != null; } };
  }

  /**
   * Carga el idioma (y el de respaldo, si es otro). `pedir(ruta)` devuelve una
   * promesa con el JSON o null. Resuelve null si no llega ni el respaldo.
   */
  function cargar(idioma, pedir) {
    var rutas = [idioma];
    if (idioma !== RESPALDO) rutas.push(RESPALDO);
    return Promise.all(rutas.map(function (c) {
      return Promise.resolve(pedir('/i18n/' + c + '.json')).catch(function () { return null; });
    })).then(function (r) {
      var propios = r[0], respaldo = rutas.length > 1 ? r[1] : r[0];
      if (!propios && !respaldo) return null;
      return crear(propios ? idioma : RESPALDO, propios || respaldo, respaldo || propios);
    });
  }

  /**
   * Pone los textos en los elementos marcados de `raizDom`:
   * `data-t` (contenido), `data-t-label` (nombre para el lector de pantalla),
   * `data-t-ph` (texto de ayuda del campo).
   */
  function aplicar(raizDom, textos) {
    var marcas = [['data-t', null], ['data-t-label', 'aria-label'], ['data-t-ph', 'placeholder']];
    marcas.forEach(function (m) {
      var nodos = raizDom.querySelectorAll('[' + m[0] + ']');
      for (var i = 0; i < nodos.length; i++) {
        var valor = textos.t(nodos[i].getAttribute(m[0]));
        if (m[1]) nodos[i].setAttribute(m[1], valor);
        else nodos[i].textContent = valor;
      }
    });
  }

  /** «1:02:03» o «2:03». */
  function reloj(ms) {
    var s = Math.max(0, Math.floor((Number(ms) || 0) / 1000));
    var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
    var dos = function (n) { return (n < 10 ? '0' : '') + n; };
    return h > 0 ? h + ':' + dos(m) + ':' + dos(r) : m + ':' + dos(r);
  }

  /** Nombre de un idioma («spa», «es», «es-MX») en el idioma de la página. */
  var TRES = {
    spa: 'es', eng: 'en', fra: 'fr', fre: 'fr', deu: 'de', ger: 'de', por: 'pt',
    rus: 'ru', tur: 'tr', ara: 'ar', hin: 'hi', zho: 'zh', chi: 'zh', ita: 'it',
    jpn: 'ja', kor: 'ko', cat: 'ca', eus: 'eu', baq: 'eu', glg: 'gl', nld: 'nl',
    dut: 'nl', pol: 'pl', swe: 'sv', nor: 'no', dan: 'da', fin: 'fi', ell: 'el',
    gre: 'el', heb: 'he', ukr: 'uk', ces: 'cs', cze: 'cs', ron: 'ro', rum: 'ro',
    hun: 'hu', tha: 'th', vie: 'vi', ind: 'id', lat: 'la',
  };
  function nombreDeIdioma(codigo, idioma) {
    var c = String(codigo || '').trim().toLowerCase();
    if (!c || c === 'und' || c === 'unk' || c === 'mul' || c === 'zxx') return '';
    var partes = c.split(/[-_]/);
    if (TRES[partes[0]]) partes[0] = TRES[partes[0]];
    try {
      var nombre = new Intl.DisplayNames([idioma || RESPALDO], { type: 'language' }).of(partes.join('-'));
      if (!nombre || nombre.toLowerCase() === partes.join('-')) return '';
      return nombre.charAt(0).toUpperCase() + nombre.slice(1);
    } catch (e) {
      return '';
    }
  }

  /**
   * Nombre legible de una pista (`{id, lang?, title?, ch?, codec?}`): su
   * título si lo trae, o el idioma; y los canales («5.1»). `n` es su puesto,
   * para «Pista 2» cuando no dice nada.
   */
  function nombreDePista(pista, n, textos) {
    var p = pista || {};
    var base = String(p.title || '').trim() || nombreDeIdioma(p.lang, textos.idioma) ||
      textos.t('track_n', { n: n });
    var canales = { 1: '1.0', 2: '2.0', 6: '5.1', 8: '7.1' }[p.ch];
    return canales ? base + ' · ' + canales : base;
  }

  return {
    IDIOMAS: IDIOMAS, CODIGOS: CODIGOS, RESPALDO: RESPALDO, REINTENTAR: REINTENTAR,
    elegir: elegir, sentido: sentido, componer: componer, crear: crear,
    cargar: cargar, aplicar: aplicar, reloj: reloj,
    nombreDeIdioma: nombreDeIdioma, nombreDePista: nombreDePista,
  };
});
