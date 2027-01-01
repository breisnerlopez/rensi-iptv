// node --test docs/vincular/prueba/
import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const L = require('../logica.js');
const T = require('../textos.js');

test('fragmento: código e idioma', () => {
  assert.deepEqual(L.leerFragmento('#c=ABCD-EFGH&l=es'), { codigo: 'ABCD-EFGH', idioma: 'es' });
  assert.deepEqual(L.leerFragmento('#l=DE'), { codigo: null, idioma: 'de' });
  assert.deepEqual(L.leerFragmento(''), { codigo: null, idioma: null });
  assert.deepEqual(L.leerFragmento(undefined), { codigo: null, idioma: null });
  assert.equal(L.leerFragmento('#c=BCDFGHJK').codigo, 'BCDFGHJK');
});

test('fragmento: lo que no tiene forma de código se ignora', () => {
  for (const malo of [
    '#c=<script>alert(1)</script>',
    '#c=ABCD-EFGH%22%20onload%3D',
    '#c=https://malo.example',
    '#c=A',
    '#c=ABCD-EFGH-IJKL-MNOP',
    '#c=' + 'A'.repeat(300),
    '#c=ABCD EFGH',
    '#l=español',
    '#l=e',
  ]) {
    const r = L.leerFragmento(malo);
    assert.equal(r.codigo, null, malo);
    assert.equal(r.idioma, null, malo);
  }
});

test('idioma: el pedido, el del navegador o inglés', () => {
  const hay = Object.keys(T);
  assert.equal(L.elegirIdioma('fr', ['es-ES'], hay, 'en'), 'fr');
  assert.equal(L.elegirIdioma('xx', ['pt-BR', 'es'], hay, 'en'), 'pt');
  assert.equal(L.elegirIdioma(null, ['ja-JP', 'zh-Hans-CN'], hay, 'en'), 'zh');
  assert.equal(L.elegirIdioma(null, ['ja'], hay, 'en'), 'en');
  assert.equal(L.elegirIdioma(null, undefined, hay, 'en'), 'en');
  assert.equal(L.elegirIdioma(null, [undefined, 'AR'], hay, 'en'), 'ar');
});

test('la dirección de Google lleva el código puesto y nada más', () => {
  assert.equal(L.direccionGoogle('ABCD-EFGH'), 'https://www.google.com/device?user_code=ABCD-EFGH');
  assert.equal(L.direccionGoogle(null), 'https://www.google.com/device');
  const u = new URL(L.direccionGoogle('ABCD-EFGH'));
  assert.equal(u.origin, 'https://www.google.com');
  assert.deepEqual([...u.searchParams.keys()], ['user_code']);
});

test('configuración: qué falta', () => {
  const bien = { clientId: '123456-abc123.apps.googleusercontent.com', appId: '123456789012', apiKey: '' };
  assert.deepEqual(L.faltaConfigurar(bien), []);
  assert.deepEqual(L.faltaConfigurar({ ...bien, apiKey: 'A'.repeat(39) }), []);
  assert.deepEqual(L.faltaConfigurar({}), ['clientId', 'appId']);
  assert.deepEqual(L.faltaConfigurar(undefined), ['clientId', 'appId']);
  assert.deepEqual(L.faltaConfigurar({ ...bien, clientId: 'x.apps.googleusercontent.com.malo.example' }), ['clientId']);
  assert.deepEqual(L.faltaConfigurar({ ...bien, appId: 'mi-proyecto' }), ['appId']);
  assert.deepEqual(L.faltaConfigurar({ ...bien, apiKey: 'corta' }), ['apiKey']);
});

test('el config.js del repositorio va vacío: ni identificadores ni claves', () => {
  const ventana = {};
  new Function('window', require('node:fs').readFileSync(new URL('../config.js', import.meta.url), 'utf8'))(ventana);
  assert.deepEqual(ventana.RENSI_VINCULAR, { clientId: '', apiKey: '', appId: '' });
});

const CARPETA = 'application/vnd.google-apps.folder';
const doc = (id, name, mimeType, type) => ({ id, name, mimeType, type });

test('selector: archivos', () => {
  const r = L.repartir([
    doc('1', 'Night Harbor (2019).mkv', 'video/x-matroska', 'video'),
    doc('2', 'Night Harbor (2019).es.srt', 'application/x-subrip', 'document'),
    doc('3', 'Sin tipo.MKV', 'application/octet-stream', 'file'),
    doc('4', 'notas.txt', 'text/plain', 'document'),
    doc('1', 'Night Harbor (2019).mkv', 'video/x-matroska', 'video'),
    null,
    {},
  ]);
  assert.deepEqual(r.videos, ['Night Harbor (2019).mkv', 'Sin tipo.MKV']);
  assert.deepEqual(r.subtitulos, ['Night Harbor (2019).es.srt']);
  assert.deepEqual(r.otros, ['notas.txt']);
  assert.deepEqual(r.carpetas, []);
  assert.deepEqual(L.resumen(T.es, r, 4), ['Archivos compartidos con Rensi: 4. Mira la tele.']);
});

test('selector: una carpeta no cuenta y se avisa', () => {
  const soloCarpeta = L.repartir([doc('c', 'Películas', CARPETA, 'folder')]);
  assert.deepEqual(soloCarpeta.carpetas, ['Películas']);
  assert.deepEqual(L.resumen(T.es, soloCarpeta, 0), [T.es.carpetas]);
  // Por tipo aunque falte el MIME, y un «.mkv» en el nombre no la hace vídeo.
  assert.equal(L.esCarpeta({ id: 'x', type: 'folder' }), true);
  assert.equal(L.esVideo(doc('c', 'Serie.mkv', CARPETA, 'folder')), false);
  const mezcla = L.repartir([
    doc('c', 'Películas', CARPETA, 'folder'),
    doc('1', 'a.mp4', 'video/mp4', 'video'),
  ]);
  assert.deepEqual(L.resumen(T.es, mezcla, 1), [
    'Archivos compartidos con Rensi: 1. Mira la tele.',
    T.es.carpetas,
  ]);
});

test('selector: nada marcado', () => {
  assert.deepEqual(L.resumen(T.es, L.repartir([]), 0), [T.es.nada]);
  assert.deepEqual(L.resumen(T.es, L.repartir(undefined), 0), [T.es.nada]);
});

test('elegir en varias tandas suma sin repetir ni contar carpetas', () => {
  let ids = L.acumular([], [doc('1', 'a.mp4', 'video/mp4'), doc('c', 'C', CARPETA)]);
  ids = L.acumular(ids, [doc('1', 'a.mp4', 'video/mp4'), doc('2', 'b.mp4', 'video/mp4')]);
  assert.deepEqual(ids, ['1', '2']);
});

test('fallos de Google: ventana bloqueada, cancelado, otro', () => {
  assert.equal(L.motivo(T.es, { type: 'popup_failed_to_open' }), T.es.errorVentana);
  assert.equal(L.motivo(T.es, { type: 'popup_closed' }), T.es.errorCancelado);
  assert.equal(L.motivo(T.es, { error: 'access_denied' }), T.es.errorCancelado);
  assert.equal(L.motivo(T.es, { error: 'server_error' }), T.es.errorGoogle);
  assert.equal(L.motivo(T.es, undefined), T.es.errorGoogle);
});

test('textos: los diez idiomas, mismas claves y marcadores, nada vacío', () => {
  assert.deepEqual(Object.keys(T).sort(), ['ar', 'de', 'en', 'es', 'fr', 'hi', 'pt', 'ru', 'tr', 'zh']);
  const claves = Object.keys(T.es).sort();
  const marcas = (s) => (s.match(/\{\w+\}/g) || []).sort().join();
  for (const [idioma, t] of Object.entries(T)) {
    assert.deepEqual(Object.keys(t).sort(), claves, idioma);
    for (const k of claves) {
      assert.ok(t[k].trim().length > 0, `${idioma}.${k}`);
      assert.equal(marcas(t[k]), marcas(T.es[k]), `${idioma}.${k}`);
    }
  }
  assert.equal(L.poner('a {n} b {x}', { n: 3 }), 'a 3 b {x}');
});

test('textos: la página y la app llaman igual a los botones', () => {
  const fs = require('node:fs');
  for (const idioma of Object.keys(T)) {
    const app = JSON.parse(
      fs.readFileSync(new URL(`../../../lib/l10n/src/drive/${idioma}.arb`, import.meta.url), 'utf8')
    );
    for (const [clave, texto] of [
      ['drv_pair_step_accept', T[idioma].conectar],
      ['drv_pair_step_pick', T[idioma].elegir],
      ['drv_pair_pick_hint', T[idioma].elegir],
    ]) {
      assert.ok(app[clave].includes(texto), `${idioma}: «${texto}» no sale en ${clave}`);
    }
    // La página nombra el estado que enseña la tele.
    assert.ok(T[idioma].paso1Hecho.includes(app.drv_pair_linked), `${idioma}: paso1Hecho`);
  }
});
