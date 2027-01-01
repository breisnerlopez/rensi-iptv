// Lo que encontraron las revisiones independientes, para que no vuelva:
// claves que se quedaban en la página, pegados enormes, TV llena, texto
// guardado que acababa en otro campo, y una TV que contesta cosas raras.
import test from 'node:test';
import assert from 'node:assert/strict';
import { crearTv, ref } from './tv.mjs';
import { abrir, conectada } from './pagina.mjs';

const ordenes = (tv, nombre) => tv.recibidas.filter((r) => r[0] === nombre).map((r) => r[1]);
const nombres = (p) => p.botones().map((b) => b.nombre);
const pelicula = () => ({ playing: true, pos: 600000, dur: 6000000, rate: 1, title: 'Alien', ref: ref('vod', 10), saved: false });

function claveLimpia(p, cuando) {
  assert.equal(p.$('clave').value, '', `${cuando}: la clave sigue escrita`);
  assert.equal(p.$('clave').getAttribute('type'), 'password', `${cuando}: la clave sigue a la vista`);
  assert.equal(p.$('clave-ver').checked, false, `${cuando}: «Mostrar lo escrito» sigue marcado`);
}

async function conClaveALaVista(tv) {
  const p = await conectada(tv);
  p.$('clave').value = 'sk-secreta';
  p.$('clave-ver').checked = true;
  p.$('clave-ver').dispatch('change');
  assert.equal(p.$('clave').getAttribute('type'), 'text');
  return p;
}

test('la clave no se queda en la página: rechazada o sin respuesta', async () => {
  for (const que of ['rejected', 'timeout', 'busy', 'no_field']) {
    const tv = crearTv({ campo: { label: 'Clave', secret: true } });
    const p = await conClaveALaVista(tv);
    await p.pulsar('Enviar a la TV');
    tv.oferta.decir(que);
    await p.avanzar(50);
    claveLimpia(p, que);
  }
});

test('la clave no se queda en la página: el campo se cierra, la TV olvida el móvil, se cae o se bloquea el teléfono', async () => {
  let tv = crearTv({ campo: { label: 'Clave', secret: true } });
  let p = await conClaveALaVista(tv);
  tv.campo = null;
  await p.avanzar(3000);
  claveLimpia(p, 'campo cerrado');

  tv = crearTv({ campo: { label: 'Clave', secret: true } });
  p = await conClaveALaVista(tv);
  tv.olvidar(p.tarro.pase);
  await p.avanzar(500);
  claveLimpia(p, 'olvidado');

  tv = crearTv({ campo: { label: 'Clave', secret: true } });
  p = await conClaveALaVista(tv);
  tv.encendida = false;
  await p.avanzar(6000);
  claveLimpia(p, 'caída');

  tv = crearTv({ campo: { label: 'Clave', secret: true } });
  p = await conClaveALaVista(tv);
  await p.ocultar(true);
  claveLimpia(p, 'pestaña oculta');

  tv = crearTv({ campo: { label: 'Clave', secret: true } });
  p = await conClaveALaVista(tv);
  await p.pulsar('Más opciones');
  await p.pulsar('Desconectar este móvil');
  await p.pulsar('Desconectar este móvil');
  await p.avanzar(50);
  claveLimpia(p, 'desconectar');
});

test('el navegador no ofrece guardar la clave: campo marcado como de un solo uso', async () => {
  const tv = crearTv({ campo: { label: 'Clave', secret: true } });
  const p = await conectada(tv);
  assert.equal(p.$('clave').getAttribute('autocomplete'), 'one-time-code');
  for (const a of ['autocapitalize', 'autocorrect', 'spellcheck']) assert.ok(['none', 'off', 'false'].includes(p.$('clave').getAttribute(a)), a);
});

test('pegado enorme: se recorta a lo que cabe y no tira la conexión', async () => {
  const tv = crearTv({ campo: { label: 'Notas', kind: 'text', value: '' } });
  const p = await conectada(tv);
  const abiertos = tv.intentosDeSocket;
  await p.escribir('texto', 'ñ'.repeat(50000));
  await p.avanzar(3000);
  assert.equal(p.$('texto').value.length, 4096);
  assert.equal(tv.campo.value.length, 4096);
  assert.equal(p.fase(), 'lista');
  assert.equal(tv.intentosDeSocket, abiertos, 'sin reconexiones');
  assert.equal(p.$('texto').getAttribute('maxlength'), '4096');
});

test('un canal que abre y se cae enseguida no martillea a la TV', async () => {
  const tv = crearTv({ campo: { label: 'Notas', kind: 'text', value: '' } });
  // Una TV que corta al recibir cualquier texto (como hacía con tramas grandes).
  const ejecutar = tv.ejecutar;
  tv.ejecutar = (o, a, papel, s) => {
    if (o === 'text.set') { s.cerrarDesdeLaTv(1008); return new Promise(() => {}); }
    return ejecutar(o, a, papel, s);
  };
  const p = await conectada(tv);
  await p.escribir('texto', 'hola');
  const antes = tv.intentosDeSocket;
  await p.avanzar(60000);
  assert.ok(tv.intentosDeSocket - antes <= 20, `${tv.intentosDeSocket - antes} canales abiertos en un minuto`);
});

test('TV llena: lo dice con sus palabras, no «No encuentro la TV», y oculta no insiste', async () => {
  const tv = crearTv({ llena: true });
  const pase = tv.conPase();
  const p = await abrir({ tv, tarro: { pase, local: { 'rensi.pase': '1' } } });
  await p.avanzar(3000);
  assert.equal(p.fase(), 'llena');
  assert.match(p.texto(), /Hay demasiados móviles conectados\nLa TV solo atiende a unos pocos a la vez/);
  assert.doesNotMatch(p.texto(), /No encuentro la TV/);
  assert.equal(p.tarro.local['rensi.pase'], '1', 'el pase sigue valiendo');
  await p.ocultar(true);
  const antes = tv.intentosDeSocket;
  await p.avanzar(10 * 60 * 1000);
  assert.equal(tv.intentosDeSocket, antes, 'oculta no reintenta');
  tv.llena = false;
  await p.ocultar(false);
  await p.avanzar(1000);
  assert.equal(p.fase(), 'lista', 'al volver entra');
});

test('TV que no contesta y pestaña oculta: tampoco insiste; al volver, sí', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  tv.encendida = false;
  await p.avanzar(12000);
  await p.ocultar(true);
  let peticiones = 0;
  const f = tv.fetch;
  tv.fetch = (...a) => { peticiones++; return f(...a); };
  await p.avanzar(10 * 60 * 1000);
  assert.equal(peticiones, 0);
  tv.encendida = true;
  await p.ocultar(false);
  await p.avanzar(1500);
  assert.equal(p.fase(), 'lista');
});

test('pestaña oculta: suelta los avisos de la TV y los recupera al volver', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  assert.equal(tv.suscritos.size, 1);
  await p.ocultar(true);
  assert.equal(tv.suscritos.size, 0);
  await p.ocultar(false);
  await p.avanzar(200);
  assert.equal(tv.suscritos.size, 1);
  assert.equal(tv.sockets.size, 1);
});

test('lo escrito sin conexión no acaba en otro campo ni en otra visita', async () => {
  // Otro campo al volver.
  let tv = crearTv({ campo: { label: 'Buscar', kind: 'search', value: '' } });
  let p = await conectada(tv);
  tv.encendida = false;
  await p.escribir('texto', 'peli para hoy');
  await p.avanzar(5000);
  tv.campo = { label: 'Clave de Trakt', kind: 'text', value: '' };
  tv.encendida = true;
  await p.avanzar(8000);
  assert.equal(p.fase(), 'lista');
  assert.equal(tv.campo.value, '', 'no se escribe en el campo nuevo');
  assert.match(p.texto(), /Escribiendo en «Clave de Trakt» de la TV/);
  assert.equal(p.$('texto').value, '');

  // Olvidado y vuelto a conectar.
  tv = crearTv({ campo: { label: 'Buscar', kind: 'search', value: '' } });
  p = await conectada(tv);
  tv.encendida = false;
  await p.escribir('texto', 'peli para hoy');
  await p.avanzar(3000);
  tv.encendida = true;
  tv.pases.clear();
  await p.avanzar(8000);
  assert.equal(p.fase(), 'codigo');
  tv.invitar();
  p.$('codigo').value = '123456';
  await p.pulsar('Conectar');
  await p.avanzar(3000);
  assert.equal(p.fase(), 'lista');
  assert.equal(tv.campo.value, '');
  assert.equal(ordenes(tv, 'text.set').length, 0);
});

test('TV que contesta cosas raras: la página ni se rompe ni se queda pensando', async () => {
  const tv = crearTv();
  const ejecutar = tv.ejecutar;
  tv.ejecutar = async (o, a, papel, s) => {
    if (o === 'search.query') {
      tv.recibidas.push([o, a]);
      return { ok: true, r: { items: a.type === 'vod' ? [null, 7, 'x', [], { kind: 'vod', ref: ref('vod', 1), title: 'B'.repeat(5000) }, { kind: 'vod', ref: ref('vod', 2), title: { a: 1 } }] : 'no-es-lista' } };
    }
    if (o === 'library.continue') return { ok: true, r: { items: Array.from({ length: 5000 }, (_, i) => ({ kind: 'vod', ref: ref('vod', i), title: 'T' + i })) } };
    return ejecutar(o, a, papel, s);
  };
  const p = await conectada(tv);
  assert.equal(p.documento.querySelectorAll('.fila').length, 200, 'una lista desmedida se acota');
  // Tramas que no son del contrato.
  for (const s of tv.sockets) {
    for (const trama of ['{"i":"__proto__","ok":true}', '{"i":"constructor"}', '[]', 'null', '{"ev":7}', '{"i":1e9,"ok":true}', 'no es json']) {
      s.onmessage({ data: trama });
    }
  }
  await p.escribir('q', 'bbb');
  await p.avanzar(500);
  assert.doesNotMatch(p.texto(), /Buscando en la TV…/);
  assert.match(p.texto(), /2 resultados/);
  const titulos = p.documento.querySelectorAll('.fila-titulo').filter((n) => n.visible).map((n) => n.textContent);
  assert.equal(titulos[0].length, 300, 'un título desmedido se acota');
  assert.equal(titulos[1], 'Película', 'un título que no es texto no se pinta');
  assert.equal(p.fase(), 'lista');
  await p.pulsar('Mando');
  await p.pulsar('OK');
  await p.avanzar(50);
  assert.deepEqual(tv.teclas, ['ok'], 'y sigue funcionando');
});

test('tope de abrir títulos: su propia frase, y la pausa sigue funcionando', async () => {
  const tv = crearTv({ video: pelicula(), alVer: 'rate' });
  const p = await conectada(tv);
  await p.escribir('q', 'alien');
  await p.avanzar(400);
  await p.pulsar('Alien Película');
  await p.pulsar('Ver en la TV');
  await p.avanzar(50);
  assert.match(p.texto(), /La TV acaba de abrir varios títulos seguidos/);
  await p.pulsar('Cerrar');
  p.$('ahora-pausa').click();
  await p.avanzar(50);
  assert.equal(tv.video.playing, false);
});

test('flecha mantenida un minuto: la página no pasa del tope de la puerta (300 por minuto)', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  await p.pulsar('Mando');
  await p.avanzar(3000);
  const antes = tv.recibidas.length;
  const abajo = p.botones().find((b) => b.nombre === 'Abajo').nodo;
  abajo.dispatch('pointerdown');
  await p.avanzar(60000);
  abajo.dispatch('pointerup');
  const total = tv.recibidas.length - antes;
  assert.ok(total < 300, `${total} órdenes en un minuto`);
});

test('el menú dice dónde hay más: la app del móvil', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  await p.pulsar('Más opciones');
  assert.match(p.texto(), /Para más, abre Rensi en el móvil\./);
});

test('canal que no abre a tiempo con el pase en regla: es la red, no «demasiados móviles»', async () => {
  const tv = crearTv();
  const pase = tv.conPase();
  // `/me` contesta, pero el canal se queda sin abrir ni cerrar (red a medias).
  const Socket = tv.claseDeSocket;
  tv.claseDeSocket = () => class { constructor() { tv.intentosDeSocket = (tv.intentosDeSocket || 0) + 1; } close() {} send() {} };
  const p = await abrir({ tv, tarro: { pase, local: { 'rensi.pase': '1' } } });
  await p.avanzar(20000);
  assert.notEqual(p.fase(), 'llena');
  assert.match(p.texto(), /No encuentro la TV/);
  tv.claseDeSocket = Socket;
});
