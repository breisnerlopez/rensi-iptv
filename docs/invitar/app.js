// Une la página con su lógica (logica.js) y sus textos (textos.js).
//
// Qué NO hace, a propósito:
//  · No guarda nada (ni cookies, ni almacenamiento local) ni hace ninguna
//    petición: la política de contenido de index.html lo impide además.
//  · No escribe en la página nada de la dirección salvo un código ya
//    comprobado (ocho símbolos del alfabeto), y siempre como texto.
(function () {
  'use strict';
  var L = window.RensiInvitar;
  var TEXTOS = window.RensiInvitarTextos;
  var $ = function (id) {
    return document.getElementById(id);
  };

  // Dentro de un marco de otra web no se hace nada: alguien podría tapar la
  // página y robar el toque. GitHub Pages no deja mandar la cabecera que lo
  // impide, así que se sale del marco por código y, si no se puede, la página
  // se queda en blanco.
  if (window.top !== window.self) {
    document.documentElement.hidden = true;
    try {
      window.top.location = window.self.location.href;
    } catch (e) {
      // Un marco aislado no deja salir: se queda oculta.
    }
    return;
  }

  var idioma = L.elegirIdioma(navigator.languages || [navigator.language], Object.keys(TEXTOS), 'en');
  var t = TEXTOS[idioma];
  document.documentElement.lang = idioma;
  document.documentElement.dir = idioma === 'ar' ? 'rtl' : 'ltr';
  var marcados = document.querySelectorAll('[data-t]');
  for (var i = 0; i < marcados.length; i++) {
    marcados[i].textContent = t[marcados[i].getAttribute('data-t')];
  }
  document.title = 'Rensi IPTV · ' + t.titulo;

  var codigo = null;

  function pintar() {
    var fragmento = window.location.hash;
    codigo = L.leerCodigo(fragmento);
    $('estado').textContent = '';
    if (codigo) {
      $('codigo').textContent = L.formato(codigo);
      $('codigo').setAttribute('aria-label', L.deletreado(codigo));
      $('abrir').setAttribute('href', L.enlaceApp(codigo));
    } else {
      $('abrir').removeAttribute('href');
      $('problema').textContent = L.traeAlgo(fragmento) ? t.malCodigo : t.sinCodigo;
    }
    $('con-codigo').hidden = !codigo;
    $('sin-codigo').hidden = !!codigo;
  }

  $('copiar').addEventListener('click', function () {
    if (!codigo) return;
    var dicho = function (texto) {
      $('estado').textContent = texto;
    };
    try {
      navigator.clipboard.writeText(L.formato(codigo)).then(
        function () { dicho(t.copiado); },
        function () { dicho(t.noCopia); }
      );
    } catch (e) {
      dicho(t.noCopia);
    }
  });

  // Otra invitación abierta en la misma pestaña.
  window.addEventListener('hashchange', pintar);
  pintar();
})();
