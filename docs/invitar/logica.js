// Lo que se puede probar sin navegador: leer el código de la dirección, darle
// forma y elegir idioma. Las reglas del código son las de la app
// (`GroupCode.parse`, lib/services/groups/group_crypto.dart).
(function (raiz, fabrica) {
  var api = fabrica();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else raiz.RensiInvitar = api;
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  // 32 símbolos: sin I, L, O ni U, que se confunden al leerlos en voz alta.
  var ALFABETO = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  var LARGO = 12;
  var BLOQUE = 4;

  /**
   * El código que trae el fragmento de la dirección (`#K7QM2XRD9ABC`,
   * `#K7QM-2XRD-9ABC`), ya en limpio, o null si no hay o no tiene forma de
   * código. Nunca devuelve nada que no sean doce símbolos del alfabeto.
   */
  function leerCodigo(fragmento) {
    if (typeof fragmento !== 'string') return null;
    var s = fragmento.replace(/^#/, '').trim().toUpperCase();
    // Los símbolos y, como mucho, un guion entre bloques: lo demás no es un
    // código.
    var guiones = LARGO / BLOQUE - 1;
    if (s.length < LARGO || s.length > LARGO + guiones) return null;
    var limpio = '';
    for (var i = 0; i < s.length; i++) {
      var c = s.charAt(i);
      if (c === '-') {
        // Solo entre bloques completos, y nunca dos seguidos.
        if (limpio.length === 0 || limpio.length % BLOQUE !== 0 || s.charAt(i - 1) === '-') return null;
        continue;
      }
      if (c === 'O') c = '0';
      else if (c === 'I' || c === 'L') c = '1';
      if (ALFABETO.indexOf(c) < 0) return null;
      limpio += c;
    }
    if (s.charAt(s.length - 1) === '-') return null;
    return limpio.length === LARGO ? limpio : null;
  }

  /** Hay algo detrás de #, sea o no un código. */
  function traeAlgo(fragmento) {
    return typeof fragmento === 'string' && fragmento.replace(/^#/, '').trim() !== '';
  }

  /** «K7QM-2XRD-9ABC»: como lo enseña la app. */
  function formato(codigo) {
    var bloques = [];
    for (var i = 0; i < codigo.length; i += BLOQUE) bloques.push(codigo.slice(i, i + BLOQUE));
    return bloques.join('-');
  }

  /** Carácter a carácter, para que un lector de pantalla no lo lea como palabra. */
  function deletreado(codigo) {
    return codigo.split('').join(' ');
  }

  /** El enlace que abre la app en «Unirme con un código» con el código puesto. */
  function enlaceApp(codigo) {
    return 'rensi://grupo?c=' + codigo;
  }

  /** El primero de [preferidos] que la página tiene; si ninguno, [porDefecto]. */
  function elegirIdioma(preferidos, disponibles, porDefecto) {
    var lista = preferidos || [];
    for (var i = 0; i < lista.length; i++) {
      var base = String(lista[i] || '').toLowerCase().split(/[-_]/)[0];
      if (disponibles.indexOf(base) >= 0) return base;
    }
    return porDefecto;
  }

  return {
    ALFABETO: ALFABETO,
    LARGO: LARGO,
    leerCodigo: leerCodigo,
    traeAlgo: traeAlgo,
    formato: formato,
    deletreado: deletreado,
    enlaceApp: enlaceApp,
    elegirIdioma: elegirIdioma,
  };
});
