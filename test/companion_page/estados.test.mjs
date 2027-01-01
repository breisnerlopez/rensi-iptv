// Todos los estados que no son «conectado y funcionando»: ninguno deja un
// botón muerto ni una pantalla sin explicación y sin salida.
import test from 'node:test';
import assert from 'node:assert/strict';
import { crearTv, ref } from './tv.mjs';
import { abrir, conectada } from './pagina.mjs';

const ordenes = (tv, nombre) => tv.recibidas.filter((r) => r[0] === nombre).map((r) => r[1]);
const nombres = (p) => p.botones().map((b) => b.nombre);
const pelicula = () => ({ playing: true, pos: 600000, dur: 6000000, rate: 1, title: 'Alien', ref: ref('vod', 10), saved: false });

test('QR caducado: lo dice y deja escribir el código nuevo', async () => {
  const tv = crearTv();
  const p = await abrir({ tv, hash: '#s=' + 'v'.repeat(22) });
  await p.avanzar(50);
  assert.equal(p.fase(), 'codigo');
  assert.match(p.texto(), /Este código caducó\nEscanea el de la pantalla/);
  assert.equal(p.$('codigo-form').visible, true);
  assert.equal(p.documento.activeElement, p.$('aviso-titulo'), 'el lector de pantalla lee el estado nuevo');
  assert.deepEqual(p.tarro.local, {}, 'no queda rastro en el navegador');
  tv.invitar();
  p.$('codigo').value = '123456';
  await p.pulsar('Conectar');
  await p.avanzar(50);
  assert.equal(p.fase(), 'lista');
});

test('QR viejo en un móvil que ya tiene pase: entra con su pase', async () => {
  const tv = crearTv();
  const pase = tv.conPase();
  const p = await abrir({ tv, hash: '#s=' + 'v'.repeat(22), tarro: { pase, local: { 'rensi.pase': '1' } } });
  await p.avanzar(50);
  assert.equal(p.fase(), 'lista');
});

test('al escanear no se llega a la TV: lo dice y Reintentar repite con el mismo código', async () => {
  const tv = crearTv();
  const inv = tv.invitar();
  const fetchBueno = tv.fetch;
  tv.fetch = async (ruta, o, tarro) => {
    if (ruta === '/api/v1/pair' && tv.caida) throw new TypeError('Failed to fetch');
    return fetchBueno(ruta, o, tarro);
  };
  tv.caida = true;
  const p = await abrir({ tv, hash: '#s=' + inv.secreto });
  await p.avanzar(50);
  assert.match(p.texto(), /No encuentro la TV\. Comprueba que está encendida y que el móvil sigue en la misma wifi\./);
  tv.caida = false;
  await p.pulsar('Reintentar');
  await p.avanzar(50);
  assert.equal(p.fase(), 'lista');
});

test('demasiados intentos con el código: lo dice', async () => {
  const tv = crearTv({ freno: true });
  tv.invitar();
  const p = await abrir({ tv });
  p.$('codigo').value = '123456';
  await p.pulsar('Conectar');
  await p.avanzar(50);
  assert.match(p.texto(), /Demasiados intentos\. Espera un minuto/);
  assert.equal(p.$('codigo').getAttribute('aria-invalid'), 'true');
});

test('la TV deja de responder: se avisa en 5 s, ningún botón queda muerto y vuelve sola', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  tv.encendida = false;
  const cuando = p.reloj.ahora;
  // Una pulsación mientras tanto: respuesta en 2 s.
  p.$('ahora-pausa').click();
  await p.avanzar(2000);
  assert.match(p.$('alerta').textContent, /La TV no responde/);
  while (p.fase() === 'lista' && p.reloj.ahora - cuando < 6000) await p.avanzar(100);
  assert.ok(p.reloj.ahora - cuando <= 5000, `caída avisada en ${p.reloj.ahora - cuando} ms`);
  assert.match(p.texto(), /Reconectando…/);
  // Con la TV caída, un botón a la vista contesta algo.
  await p.pulsar('Mando');
  await p.pulsar('OK');
  assert.match(p.$('alerta').textContent, /La TV no responde/);
  await p.avanzar(6000);
  assert.equal(p.fase(), 'perdida');
  assert.match(p.texto(), /No encuentro la TV\. Comprueba que está encendida y que el móvil sigue en la misma wifi\./);
  assert.ok(nombres(p).includes('Reintentar'));
  await p.pulsar('Reintentar');
  await p.avanzar(100);
  assert.ok(nombres(p).includes('Reintentar'), 'sigue sin estar: se vuelve a decir');
  // Vuelve la TV: la página entra sola, sin tocar nada.
  tv.encendida = true;
  await p.avanzar(6000);
  assert.equal(p.fase(), 'lista');
  assert.equal(p.$('app').visible, true);
  assert.equal(tv.suscritos.size, 1, 'se vuelve a suscribir a los avisos');
  assert.equal(tv.sockets.size, 1, 'un solo canal abierto');
});

test('sin wifi en el móvil: lo dice con sus palabras', async () => {
  const tv = crearTv();
  const p = await conectada(tv, 'web', { enLinea: false });
  tv.encendida = false;
  await p.avanzar(12000);
  assert.match(p.texto(), /El móvil no está en la wifi/);
});

test('«Olvidar este móvil» en la TV: corta en el acto y pide volver a escanear', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  const antes = p.reloj.ahora;
  tv.olvidar(p.tarro.pase);
  await p.avanzar(1000);
  assert.equal(p.fase(), 'codigo');
  assert.ok(p.reloj.ahora - antes <= 1000);
  assert.match(p.texto(), /Vuelve a escanear\nLa TV ya no recuerda este móvil/);
  assert.equal(p.$('app').visible, false, 'no quedan controles a la vista');
  assert.equal(p.tarro.local['rensi.pase'], undefined);
  const enviadas = tv.recibidas.length;
  await p.avanzar(10000);
  assert.equal(tv.recibidas.length, enviadas, 'no insiste contra la TV');
});

test('pase caducado al volver otro día: pide escanear', async () => {
  const tv = crearTv();
  const p = await abrir({ tv, tarro: { pase: 'caducado', local: { 'rensi.pase': '1' } } });
  await p.avanzar(50);
  assert.match(p.texto(), /Vuelve a escanear/);
});

test('función apagada en la TV: lo dice y vuelve sola al encenderla', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  tv.apagarWeb();
  await p.avanzar(1500);
  assert.equal(p.fase(), 'apagada');
  assert.match(p.texto(), /Está apagado en la TV\nLa TV tiene apagado «Conectar el móvil»\. Enciéndelo en la TV, en Ajustes › Conectar el móvil\./);
  tv.web = true;
  await p.avanzar(6000);
  assert.equal(p.fase(), 'lista');
});

test('órdenes apagadas (`off`) con la página abierta: misma explicación, y vuelve', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  tv.companero = false;
  await p.avanzar(5000);
  assert.match(p.texto(), /Está apagado en la TV/);
  assert.equal(p.$('app').visible, false);
  tv.companero = true;
  await p.avanzar(5000);
  assert.equal(p.$('app').visible, true);
});

test('Rensi cerrado con PIN en la TV: «Desbloquea en la TV», y vuelve al desbloquear', async () => {
  const tv = crearTv({ bloqueada: true });
  const p = await conectada(tv);
  await p.avanzar(2000);
  assert.match(p.texto(), /Desbloquea en la TV\nRensi está bloqueado en la TV/);
  tv.bloqueada = false;
  await p.avanzar(5000);
  assert.equal(p.$('app').visible, true);
});

test('título protegido: «Desbloquea en la TV», nunca pide el PIN en el móvil', async () => {
  const tv = crearTv({ alVer: 'parental' });
  const p = await conectada(tv);
  await p.escribir('q', 'alien');
  await p.avanzar(400);
  await p.pulsar('Alien Película');
  await p.pulsar('Ver en la TV');
  await p.avanzar(50);
  assert.match(p.texto(), /Desbloquea en la TV\. Está protegido\. Escribe el PIN en la TV, con su mando\./);
  assert.equal(p.$('hoja').querySelectorAll('input').length, 0);
  assert.ok(nombres(p).includes('Ver en la TV'), 'se puede volver a intentar');
});

test('teléfono bloqueado 30 min: no gasta órdenes y al volver reconecta en 2 s', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  await p.ocultar(true);
  const antes = tv.recibidas.length;
  tv.cortarEnSilencio();
  await p.avanzar(30 * 60 * 1000);
  assert.equal(tv.recibidas.length, antes, 'bloqueado no pregunta nada');
  const vuelta = p.reloj.ahora;
  await p.ocultar(false);
  while (tv.sockets.size === 0 && p.reloj.ahora - vuelta < 5000) await p.avanzar(100);
  assert.ok(p.reloj.ahora - vuelta <= 2000, `reconectó en ${p.reloj.ahora - vuelta} ms`);
  await p.avanzar(100);
  assert.equal(p.fase(), 'lista');
  // Y el botón de pausa hace lo suyo.
  p.$('ahora-pausa').click();
  await p.avanzar(100);
  assert.equal(tv.video.playing, false);
});

test('teléfono bloqueado y la TV ya no está: lo dice en vez de quedarse muda', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  await p.ocultar(true);
  tv.encendida = false;
  await p.avanzar(30 * 60 * 1000);
  await p.ocultar(false);
  await p.avanzar(1100);
  assert.notEqual(p.fase(), 'lista');
  assert.match(p.texto(), /Reconectando…|No encuentro la TV/);
});

test('versión distinta tras actualizar la TV: pide recargar y recarga', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  // La app de la TV se reinició al actualizar: la conexión muere y al volver
  // sirve otra versión de la página.
  tv.version = 99;
  tv.cortarEnSilencio();
  await p.ocultar(true);
  await p.ocultar(false);
  await p.avanzar(3000);
  assert.equal(p.fase(), 'anticuada');
  assert.match(p.texto(), /Rensi se actualizó en la TV\nRecarga esta página/);
  await p.pulsar('Recargar');
  assert.equal(p.ventana.location.recargas, 1);
});

test('TV sin `/api/v1/me`: con pase entra; sin pase acaba pidiendo el código', async () => {
  const tv = crearTv({ conMe: false });
  const p = await conectada(tv);
  assert.equal(p.fase(), 'lista');
  assert.match(p.texto(), /Conectado a la TV/);

  const otra = crearTv({ conMe: false });
  const q = await abrir({ tv: otra, tarro: { pase: 'no-vale', local: { 'rensi.pase': '1' } } });
  await q.avanzar(3000);
  assert.equal(q.fase(), 'codigo');
  assert.match(q.texto(), /Vuelve a escanear/);
  assert.ok(otra.intentosDeSocket <= 2, 'no martillea la puerta');
});

test('ni los textos llegan (la TV se fue al abrir): un botón para reintentar, en su idioma', async () => {
  const tv = crearTv({ encendida: false });
  const p = await abrir({ tv, idiomas: ['de-DE'] });
  assert.deepEqual(nombres(p), ['Erneut versuchen']);
  await p.pulsar('Erneut versuchen');
  assert.equal(p.ventana.location.recargas, 1);
});

test('buscar: sin resultados, TV sin lista y TV que no contesta', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  await p.escribir('q', 'zzz');
  await p.avanzar(400);
  assert.match(p.texto(), /Sin resultados\nNo hay nada que se llame «zzz» en la lista de la TV\./);

  tv.sinLista = true;
  await p.escribir('q', 'alien');
  await p.avanzar(400);
  assert.match(p.texto(), /La TV no tiene ninguna lista\nAñade una lista en la TV/);
  assert.ok(!nombres(p).includes('Reintentar'), 'reintentar no arregla que no haya lista');

  tv.sinLista = false;
  tv.encendida = false;
  await p.escribir('q', 'alie');
  await p.avanzar(9000);
  assert.match(p.texto(), /La TV no responde|No encuentro la TV/);
});

test('buscar: «Ver más» trae la página siguiente y deja el foco en lo nuevo', async () => {
  const tv = crearTv();
  tv.catalogo = Array.from({ length: 30 }, (_, i) => ({ kind: 'vod', ref: ref('vod', 100 + i), title: 'Saga ' + (i + 1) }));
  const p = await conectada(tv);
  await p.escribir('q', 'saga');
  await p.avanzar(400);
  assert.match(p.texto(), /12 resultados/);
  await p.pulsar('Ver más');
  await p.avanzar(50);
  assert.equal(p.documento.querySelectorAll('.fila').filter((f) => f.visible).length, 30);
  assert.match(p.documento.activeElement.textContent, /Saga 13/);
  assert.ok(!nombres(p).includes('Ver más'));
});

test('buscar: una respuesta vieja no pisa a la búsqueda nueva', async () => {
  const tv = crearTv({ lenta: 300 });
  const p = await conectada(tv);
  await p.avanzar(1000);
  await p.escribir('q', 'alien');
  await p.avanzar(360);
  await p.escribir('q', 'alfa');
  await p.avanzar(2000);
  assert.match(p.texto(), /Alfa TV/);
  assert.doesNotMatch(p.texto(), /Aliens/);
});

test('escribir sin conexión: se guarda y se manda al volver', async () => {
  const tv = crearTv({ campo: { label: 'Buscar', kind: 'search', submit: true, value: '' } });
  const p = await conectada(tv);
  tv.encendida = false;
  await p.escribir('texto', 'hola');
  await p.avanzar(4500);
  assert.match(p.texto(), /Se enviará a la TV en cuanto vuelva la conexión\./);
  assert.equal(p.$('texto').value, 'hola', 'lo escrito no se pierde');
  tv.encendida = true;
  await p.avanzar(8000);
  assert.equal(tv.campo.value, 'hola');
  assert.doesNotMatch(p.texto(), /Se enviará a la TV/);
});

test('el campo se cierra en la TV mientras se escribe: lo dice', async () => {
  const tv = crearTv({ campo: { label: 'Buscar', kind: 'search', value: '' } });
  const p = await conectada(tv);
  tv.campo = null;
  await p.escribir('texto', 'ho');
  await p.avanzar(50);
  assert.match(p.$('alerta').textContent, /En la TV ya no hay ningún campo de texto abierto/);
  assert.match(p.texto(), /Nada que escribir ahora/);
});

test('la TV recorta lo escrito: el móvil enseña lo que quedó', async () => {
  const tv = crearTv({ campo: { label: 'Código', kind: 'number', max: 4, value: '' } });
  const p = await conectada(tv);
  assert.equal(p.$('texto').getAttribute('inputmode'), 'numeric');
  assert.equal(p.$('texto').getAttribute('maxlength'), '4');
  await p.escribir('texto', '123456');
  await p.avanzar(50);
  assert.equal(p.$('texto').value, '1234');
});

test('lo que la TV cambia con su mando aparece en el móvil, pero no mientras se teclea', async () => {
  const tv = crearTv({ campo: { label: 'Buscar', kind: 'search', value: '' } });
  const p = await conectada(tv);
  await p.escribir('texto', 'ho');
  await p.avanzar(300);
  assert.equal(p.$('texto').value, 'ho', 'tecleando manda el móvil');
  tv.campo.value = 'desde el mando';
  await p.avanzar(8000);
  assert.equal(p.$('texto').value, 'desde el mando');
});

test('una orden lenta contesta «La TV no responde» a los 2 s', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  await p.pulsar('Mando');
  tv.lenta = 2500;
  const antes = p.reloj.ahora;
  await p.pulsar('OK');
  while (!p.$('alerta').textContent && p.reloj.ahora - antes < 4000) await p.avanzar(100);
  assert.ok(p.reloj.ahora - antes <= 2100);
  assert.match(p.$('alerta').textContent, /La TV no responde/);
});

test('orden que esta TV no conoce (versión anterior): lo explica', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  delete tv.ordenes['player.seek'];
  await p.pulsar('Abrir los controles de lo que se ve: Alien');
  await p.pulsar('Avanzar 10 segundos');
  await p.avanzar(50);
  assert.match(p.texto(), /La TV necesita actualizar Rensi para esto\./);
});

test('TV con las órdenes del relevo pero sin `item.watch`: «Ver en la TV» usa `item.open`', async () => {
  const tv = crearTv();
  tv.ordenes['item.open'] = tv.ordenes['item.watch'];
  delete tv.ordenes['item.watch'];
  const ejecutar = tv.ejecutar;
  tv.ejecutar = (o, a, papel, s) => {
    if (o !== 'item.open') return ejecutar(o, a, papel, s);
    tv.recibidas.push([o, a]);
    return { ok: true, r: { code: 'opened' } };
  };
  const p = await conectada(tv);
  await p.escribir('q', 'alien');
  await p.avanzar(400);
  await p.pulsar('Alien Película');
  await p.pulsar('Ver en la TV');
  await p.avanzar(50);
  assert.equal(ordenes(tv, 'item.open').length, 1);
  assert.equal(ordenes(tv, 'item.watch').length, 0);
});

test('Desconectar este móvil: confirma, la TV lo olvida y queda cómo volver', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  await p.pulsar('Más opciones');
  assert.match(p.texto(), /solo funciona dentro de tu wifi y viaja sin cifrar/);
  await p.pulsar('Desconectar este móvil');
  assert.match(p.texto(), /¿Desconectar este móvil\?/);
  assert.equal(tv.pases.size, 1, 'todavía no');
  await p.pulsar('Desconectar este móvil');
  await p.avanzar(50);
  assert.equal(tv.pases.size, 0);
  assert.equal(p.tarro.pase, null);
  assert.equal(p.fase(), 'fuera');
  assert.match(p.texto(), /Desconectado/);
  assert.equal(p.$('codigo-form').visible, true);
  assert.deepEqual(Object.keys(p.tarro.local), []);
});

test('idioma: se elige en el menú, cambia todo al momento y se recuerda', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  await p.pulsar('Más opciones');
  const selector = p.$('idioma-menu');
  assert.equal(selector.querySelectorAll('option').length, 10);
  selector.value = 'en';
  selector.dispatch('change');
  await p.avanzar(50);
  assert.equal(p.documento.documentElement.getAttribute('lang'), 'en');
  assert.match(p.texto(), /Connected to Salón/);
  assert.equal(p.$('tab-buscar').textContent.trim(), 'Search');
  assert.equal(p.$('ahora-pausa').getAttribute('aria-label'), 'Pause');
  assert.equal(p.tarro.local['rensi.idioma'], 'en');
  const otraVez = await abrir({ tv, tarro: p.tarro });
  await otraVez.avanzar(50);
  assert.equal(otraVez.$('tab-buscar').textContent.trim(), 'Search');
});

test('idioma del teléfono que no tenemos: inglés', async () => {
  const tv = crearTv();
  const p = await conectada(tv, 'web', { idiomas: ['ja-JP', 'ko'] });
  assert.equal(p.documento.documentElement.getAttribute('lang'), 'en');
  assert.equal(p.$('tab-buscar').textContent.trim(), 'Search');
});

test('abrir con la TV sin contestar: no enseña una app vacía, dice que conecta y luego que no la encuentra', async () => {
  const tv = crearTv();
  const pase = tv.conPase();
  const fetchBueno = tv.fetch;
  // La página (archivos) ya llegó; lo que no contesta es la TV después.
  tv.fetch = async (ruta, o, tarro) => {
    if (ruta.startsWith('/api/') || ruta === '/version.json') throw new TypeError('Failed to fetch');
    return fetchBueno(ruta, o, tarro);
  };
  const p = await abrir({ tv, tarro: { pase, local: { 'rensi.pase': '1' } } });
  await p.avanzar(1000);
  assert.equal(p.$('app').visible, false);
  assert.match(p.texto(), /Conectando con la TV…/);
  await p.avanzar(8000);
  assert.match(p.texto(), /No encuentro la TV/);
  assert.equal(p.$('aviso-icono').visible, true, 'el icono del estado se ve');
});

test('una respuesta que llega tarde no se pinta en otra hoja', async () => {
  const tv = crearTv();
  tv.episodios['20'] = [{ kind: 'episode', ref: ref('series', 201, { s: 1, e: 1 }), title: 'Piloto' }];
  const p = await conectada(tv);
  await p.escribir('q', 'alias');
  await p.avanzar(400);
  tv.lenta = 1500;
  await p.pulsar('Alias Serie');
  await p.pulsar('Elegir episodio');
  await p.pulsar('Volver');
  await p.avanzar(3000);
  assert.doesNotMatch(p.texto(), /Piloto/);
  assert.ok(nombres(p).includes('Elegir episodio'));
});

test('con avisos de la TV, un aviso de posición por segundo no dispara preguntas', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  await p.avanzar(3000);
  const antes = tv.recibidas.length;
  for (let s = 1; s <= 60; s++) {
    tv.video.pos += 1000;
    tv.avisar('player', { code: 'playing', playing: true, pos: tv.video.pos, ref: tv.video.ref });
    await p.avanzar(1000);
  }
  const porMinuto = tv.recibidas.length - antes;
  assert.ok(porMinuto <= 60, `${porMinuto} órdenes en un minuto viendo un vídeo`);
});

test('QR viejo con pase en una TV sin `/api/v1/me`: entra con su pase', async () => {
  const tv = crearTv({ conMe: false });
  const pase = tv.conPase();
  const p = await abrir({ tv, hash: '#s=' + 'v'.repeat(22), tarro: { pase, local: { 'rensi.pase': '1' } } });
  await p.avanzar(100);
  assert.equal(p.fase(), 'lista');
});
