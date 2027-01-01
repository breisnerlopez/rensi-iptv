// Lo que se puede comprobar de la página sin abrirla: que no carga nada de
// fuera, que funciona con una política estricta, que no guarda nada sensible,
// y las reglas de accesibilidad que se ven en el código (tamaños, contraste,
// nombres). Lo que solo se ve en un teléfono está en
// test/companion_page/validacion-en-telefono.md.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import { leer, conectada, abrir } from './pagina.mjs';
import { crearTv, ref } from './tv.mjs';
import { nombreAccesible } from './dom.mjs';

const require = createRequire(import.meta.url);
const Enlace = require('../../assets/companion/enlace.js');

const RAIZ = new URL('../../assets/companion/', import.meta.url);
const MANIFIESTO = JSON.parse(leer('manifest.json'));
const archivos = Object.keys(MANIFIESTO.files);
const HTML = leer('index.html');
const CSS = leer('app.css');
const JS = { 'app.js': leer('app.js'), 'enlace.js': leer('enlace.js'), 'textos.js': leer('textos.js') };

test('una sola versión: manifiesto, version.json y la que lleva la página', () => {
  assert.equal(JSON.parse(leer('version.json')).v, MANIFIESTO.v);
  assert.equal(Enlace.VERSION, MANIFIESTO.v);
});

test('nada de fuera: ni CDN, ni fuentes, ni analítica; solo carátulas públicas', () => {
  for (const f of archivos) {
    const texto = leer('.' + f);
    const direcciones = [...texto.matchAll(/(?:https?:)?\/\/[a-z0-9.-]+\.[a-z]{2,}[^\s"'`)]*/gi)].map((m) => m[0]);
    const permitidas = f === '/app.js' ? ['https://image.tmdb.org/']
      : f === '/index.html' || f === '/icono.svg' ? ['http://www.w3.org/2000/svg'] : [];
    assert.deepEqual(direcciones.filter((d) => !permitidas.includes(d)), [], f);
    assert.doesNotMatch(texto, /@import|url\(\s*['"]?(?:https?:|\/\/)|@font-face/, f);
  }
  // Todo lo que el HTML carga es propio y está en el manifiesto.
  for (const m of HTML.matchAll(/\s(?:src|href)="([^"#][^"]*)"/g)) {
    assert.ok(archivos.includes(m[1]), `${m[1]} no está en el manifiesto`);
  }
});

test('funciona con una política estricta: nada en línea, nada que evalúe texto', () => {
  assert.doesNotMatch(HTML, /<script(?![^>]*\ssrc=)[^>]*>/, 'sin script en línea');
  assert.doesNotMatch(HTML, /<style|\sstyle=/, 'sin estilos en línea');
  assert.doesNotMatch(HTML, /\son[a-z]+=/, 'sin manejadores en línea');
  for (const [f, texto] of Object.entries(JS)) {
    assert.doesNotMatch(texto, /\beval\s*\(|new Function|innerHTML|outerHTML|insertAdjacentHTML|document\.write|\.style\b|setAttribute\('style'|srcdoc|javascript:/, f);
  }
});

test('en el navegador solo se guarda el idioma y una marca; nunca el pase ni lo escrito', () => {
  const todo = Object.values(JS).join('\n');
  assert.doesNotMatch(todo, /sessionStorage|indexedDB|document\.cookie|caches\.|serviceWorker/);
  const guardadas = new Set([...todo.matchAll(/guardar\('([^']+)'/g)].map((m) => m[1]));
  assert.deepEqual([...guardadas].sort(), ['rensi.idioma', 'rensi.pase']);
  assert.match(todo, /guardar\('rensi\.pase', '1'\)/, 'la marca es un 1, no el pase');
});

test('el secreto del QR solo se acepta con su forma y se quita de la dirección', () => {
  assert.equal(Enlace.leerSecreto('#s=' + 'Ab_-9'.repeat(5)), 'Ab_-9'.repeat(5));
  assert.equal(Enlace.leerSecreto('#x=1&s=' + 'a'.repeat(22)), 'a'.repeat(22));
  for (const malo of ['', '#', '#s=', '#s=corto', '#s=' + 'a'.repeat(65), '#s=<script>alert(1)</script>aaaaaaaa', '#s=' + 'a b'.repeat(8), '#' + 'x'.repeat(300)]) {
    assert.equal(Enlace.leerSecreto(malo), null, malo);
  }
  assert.equal(Enlace.limpiarCodigo(' 12-34 56x7'), '123456');
});

test('lo que llega de la TV se pinta como texto, nunca como HTML', async () => {
  const malo = '<img src=x onerror=alert(1)>';
  const tv = crearTv({ nombre: malo, video: { playing: true, pos: 0, dur: 10, rate: 1, title: malo }, campo: { label: malo, value: malo } });
  tv.seguir = [{ kind: 'vod', ref: ref('vod', 1), title: malo, st: malo }];
  const p = await conectada(tv);
  await p.pulsar('Buscar');
  assert.equal(p.documento.querySelectorAll('img').length, 0);
  assert.ok(p.texto().includes(malo), 'se ve tal cual, como texto');
});

test('el zoom del teléfono no está bloqueado', () => {
  const vista = /<meta name="viewport" content="([^"]+)"/.exec(HTML)[1];
  assert.doesNotMatch(vista, /user-scalable|maximum-scale/);
  assert.match(vista, /width=device-width/);
});

// ── CSS ─────────────────────────────────────────────────────────────────────

const sinComentarios = CSS.replace(/\/\*[\s\S]*?\*\//g, '');
const reglas = [...sinComentarios.matchAll(/([^{}]+)\{([^{}]*)\}/g)].map((m) => ({ selector: m[1].trim(), cuerpo: m[2] }));
const raiz = Object.fromEntries([...reglas.find((r) => r.selector === ':root').cuerpo.matchAll(/(--[\w-]+):\s*([^;]+);/g)].map((m) => [m[1], m[2].trim()]));

function luz(hex) {
  const n = parseInt(hex.slice(1), 16);
  const c = [n >> 16, (n >> 8) & 255, n & 255].map((v) => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}
const contraste = (a, b) => {
  const [x, y] = [luz(a), luz(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
};
const color = (nombre) => raiz['--' + nombre];

test('contraste: texto ≥ 4,5:1; bordes de campos, foco y marcas ≥ 3:1', () => {
  const texto = [
    ['texto', 'fondo'], ['texto', 'capa'], ['texto', 'capa-2'], ['texto', 'pulsado'],
    ['tenue', 'fondo'], ['tenue', 'capa'], ['tenue', 'capa-2'],
    ['acento', 'fondo'], ['acento', 'capa'], ['acento', 'capa-2'],
    ['sobre-acento', 'acento'],
    ['error', 'fondo'], ['error', 'capa'], ['error', 'capa-2'],
    ['aviso', 'fondo'], ['aviso', 'capa'], ['bien', 'capa'], ['bien', 'fondo'],
  ];
  for (const [a, b] of texto) {
    const c = contraste(color(a), color(b));
    assert.ok(c >= 4.5, `${a} sobre ${b}: ${c.toFixed(2)}`);
  }
  assert.ok(contraste(color('aviso'), '#2a2413') >= 4.5, 'advertencia');
  for (const [a, b] of [['borde', 'fondo'], ['borde', 'capa'], ['borde', 'capa-2'], ['acento', 'fondo'], ['acento', 'capa']]) {
    const c = contraste(color(a), color(b));
    assert.ok(c >= 3, `${a} sobre ${b}: ${c.toFixed(2)}`);
  }
});

test('la letra y las medidas siguen al tamaño de letra del teléfono', () => {
  // Ningún tamaño de letra fijo; los únicos px son el recorte para lector de
  // pantalla y el mínimo físico de las teclas.
  for (const r of reglas) {
    assert.doesNotMatch(r.cuerpo, /font(?:-size)?:[^;]*\dpx/, r.selector);
    if (r.selector === '.solo-lector') continue;
    const px = [...r.cuerpo.matchAll(/[\w-]+:\s*[^;]*\b\d+px[^;]*/g)].map((m) => m[0]);
    for (const d of px) assert.match(d, /^min-(?:width|height):\s*56px$/, `${r.selector} { ${d} }`);
  }
  // Y no se anula el «tamaño del texto» que el usuario puso en el navegador.
  assert.doesNotMatch(sinComentarios, /text-size-adjust/);
});

test('320 px con la letra al 200 %: nada tiene un ancho que no quepa', () => {
  // Con la letra al doble, 320 px son 10 rem. Ningún ancho fijo ni mínimo
  // pasa de 4,5 rem si no va acotado por el ancho de la pantalla.
  for (const r of reglas) {
    for (const m of r.cuerpo.matchAll(/(?:^|[;\s])((?:min-)?width|flex-basis|grid-template-columns):\s*([^;]+)/g)) {
      const valor = m[2];
      if (/\bmin\(|100%|\bvar\(--tecla\)/.test(valor)) continue;
      for (const n of valor.matchAll(/([\d.]+)rem/g)) {
        assert.ok(Number(n[1]) <= 4.5, `${r.selector} { ${m[1]}: ${valor} }`);
      }
    }
    if (r.selector !== '.solo-lector') {
      assert.doesNotMatch(r.cuerpo, /white-space:\s*nowrap|text-overflow/, `${r.selector}: el texto largo se parte, no se corta`);
    }
  }
  assert.match(raiz['--tecla'], /min\(5\.5rem, calc\(\(100vw - 4rem\) \/ 3\)\)/);
  // 3 teclas + 2 huecos de 0,5 rem + 2 rem de márgenes, a 320 px y 32 px por rem:
  const tecla = Math.min(5.5 * 32, (320 - 4 * 32) / 3);
  assert.ok(tecla >= 56, `tecla de ${tecla} px`);
  assert.ok(3 * tecla + 2 * 16 + 2 * 32 <= 320);
  assert.match(sinComentarios, /overflow-wrap:\s*anywhere/);
});

test('objetivos táctiles: 48 px como poco, 56 en la cruceta', () => {
  assert.equal(raiz['--toque'], '3rem');
  const de = (selector) => reglas.find((r) => r.selector === selector).cuerpo;
  for (const s of ['.boton', '.opcion', '.casilla', '.idioma', '.ahora-abrir']) assert.match(de(s), /min-height:\s*var\(--toque\)/, s);
  assert.match(de('.redondo'), /width:\s*var\(--toque\);\s*height:\s*var\(--toque\)/);
  assert.match(de('.tecla'), /min-width:\s*56px;\s*min-height:\s*56px/);
  assert.match(de('.pestana'), /min-height:\s*3\.5rem/);
  assert.match(de('.fila'), /min-height:\s*4\.5rem/);
  assert.match(de('#barra'), /height:\s*var\(--toque\)/);
});

test('derecha a izquierda: propiedades lógicas, sin izquierdas ni derechas fijas', () => {
  for (const r of reglas) {
    assert.doesNotMatch(r.cuerpo, /(?:margin|padding|border)-(?:left|right)\b|(?:^|[;\s])(?:left|right):|text-align:\s*(?:left|right)|float:/, r.selector);
  }
  assert.match(sinComentarios, /\[dir="rtl"\] \.gira/);
});

test('respeta «reducir movimiento» y el foco se ve', () => {
  assert.match(sinComentarios, /prefers-reduced-motion: reduce/);
  assert.match(sinComentarios, /:focus-visible\s*\{[^}]*outline:\s*0\.1875rem solid var\(--acento\)/);
  for (const r of reglas) {
    if (/outline:\s*none/.test(r.cuerpo)) assert.match(r.selector, /^(h1:focus, h2:focus|\.campo:focus-visible)$/, r.selector);
  }
  // El campo sin contorno propio lo enseña su caja.
  assert.match(sinComentarios, /\.campo-fila:focus-within\s*\{\s*border-color:\s*var\(--acento\)/);
});

// ── Nombres y papeles, con la página en marcha ─────────────────────────────

function revisar(p, donde) {
  for (const b of p.botones()) assert.ok(b.nombre.length > 0, `${donde}: botón sin nombre (${b.nodo.id || b.nodo.className})`);
  const campos = [...p.documento.querySelectorAll('input'), ...p.documento.querySelectorAll('select')].filter((c) => c.visible);
  for (const c of campos) {
    const rotulo = c.getAttribute('aria-label') ||
      (c.id && p.documento.querySelectorAll('label').find((l) => l.getAttribute('for') === c.id && l.textContent.trim())) ||
      (c.parentNode.tagName === 'LABEL' && c.parentNode.textContent.trim());
    assert.ok(rotulo, `${donde}: campo sin rótulo (${c.id})`);
  }
  for (const i of p.documento.querySelectorAll('img')) assert.ok(i.hasAttribute('alt'), `${donde}: imagen sin alt`);
  for (const s of p.documento.querySelectorAll('svg')) assert.equal(s.getAttribute('aria-hidden'), 'true', `${donde}: icono que el lector leería`);
}

test('lector de pantalla: todo botón y todo campo tiene nombre, en cada pantalla y en los 10 idiomas', async () => {
  for (const idioma of ['es', 'en', 'fr', 'de', 'pt', 'ru', 'tr', 'ar', 'hi', 'zh']) {
    const tv = crearTv({
      video: { playing: true, pos: 1000, dur: 90000, rate: 1, title: 'Alien', ref: ref('vod', 10), saved: false, next: true },
      campo: { label: 'Buscar', kind: 'search', submit: true, value: 'a' },
    });
    tv.seguir = [{ kind: 'vod', ref: ref('vod', 10), title: 'Alien', pos: 5, dur: 10, img: 'https://image.tmdb.org/t/p/w500/a.jpg' }];
    tv.pistas = { audio: [{ id: '1', lang: 'es' }, { id: '2' }], subs: [{ id: 's', lang: 'en' }] };
    const sinPase = await abrir({ tv: crearTv(), idiomas: [idioma] });
    revisar(sinPase, `${idioma}/código`);
    const p = await conectada(tv, 'web', { idiomas: [idioma] });
    assert.equal(p.documento.documentElement.getAttribute('lang'), idioma);
    for (const panel of ['escribir', 'buscar', 'mando']) {
      p.$('tab-' + panel).click();
      await p.avanzar(50);
      revisar(p, `${idioma}/${panel}`);
      assert.equal(p.documento.querySelectorAll('.pestana').filter((b) => b.getAttribute('aria-current') === 'page').length, 1);
    }
    p.$('ahora-abrir').click();
    revisar(p, `${idioma}/vídeo`);
    for (const id of ['v-audio', 'v-subs', 'v-velocidad', 'v-detener']) {
      p.$(id).click();
      await p.avanzar(50);
      revisar(p, `${idioma}/${id}`);
      assert.ok(nombreAccesible(p.$('hoja-titulo')).length > 0);
      assert.equal(p.documento.activeElement, p.$('hoja-titulo'), 'el foco entra en la hoja');
      p.$('hoja-cerrar').click();
    }
    p.$('video-cerrar').click();
    p.$('abrir-menu').click();
    revisar(p, `${idioma}/menú`);
  }
});

test('lo que cambia solo se anuncia: regiones de estado y de alerta', () => {
  for (const id of ['conexion', 'nota', 'buscar-estado', 'escribir-espera', 'video-estado', 'clave-estado']) {
    assert.match(HTML, new RegExp(`id="${id}"[^>]*role="status"`), id);
  }
  for (const id of ['alerta', 'codigo-error']) assert.match(HTML, new RegExp(`id="${id}"[^>]*role="alert"`), id);
  assert.equal((HTML.match(/class="hoja-alerta error" role="alert"/g) || []).length, 2, 'cada hoja tiene su alerta');
  assert.match(HTML, /<dialog id="hoja"[^>]*aria-labelledby="hoja-titulo"/);
  assert.match(HTML, /<dialog id="video"[^>]*aria-labelledby="video-titulo"/);
  assert.match(HTML, /class="cruceta" dir="ltr"/);
});

test('todo archivo de la página existe y el paquete no lleva nada más', () => {
  const enDisco = fs.readdirSync(RAIZ, { recursive: true, withFileTypes: true })
    .filter((e) => e.isFile()).map((e) => '/' + (e.parentPath || e.path).slice(fs.realpathSync(RAIZ).length + 1).split('/').filter(Boolean).concat(e.name).join('/'));
  assert.deepEqual(enDisco.filter((f) => f !== '/manifest.json').sort(), [...archivos].sort());
});
