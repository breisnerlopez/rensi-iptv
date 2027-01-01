// La página entera (index.html + app.js) contra un documento simulado. No
// sustituye a la prueba en un teléfono: comprueba el recorrido.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const leer = (f) => fs.readFileSync(new URL(`../${f}`, import.meta.url), 'utf8');
const HTML = leer('index.html');

class Nodo {
  constructor(etiqueta, atributos = {}) {
    this.tagName = etiqueta.toUpperCase();
    this.atributos = { ...atributos };
    this.hidden = 'hidden' in atributos;
    this.textContent = '';
    this.oyentes = {};
  }
  getAttribute(n) { return this.atributos[n] ?? null; }
  setAttribute(n, v) { this.atributos[n] = String(v); }
  removeAttribute(n) { delete this.atributos[n]; }
  addEventListener(tipo, f) { (this.oyentes[tipo] ||= []).push(f); }
  click() { (this.oyentes.click || []).forEach((f) => f({})); }
  // Quien escriba HTML en la página rompe la prueba.
  set innerHTML(_) { throw new Error('la página no escribe HTML'); }
}

/** Monta la página como la vería un navegador con esa dirección e idiomas. */
function abrir({ hash = '', idiomas = ['es-ES'], portapapeles = 'va', enMarco = false } = {}) {
  const nodos = [];
  for (const m of HTML.matchAll(/<(\w+)((?:\s+[\w-]+(?:="[^"]*")?)*)\s*>/g)) {
    const atributos = {};
    for (const a of m[2].matchAll(/([\w-]+)(?:="([^"]*)")?/g)) atributos[a[1]] = a[2] ?? '';
    if (atributos.id || 'data-t' in atributos) nodos.push(new Nodo(m[1], atributos));
  }
  const estado = { copiado: [], prohibido: [], oyentes: {} };
  const raiz = new Nodo('html');
  const prohibido = (nombre) => new Proxy(function () {}, {
    get: () => { estado.prohibido.push(nombre); throw new Error(`${nombre}: la página no lo usa`); },
    apply: () => { estado.prohibido.push(nombre); throw new Error(`${nombre}: la página no lo usa`); },
  });
  const ventana = {
    location: { hash, pathname: '/rensi-iptv/invitar/', search: '', href: 'https://ejemplo.invalid/rensi-iptv/invitar/' + hash },
    addEventListener: (tipo, f) => { (estado.oyentes[tipo] ||= []).push(f); },
    localStorage: prohibido('localStorage'),
    sessionStorage: prohibido('sessionStorage'),
    fetch: prohibido('fetch'),
    XMLHttpRequest: prohibido('XMLHttpRequest'),
  };
  ventana.self = ventana;
  ventana.window = ventana;
  ventana.top = enMarco ? { location: null } : ventana;
  const documento = {
    documentElement: raiz,
    title: '',
    getElementById: (id) => nodos.find((n) => n.atributos.id === id) || null,
    querySelectorAll: (sel) => {
      assert.equal(sel, '[data-t]');
      return nodos.filter((n) => 'data-t' in n.atributos);
    },
    get cookie() { estado.prohibido.push('cookie'); return ''; },
    set cookie(_) { estado.prohibido.push('cookie'); },
  };
  const navegador = {
    languages: idiomas,
    clipboard: portapapeles === 'no hay' ? undefined : {
      writeText: (texto) => portapapeles === 'va'
        ? (estado.copiado.push(texto), Promise.resolve())
        : Promise.reject(new Error('denegado')),
    },
  };
  ventana.document = documento;
  ventana.navigator = navegador;
  const contexto = vm.createContext({ window: ventana, self: ventana, document: documento, navigator: navegador });
  for (const m of HTML.matchAll(/<script src="([^"]+)"><\/script>/g)) {
    vm.runInContext(leer(m[1]), contexto, { filename: m[1] });
  }
  const $ = (id) => documento.getElementById(id);
  return {
    $, estado, raiz, documento, ventana,
    ir(nuevo) { ventana.location.hash = nuevo; (estado.oyentes.hashchange || []).forEach((f) => f({})); },
    texto: (clave) => nodos.find((n) => n.atributos['data-t'] === clave).textContent,
  };
}

const T = (await import('node:module')).createRequire(import.meta.url)('../textos.js');
const tic = () => new Promise((r) => setImmediate(r));

test('con invitación: el código en grande, el enlace a la app y el aviso', () => {
  const p = abrir({ hash: '#K7QM2XRD9ABC' });
  assert.equal(p.$('con-codigo').hidden, false);
  assert.equal(p.$('sin-codigo').hidden, true);
  assert.equal(p.$('codigo').textContent, 'K7QM-2XRD-9ABC');
  assert.equal(p.$('codigo').getAttribute('aria-label'), 'K 7 Q M 2 X R D 9 A B C');
  assert.equal(p.$('abrir').getAttribute('href'), 'rensi://grupo?c=K7QM2XRD9ABC');
  assert.equal(p.$('abrir').textContent, 'Abrir en Rensi');
  assert.match(p.texto('aviso'), /alguien que conoces/);
  assert.match(p.texto('pasos'), /«Mi grupo» y «Unirme con un código»/);
  assert.equal(p.raiz.lang, 'es');
  assert.equal(p.raiz.dir, 'ltr');
  assert.equal(p.documento.title, 'Rensi IPTV · Invitación a un grupo de Rensi');
  assert.deepEqual(p.estado.prohibido, []);
});

test('sin invitación: lo dice y no ofrece abrir nada', () => {
  const p = abrir();
  assert.equal(p.$('con-codigo').hidden, true);
  assert.equal(p.$('sin-codigo').hidden, false);
  assert.equal(p.$('problema').textContent, T.es.sinCodigo);
  assert.equal(p.$('abrir').getAttribute('href'), null);
  assert.equal(p.texto('pideOtro'), T.es.pideOtro);
});

test('con algo que no es un código: lo dice, y nada de la dirección llega a la página', () => {
  for (const hash of ['#K7QM', '#K7QM2XRD', '#<img src=x onerror=alert(1)>', '#javascript:alert(1)', '#K7QM2XRD9ABC&x=<b>']) {
    const p = abrir({ hash });
    assert.equal(p.$('sin-codigo').hidden, false, hash);
    assert.equal(p.$('problema').textContent, T.es.malCodigo);
    assert.equal(p.$('codigo').textContent, '');
    assert.equal(p.$('abrir').getAttribute('href'), null);
  }
});

test('copiar: copia el código como se enseña y lo dice', async () => {
  const p = abrir({ hash: '#k7qm-2xrd-9abc' });
  p.$('copiar').click();
  await tic();
  assert.deepEqual(p.estado.copiado, ['K7QM-2XRD-9ABC']);
  assert.equal(p.$('estado').textContent, T.es.copiado);
});

test('copiar: si el navegador no deja o no sabe, se dice y hay salida a mano', async () => {
  for (const portapapeles of ['denegado', 'no hay']) {
    const p = abrir({ hash: '#K7QM2XRD9ABC', portapapeles });
    p.$('copiar').click();
    await tic();
    assert.equal(p.$('estado').textContent, T.es.noCopia, portapapeles);
  }
});

test('otra invitación en la misma pestaña sustituye a la anterior', () => {
  const p = abrir({ hash: '#K7QM2XRD9ABC' });
  p.ir('#AAAA-BBBB-CCCC');
  assert.equal(p.$('codigo').textContent, 'AAAA-BBBB-CCCC');
  assert.equal(p.$('abrir').getAttribute('href'), 'rensi://grupo?c=AAAABBBBCCCC');
  p.ir('#nada');
  assert.equal(p.$('con-codigo').hidden, true);
  assert.equal(p.$('abrir').getAttribute('href'), null);
});

test('los diez idiomas: todo rotulado, y el árabe de derecha a izquierda', () => {
  for (const idioma of Object.keys(T)) {
    const p = abrir({ hash: '#K7QM2XRD9ABC', idiomas: [idioma] });
    assert.equal(p.raiz.lang, idioma);
    assert.equal(p.raiz.dir, idioma === 'ar' ? 'rtl' : 'ltr');
    for (const clave of Object.keys(T[idioma])) {
      if (['copiado', 'noCopia', 'sinCodigo', 'malCodigo'].includes(clave)) continue;
      assert.equal(p.texto(clave), T[idioma][clave], `${idioma}.${clave} no está en la página`);
    }
    // El código se lee igual en todos.
    assert.equal(p.$('codigo').textContent, 'K7QM-2XRD-9ABC');
  }
  assert.equal(abrir({ idiomas: ['ja-JP'] }).raiz.lang, 'en');
});

test('dentro de un marco ajeno la página no enseña nada', () => {
  const p = abrir({ hash: '#K7QM2XRD9ABC', enMarco: true });
  assert.equal(p.raiz.hidden, true);
  assert.equal(p.$('codigo').textContent, '');
});

test('la página no carga nada de fuera ni lleva código en línea', () => {
  const csp = HTML.match(/Content-Security-Policy" content="([^"]+)"/)[1];
  assert.match(csp, /default-src 'none'/);
  assert.match(csp, /script-src 'self'(;|$)/);
  assert.match(csp, /style-src 'self'(;|$)/);
  assert.match(csp, /form-action 'none'/);
  assert.match(csp, /base-uri 'none'/);
  assert.ok(!/unsafe/.test(csp));
  assert.ok(!/https?:\/\//.test(HTML.replace(/<!--[\s\S]*?-->/g, '')), 'ninguna dirección de fuera');
  assert.ok(!/<script(?![^>]*\ssrc=)/.test(HTML), 'ningún script en línea');
  assert.ok(!/\sstyle="|\son\w+="/.test(HTML), 'ni estilos ni manejadores en línea');
  assert.match(HTML, /name="robots" content="noindex"/);
  assert.match(HTML, /name="referrer" content="no-referrer"/);
  for (const f of ['app.js', 'logica.js']) {
    // Solo el código: los comentarios sí nombran lo que no se hace.
    const js = leer(f).replace(/^\s*\/\/.*$/gm, '');
    for (const malo of ['innerHTML', 'outerHTML', 'document.write', 'eval(', 'fetch(', 'XMLHttpRequest',
      'localStorage', 'sessionStorage', 'cookie', 'sendBeacon', 'import(']) {
      assert.ok(!js.includes(malo), `${f} usa ${malo}`);
    }
  }
  assert.ok(!/@import|url\(/.test(leer('estilo.css')), 'el estilo no carga nada');
});
