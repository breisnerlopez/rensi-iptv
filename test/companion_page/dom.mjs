// Un documento mínimo para probar la página con Node, sin dependencias: lee
// `index.html` de verdad y da a `app.js` lo que usa del navegador (elementos,
// atributos, eventos, diálogos, foco). No dibuja nada: no sustituye a un
// teléfono (desbordes, lector de pantalla); comprueba el recorrido.

const VACIOS = new Set(['meta', 'link', 'input', 'img', 'br', 'hr', 'use', 'path', 'circle', 'rect']);

export class Nodo {
  constructor(etiqueta, documento) {
    this.tagName = etiqueta.toUpperCase();
    this.ownerDocument = documento;
    this.atributos = new Map();
    this.children = [];
    this.parentNode = null;
    this.oyentes = {};
    this._texto = '';
    this._valor = null;
    this.onclick = null;
    this.onchange = null;
  }

  // Atributos
  getAttribute(n) { return this.atributos.has(n) ? this.atributos.get(n) : null; }
  setAttribute(n, v) { this.atributos.set(n, String(v)); }
  removeAttribute(n) { this.atributos.delete(n); }
  hasAttribute(n) { return this.atributos.has(n); }

  get id() { return this.getAttribute('id') || ''; }
  get className() { return this.getAttribute('class') || ''; }
  set className(v) { this.setAttribute('class', v); }
  get hidden() { return this.hasAttribute('hidden'); }
  set hidden(v) {
    // Como en un navegador: en un <svg> la propiedad `hidden` no existe (no
    // toca el atributo). La página tiene que usar el atributo.
    if (this.tagName === 'SVG') throw new Error('`hidden` no es propiedad de un <svg>: usa el atributo');
    v ? this.setAttribute('hidden', '') : this.removeAttribute('hidden');
  }
  get disabled() { return this.hasAttribute('disabled'); }
  set disabled(v) { v ? this.setAttribute('disabled', '') : this.removeAttribute('disabled'); }
  get open() { return this.hasAttribute('open'); }
  get checked() { return this.hasAttribute('checked'); }
  set checked(v) { v ? this.setAttribute('checked', '') : this.removeAttribute('checked'); }
  get selected() { return this.hasAttribute('selected'); }
  set selected(v) { v ? this.setAttribute('selected', '') : this.removeAttribute('selected'); }
  get max() { return this.getAttribute('max'); }
  set max(v) { this.setAttribute('max', v); }

  get value() {
    if (this._valor != null) return this._valor;
    return this.getAttribute('value') || '';
  }
  set value(v) { this._valor = String(v); }

  // Árbol
  get firstChild() { return this.children[0] || null; }
  appendChild(n) {
    if (n.parentNode) n.parentNode.removeChild(n);
    n.parentNode = this;
    this.children.push(n);
    this._texto = '';
    return n;
  }
  removeChild(n) {
    this.children = this.children.filter((x) => x !== n);
    n.parentNode = null;
    return n;
  }

  get textContent() {
    if (this.children.length === 0) return this._texto;
    return this.children.map((c) => c.textContent).join('');
  }
  set textContent(v) {
    for (const c of this.children) c.parentNode = null;
    this.children = [];
    this._texto = String(v == null ? '' : v);
  }

  // Búsqueda: selectores compuestos simples (`#id`, `.clase`, `etiqueta`,
  // `[atributo]`, `[atributo="valor"]`), sin combinadores.
  coincide(selector) {
    const partes = selector.match(/(\[[^\]]+\]|[#.]?[\w-]+)/g) || [];
    return partes.every((p) => {
      if (p[0] === '#') return this.id === p.slice(1);
      if (p[0] === '.') return this.className.split(/\s+/).includes(p.slice(1));
      if (p[0] === '[') {
        const m = /^\[([\w-]+)(?:="?([^"\]]*)"?)?\]$/.exec(p);
        if (!m) return false;
        return m[2] === undefined ? this.hasAttribute(m[1]) : this.getAttribute(m[1]) === m[2];
      }
      return this.tagName === p.toUpperCase();
    });
  }
  querySelectorAll(selector) {
    const fuera = [];
    const ver = (n) => {
      for (const c of n.children) {
        if (c.coincide(selector)) fuera.push(c);
        ver(c);
      }
    };
    ver(this);
    return fuera;
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }

  // Eventos
  addEventListener(tipo, f) { (this.oyentes[tipo] ||= []).push(f); }
  dispatch(tipo, extra = {}) {
    const ev = { type: tipo, target: this, preventDefault() { ev.defaultPrevented = true; }, ...extra };
    for (const f of this.oyentes[tipo] || []) f(ev);
    const propia = this['on' + tipo];
    if (typeof propia === 'function') propia(ev);
    return ev;
  }
  click() {
    if (this.disabled) return;
    this.dispatch('click');
    // Un botón de enviar dentro de un formulario lo envía.
    if (this.tagName === 'BUTTON' && this.getAttribute('type') === 'submit') {
      let f = this.parentNode;
      while (f && f.tagName !== 'FORM') f = f.parentNode;
      if (f) f.dispatch('submit');
    }
  }
  focus() { this.ownerDocument.activeElement = this; }
  blur() { if (this.ownerDocument.activeElement === this) this.ownerDocument.activeElement = null; }

  // Diálogos
  showModal() {
    this.setAttribute('open', '');
    this.ownerDocument.modales.push(this);
  }
  close() {
    if (!this.open) return;
    this.removeAttribute('open');
    this.ownerDocument.modales = this.ownerDocument.modales.filter((d) => d !== this);
    this.dispatch('close');
  }

  /** ¿Se ve? (ni él ni ningún antepasado oculto; un diálogo, solo abierto). */
  get visible() {
    for (let n = this; n; n = n.parentNode) {
      if (n.hidden) return false;
      if (n.tagName === 'DIALOG' && !n.open) return false;
      if (n.tagName === 'NOSCRIPT' || n.tagName === 'HEAD') return false;
    }
    return true;
  }
}

function descodificar(s) {
  return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&amp;/g, '&');
}

/** Lee el HTML de la página (bien formado, escrito por nosotros). */
export function leerHtml(html) {
  const documento = {
    activeElement: null, modales: [], hidden: false, readyState: 'complete', oyentes: {},
    addEventListener(tipo, f) { (this.oyentes[tipo] ||= []).push(f); },
    dispatch(tipo) { for (const f of this.oyentes[tipo] || []) f({ type: tipo }); },
    createElement(etiqueta) { return new Nodo(etiqueta, documento); },
  };
  const raiz = new Nodo('#document', documento);
  const pila = [raiz];
  const trozos = /<!--[\s\S]*?-->|<!DOCTYPE[^>]*>|<\/([\w-]+)\s*>|<([\w-]+)((?:\s+[\w:-]+(?:="[^"]*")?)*)\s*\/?>|([^<]+)/gi;
  let m;
  while ((m = trozos.exec(html))) {
    const arriba = pila[pila.length - 1];
    if (m[1]) {
      // Cierre: se baja hasta su apertura.
      const etiqueta = m[1].toUpperCase();
      for (let i = pila.length - 1; i > 0; i--) {
        if (pila[i].tagName === etiqueta) { pila.length = i; break; }
      }
    } else if (m[2]) {
      const n = new Nodo(m[2], documento);
      for (const a of m[3].matchAll(/([\w:-]+)(?:="([^"]*)")?/g)) n.setAttribute(a[1], descodificar(a[2] ?? ''));
      arriba.appendChild(n);
      if (!VACIOS.has(m[2].toLowerCase()) && !m[0].endsWith('/>')) pila.push(n);
    } else if (m[4] && m[4].trim()) {
      const texto = new Nodo('#text', documento);
      texto._texto = descodificar(m[4]);
      arriba.appendChild(texto);
    }
  }
  documento.raiz = raiz;
  documento.documentElement = raiz.querySelector('html');
  documento.body = raiz.querySelector('body');
  documento.getElementById = (id) => raiz.querySelector('#' + id);
  documento.querySelectorAll = (s) => raiz.querySelectorAll(s);
  documento.querySelector = (s) => raiz.querySelector(s);
  return documento;
}

/** Todo el texto que se ve ahora mismo (lo que leería alguien en la pantalla). */
export function textoVisible(documento) {
  const fuera = [];
  const ver = (n) => {
    if (n.tagName === 'SVG') return;
    if (n.tagName === '#text' || n.children.length === 0) {
      if (n.visible && n.tagName !== 'SCRIPT' && n.tagName !== 'STYLE' && n.tagName !== 'TITLE') {
        const t = n.textContent.trim();
        if (t) fuera.push(t);
      }
      return;
    }
    for (const c of n.children) ver(c);
  };
  ver(documento.body);
  return fuera.join('\n');
}

/** Los botones que se ven, con el nombre que oiría un lector de pantalla. */
export function botonesVisibles(documento) {
  // Con un diálogo modal abierto, lo de debajo queda inerte: solo cuenta el
  // de más arriba.
  const arriba = documento.modales[documento.modales.length - 1];
  return (arriba || documento).querySelectorAll('button').filter((b) => b.visible).map((b) => ({
    nodo: b,
    nombre: nombreAccesible(b),
  }));
}

/** El nombre que oiría un lector de pantalla: sin lo marcado `aria-hidden`. */
export function nombreAccesible(nodo) {
  const propio = nodo.getAttribute('aria-label');
  if (propio) return propio.trim();
  const trozos = [];
  const ver = (n) => {
    if (n.getAttribute('aria-hidden') === 'true' || n.hidden) return;
    if (n.children.length === 0) {
      const t = n.textContent.trim();
      if (t) trozos.push(t);
      return;
    }
    for (const c of n.children) ver(c);
  };
  ver(nodo);
  return trozos.join(' ');
}
