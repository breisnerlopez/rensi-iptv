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
  var LARGO = 8;

  /**
   * El código que trae el fragmento de la dirección (`#K7QM2XRD`,
   * `#K7QM-2XRD`), ya en limpio, o null si no hay o no tiene forma de código.
   * Nunca devuelve nada que no sean ocho símbolos del alfabeto.
   */
  function leerCodigo(fragmento) {
    if (typeof fragmento !== 'string') return null;
    var s = fragmento.replace(/^#/, '').trim().toUpperCase();
    // Ocho símbolos y, como mucho, un separador: lo demás no es un código.
    if (s.length < LARGO || s.length > LARGO + 1) return null;
    var limpio = '';
    for (var i = 0; i < s.length; i++) {
      var c = s.charAt(i);
      if (c === '-') continue;
      if (c === 'O') c = '0';
      else if (c === 'I' || c === 'L') c = '1';
      if (ALFABETO.indexOf(c) < 0) return null;
      limpio += c;
    }
    return limpio.length === LARGO ? limpio : null;
  }

  /** Hay algo detrás de #, sea o no un código. */
  function traeAlgo(fragmento) {
    return typeof fragmento === 'string' && fragmento.replace(/^#/, '').trim() !== '';
  }

  /** «K7QM-2XRD»: como lo enseña la app. */
  function formato(codigo) {
    return codigo.slice(0, 4) + '-' + codigo.slice(4);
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
    leerCodigo: leerCodigo,
    traeAlgo: traeAlgo,
    formato: formato,
    deletreado: deletreado,
    enlaceApp: enlaceApp,
    elegirIdioma: elegirIdioma,
  };
});
