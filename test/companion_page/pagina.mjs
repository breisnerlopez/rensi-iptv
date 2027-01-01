// Abre la página de verdad (index.html + textos.js + enlace.js + app.js)
// contra la TV de mentira, con un reloj que la prueba mueve a mano.
import fs from 'node:fs';
import vm from 'node:vm';
import { leerHtml, textoVisible, botonesVisibles } from './dom.mjs';

const RAIZ = new URL('../../assets/companion/', import.meta.url);
export const leer = (f) => fs.readFileSync(new URL(f, RAIZ), 'utf8');

const real = { inmediato: setImmediate };

export function crearReloj(inicio = 1_700_000_000_000) {
  const reloj = {
    ahora: inicio,
    tareas: [],
    n: 1,
    poner(f, ms = 0) {
      const id = reloj.n++;
      reloj.tareas.push({ id, cuando: reloj.ahora + Math.max(0, ms), f });
      return id;
    },
    repetir(f, ms) {
      const id = reloj.n++;
      reloj.tareas.push({ id, cuando: reloj.ahora + ms, f, cada: ms });
      return id;
    },
    quitar(id) { reloj.tareas = reloj.tareas.filter((t) => t.id !== id); },
    pronto(f) { return reloj.poner(f, 0); },
  };
  return reloj;
}

const respirar = () => new Promise((hecho) => real.inmediato(hecho));

/** Deja pasar `ms` del reloj de mentira, ejecutando lo que toque por orden. */
export async function avanzar(reloj, ms = 0) {
  const hasta = reloj.ahora + ms;
  for (let vueltas = 0; vueltas < 20000; vueltas++) {
    await respirar();
    const lista = reloj.tareas.filter((t) => t.cuando <= hasta).sort((a, b) => a.cuando - b.cuando || a.id - b.id);
    if (lista.length === 0) break;
    const t = lista[0];
    reloj.ahora = Math.max(reloj.ahora, t.cuando);
    if (t.cada) t.cuando += t.cada; else reloj.quitar(t.id);
    t.f();
  }
  reloj.ahora = hasta;
  await respirar();
}

/**
 * Abre la página. `tarro` es lo que el navegador guarda entre visitas (la
 * cookie del pase y el almacenamiento local): pásalo otra vez para «recargar».
 */
export async function abrir({ tv, hash = '', idiomas = ['es-ES'], tarro, enLinea = true, agente } = {}) {
  const reloj = tv.reloj || (tv.reloj = crearReloj());
  const navegador = tarro || { pase: null, local: {} };
  const documento = leerHtml(leer('index.html'));
  const historial = [];
  const ventana = {
    document: documento,
    navigator: {
      languages: idiomas, language: idiomas[0], onLine: enLinea,
      userAgent: agente || 'Mozilla/5.0 (Linux; Android 14) Mobile Chrome/120',
    },
    location: { protocol: 'http:', host: '192.168.1.20:48656', hash, pathname: '/', recargas: 0, reload() { this.recargas++; } },
    history: { replaceState: (a, b, url) => { historial.push(url); ventana.location.hash = ''; } },
    localStorage: {
      getItem: (k) => (k in navegador.local ? navegador.local[k] : null),
      setItem: (k, v) => { navegador.local[k] = String(v); },
      removeItem: (k) => { delete navegador.local[k]; },
    },
    fetch: (ruta, o) => tv.fetch(ruta, o, navegador),
    WebSocket: tv.claseDeSocket(navegador, reloj),
    setTimeout: (f, ms) => reloj.poner(f, ms),
    clearTimeout: (id) => reloj.quitar(id),
    setInterval: (f, ms) => reloj.repetir(f, ms),
    clearInterval: (id) => reloj.quitar(id),
    oyentes: {},
    addEventListener(tipo, f) { (ventana.oyentes[tipo] ||= []).push(f); },
    emitir(tipo, ev = {}) { for (const f of ventana.oyentes[tipo] || []) f(ev); },
    console,
  };
  ventana.window = ventana;
  ventana.self = ventana;
  const contexto = vm.createContext(ventana);
  ventana.__ahora = () => reloj.ahora;
  vm.runInContext('Date.now = __ahora;', contexto);
  for (const f of ['textos.js', 'enlace.js', 'app.js']) {
    vm.runInContext(leer(f), contexto, { filename: f });
  }
  const pagina = {
    tv, reloj, documento, ventana, historial, tarro: navegador,
    $: (id) => documento.getElementById(id),
    avanzar: (ms) => avanzar(reloj, ms),
    texto: () => textoVisible(documento),
    botones: () => botonesVisibles(documento),
    /** Pulsa el botón visible con ese nombre exacto. */
    async pulsar(nombre) {
      const b = botonesVisibles(documento).find((x) => x.nombre === nombre);
      if (!b) throw new Error(`No hay botón visible «${nombre}». Hay: ${botonesVisibles(documento).map((x) => x.nombre).join(' | ')}`);
      b.nodo.click();
      await avanzar(reloj, 0);
    },
    async escribir(id, valor) {
      const n = documento.getElementById(id);
      n.value = valor;
      n.dispatch('input');
      await avanzar(reloj, 0);
    },
    /** El teléfono se bloquea (`true`) o vuelve (`false`). */
    async ocultar(si) {
      documento.hidden = si;
      documento.dispatch('visibilitychange');
      await avanzar(reloj, 0);
    },
    fase: () => documento.body.getAttribute('data-fase'),
  };
  await avanzar(reloj, 0);
  return pagina;
}

/** La página ya conectada con pase de `papel`. */
export async function conectada(tv, papel = 'web', opciones = {}) {
  const pase = tv.conPase(papel);
  const pagina = await abrir({ tv, tarro: { pase, local: { 'rensi.pase': '1' } }, ...opciones });
  await pagina.avanzar(50);
  return pagina;
}
