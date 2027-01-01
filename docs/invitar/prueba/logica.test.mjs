// node --test docs/invitar/prueba/
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const L = require('../logica.js');
const T = require('../textos.js');
const raiz = new URL('../../../', import.meta.url);
const arb = (flujo, idioma) =>
  JSON.parse(fs.readFileSync(new URL(`lib/l10n/src/${flujo}/${idioma}.arb`, raiz), 'utf8'));

test('el alfabeto es el de la app', () => {
  const dart = fs.readFileSync(new URL('lib/services/groups/group_crypto.dart', raiz), 'utf8');
  assert.ok(dart.includes(`'${L.ALFABETO}'`), 'GroupCode.alphabet ha cambiado');
  assert.equal(L.ALFABETO.length, 32);
  assert.ok(dart.includes(`static const length = ${L.LARGO};`), 'GroupCode.length ha cambiado');
});

test('código: tal cual, con guion, en minúsculas y con las letras dudosas', () => {
  assert.equal(L.leerCodigo('#K7QM2XRD9ABC'), 'K7QM2XRD9ABC');
  assert.equal(L.leerCodigo('#K7QM-2XRD-9ABC'), 'K7QM2XRD9ABC');
  assert.equal(L.leerCodigo('#k7qm-2xrd-9abc'), 'K7QM2XRD9ABC');
  assert.equal(L.leerCodigo('K7QM2XRD9ABC'), 'K7QM2XRD9ABC');
  // O es 0; I y L son 1: como en la app.
  assert.equal(L.leerCodigo('#OIL0-AAAA-bbbb'), '0110AAAABBBB');
});

test('código: lo que no tiene forma de código se ignora', () => {
  for (const malo of [
    '', '#', undefined, null, 42, '#K7QM2XRD', '#K7QM-2XRD', '#K7QM2XRD9AB', '#K7QM2XRD9ABCD', '#K7QM--2XRD9ABC',
    '#K7QM 2XRD 9ABC', '#K7-QM2XRD9ABC', '#-K7QM2XRD9ABC', '#K7QM2XRD9ABC-', '#K7QM-2XRD-9ABC-',
    '#UUUUUUUUUUUU', '#K7QM2XRD9AB!', '#<script>', '#"onload="x', '#c=K7QM2XRD9ABC', '#K7QM2XRD9ABC&x=1',
    '#%4B7QM2XRD', '#javascript:alert(1)', '#' + 'A'.repeat(5000),
  ]) {
    assert.equal(L.leerCodigo(malo), null, String(malo).slice(0, 30));
  }
});

test('lo que sale solo lleva símbolos del alfabeto', () => {
  for (const f of ['#K7QM2XRD9ABC', '#oil0-aaaa-bbbb', '#zzzz-zzzz-zzzz']) {
    const c = L.leerCodigo(f);
    assert.match(c, /^[0-9A-HJKMNP-TV-Z]{12}$/);
    assert.equal(L.enlaceApp(c), `rensi://grupo?c=${c}`);
    assert.equal(L.formato(c), `${c.slice(0, 4)}-${c.slice(4, 8)}-${c.slice(8)}`);
    assert.equal(L.deletreado(c).split(' ').length, 12);
  }
});

test('sin invitación y con una mal escrita no es lo mismo', () => {
  assert.equal(L.traeAlgo(''), false);
  assert.equal(L.traeAlgo('#'), false);
  assert.equal(L.traeAlgo(undefined), false);
  assert.equal(L.traeAlgo('#K7QM'), true);
});

test('idioma: el primero que haya; si no, inglés', () => {
  const hay = Object.keys(T);
  assert.equal(L.elegirIdioma(['es-ES', 'en'], hay, 'en'), 'es');
  assert.equal(L.elegirIdioma(['ca', 'pt-BR'], hay, 'en'), 'pt');
  assert.equal(L.elegirIdioma(['zh_Hans_CN'], hay, 'en'), 'zh');
  assert.equal(L.elegirIdioma(['ja'], hay, 'en'), 'en');
  assert.equal(L.elegirIdioma([], hay, 'en'), 'en');
  assert.equal(L.elegirIdioma(undefined, hay, 'en'), 'en');
  assert.equal(L.elegirIdioma([null, 'AR'], hay, 'en'), 'ar');
});

test('textos: los diez idiomas de la app, con las mismas claves y nada vacío', () => {
  const idiomas = fs.readdirSync(new URL('lib/l10n/src/grupos/', raiz))
    .filter((f) => f.endsWith('.arb')).map((f) => f.replace('.arb', '')).sort();
  assert.deepEqual(Object.keys(T).sort(), idiomas);
  assert.equal(idiomas.length, 10);
  const claves = Object.keys(T.es).sort();
  for (const [idioma, t] of Object.entries(T)) {
    assert.deepEqual(Object.keys(t).sort(), claves, idioma);
    for (const [k, v] of Object.entries(t)) {
      assert.ok(typeof v === 'string' && v.trim().length >= 2, `${idioma}.${k}`);
      assert.ok(!/[{}<>]/.test(v), `${idioma}.${k}: marcador sin rellenar o etiqueta`);
    }
  }
});

test('textos: las pantallas se llaman como en la app', () => {
  for (const [idioma, t] of Object.entries(T)) {
    for (const nombre of [
      arb('base', idioma).settings,
      arb('grupos', idioma).grupos_title,
      arb('grupos', idioma).grupos_join_title,
    ]) {
      assert.ok(t.pasos.includes(nombre), `${idioma}: falta «${nombre}» en los pasos`);
    }
    assert.ok(t.caduca.includes('48'), `${idioma}: la caducidad`);
  }
  const dart = fs.readFileSync(new URL('lib/services/groups/group_service.dart', raiz), 'utf8');
  assert.match(dart, /inviteLife = Duration\(hours: 48\)/, 'la caducidad de la app ha cambiado');
});
