// La página entera (index.html + app.js) contra un documento y un Google
// simulados. No sustituye a la prueba en un teléfono: comprueba el recorrido.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const leer = (f) => fs.readFileSync(new URL(`../${f}`, import.meta.url), 'utf8');
const HTML = leer('index.html');
const CONFIG = { clientId: '123456-abc123.apps.googleusercontent.com', apiKey: '', appId: '123456789012' };
const CARPETA = 'application/vnd.google-apps.folder';

class Nodo {
  constructor(etiqueta, atributos = {}) {
    this.tagName = etiqueta.toUpperCase();
    this.atributos = { ...atributos };
    this.hidden = 'hidden' in atributos;
    this.disabled = 'disabled' in atributos;
    this.textContent = '';
    this.className = atributos.class || '';
    this.children = [];
    this.oyentes = {};
    const self = this;
    this.classList = {
      add: (c) => (self.className = [...new Set([...self.className.split(' ').filter(Boolean), c])].join(' ')),
      remove: (c) => (self.className = self.className.split(' ').filter((x) => x && x !== c).join(' ')),
      contains: (c) => self.className.split(' ').includes(c),
    };
  }
  getAttribute(n) { return this.atributos[n] ?? null; }
  setAttribute(n, v) { this.atributos[n] = String(v); }
  addEventListener(tipo, f) { (this.oyentes[tipo] ||= []).push(f); }
  click() { if (!this.disabled) (this.oyentes.click || []).forEach((f) => f({})); }
  appendChild(n) { this.children.push(n); return n; }
  removeChild(n) { this.children = this.children.filter((x) => x !== n); }
  get firstChild() { return this.children[0] || null; }
  get lineas() { return this.children.map((c) => c.textContent); }
}

/** Monta la página. `google` describe cómo se porta el Google simulado. */
function abrir({ hash = '', config = CONFIG, idiomas = ['es-ES'], google = {}, enMarco = null } = {}) {
  const nodos = [];
  for (const m of HTML.matchAll(/<(\w+)((?:\s+[\w-]+(?:="[^"]*")?)*)\s*>/g)) {
    const atributos = {};
    for (const a of m[2].matchAll(/([\w-]+)(?:="([^"]*)")?/g)) atributos[a[1]] = a[2] ?? '';
    if (atributos.id || 'data-t' in atributos) nodos.push(new Nodo(m[1], atributos));
  }
  const porId = (id) => nodos.find((n) => n.atributos.id === id) || null;
  const cargados = [];
  const estado = { peticiones: [], selectores: [], historial: [] };
  const raiz = new Nodo('html');
  const ventana = {
    RENSI_VINCULAR: config,
    location: { hash, pathname: '/rensi-iptv/vincular/', search: '' },
    history: { replaceState: (a, b, url) => { estado.historial.push(url); ventana.location.hash = ''; } },
  };

  /** Lo que hacen las dos bibliotecas de Google al cargarse. */
  const bibliotecas = {
    'https://accounts.google.com/gsi/client': () => {
      ventana.google = ventana.google || {};
      ventana.google.accounts = {
        oauth2: {
          initTokenClient: (opciones) => {
            estado.cliente = opciones;
            return {
              requestAccessToken: (p) => {
                estado.peticiones.push(p);
                if (google.ventanaBloqueada) return opciones.error_callback({ type: 'popup_failed_to_open' });
                if (google.denegado) return opciones.callback({ error: 'access_denied' });
                opciones.callback({
                  access_token: `testigo-${estado.peticiones.length}`,
                  expires_in: google.caducaEn ?? 3600,
                  scope: google.sinDrive ? 'openid' : opciones.scope,
                });
              },
            };
          },
          hasGrantedAllScopes: (r, permiso) => String(r.scope).split(' ').includes(permiso),
        },
      };
    },
    'https://apis.google.com/js/api.js': () => {
      ventana.gapi = {
        load: (que, listo) => {
          assert.equal(que, 'picker');
          ventana.google = ventana.google || {};
          class DocsView {
            constructor(id) { this.id = id; this.opciones = {}; }
            setIncludeFolders(v) { this.opciones.carpetas = v; return this; }
            setSelectFolderEnabled(v) { this.opciones.marcarCarpetas = v; return this; }
            setEnableDrives(v) { this.opciones.compartidas = v; return this; }
            setMode(v) { this.opciones.modo = v; return this; }
          }
          class PickerBuilder {
            constructor() { this.s = { vistas: [], funciones: [] }; }
            addView(v) { this.s.vistas.push(v); return this; }
            enableFeature(f) { this.s.funciones.push(f); return this; }
            setOAuthToken(v) { this.s.testigo = v; return this; }
            setAppId(v) { this.s.app = v; return this; }
            setDeveloperKey(v) { this.s.clave = v; return this; }
            setLocale(v) { this.s.idioma = v; return this; }
            setTitle(v) { this.s.titulo = v; return this; }
            setCallback(v) { this.s.alElegir = v; return this; }
            build() {
              const s = this.s;
              return { setVisible: (v) => { s.visible = v; estado.selectores.push(s); } };
            }
          }
          ventana.google.picker = {
            DocsView,
            PickerBuilder,
            ViewId: { DOCS: 'all', DOCS_VIDEOS: 'videos' },
            DocsViewMode: { LIST: 'list' },
            Feature: { MULTISELECT_ENABLED: 'multi', SUPPORT_DRIVES: 'drives' },
            Action: { PICKED: 'picked', CANCEL: 'cancel' },
          };
          listo();
        },
      };
    },
  };

  const documento = {
    documentElement: raiz,
    title: '',
    head: {
      appendChild: (s) => {
        cargados.push(s.src);
        if (google.sinRed) return s.onerror();
        bibliotecas[s.src]();
        s.onload();
      },
    },
    getElementById: porId,
    querySelectorAll: (sel) => {
      assert.equal(sel, '[data-t]');
      return nodos.filter((n) => 'data-t' in n.atributos);
    },
    createElement: (e) => new Nodo(e),
  };
  ventana.document = documento;
  ventana.window = ventana;
  ventana.self = ventana;
  // `enMarco`: la web que la incrusta (con `bloquea`, no deja salir del marco).
  ventana.top = enMarco
    ? {
        set location(v) {
          if (enMarco.bloquea) throw new Error('SecurityError');
          enMarco.destino = v;
        },
      }
    : ventana;
  ventana.location.href = 'https://rensi.example/vincular/' + hash;
  ventana.navigator = { languages: idiomas, language: idiomas[0] };
  ventana.URLSearchParams = URLSearchParams;
  const contexto = vm.createContext(ventana);
  for (const f of ['textos.js', 'logica.js', 'app.js']) vm.runInContext(leer(f), contexto, { filename: f });

  return {
    $: porId,
    raiz,
    documento,
    cargados,
    estado,
    /** La persona marca estos archivos en el selector y acepta. */
    elegir: (docs) => estado.selectores.at(-1).alElegir({ action: 'picked', docs }),
    cancelar: () => estado.selectores.at(-1).alElegir({ action: 'cancel' }),
  };
}

const video = (id, name) => ({ id, name, mimeType: 'video/x-matroska', type: 'video' });

test('con código: enseña el código, enlaza a Google con él puesto y lo borra de la barra', () => {
  const p = abrir({ hash: '#c=ABCD-EFGH&l=es' });
  assert.equal(p.$('paso1').hidden, false);
  assert.equal(p.$('codigo').textContent, 'ABCD-EFGH');
  assert.equal(p.$('codigo').getAttribute('aria-label'), 'A B C D - E F G H');
  assert.equal(p.$('conectar').href, 'https://www.google.com/device?user_code=ABCD-EFGH');
  assert.equal(p.$('conectar').getAttribute('target'), '_blank');
  assert.equal(p.$('conectar').getAttribute('rel'), 'noopener');
  assert.deepEqual(p.estado.historial, ['/rensi-iptv/vincular/']);
  assert.equal(p.$('intro').textContent.includes('No hay que escribir nada'), true);
  assert.equal(p.$('paso1-hecho').hidden, true);
  p.$('conectar').click();
  assert.equal(p.$('paso1-hecho').hidden, false);
  assert.equal(p.$('elegir').classList.contains('principal'), true);
});

test('sin código: solo elegir vídeos', () => {
  const p = abrir();
  assert.equal(p.$('paso1').hidden, true);
  assert.equal(p.$('num2').hidden, true);
  assert.equal(p.$('elegir').disabled, false);
  assert.deepEqual(p.estado.historial, []);
});

test('un código con mala forma no se enseña ni se manda a Google', () => {
  const p = abrir({ hash: '#c=%3Cimg%20src%3Dx%3E' });
  assert.equal(p.$('paso1').hidden, true);
  assert.equal(p.$('codigo').textContent, '');
});

test('idioma: el de la tele manda; árabe va de derecha a izquierda', () => {
  const ar = abrir({ hash: '#c=ABCD-EFGH&l=ar', idiomas: ['es-ES'] });
  assert.equal(ar.raiz.lang, 'ar');
  assert.equal(ar.raiz.dir, 'rtl');
  const de = abrir({ idiomas: ['de-AT', 'en'] });
  assert.equal(de.raiz.lang, 'de');
  assert.equal(de.raiz.dir, 'ltr');
  assert.equal(de.$('elegir').textContent, 'Meine Videos auswählen');
  assert.equal(abrir({ idiomas: ['ja'] }).raiz.lang, 'en');
});

test('sin configurar: lo dice, no carga nada de Google y el paso 1 sigue valiendo', () => {
  const p = abrir({ hash: '#c=ABCD-EFGH', config: { clientId: '', apiKey: '', appId: '' } });
  assert.deepEqual(p.cargados, []);
  assert.equal(p.$('elegir').disabled, true);
  assert.deepEqual(p.$('resultado').lineas, ['Esta página aún no está configurada.']);
  assert.equal(p.$('conectar').href, 'https://www.google.com/device?user_code=ABCD-EFGH');
});

test('solo se cargan las dos bibliotecas de Google', () => {
  const p = abrir();
  assert.deepEqual(p.cargados, ['https://accounts.google.com/gsi/client', 'https://apis.google.com/js/api.js']);
  const externos = [...HTML.matchAll(/(?:src|href)="(https?:[^"]+)"/g)].map((m) => m[1]);
  assert.deepEqual(externos, [], 'el HTML no trae nada de fuera');
  assert.ok(!/<script(?![^>]*\bsrc=)[^>]*>/.test(HTML), 'sin scripts en línea');
});

test('elegir archivos: pide solo drive.file, abre el selector con el proyecto y cuenta', () => {
  const p = abrir({ hash: '#c=ABCD-EFGH&l=es' });
  assert.equal(p.estado.cliente.scope, 'https://www.googleapis.com/auth/drive.file');
  assert.equal(p.estado.cliente.client_id, CONFIG.clientId);
  p.$('elegir').click();
  const s = p.estado.selectores.at(-1);
  assert.equal(s.visible, true);
  assert.equal(s.testigo, 'testigo-1');
  assert.equal(s.app, CONFIG.appId);
  assert.equal(s.clave, undefined, 'sin clave no se manda ninguna');
  assert.equal(s.idioma, 'es');
  assert.ok(s.funciones.includes('multi'), 'selección múltiple');
  p.elegir([video('1', 'a.mkv'), video('2', 'b.mkv')]);
  assert.deepEqual(p.$('resultado').lineas, ['Archivos compartidos con Rensi: 2. Mira la tele.']);
  assert.equal(p.$('elegir').textContent, 'Elegir más');
  // Otra tanda: no se vuelve a pedir permiso y se suma sin repetir.
  p.$('elegir').click();
  assert.equal(p.estado.peticiones.length, 1);
  p.elegir([video('2', 'b.mkv'), video('3', 'c.mkv')]);
  assert.deepEqual(p.$('resultado').lineas, ['Archivos compartidos con Rensi: 3. Mira la tele.']);
});

test('carpetas: en ninguna vista se pueden marcar; si llegara una, se avisa', () => {
  const p = abrir();
  p.$('elegir').click();
  const s = p.estado.selectores.at(-1);
  for (const v of s.vistas) {
    assert.notEqual(v.opciones.marcarCarpetas, true);
    if (v.opciones.carpetas) assert.equal(v.opciones.marcarCarpetas, false);
  }
  assert.ok(s.vistas.some((v) => v.opciones.carpetas), 'se puede entrar en las carpetas');
  p.elegir([{ id: 'c', name: 'Películas', mimeType: CARPETA, type: 'folder' }]);
  assert.deepEqual(p.$('resultado').lineas, ['Las carpetas no cuentan: entra en ellas y marca los vídeos.']);
  assert.equal(p.$('elegir').textContent, 'Elegir mis vídeos');
});

test('cancelar el selector no cambia nada', () => {
  const p = abrir();
  p.$('elegir').click();
  p.cancelar();
  assert.deepEqual(p.$('resultado').lineas, []);
  assert.equal(p.$('elegir').disabled, false);
});

test('la clave de API se usa si está; el idioma se adapta al selector', () => {
  const p = abrir({ hash: '#l=pt', config: { ...CONFIG, apiKey: 'A'.repeat(39) } });
  p.$('elegir').click();
  assert.equal(p.estado.selectores.at(-1).clave, 'A'.repeat(39));
  assert.equal(p.estado.selectores.at(-1).idioma, 'pt-BR');
});

test('denegado, sin la casilla de Drive y ventana bloqueada: se explica y se puede repetir', () => {
  for (const [google, texto] of [
    [{ denegado: true }, 'No se dio permiso en Google.'],
    [{ sinDrive: true }, 'No se dio permiso en Google.'],
    [{ ventanaBloqueada: true }, 'El navegador no dejó abrir la ventana de Google. Permite las ventanas emergentes y vuelve a tocar el botón.'],
  ]) {
    const p = abrir({ google });
    p.$('elegir').click();
    assert.deepEqual(p.$('resultado').lineas, [texto]);
    assert.equal(p.estado.selectores.length, 0);
    assert.equal(p.$('elegir').disabled, false);
    assert.equal(p.$('elegir').textContent, 'Elegir mis vídeos');
  }
});

test('un permiso caducado se vuelve a pedir', () => {
  const p = abrir({ google: { caducaEn: 30 } });
  p.$('elegir').click();
  p.elegir([video('1', 'a.mkv')]);
  p.$('elegir').click();
  assert.equal(p.estado.peticiones.length, 2);
  assert.equal(p.estado.selectores.at(-1).testigo, 'testigo-2');
});

test('sin red para cargar Google: se dice y el botón queda apagado', () => {
  const p = abrir({ google: { sinRed: true } });
  assert.equal(p.$('elegir').disabled, true);
  assert.deepEqual(p.$('resultado').lineas, ['Google no respondió. Inténtalo otra vez.']);
});

test('no guarda nada ni habla con nadie más', () => {
  const codigo = ['app.js', 'logica.js', 'textos.js'].map(leer).join('\n');
  for (const prohibido of ['localStorage', 'sessionStorage', 'document.cookie', 'indexedDB', 'fetch(', 'XMLHttpRequest', 'sendBeacon', 'innerHTML', 'eval(', '.revoke(']) {
    assert.ok(!codigo.includes(prohibido), prohibido);
  }
  const politica = HTML.match(/Content-Security-Policy" content="([^"]+)"/)[1];
  assert.ok(politica.includes("default-src 'self'"));
  assert.ok(!/script-src[^;]*unsafe/.test(politica));
  assert.ok(HTML.includes('href="privacidad.html"'), 'enlace a la privacidad');
  assert.ok(fs.existsSync(new URL('../privacidad.html', import.meta.url)));
});

test('phishing: junto al código y antes del botón va el aviso de comprobarlo en la tele', () => {
  const p = abrir({ hash: '#c=ABCD-EFGH&l=es' });
  const aviso = p.documento.querySelectorAll('[data-t]').find((n) => n.getAttribute('data-t') === 'aviso');
  assert.match(aviso.textContent, /solo si este código es el que ves ahora mismo en tu tele/);
  assert.equal(aviso.getAttribute('class'), 'alerta');
  // En el documento: código → aviso → botón, y dentro del paso 1 (oculto sin código).
  const orden = ['id="codigo"', 'data-t="aviso"', 'id="conectar"'].map((x) => HTML.indexOf(x));
  assert.ok(orden[0] > 0 && orden[0] < orden[1] && orden[1] < orden[2], String(orden));
  assert.ok(HTML.indexOf('id="paso1"') < orden[1] && orden[1] < HTML.indexOf('id="paso2"'));
});

test('phishing: el aviso existe en los diez idiomas', async () => {
  const { createRequire } = await import('node:module');
  const T = createRequire(import.meta.url)('../textos.js');
  for (const [idioma, t] of Object.entries(T)) {
    assert.ok(t.aviso && t.aviso.length > 40, idioma);
  }
  assert.equal(new Set(Object.values(T).map((t) => t.aviso)).size, 10, 'cada idioma con su texto');
});

test('incrustada en otra web: sale del marco y no enseña ni hace nada', () => {
  const marco = {};
  const p = abrir({ hash: '#c=ABCD-EFGH&l=es', enMarco: marco });
  assert.equal(marco.destino, 'https://rensi.example/vincular/#c=ABCD-EFGH&l=es');
  assert.equal(p.raiz.hidden, true);
  assert.equal(p.$('paso1').hidden, true);
  assert.equal(p.$('conectar').href, undefined);
  assert.deepEqual(p.cargados, [], 'no carga nada de Google');
  assert.equal(p.$('elegir').disabled, true);
});

test('incrustada en un marco aislado: se queda en blanco', () => {
  const p = abrir({ hash: '#c=ABCD-EFGH', enMarco: { bloquea: true } });
  assert.equal(p.raiz.hidden, true);
  assert.equal(p.$('conectar').href, undefined);
  assert.deepEqual(p.cargados, []);
});
