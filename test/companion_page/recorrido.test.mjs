// El recorrido de la página contra la TV de mentira: conectar, escribir,
// buscar y «Ver en la TV», manejar lo que se ve, cruceta, visita.
//   node --test test/companion_page/
import test from 'node:test';
import assert from 'node:assert/strict';
import { crearTv, ref } from './tv.mjs';
import { abrir, conectada } from './pagina.mjs';

const ordenes = (tv, nombre) => tv.recibidas.filter((r) => r[0] === nombre).map((r) => r[1]);

test('QR: empareja con el secreto, lo quita de la barra y abre en Buscar', async () => {
  const tv = crearTv();
  const inv = tv.invitar();
  const p = await abrir({ tv, hash: '#s=' + inv.secreto });
  await p.avanzar(50);
  assert.equal(p.fase(), 'lista');
  assert.deepEqual(p.historial, ['/'], 'el secreto se quita de la dirección');
  assert.equal(p.ventana.location.hash, '');
  assert.equal([...tv.pases.values()][0].nombre, 'Móvil Android');
  assert.equal(p.$('app').hidden, false);
  assert.equal(p.$('tab-buscar').getAttribute('aria-current'), 'page');
  assert.match(p.texto(), /Conectado a Salón/);
  // En el navegador no queda más que la marca y nada del pase.
  assert.deepEqual(Object.keys(p.tarro.local), ['rensi.pase']);
  assert.equal(p.tarro.local['rensi.pase'], '1');
});

test('QR → película en marcha en 3 toques', async () => {
  const tv = crearTv();
  const p = await abrir({ tv, hash: '#s=' + tv.invitar().secreto });
  await p.avanzar(50);
  await p.escribir('q', 'alien');        // (toque 1: el campo de buscar)
  await p.avanzar(400);
  assert.match(p.texto(), /Películas/);
  await p.pulsar('Alien Película');        // toque 2
  await p.pulsar('Ver en la TV');        // toque 3
  await p.avanzar(50);
  assert.equal(tv.abiertos.length, 1);
  assert.deepEqual(tv.abiertos[0].ref, ref('vod', 10));
  assert.match(p.texto(), /Ya está en la TV/);
  assert.equal(p.$('ahora').hidden, false, 'aparece la barra de lo que se ve');
  assert.equal(p.$('ahora-titulo').textContent, 'Alien');
});

test('sin QR ni pase: pide el código de 6 cifras y conecta con él', async () => {
  const tv = crearTv();
  tv.invitar();
  const p = await abrir({ tv });
  assert.equal(p.fase(), 'codigo');
  assert.match(p.texto(), /Conecta con tu TV/);
  assert.equal(p.$('codigo-form').hidden, false);
  p.$('codigo').value = '12 34';
  await p.pulsar('Conectar');
  assert.match(p.texto(), /Escribe las 6 cifras/);
  assert.equal(ordenes(tv, 'player.state').length, 0);
  p.$('codigo').value = '999999';
  await p.pulsar('Conectar');
  assert.match(p.texto(), /Ese código no es/);
  p.$('codigo').value = '123 456';
  await p.pulsar('Conectar');
  await p.avanzar(50);
  assert.equal(p.fase(), 'lista');
});

test('Escribir: manda el texto entero, en orden, y acepta con Intro', async () => {
  const tv = crearTv({ campo: { label: 'Buscar', kind: 'search', submit: true, value: '' } });
  const p = await conectada(tv);
  assert.equal(p.$('tab-escribir').getAttribute('aria-current'), 'page', 'se abre por el teclado si la TV espera texto');
  assert.match(p.texto(), /Escribiendo en «Buscar» de la TV/);
  await p.escribir('texto', 'h');
  await p.escribir('texto', 'ho');
  await p.escribir('texto', 'hola');
  await p.avanzar(1000);
  assert.equal(tv.campo.value, 'hola');
  const enviados = ordenes(tv, 'text.set').map((a) => a.value);
  assert.equal(enviados[0], 'h');
  assert.equal(enviados.at(-1), 'hola');
  await p.pulsar('Aceptar en la TV');
  await p.avanzar(50);
  assert.equal(tv.enviados, 1);
  assert.match(p.texto(), /Aceptado en la TV/);
});

test('Escribir: sin campo en la TV lo dice y lleva a Buscar', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  await p.pulsar('Escribir');
  assert.match(p.texto(), /Nada que escribir ahora/);
  await p.pulsar('Ir a Buscar');
  assert.equal(p.$('tab-buscar').getAttribute('aria-current'), 'page');
});
