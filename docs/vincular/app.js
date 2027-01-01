// Une la página con las bibliotecas de Google. La lógica que se puede probar
// sin navegador está en logica.js.
//
// Qué NO hace, a propósito:
//  · No guarda nada (ni cookies, ni almacenamiento local) y no manda nada a
//    ningún servidor nuestro: solo habla con Google.
//  · No retira el permiso al terminar: retirarlo lo quita para todo el
//    proyecto y desvincularía la tele.
(function () {
  'use strict';
  var L = window.RensiVincular;
  var TEXTOS = window.RensiVincularTextos;
  var cfg = window.RENSI_VINCULAR || {};
  var $ = function (id) {
    return document.getElementById(id);
  };

  // Dentro de un marco de otra web no se hace nada: alguien podría tapar la
  // página y robar el toque. GitHub Pages no deja mandar la cabecera que lo
  // impide (`frame-ancestors` no vale en una etiqueta <meta>), así que se
  // sale del marco por código y, si no se puede, la página se queda en blanco.
  if (window.top !== window.self) {
    document.documentElement.hidden = true;
    try {
      window.top.location = window.self.location.href;
    } catch (e) {
      // Un marco aislado no deja salir: se queda oculta.
    }
    return;
  }

  // ── Lo que llega por la dirección ───────────────────────────────────────
  var datos = L.leerFragmento(window.location.hash);
  // El código no se queda en la barra ni en el historial.
  if (window.location.hash && window.history && window.history.replaceState) {
    window.history.replaceState(null, '', window.location.pathname + window.location.search);
  }

  // ── Idioma ──────────────────────────────────────────────────────────────
  var idioma = L.elegirIdioma(
    datos.idioma,
    navigator.languages || [navigator.language],
    Object.keys(TEXTOS),
    'en'
  );
  var t = TEXTOS[idioma];
  document.documentElement.lang = idioma;
  document.documentElement.dir = idioma === 'ar' ? 'rtl' : 'ltr';
  var marcados = document.querySelectorAll('[data-t]');
  for (var i = 0; i < marcados.length; i++) {
    marcados[i].textContent = t[marcados[i].getAttribute('data-t')];
  }
  document.title = 'Rensi IPTV · ' + t.titulo;

  // ── Paso 1: conectar la tele ────────────────────────────────────────────
  if (datos.codigo) {
    $('intro').textContent = t.intro;
    $('paso1').hidden = false;
    $('num2').hidden = false;
    $('codigo').textContent = datos.codigo;
    // Letra a letra para el lector de pantalla.
    $('codigo').setAttribute('aria-label', datos.codigo.split('').join(' '));
    var enlace = $('conectar');
    enlace.href = L.direccionGoogle(datos.codigo);
    enlace.addEventListener('click', function () {
      $('paso1-hecho').hidden = false;
      enlace.classList.remove('principal');
      $('elegir').classList.add('principal');
    });
  } else {
    $('elegir').classList.add('principal');
  }

  // ── Paso 2: elegir los vídeos ───────────────────────────────────────────
  var boton = $('elegir');
  var resultado = $('resultado');
  var token = null;
  var caduca = 0;
  var cliente = null;
  var elegidos = [];
  var listas = { identidad: false, selector: false };

  function decir(lineas, error) {
    while (resultado.firstChild) resultado.removeChild(resultado.firstChild);
    lineas.forEach(function (texto) {
      var p = document.createElement('p');
      if (error) p.className = 'error';
      p.textContent = texto;
      resultado.appendChild(p);
    });
  }

  if (L.faltaConfigurar(cfg).length > 0) {
    decir([t.sinConfigurar], true);
    return;
  }

  function cargar(src, alCargar) {
    var s = document.createElement('script');
    s.src = src;
    s.async = true;
    s.onload = alCargar;
    s.onerror = function () {
      decir([t.errorGoogle], true);
    };
    document.head.appendChild(s);
  }

  function listo() {
    if (listas.identidad && listas.selector) boton.disabled = false;
  }

  // Las bibliotecas se cargan ya: la ventana de Google tiene que abrirse
  // dentro del toque del usuario o el navegador la bloquea.
  cargar('https://accounts.google.com/gsi/client', function () {
    cliente = window.google.accounts.oauth2.initTokenClient({
      client_id: cfg.clientId,
      scope: L.PERMISO,
      callback: alRecibirPermiso,
      error_callback: function (e) {
        ocupado(false);
        decir([L.motivo(t, e)], true);
      },
    });
    listas.identidad = true;
    listo();
  });
  cargar('https://apis.google.com/js/api.js', function () {
    window.gapi.load('picker', function () {
      listas.selector = true;
      listo();
    });
  });

  function ocupado(si) {
    boton.disabled = si;
    boton.textContent = si ? t.cargando : elegidos.length > 0 ? t.elegirMas : t.elegir;
  }

  boton.addEventListener('click', function () {
    decir([]);
    if (token && Date.now() < caduca) return abrirSelector();
    ocupado(true);
    // Sin `prompt`: Google pregunta solo lo necesario (cuenta y, la primera
    // vez, el permiso).
    cliente.requestAccessToken({ prompt: '' });
  });

  function alRecibirPermiso(r) {
    ocupado(false);
    if (!r || r.error || !r.access_token) return decir([L.motivo(t, r)], true);
    if (!window.google.accounts.oauth2.hasGrantedAllScopes(r, L.PERMISO)) {
      return decir([t.errorCancelado], true);
    }
    // Vive solo en memoria y dura como mucho una hora.
    token = r.access_token;
    caduca = Date.now() + (Number(r.expires_in || 3600) - 60) * 1000;
    abrirSelector();
  }

  var IDIOMA_SELECTOR = { pt: 'pt-BR', zh: 'zh-CN' };

  function abrirSelector() {
    var gp = window.google.picker;
    // Se entra en las carpetas pero no se pueden marcar: con este permiso
    // Google daría la carpeta sin lo que hay dentro.
    var carpetas = new gp.DocsView(gp.ViewId.DOCS)
      .setIncludeFolders(true)
      .setSelectFolderEnabled(false)
      .setMode(gp.DocsViewMode.LIST);
    var videos = new gp.DocsView(gp.ViewId.DOCS_VIDEOS).setMode(gp.DocsViewMode.LIST);
    var compartidas = new gp.DocsView(gp.ViewId.DOCS)
      .setEnableDrives(true)
      .setIncludeFolders(true)
      .setSelectFolderEnabled(false)
      .setMode(gp.DocsViewMode.LIST);
    var b = new gp.PickerBuilder()
      .addView(carpetas)
      .addView(videos)
      .addView(compartidas)
      .enableFeature(gp.Feature.MULTISELECT_ENABLED)
      .enableFeature(gp.Feature.SUPPORT_DRIVES)
      .setOAuthToken(token)
      // El número de proyecto: lo marcado queda concedido a la app entera,
      // también al permiso de la tele.
      .setAppId(cfg.appId)
      .setLocale(IDIOMA_SELECTOR[idioma] || idioma)
      .setTitle(t.elegir)
      .setCallback(alElegir);
    if (cfg.apiKey) b.setDeveloperKey(cfg.apiKey);
    b.build().setVisible(true);
  }

  function alElegir(datosSelector) {
    var gp = window.google.picker;
    if (!datosSelector || datosSelector.action !== gp.Action.PICKED) return;
    var docs = datosSelector.docs || [];
    elegidos = L.acumular(elegidos, docs);
    decir(L.resumen(t, L.repartir(docs), elegidos.length));
    ocupado(false);
  }
})();
