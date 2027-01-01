// Lo que se ve en la TV, «Seguir viendo», «Ver después», episodios, cruceta,
// visita y pegar una clave con OK en la TV.
import test from 'node:test';
import assert from 'node:assert/strict';
import { crearTv, ref } from './tv.mjs';
import { abrir, conectada } from './pagina.mjs';

const ordenes = (tv, nombre) => tv.recibidas.filter((r) => r[0] === nombre).map((r) => r[1]);
const nombres = (p) => p.botones().map((b) => b.nombre);

const pelicula = () => ({
  playing: true, pos: 600000, dur: 6000000, rate: 1, title: 'Alien', ref: ref('vod', 10), saved: false,
});

test('Seguir viendo: se ve al abrir y retoma por donde iba', async () => {
  const tv = crearTv();
  tv.seguir = [{ kind: 'vod', ref: ref('vod', 10), title: 'Alien', pos: 1500000, dur: 6000000 }];
  const p = await conectada(tv);
  assert.match(p.texto(), /Seguir viendo/);
  assert.match(p.texto(), /Visto el 25 %/, 'el avance también se dice, no solo se pinta');
  await p.pulsar('Alien Película Visto el 25 %');
  assert.deepEqual(nombres(p).filter((n) => /Seguir|principio/.test(n)), ['Seguir por 25:00', 'Ver desde el principio']);
  await p.pulsar('Seguir por 25:00');
  await p.avanzar(50);
  assert.equal(tv.abiertos[0].pos, 1500000);
});

test('Ver después: guardar desde la hoja y verlo en la lista', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  await p.escribir('q', 'alien');
  await p.avanzar(400);
  await p.pulsar('Alien Película');
  await p.avanzar(10);
  await p.pulsar('Ver después');
  await p.avanzar(50);
  assert.equal(tv.despues.length, 1);
  assert.match(p.texto(), /Guardado para ver después/);
  assert.ok(nombres(p).includes('Quitar de la lista'));
  await p.pulsar('Cerrar');
  await p.pulsar('Borrar la búsqueda');
  await p.avanzar(50);
  assert.match(p.texto(), /Ver después\nA\nAlien/);
});

test('Series: elegir episodio por temporada y verlo', async () => {
  const tv = crearTv();
  tv.episodios['20'] = [
    { kind: 'episode', ref: ref('series', 201, { s: 1, e: 1 }), title: 'Piloto' },
    { kind: 'episode', ref: ref('series', 202, { s: 1, e: 2 }) },
    { kind: 'episode', ref: ref('series', 203, { s: 2, e: 1 }), title: 'Vuelta' },
  ];
  const p = await conectada(tv);
  await p.escribir('q', 'alias');
  await p.avanzar(400);
  await p.pulsar('Alias Serie');
  await p.pulsar('Elegir episodio');
  await p.avanzar(50);
  assert.match(p.texto(), /Temporada 1[\s\S]*Piloto[\s\S]*Episodio 2[\s\S]*Temporada 2[\s\S]*Vuelta/);
  await p.pulsar('Vuelta Episodio · Alias · T2 E1');
  await p.pulsar('Volver');
  assert.match(p.texto(), /Temporada 1/, '«Volver» regresa a la lista de episodios');
  await p.pulsar('Episodio 2 Episodio · Alias · T1 E2');
  await p.pulsar('Ver en la TV');
  await p.avanzar(50);
  assert.deepEqual(tv.abiertos[0].ref, ref('series', 202, { s: 1, e: 2 }));
});

test('la carátula solo se pide al catálogo público; la de un proveedor, nunca', async () => {
  const tv = crearTv();
  // Aunque una TV defectuosa la mandara, la página no la pide.
  tv.seguir = [
    { kind: 'vod', ref: ref('vod', 10), title: 'Alien', img: 'https://image.tmdb.org/t/p/w500/alien.jpg' },
    { kind: 'vod', ref: ref('vod', 11), title: 'Otra', img: 'http://proveedor.example/u/clave/1.jpg' },
    { kind: 'vod', ref: ref('vod', 12), title: 'Rara', img: 'https://image.tmdb.org.malo.example/x.jpg' },
    { kind: 'vod', ref: ref('vod', 13), title: 'Con datos', img: 'https://image.tmdb.org/x.jpg?u=pepe' },
    { kind: 'vod', ref: ref('vod', 14), title: 'Barra', img: 'https://image.tmdb.org/t/p/w500\\..\\x.jpg' },
  ];
  const p = await conectada(tv);
  const fuentes = p.documento.querySelectorAll('img').map((i) => i.getAttribute('src'));
  assert.deepEqual(fuentes, ['https://image.tmdb.org/t/p/w154/alien.jpg']);
});

test('reproducción: pausa al instante, salto, barra y siguiente', async () => {
  const tv = crearTv({ video: { ...pelicula(), st: 'Saga', s: 1, e: 2, next: true } });
  const p = await conectada(tv);
  assert.equal(p.$('ahora').hidden, false);
  await p.pulsar('Abrir los controles de «Alien»');
  assert.equal(p.$('video').open, true);
  assert.match(p.texto(), /Alien\nSaga · T1 E2/);
  assert.equal(p.$('video-dur').textContent, '1:40:00');
  assert.equal(p.$('barra').getAttribute('aria-valuetext'), '10:00 de 1:40:00');

  // Pausa: el botón cambia sin esperar a la TV.
  p.botones().find((b) => b.nombre === 'Pausa' && b.nodo.id === 'v-pausa').nodo.click();
  assert.equal(p.$('v-pausa').getAttribute('aria-label'), 'Reproducir');
  await p.avanzar(50);
  assert.equal(tv.video.playing, false);
  assert.deepEqual(ordenes(tv, 'player.toggle'), [{ play: false }]);

  await p.pulsar('Avanzar 10 segundos');
  await p.avanzar(50);
  assert.equal(tv.video.pos, 610000);
  await p.pulsar('Retroceder 10 segundos');
  await p.avanzar(50);
  assert.deepEqual(ordenes(tv, 'player.seek'), [{ by: 10000 }, { by: -10000 }]);

  // La barra: mientras se arrastra no manda nada; al soltar, una orden.
  p.$('barra').value = '3000000';
  p.$('barra').dispatch('input');
  assert.equal(p.$('video-pos').textContent, '50:00');
  p.$('barra').dispatch('change');
  await p.avanzar(50);
  assert.deepEqual(ordenes(tv, 'player.seek').at(-1), { pos: 3000000 });

  await p.pulsar('Siguiente episodio');
  await p.avanzar(50);
  assert.equal(tv.video.e, 3);
  await p.avanzar(3000);
  assert.ok(!nombres(p).includes('Siguiente episodio'), 'sin siguiente no hay botón');
});

test('reproducción: si la pausa falla se deshace y se dice', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alien»');
  tv.ordenes = { ...tv.ordenes };
  tv.video = null; // se cerró en la TV justo antes
  p.$('v-pausa').click();
  await p.avanzar(50);
  assert.equal(p.$('video').open, false, 'la hoja de un vídeo que ya no existe se cierra');
  assert.match(p.texto(), /No hay nada reproduciéndose en la TV/, 'y se dice donde se ve');
});

test('audio y subtítulos con nombres legibles; velocidad', async () => {
  const tv = crearTv({ video: pelicula() });
  tv.pistas = {
    audio: [{ id: 'a1', lang: 'spa', ch: 6, sel: true }, { id: 'a2', lang: 'eng', ch: 2 }, { id: 'a3' }],
    subs: [{ id: 's1', lang: 'es' }, { id: 's2', title: 'Comentarios del director' }],
  };
  const p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alien»');
  await p.pulsar('Audio');
  await p.avanzar(50);
  assert.deepEqual(nombres(p).filter((n) => n !== 'Cerrar'), ['Español · 5.1', 'Inglés · 2.0', 'Pista 3']);
  const elegidas = () => p.$('hoja').querySelectorAll('.opcion').map((b) => b.getAttribute('aria-pressed'));
  assert.deepEqual(elegidas(), ['true', 'false', 'false']);
  await p.pulsar('Inglés · 2.0');
  await p.avanzar(50);
  assert.deepEqual(ordenes(tv, 'player.audio'), [{ id: 'a2' }]);
  assert.deepEqual(elegidas(), ['false', 'true', 'false']);
  assert.match(p.texto(), /Elegido: Inglés · 2.0/);
  await p.pulsar('Cerrar');

  await p.pulsar('Subtítulos');
  await p.avanzar(50);
  assert.deepEqual(elegidas(), ['true', 'false', 'false'], '«Sin subtítulos» va elegido si no hay ninguno');
  assert.ok(nombres(p).includes('Sin subtítulos'));
  await p.pulsar('Comentarios del director');
  await p.avanzar(50);
  assert.deepEqual(ordenes(tv, 'player.subtitle'), [{ id: 's2' }]);
  await p.pulsar('Cerrar');

  await p.pulsar('Velocidad');
  assert.deepEqual(nombres(p).filter((n) => n !== 'Cerrar'), ['0,5×', '0,75×', 'Normal', '1,25×', '1,5×', '2×']);
  await p.pulsar('1,5×');
  await p.avanzar(50);
  assert.equal(tv.video.rate, 1.5);
});

test('en directo no hay barra, saltos ni velocidad', async () => {
  const tv = crearTv({ video: { playing: true, pos: 0, live: true, rate: 1, title: 'Alfa TV', ref: ref('live', 30) } });
  const p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alfa TV»');
  assert.match(p.texto(), /En directo/);
  assert.equal(p.$('video-tiempo').visible, false);
  const n = nombres(p);
  for (const fuera of ['Avanzar 10 segundos', 'Retroceder 10 segundos', 'Velocidad']) assert.ok(!n.includes(fuera), fuera);
  assert.ok(n.includes('Pausa'));
});

test('Detener pide confirmación antes de cerrar lo que se ve', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alien»');
  await p.pulsar('Detener');
  assert.match(p.texto(), /¿Dejar de ver en la TV\?/);
  assert.equal(ordenes(tv, 'player.stop').length, 0);
  await p.pulsar('Cancelar');
  assert.ok(tv.video, 'cancelar no detiene');
  await p.pulsar('Abrir los controles de «Alien»');
  await p.pulsar('Detener');
  await p.pulsar('Detener');
  await p.avanzar(50);
  assert.equal(tv.video, null);
  assert.equal(p.$('ahora').hidden, true);
  assert.match(p.texto(), /Detenido en la TV/);
});

test('lo que se ve sin rastro (privado) se puede pausar sin decir qué es', async () => {
  const tv = crearTv({ video: { playing: true, pos: 1000, dur: 5000, rate: 1 } });
  const p = await conectada(tv);
  assert.equal(p.$('ahora-titulo').textContent, 'Reproduciendo en la TV');
  assert.ok(!nombres(p).includes('Ver después'));
});

test('un aviso de la TV actualiza la barra sin esperar al sondeo', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  assert.equal(tv.suscritos.size, 1);
  assert.deepEqual(ordenes(tv, 'events.subscribe'), [{ topics: ['player', 'text', 'notice'] }]);
  tv.video = null;
  tv.avisar('player', {});
  await p.avanzar(0);
  assert.equal(p.$('ahora').hidden, true);
  tv.campo = { label: 'Clave de Trakt', kind: 'text', value: 'AB' };
  tv.avisar('text', { field: true, label: 'Clave de Trakt', kind: 'text', value: 'AB' });
  await p.avanzar(0);
  assert.equal(p.$('tab-escribir-marca').hidden, false, 'marca en la pestaña: hay un campo esperando');
  assert.match(p.texto(), /La TV espera texto/);
  // La marca no es solo un punto de color: el lector de pantalla la lee.
  await p.pulsar('Escribir La TV espera texto: escríbelo en la pestaña Escribir.');
  assert.equal(p.$('tab-escribir-marca').hidden, true, 'al entrar se quita');
  assert.equal(p.$('texto').value, 'AB');
});

test('cruceta: manda teclas; Atrás con vídeo explica por qué no', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  await p.pulsar('Mando');
  for (const t of ['Arriba', 'Derecha', 'OK', 'Menú']) await p.pulsar(t);
  await p.avanzar(50);
  assert.deepEqual(tv.teclas, ['up', 'right', 'ok', 'menu']);
  tv.video = pelicula();
  await p.pulsar('Atrás');
  await p.avanzar(50);
  assert.match(p.$('alerta').textContent, /Atrás no saca del vídeo/);
});

test('cruceta: mantener pulsada una flecha la repite y soltar la para', async () => {
  const tv = crearTv();
  const p = await conectada(tv);
  await p.pulsar('Mando');
  const abajo = p.botones().find((b) => b.nombre === 'Abajo').nodo;
  abajo.dispatch('pointerdown');
  await p.avanzar(2000);
  abajo.dispatch('pointerup');
  abajo.dispatch('click'); // el navegador manda también el clic: no cuenta doble
  const cuantas = tv.teclas.length;
  assert.ok(cuantas >= 5 && cuantas <= 8, `repite sin pasar de 4 por segundo (${cuantas} en 2 s)`);
  await p.avanzar(2000);
  assert.equal(tv.teclas.length, cuantas, 'al soltar se para');
});

test('la cruceta no se invierte en árabe y los códigos van de izquierda a derecha', async () => {
  const tv = crearTv();
  const p = await conectada(tv, 'web', { idiomas: ['ar-SA'] });
  assert.equal(p.documento.documentElement.getAttribute('dir'), 'rtl');
  assert.equal(p.documento.documentElement.getAttribute('lang'), 'ar');
  assert.equal(p.documento.querySelector('.cruceta').getAttribute('dir'), 'ltr');
  for (const id of ['codigo', 'barra', 'clave']) assert.equal(p.$(id).getAttribute('dir'), 'ltr', id);
  await p.pulsar('Mando'.replace('Mando', p.$('tab-mando').textContent.trim()));
  await p.pulsar(p.documento.querySelector('.t-izquierda').getAttribute('aria-label'));
  await p.avanzar(50);
  assert.deepEqual(tv.teclas, ['left']);
});

test('visita: solo lo que su pase permite, sin botones que no hacen nada', async () => {
  const tv = crearTv({ video: pelicula() });
  tv.seguir = [{ kind: 'vod', ref: ref('vod', 10), title: 'Alien', pos: 5, dur: 10 }];
  const p = await abrir({ tv, hash: '#s=' + tv.invitar('guest').secreto });
  await p.avanzar(50);
  assert.equal(p.fase(), 'lista');
  assert.equal(p.$('visita').hidden, false);
  assert.equal(p.$('tab-mando').visible, false, 'sin cruceta');
  assert.doesNotMatch(p.texto(), /Seguir viendo\n/, 'sin historial');
  assert.match(p.texto(), /Busca algo y ponlo en la TV/);
  assert.equal(ordenes(tv, 'library.continue').length, 0, 'ni lo pide');
  assert.equal(ordenes(tv, 'events.subscribe').length, 0, 'sondea en vez de suscribirse');

  await p.escribir('q', 'alien');
  await p.avanzar(400);
  await p.pulsar('Alien Película');
  const enHoja = nombres(p);
  assert.ok(enHoja.includes('Ver en la TV'));
  assert.ok(!enHoja.includes('Abrir ficha') && !enHoja.includes('Ver después'));
  await p.pulsar('Cerrar');

  await p.pulsar('Abrir los controles de «Alien»');
  const enVideo = nombres(p);
  assert.ok(enVideo.includes('Pausa') && enVideo.includes('Avanzar 10 segundos'));
  for (const fuera of ['Audio', 'Subtítulos', 'Velocidad', 'Detener', 'Ver después']) {
    assert.ok(!enVideo.includes(fuera), fuera);
  }
  // Ninguna orden de la visita fue rechazada por falta de permiso.
  await p.avanzar(5000);
  assert.equal(tv.recibidas.filter(([o]) => !tv.ordenes[o].includes('guest')).length, 0);
});

test('pegar una clave: solo viaja tras el OK en la TV', async () => {
  const tv = crearTv({ campo: { label: 'Clave del asistente', kind: 'text', secret: true } });
  const p = await conectada(tv);
  assert.match(p.texto(), /viaja sin cifrar por tu wifi\. Para claves, usa la app Rensi\./);
  assert.equal(p.$('texto').visible, false, 'no hay escritura en vivo en un campo de clave');
  p.$('clave').value = 'sk-secreta';
  await p.pulsar('Enviar a la TV');
  assert.match(p.texto(), /Confirma en la TV/);
  assert.equal(tv.campo.value, undefined, 'aún no está en el campo');
  assert.equal(ordenes(tv, 'text.set').length, 0);
  await p.avanzar(20000);
  assert.equal(p.fase(), 'lista', 'esperar a una persona no es una caída');
  tv.oferta.decir('ok');
  await p.avanzar(50);
  assert.equal(tv.campo.value, 'sk-secreta');
  assert.match(p.texto(), /Pegado en la TV/);
  assert.equal(p.$('clave').value, '', 'la clave no se queda en la página');
  assert.equal(ordenes(tv, 'text.submit').length, 0, 'en un campo de clave el Aceptar se da con el mando');
  assert.ok(!JSON.stringify(p.tarro.local).includes('sk-secreta'));
});

test('pegar una clave: rechazada, sin respuesta, y TV que aún no sabe preguntar', async () => {
  const tv = crearTv({ campo: { label: 'Clave', secret: true } });
  const p = await conectada(tv);
  p.$('clave').value = 'x1';
  await p.pulsar('Enviar a la TV');
  tv.oferta.decir('rejected');
  await p.avanzar(50);
  assert.match(p.$('alerta').textContent, /En la TV han dicho que no/);
  assert.equal(p.$('clave').value, '', 'rechazada: la clave no se queda en la página');
  p.$('clave').value = 'x2';
  await p.pulsar('Enviar a la TV');
  tv.oferta.decir('timeout');
  await p.avanzar(50);
  assert.match(p.$('alerta').textContent, /Nadie lo confirmó en la TV/);

  const vieja = crearTv({ campo: { label: 'Clave', secret: true } });
  delete vieja.ordenes['text.offer'];
  const q = await conectada(vieja);
  assert.equal(q.$('clave-form').visible, false);
  assert.match(q.texto(), /usa la app Rensi o el mando de la TV/);
});

test('una dirección de lista avisa de que viaja sin cifrar', async () => {
  const tv = crearTv({ campo: { label: 'Dirección de la lista', kind: 'url', value: '' } });
  const p = await conectada(tv);
  assert.equal(p.$('escribir-aviso').visible, true);
  assert.equal(p.$('texto').getAttribute('inputmode'), 'url');
});

test('Pasar a la otra TV: elegir destino, «Pasando a…» y «Ya está en…»', async () => {
  const tv = crearTv({ video: pelicula(), otras: [{ id: 'a1b2c3d4e5f60718', name: 'Dormitorio' }, { id: 'ffffffffffffffff', name: 'Cocina' }] });
  const p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alien»');
  await p.pulsar('Pasar a la otra TV');
  await p.avanzar(50);
  assert.match(p.texto(), /¿A qué TV lo pasas\?/);
  assert.deepEqual(nombres(p).filter((n) => n.startsWith('Pasar a')), ['Pasar a Dormitorio', 'Pasar a Cocina']);
  // La otra TV tarda en abrirlo; esta sigue contestando a lo demás.
  const ejecutar = tv.ejecutar;
  tv.ejecutar = (o, a, papel, s) => (o !== 'handoff.send' ? ejecutar(o, a, papel, s)
    : new Promise((hecho) => p.reloj.poner(() => hecho(ejecutar(o, a, papel, s)), 15000)));
  await p.pulsar('Pasar a Dormitorio');
  await p.avanzar(12000);
  assert.match(p.texto(), /Pasando a Dormitorio…/);
  assert.equal(p.fase(), 'lista', 'esperar a la otra TV no es una caída');
  await p.avanzar(4000);
  assert.deepEqual(tv.pasados, ['a1b2c3d4e5f60718']);
  assert.match(p.texto(), /Ya está en Dormitorio/);
  await p.avanzar(3000);
  assert.equal(p.$('ahora').hidden, true, 'aquí ya no se ve');
});

test('Pasar a la otra TV: sin otra TV, errores con el nombre del destino, y apagado', async () => {
  const tv = crearTv({ video: pelicula() });
  const p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alien»');
  await p.pulsar('Pasar a la otra TV');
  await p.avanzar(50);
  assert.match(p.texto(), /No hay otra TV encendida con Rensi en la misma wifi\./);
  await p.pulsar('Cerrar');

  tv.otras = [{ id: 'a1b2c3d4e5f60718', name: 'Dormitorio' }];
  const frases = {
    no_source: /Dormitorio no tiene esta lista\./, parental: /Dormitorio pide el PIN: escríbelo allí\./,
    unreachable: /Dormitorio no responde\./, failed: /Dormitorio no pudo abrirlo\./,
    cannot_move: /Con esta lista no se puede pasar a otra TV/, busy: /Espera un momento/,
  };
  for (const [codigo, frase] of Object.entries(frases)) {
    tv.alPasar = codigo;
    await p.pulsar('Pasar a la otra TV');
    await p.avanzar(50);
    await p.pulsar('Pasar a Dormitorio');
    await p.avanzar(50);
    assert.match(p.texto(), frase, codigo);
    assert.ok(tv.video, 'aquí se sigue viendo');
    assert.ok(nombres(p).includes('Pasar a Dormitorio'), 'se puede reintentar');
    await p.pulsar('Cerrar');
  }

  tv.relevo = false;
  await p.pulsar('Pasar a la otra TV');
  await p.avanzar(50);
  assert.match(p.texto(), /En la TV está apagado «Enviar y traer entre aparatos»/);
  await p.pulsar('Cerrar');
  assert.ok(!nombres(p).includes('Pasar a la otra TV'), 'apagado: el botón se esconde');
});

test('Pasar a la otra TV: sin las órdenes (TV anterior) o de visita no hay botón', async () => {
  const vieja = crearTv({ video: pelicula() });
  delete vieja.ordenes['handoff.send'];
  delete vieja.ordenes['handoff.targets'];
  const p = await conectada(vieja);
  await p.pulsar('Abrir los controles de «Alien»');
  assert.ok(!nombres(p).includes('Pasar a la otra TV'));

  const tv = crearTv({ video: pelicula(), otras: [{ id: 'a1b2c3d4e5f60718', name: 'Dormitorio' }] });
  const q = await conectada(tv, 'guest');
  await q.pulsar('Abrir los controles de «Alien»');
  assert.ok(!nombres(q).includes('Pasar a la otra TV'));
});

test('Pasar a la otra TV: si la otra pide su PIN se espera, y el aviso dice cómo acabó', async () => {
  const otras = [{ id: 'a1b2c3d4e5f60718', name: 'Dormitorio' }];
  // Ponen el PIN allí: llega `moved`.
  let tv = crearTv({ video: pelicula(), otras, alPasar: 'parental' });
  let p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alien»');
  await p.pulsar('Pasar a la otra TV');
  await p.avanzar(50);
  await p.pulsar('Pasar a Dormitorio');
  await p.avanzar(50);
  assert.match(p.texto(), /Dormitorio pide el PIN: escríbelo allí\./);
  await p.avanzar(30000);
  assert.match(p.texto(), /Dormitorio pide el PIN: escríbelo allí\./, 'sigue esperando');
  tv.video = null;
  tv.avisar('notice', { kind: 'handoff', code: 'moved', name: 'Dormitorio' });
  await p.avanzar(50);
  assert.match(p.texto(), /Ya está en Dormitorio/);
  assert.equal(p.$('hoja').hasAttribute('open'), false);

  // Nadie lo pone: `parental_timeout`, y aquí se sigue viendo.
  tv = crearTv({ video: pelicula(), otras, alPasar: 'parental' });
  p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alien»');
  await p.pulsar('Pasar a la otra TV');
  await p.avanzar(50);
  await p.pulsar('Pasar a Dormitorio');
  await p.avanzar(90000);
  tv.avisar('notice', { kind: 'handoff', code: 'parental_timeout', name: 'Dormitorio' });
  await p.avanzar(50);
  assert.match(p.texto(), /Nadie puso el PIN en Dormitorio\. Se sigue viendo en esta TV\./);
  assert.doesNotMatch(p.texto(), /pide el PIN/);
  assert.ok(tv.video);

  // Sin avisos (no llegan): si aquí deja de verse dentro de la espera, es que pasó.
  tv = crearTv({ video: pelicula(), otras, alPasar: 'parental' });
  p = await conectada(tv);
  await p.pulsar('Abrir los controles de «Alien»');
  await p.pulsar('Pasar a la otra TV');
  await p.avanzar(50);
  await p.pulsar('Pasar a Dormitorio');
  await p.avanzar(5000);
  tv.suscritos.clear();
  tv.video = null;
  await p.avanzar(3000);
  assert.match(p.texto(), /Ya está en Dormitorio/);
  assert.doesNotMatch(p.texto(), /No hay nada reproduciéndose/);

  // Un aviso que nadie esperaba no hace nada.
  tv = crearTv({ video: pelicula(), otras });
  p = await conectada(tv);
  tv.avisar('notice', { kind: 'handoff', code: 'moved', name: '<b>x</b>' });
  tv.avisar('notice', null);
  await p.avanzar(50);
  assert.doesNotMatch(p.texto(), /Ya está en/);
});
