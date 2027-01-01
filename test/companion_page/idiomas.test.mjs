// Los textos de la página: diez idiomas completos y coherentes, sin palabras
// de máquina, sin frases fuera de los archivos de idioma, y las mismas frases
// que la app del móvil donde dicen lo mismo.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { leer } from './pagina.mjs';
import { leerHtml, textoVisible } from './dom.mjs';

const require = createRequire(import.meta.url);
const Textos = require('../../assets/companion/textos.js');

const IDIOMAS = ['es', 'en', 'fr', 'de', 'pt', 'ru', 'tr', 'ar', 'hi', 'zh'];
const juegos = Object.fromEntries(IDIOMAS.map((l) => [l, JSON.parse(leer(`i18n/${l}.json`))]));
const claves = Object.keys(juegos.es).sort();
const HTML = leer('index.html');
const JS = ['app.js', 'textos.js', 'enlace.js'].map(leer).join('\n');

/** Dónde cierra la llave abierta en `desde`. */
function cierre(texto, desde) {
  let hondo = 0;
  for (let i = desde; i < texto.length; i++) {
    if (texto[i] === '{') hondo++;
    else if (texto[i] === '}' && --hondo === 0) return i;
  }
  return texto.length;
}

/** Los huecos de una frase: `{device}`, y la variable de un plural (y los de sus ramas). */
function huecos(frase, fuera = new Set()) {
  for (let i = frase.indexOf('{'); i >= 0; i = frase.indexOf('{', i)) {
    const fin = cierre(frase, i);
    const dentro = frase.slice(i + 1, fin);
    const plural = /^\s*(\w+)\s*,\s*plural\s*,([\s\S]*)$/.exec(dentro);
    if (plural) {
      fuera.add(plural[1]);
      const ramas = plural[2];
      for (let k = ramas.indexOf('{'); k >= 0; k = ramas.indexOf('{', k)) {
        const f = cierre(ramas, k);
        huecos(ramas.slice(k + 1, f), fuera);
        k = f + 1;
      }
    } else {
      fuera.add(dentro.trim());
    }
    i = fin + 1;
  }
  return [...fuera].sort();
}

test('la página ofrece los mismos diez idiomas que la app', () => {
  assert.deepEqual(Textos.CODIGOS, IDIOMAS);
  const enDisco = fs.readdirSync(new URL('../../assets/companion/i18n/', import.meta.url)).sort();
  assert.deepEqual(enDisco, IDIOMAS.map((l) => `${l}.json`).sort());
});

test('los diez idiomas tienen las mismas claves, ninguna vacía', () => {
  for (const l of IDIOMAS) {
    assert.deepEqual(Object.keys(juegos[l]).sort(), claves, l);
    for (const k of claves) {
      assert.equal(typeof juegos[l][k], 'string', `${l}.${k}`);
      assert.ok(juegos[l][k].trim().length > 0, `${l}.${k} vacía`);
      assert.equal(juegos[l][k], juegos[l][k].trim(), `${l}.${k} con espacios sobrantes`);
    }
  }
});

test('cada frase tiene los mismos huecos en todos los idiomas', () => {
  for (const k of claves) {
    const ref = huecos(juegos.es[k]);
    for (const l of IDIOMAS) assert.deepEqual(huecos(juegos[l][k]), ref, `${l}.${k}`);
  }
});

test('toda frase se compone sin dejar llaves a la vista, con cualquier número', () => {
  const valores = { device: 'Salón', field: 'Buscar', query: 'dune', time: '1:02', season: 2, episode: 3, n: 4, percent: 50, position: '1:00', total: '2:00' };
  for (const l of IDIOMAS) {
    const t = Textos.crear(l, juegos[l], juegos.en);
    for (const k of claves) {
      for (const count of [0, 1, 2, 3, 5, 11, 21, 100]) {
        const frase = t.t(k, { ...valores, count });
        assert.ok(frase.length > 0, `${l}.${k}`);
        assert.doesNotMatch(frase, /[{}]/, `${l}.${k} → ${frase}`);
        assert.doesNotMatch(frase, /undefined|null|NaN/, `${l}.${k} → ${frase}`);
      }
    }
  }
});

test('plurales: cada idioma con sus formas (ruso y árabe tienen varias)', () => {
  const de = (l, n) => Textos.crear(l, juegos[l], juegos.en).t('results_count', { count: n });
  assert.equal(de('es', 0), 'Sin resultados');
  assert.equal(de('es', 1), '1 resultado');
  assert.equal(de('es', 7), '7 resultados');
  assert.equal(de('en', 1), '1 result');
  assert.notEqual(de('ru', 2), de('ru', 5).replace('5', '2'), 'ruso: 2 y 5 no llevan la misma forma');
  assert.notEqual(de('ar', 2), de('ar', 11));
});

test('un idioma sin una clave usa el inglés; si no existe, cadena vacía (nunca la clave)', () => {
  const t = Textos.crear('fr', { tab_search: 'Rechercher' }, juegos.en);
  assert.equal(t.t('tab_search'), 'Rechercher');
  assert.equal(t.t('retry'), juegos.en.retry);
  assert.equal(t.t('no_existe'), '');
});

test('toda clave que la página pide existe, y no sobra ninguna', () => {
  const pedidas = new Set();
  for (const m of HTML.matchAll(/data-t(?:-label|-ph)?="([\w]+)"/g)) pedidas.add(m[1]);
  for (const m of JS.matchAll(/\bt\('([\w]+)'/g)) pedidas.add(m[1]);
  for (const k of pedidas) assert.ok(k in juegos.es, `falta la frase «${k}»`);
  // «Sin JavaScript» no puede salir del archivo de idioma (no hay script que
  // lo lea): va escrito en el HTML, y tiene que ser la misma frase.
  for (const l of IDIOMAS) assert.ok(HTML.includes(`<p lang="${l}"${l === 'ar' ? ' dir="rtl"' : ''}>${juegos[l].no_script}</p>`), `noscript ${l}`);
  // Las que se eligen por tabla aparecen en el código como literal.
  for (const k of claves) {
    if (k === 'no_script') continue;
    assert.ok(pedidas.has(k) || JS.includes(`'${k}'`), `la frase «${k}» no se usa`);
  }
});

test('ninguna frase vive en el HTML ni en el JS', () => {
  // HTML: antes de que corra el script no hay más texto que el de «sin JavaScript».
  const documento = leerHtml(HTML);
  assert.equal(textoVisible(documento), '');
  assert.doesNotMatch(HTML, /\s(?:aria-label|placeholder|title|alt)="[^"]+"/, 'rótulos solo por data-t*');
  // JS: sin comentarios, ninguna cadena con dos palabras seguidas.
  const clases = new Set([...leer('app.css').matchAll(/\.([a-z][\w-]*)/g)].map((m) => m[1]));
  for (const f of ['app.js', 'enlace.js']) {
    const sinComentarios = leer(f).replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:'"])\/\/.*$/gm, '$1');
    const frases = [...sinComentarios.matchAll(/'((?:[^'\\\n]|\\.)*)'/g)].map((m) => m[1])
      .filter((s) => /\p{L}{3,}\s+\p{L}{2,}/u.test(s))
      // Listas de clases de CSS y la directiva del lenguaje no son frases.
      .filter((s) => s !== 'use strict' && !s.split(' ').every((c) => clases.has(c)));
    assert.deepEqual(frases, [], f);
  }
});

test('vocabulario: nada de servidor, puerto, IP, token, sesión, certificado ni emparejar', () => {
  const prohibidas = {
    es: /servidor|puerto|\bIP\b|token|sesi[oó]n|certificado|emparej|vincul/i,
    en: /\bserver|\bport\b|\bIP\b|token|session|certificate|\bpair/i,
    fr: /serveur|\bport\b|\bIP\b|token|jeton|session|certificat|appair|jumel/i,
    de: /server|\bport\b|\bIP\b|token|sitzung|zertifikat|koppel|pairing/i,
    pt: /servidor|\bporta\b|\bIP\b|token|sess[aã]o|certificado|emparelh/i,
  };
  for (const l of IDIOMAS) {
    const regla = prohibidas[l] || /\bIP\b|token|https?:|:\/\/|\bserver\b|\bport\b/i;
    for (const k of claves) assert.doesNotMatch(juegos[l][k], regla, `${l}.${k}: ${juegos[l][k]}`);
  }
});

test('siempre «la misma wifi», con una sola forma de escribirlo', () => {
  for (const k of claves) {
    assert.doesNotMatch(juegos.es[k], /wi-?fi/i.test(juegos.es[k]) ? /Wi-Fi|WiFi|red local|la red\b/ : /^$/, `es.${k}`);
    assert.doesNotMatch(juegos.es[k], /red wifi|misma red|red de casa/i, `es.${k}`);
  }
});

test('los textos exactos del alcance de producción', () => {
  const es = juegos.es;
  assert.equal(es.paste_warning, 'Lo que pegues aquí viaja sin cifrar por tu wifi. Para claves, usa la app Rensi.');
  assert.equal(es.no_tv, 'No encuentro la TV. Comprueba que está encendida y que el móvil sigue en la misma wifi.');
  assert.equal(es.err_unreachable, 'La TV no responde');
  assert.ok(`${es.expired_title}. ${es.expired_body}`.startsWith('Este código caducó. Escanea el de la pantalla'));
  assert.equal(es.locked_title, 'Desbloquea en la TV');
  assert.equal(es.forgotten_title, 'Vuelve a escanear');
  assert.equal(es.reconnecting, 'Reconectando…');
  assert.deepEqual([es.tab_write, es.tab_search, es.tab_remote], ['Escribir', 'Buscar', 'Mando']);
  assert.deepEqual([es.watch, es.opening, es.opened], ['Ver en la TV', 'Abriendo en la TV…', 'Ya está en la TV']);
  assert.deepEqual([es.detail, es.later], ['Abrir ficha', 'Ver después']);
});

test('mismas frases que la app del móvil donde dicen lo mismo', (t) => {
  const carpeta = new URL('../../lib/l10n/src/companion_app/', import.meta.url);
  // La clave de la app es `mtv_<clave>`, salvo estas; y estas otras dicen
  // cosas distintas a propósito (la página no sabe el nombre de la TV).
  const otroNombre = { code_label: 'mtv_pin_label', code_wrong: 'mtv_pin_wrong', code_connect: 'mtv_pin_connect' };
  const propias = new Set(['stop_body', 'connecting', 'off_title', 'write_secret']);
  let comparadas = 0;
  for (const l of IDIOMAS) {
    const ruta = new URL(`${l}.arb`, carpeta);
    const app = JSON.parse(fs.readFileSync(ruta, 'utf8'));
    for (const k of claves) {
      if (propias.has(k)) continue;
      const suya = app[otroNombre[k] || `mtv_${k}`];
      if (suya === undefined) continue;
      assert.equal(juegos[l][k], suya, `${l}.${k} difiere de la app`);
      comparadas++;
    }
  }
  assert.ok(comparadas > 500, `solo se compararon ${comparadas}`);
});

test('nombres legibles de pistas y de idiomas', () => {
  const es = Textos.crear('es', juegos.es, juegos.en);
  assert.equal(Textos.nombreDePista({ id: '1', lang: 'spa', ch: 6 }, 1, es), 'Español · 5.1');
  assert.equal(Textos.nombreDePista({ id: '2', lang: 'en-US' }, 2, es), 'Inglés (Estados Unidos)'.replace('Inglés (Estados Unidos)', Textos.nombreDeIdioma('en-US', 'es')));
  assert.equal(Textos.nombreDePista({ id: '3', lang: 'und' }, 3, es), 'Pista 3');
  assert.equal(Textos.nombreDePista({ id: '4', lang: 'qqq' }, 4, es), 'Pista 4');
  assert.equal(Textos.nombreDePista({ id: '5', title: 'Comentarios', lang: 'spa', ch: 2 }, 5, es), 'Comentarios · 2.0');
  assert.equal(Textos.nombreDeIdioma('fre', 'en'), 'French');
  assert.equal(Textos.reloj(3723000), '1:02:03');
  assert.equal(Textos.reloj(65000), '1:05');
  assert.equal(Textos.reloj(-5), '0:00');
});

test('elegir idioma: el guardado, el del teléfono, o inglés', () => {
  assert.equal(Textos.elegir(['pt-BR', 'en'], null), 'pt');
  assert.equal(Textos.elegir(['ja', 'zh-Hans-CN'], null), 'zh');
  assert.equal(Textos.elegir(['ja'], null), 'en');
  assert.equal(Textos.elegir(['es'], 'ar'), 'ar');
  assert.equal(Textos.elegir(['es'], 'xx'), 'es');
  assert.equal(Textos.sentido('ar'), 'rtl');
  assert.equal(Textos.sentido('hi'), 'ltr');
  assert.deepEqual(Object.keys(Textos.REINTENTAR).sort(), [...IDIOMAS].sort());
});

test('los JSON de la página son los que salen de los arb de la app (tool/companion_i18n.py)', () => {
  // El generador es la única fuente: si alguien cambia un `mtv_*` de la app o
  // toca un JSON a mano, esto falla y dice qué claves.
  const raiz = fileURLToPath(new URL('../../', import.meta.url));
  const r = spawnSync('python3', ['tool/companion_i18n.py', '--check'], { cwd: raiz, encoding: 'utf8' });
  assert.equal(r.error, undefined, `no se pudo ejecutar python3: ${r.error}`);
  assert.equal(r.status, 0, r.stderr || r.stdout);
});

test('el generador detecta un JSON que no coincide', (t) => {
  // Sobre una copia: los archivos de verdad los leen otras pruebas a la vez.
  const raiz = fileURLToPath(new URL('../../', import.meta.url));
  const copia = fs.mkdtempSync(path.join(os.tmpdir(), 'companion-i18n-'));
  t.after(() => fs.rmSync(copia, { recursive: true, force: true }));
  for (const l of IDIOMAS) fs.copyFileSync(path.join(raiz, 'assets/companion/i18n', `${l}.json`), path.join(copia, `${l}.json`));
  const comprobar = () => spawnSync('python3', ['tool/companion_i18n.py', '--check'],
    { cwd: raiz, encoding: 'utf8', env: { ...process.env, COMPANION_I18N_DIR: copia } });
  assert.equal(comprobar().status, 0);
  const fr = path.join(copia, 'fr.json');
  fs.writeFileSync(fr, fs.readFileSync(fr, 'utf8').replace(juegos.fr.retry, juegos.fr.retry + '!'));
  const r = comprobar();
  assert.equal(r.status, 1);
  assert.match(r.stderr, /fr: retry/);
});

test('solo se descarga el idioma en uso; el inglés, solo si el suyo no llega', async () => {
  const { crearTv } = await import('./tv.mjs');
  const { abrir } = await import('./pagina.mjs');
  const pedidos = (tv) => {
    const lista = [];
    const f = tv.fetch;
    tv.fetch = (ruta, ...resto) => { if (String(ruta).startsWith('/i18n/')) lista.push(String(ruta)); return f(ruta, ...resto); };
    return lista;
  };
  let tv = crearTv();
  let lista = pedidos(tv);
  let p = await abrir({ tv, idiomas: ['hi-IN'] });
  await p.avanzar(500);
  assert.deepEqual(lista, ['/i18n/hi.json']);
  assert.equal(p.documento.documentElement.getAttribute('lang'), 'hi');

  // Su idioma no llega: inglés, y la página lo declara como inglés.
  tv = crearTv();
  lista = [];
  const f = tv.fetch;
  tv.fetch = (ruta, ...resto) => {
    if (String(ruta).startsWith('/i18n/')) lista.push(String(ruta));
    if (String(ruta) === '/i18n/hi.json') return Promise.reject(new TypeError('Failed to fetch'));
    return f(ruta, ...resto);
  };
  p = await abrir({ tv, idiomas: ['hi-IN'] });
  await p.avanzar(500);
  assert.deepEqual(lista, ['/i18n/hi.json', '/i18n/en.json']);
  assert.equal(p.documento.documentElement.getAttribute('lang'), 'en');
  assert.match(p.texto(), new RegExp(juegos.en.code_connect));
});
