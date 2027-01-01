// Una TV de mentira que cumple el contrato de la puerta HTTP
// (docs/dev/servicio-de-control.md) y de las órdenes del compañero
// (lib/services/commands/areas/*_commands.dart), para probar la página sin
// aparato. La paridad con la puerta de verdad la prueba
// test/services/local_hub/pagina_paridad_test.dart.
import fs from 'node:fs';

const RAIZ = new URL('../../assets/companion/', import.meta.url);
const MANIFIESTO = JSON.parse(fs.readFileSync(new URL('manifest.json', RAIZ), 'utf8'));

// Quién puede qué, como en el registro de la TV.
const TODOS = ['web', 'guest'];
const MIEMBROS = ['web'];
export const PAPELES = {
  'text.state': TODOS, 'text.set': TODOS, 'text.submit': TODOS, 'text.offer': TODOS,
  'nav.key': MIEMBROS,
  'search.query': TODOS, 'search.episodes': TODOS, 'item.detail': MIEMBROS, 'item.watch': TODOS,
  'library.continue': MIEMBROS, 'library.later': MIEMBROS, 'library.save': MIEMBROS, 'library.saved': MIEMBROS,
  'player.state': TODOS, 'player.toggle': TODOS, 'player.seek': TODOS, 'player.next': TODOS,
  'player.stop': MIEMBROS, 'player.tracks': MIEMBROS, 'player.audio': MIEMBROS,
  'player.subtitle': MIEMBROS, 'player.speed': MIEMBROS,
  'events.subscribe': MIEMBROS, 'events.unsubscribe': MIEMBROS,
  'handoff.targets': MIEMBROS, 'handoff.send': MIEMBROS,
};

const FUENTE = 'a'.repeat(32);
export const ref = (ct, id, mas = {}) => ({ ct, id: String(id), src: FUENTE, ...mas });

export function catalogoDePrueba() {
  return [
    { kind: 'vod', ref: ref('vod', 10), title: 'Alien', img: 'https://image.tmdb.org/t/p/w500/alien.jpg' },
    { kind: 'vod', ref: ref('vod', 11), title: 'Aliens: el regreso' },
    { kind: 'show', show: { sid: '20', src: FUENTE }, title: 'Alias', img: 'https://proveedor.example/caratula.jpg?u=pepe&p=clave' },
    { kind: 'live', ref: ref('live', 30), title: 'Alfa TV' },
  ];
}

export function crearTv(opciones = {}) {
  const tv = {
    nombre: 'Salón',
    encendida: true,        // false: dormida u otra wifi (no contesta a nada)
    web: true,              // interruptor de la página
    companero: true,        // interruptor «Conectar el móvil» (órdenes)
    bloqueada: false,       // app cerrada con PIN
    version: MANIFIESTO.v,
    ordenes: { ...PAPELES },
    invitacion: null,
    fallosDeCodigo: 0,
    pases: new Map(),       // pase → {papel, nombre}
    sockets: new Set(),
    suscritos: new Set(),
    recibidas: [],          // [orden, argumentos] en el orden en que llegaron
    campo: null,            // {label, kind, secret, max, submit, value}
    enviados: 0,            // veces que se dio «Intro»
    oferta: null,           // pregunta de pegar pendiente
    catalogo: catalogoDePrueba(),
    episodios: {},
    seguir: [],
    despues: [],
    sinLista: false,
    video: null,
    pistas: { audio: [], subs: [] },
    teclas: [],
    abiertos: [],
    fichas: [],
    otras: [],              // las otras TV que esta ve: [{id, name}]
    relevo: true,           // interruptor «enviar y traer entre aparatos»
    alPasar: null,          // código de error al pasar, o null = va
    pasados: [],
    lenta: 0,               // ms que tarda en contestar una orden
    reloj: null,
    ...opciones,
  };

  tv.invitar = (papel = 'web') => {
    tv.fallosDeCodigo = 0;
    tv.invitacion = { secreto: 'S' + 'x'.repeat(21), codigo: '123456', papel };
    return tv.invitacion;
  };

  /** Un navegador que ya tiene pase. Devuelve el pase. */
  tv.conPase = (papel = 'web') => {
    const pase = 'pase-' + (tv.pases.size + 1);
    tv.pases.set(pase, { papel, nombre: 'Móvil' });
    return pase;
  };

  tv.ordenesDe = (papel) => Object.keys(tv.ordenes).filter((o) => tv.ordenes[o].includes(papel));

  /** «Olvidar este móvil» desde la TV: corta la conexión en el acto. */
  tv.olvidar = (pase) => {
    tv.pases.delete(pase);
    for (const s of [...tv.sockets]) if (s.pase === pase) s.cerrarDesdeLaTv(1008);
  };

  /** Apagar el interruptor de la página cierra los sockets abiertos. */
  tv.apagarWeb = () => {
    tv.web = false;
    for (const s of [...tv.sockets]) s.cerrarDesdeLaTv(1001);
  };

  /**
   * La conexión se muere sin que el navegador se entere (el teléfono se
   * bloqueó, la TV se durmió y despertó): lo que se mande se pierde.
   */
  tv.cortarEnSilencio = () => {
    for (const s of tv.sockets) s.muerto = true;
    tv.sockets.clear();
    tv.suscritos.clear();
  };

  tv.avisar = (tema, d) => {
    for (const s of tv.suscritos) s.recibir({ ev: tema, d });
  };

  function json(estado, cuerpo) {
    return { status: estado, ok: estado >= 200 && estado < 300, json: async () => cuerpo };
  }

  /** `fetch` del navegador contra esta TV. `tarro` guarda la cookie. */
  tv.fetch = async (ruta, o = {}, tarro) => {
    if (!tv.encendida) throw new TypeError('Failed to fetch');
    const metodo = o.method || 'GET';
    if (!tv.web) return json(404, null);
    if (ruta === '/api/v1/pair' && metodo === 'POST') {
      const cuerpo = JSON.parse(o.body);
      const inv = tv.invitacion;
      if (tv.freno) return json(429, { ok: false, e: 'rate' });
      if (!inv) return json(403, { ok: false, e: 'expired' });
      if (cuerpo.s !== inv.secreto && cuerpo.code !== inv.codigo) {
        if (++tv.fallosDeCodigo >= 5) tv.invitacion = null;
        return json(403, { ok: false, e: 'code' });
      }
      tv.invitacion = null;
      const pase = 'pase-' + (tv.pases.size + 1) + '-' + Math.random().toString(36).slice(2);
      tv.pases.set(pase, { papel: inv.papel, nombre: cuerpo.name });
      tarro.pase = pase;
      return json(200, { ok: true, r: { role: inv.papel, commands: tv.ordenesDe(inv.papel), tv: tv.nombre } });
    }
    if (ruta === '/api/v1/me') {
      const p = tv.pases.get(tarro.pase);
      if (!p) return json(401, null);
      return json(200, { ok: true, r: { role: p.papel, commands: tv.ordenesDe(p.papel), tv: tv.nombre } });
    }
    if (ruta === '/api/v1/leave' && metodo === 'POST') {
      tv.olvidar(tarro.pase);
      tarro.pase = null;
      return json(200, { ok: true });
    }
    if (ruta.startsWith('/api/')) return json(404, null);
    if (ruta === '/version.json') return json(200, { v: tv.version });
    const camino = ruta === '/' ? '/index.html' : ruta;
    if (!MANIFIESTO.files[camino]) return json(404, null);
    const texto = fs.readFileSync(new URL('.' + camino, RAIZ), 'utf8');
    return json(200, camino.endsWith('.json') ? JSON.parse(texto) : texto);
  };

  // ── Órdenes ──────────────────────────────────────────────────────────────

  const bien = (r = {}) => ({ ok: true, r });
  const mal = (e) => ({ ok: false, e });

  function estadoDelCampo() {
    const c = tv.campo;
    if (!c) return { field: false };
    return {
      field: true, label: c.label, kind: c.kind || 'text',
      ...(c.secret ? { secret: true } : { value: c.value || '' }),
      ...(c.max ? { max: c.max } : {}), ...(c.submit ? { submit: true } : {}),
    };
  }

  function estadoDelVideo() {
    const v = tv.video;
    if (!v) return null;
    return {
      code: v.buffering ? 'buffering' : (v.playing ? 'playing' : 'paused'),
      pos: v.pos, ...(v.dur ? { dur: v.dur } : {}), ...(v.live ? { live: true } : {}),
      rate: v.rate || 1, ...(v.title ? { title: v.title } : {}), ...(v.st ? { st: v.st } : {}),
      ...(v.s != null ? { s: v.s, e: v.e } : {}), ...(v.next ? { next: true } : {}),
      ...(v.ref ? { ref: v.ref } : {}), ...(v.saved != null ? { saved: v.saved } : {}),
    };
  }

  const misma = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  const titulo = (clave) => tv.catalogo.find((c) => misma(c.ref, clave.ref) || misma(c.show, clave.show));

  tv.ejecutar = async (orden, a, papel, socket) => {
    tv.recibidas.push([orden, a]);
    const quien = tv.ordenes[orden];
    if (!quien) return mal('unknown');
    if (!quien.includes(papel)) return mal('forbidden');
    if (!orden.startsWith('events.')) {
      if (!tv.companero) return mal('off');
      if (tv.bloqueada) return mal('locked');
    }
    switch (orden) {
      case 'handoff.targets':
        if (!tv.relevo) return mal('off');
        return tv.otras.length ? bien({ items: tv.otras }) : mal('none');
      case 'handoff.send':
        if (!tv.relevo) return mal('off');
        if (!tv.video) return mal('nothing');
        if (!tv.otras.some((o) => o.id === a.id)) return mal('bad');
        if (tv.alPasar) { tv.pasandoA = a.id; return mal(tv.alPasar); }
        tv.pasados.push(a.id);
        tv.video = null;
        return bien({ code: 'moved' });
      case 'events.subscribe': tv.suscritos.add(socket); return bien({ topics: a.topics });
      case 'events.unsubscribe': tv.suscritos.delete(socket); return bien();
      case 'text.state': return bien(estadoDelCampo());
      case 'text.set': {
        const c = tv.campo;
        if (!c) return mal('no_field');
        if (c.secret) return mal('secret');
        c.value = c.max ? String(a.value).slice(0, c.max) : String(a.value);
        return bien({ value: c.value });
      }
      case 'text.submit':
        if (!tv.campo || !tv.campo.submit) return mal('no_field');
        if (tv.campo.secret) return mal('secret');
        tv.enviados++;
        return bien();
      case 'text.offer': {
        if (!tv.campo) return mal('no_field');
        if (!a.value) return mal('bad');
        if (tv.oferta) return mal('busy');
        // La TV pregunta; la prueba contesta con `tv.oferta.decir(...)`.
        return new Promise((hecho) => {
          tv.oferta = {
            valor: a.value,
            decir(que) {
              tv.oferta = null;
              if (que === 'ok') { tv.campo.value = a.value; hecho(bien({ code: 'accepted' })); } else hecho(mal(que));
            },
          };
        });
      }
      case 'nav.key':
        if (!['up', 'down', 'left', 'right', 'ok', 'back', 'menu'].includes(a.key)) return mal('bad');
        if (a.key === 'back' && tv.video) return mal('in_player');
        tv.teclas.push(a.key);
        return bien();
      case 'search.query': {
        if (tv.sinLista) return mal('no_source');
        const q = String(a.q).trim().toLowerCase();
        const todos = tv.catalogo.filter((c) => c.kind === a.type && c.title.toLowerCase().includes(q));
        const desde = a.offset || 0, cuantos = a.limit || 20;
        const items = todos.slice(desde, desde + cuantos).map((c) => {
          // Como `safeArtwork`: una carátula del proveedor no viaja.
          const { img, ...resto } = c;
          return img && img.startsWith('https://image.tmdb.org/') && !img.includes('?') ? c : resto;
        });
        return bien({ items, ...(todos.length > desde + cuantos ? { more: true } : {}) });
      }
      case 'search.episodes': {
        const e = tv.episodios[a.show && a.show.sid];
        return e ? bien({ items: e }) : mal('not_found');
      }
      case 'item.detail':
        if (tv.video) return mal('in_player');
        if (!titulo(a)) return mal('not_found');
        tv.fichas.push(a);
        return bien({ code: 'opened' });
      case 'item.watch': {
        if (tv.alVer) return mal(tv.alVer);
        tv.abiertos.push(a);
        const de = titulo(a) || {};
        tv.video = {
          playing: true, pos: a.pos || 0, dur: a.ref.ct === 'live' ? 0 : 6000000, live: a.ref.ct === 'live',
          rate: 1, title: de.title || '', ref: a.ref, saved: tv.despues.some((d) => misma(d.ref, a.ref)),
        };
        return bien({ code: 'opened' });
      }
      case 'library.continue': return tv.sinLista ? mal('no_source') : bien({ items: tv.seguir.slice(0, a.limit || 20) });
      case 'library.later': return tv.sinLista ? mal('no_source') : bien({ items: tv.despues.slice(0, a.limit || 20) });
      case 'library.save': {
        const de = titulo(a);
        if (!de) return mal('not_found');
        tv.despues = tv.despues.filter((d) => d !== de);
        if (a.on) tv.despues.unshift(de);
        if (tv.video && misma(tv.video.ref, a.ref)) tv.video.saved = a.on;
        return bien({ saved: a.on });
      }
      case 'library.saved': {
        const de = titulo(a);
        return de ? bien({ saved: tv.despues.includes(de) }) : mal('not_found');
      }
      case 'player.state': {
        const e = estadoDelVideo();
        return e ? bien(e) : mal('nothing');
      }
      case 'player.toggle':
        if (!tv.video) return mal('nothing');
        tv.video.playing = typeof a.play === 'boolean' ? a.play : !tv.video.playing;
        return bien();
      case 'player.seek': {
        if (!tv.video) return mal('nothing');
        if (tv.video.live) return mal('live');
        if ((a.pos == null) === (a.by == null)) return mal('bad');
        tv.video.pos = Math.max(0, a.pos != null ? a.pos : tv.video.pos + a.by);
        return bien({ pos: tv.video.pos });
      }
      case 'player.next':
        if (!tv.video) return mal('nothing');
        if (!tv.video.next) return mal('last');
        tv.video = { ...tv.video, e: (tv.video.e || 1) + 1, pos: 0, next: false };
        return bien();
      case 'player.stop':
        if (!tv.video) return mal('nothing');
        tv.video = null;
        return bien();
      case 'player.tracks':
        if (!tv.video) return mal('nothing');
        return bien({ audio: tv.pistas.audio, subs: tv.pistas.subs });
      case 'player.audio':
      case 'player.subtitle': {
        if (!tv.video) return mal('nothing');
        const lista = orden === 'player.audio' ? tv.pistas.audio : tv.pistas.subs;
        if (a.id !== '' && !lista.some((p) => p.id === a.id)) return mal('not_found');
        if (orden === 'player.audio' && a.id === '') return mal('not_found');
        for (const p of lista) { if (p.id === a.id) p.sel = true; else delete p.sel; }
        return bien();
      }
      case 'player.speed':
        if (!tv.video) return mal('nothing');
        if (tv.video.live) return mal('live');
        if (![50, 75, 100, 125, 150, 200].includes(a.x)) return mal('bad');
        tv.video.rate = a.x / 100;
        return bien();
      default: return mal('unknown');
    }
  };

  /** La clase `WebSocket` que ve la página. `tarro` es el del navegador. */
  tv.claseDeSocket = (tarro, reloj) => class SocketFalso {
    constructor(url) {
      this.url = url;
      this.pase = tarro.pase;
      this.cerrado = false;
      tv.intentosDeSocket = (tv.intentosDeSocket || 0) + 1;
      reloj.pronto(() => {
        if (this.cerrado) return;
        if (!tv.encendida) return; // nunca contesta: el navegador espera
        const p = tv.pases.get(this.pase);
        // `llena`: la TV ya atiende a todos los que puede (503 al abrir).
        if (!tv.web || !p || tv.llena) return this.cerrarDesdeLaTv(1006);
        this.papel = p.papel;
        tv.sockets.add(this);
        if (this.onopen) this.onopen({});
      });
    }
    send(texto) {
      if (this.cerrado) throw new Error('cerrado');
      if (!tv.encendida || this.muerto) return; // se pierde: la TV ya no está
      const m = JSON.parse(texto);
      // Una trama mayor de 16 KiB la puerta la corta cerrando el canal.
      if (texto.length > 16 * 1024) return this.cerrarDesdeLaTv(1008);
      const p = tv.pases.get(this.pase);
      if (!p) return this.cerrarDesdeLaTv(1008);
      Promise.resolve(tv.ejecutar(m.m, m.a || {}, p.papel, this)).then((r) => {
        const contestar = () => this.recibir({ i: m.i, ...r });
        if (tv.lenta > 0) reloj.poner(contestar, tv.lenta); else reloj.pronto(contestar);
      });
    }
    recibir(mensaje) {
      if (this.cerrado || this.muerto || !tv.encendida) return;
      if (this.onmessage) this.onmessage({ data: JSON.stringify(mensaje) });
    }
    close() {
      this.cerrado = true;
      tv.sockets.delete(this);
      tv.suscritos.delete(this);
    }
    cerrarDesdeLaTv(codigo) {
      if (this.cerrado) return;
      this.cerrado = true;
      tv.sockets.delete(this);
      tv.suscritos.delete(this);
      if (this.onclose) this.onclose({ code: codigo });
    }
  };

  return tv;
}
