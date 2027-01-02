// La conexión de la página (`enlace.js`, el archivo que va al teléfono) contra
// una puerta HTTP de verdad. Lo lanza test/services/local_hub/
// pagina_paridad_test.dart:  node contra_puerta.mjs <origen> <secreto>  y por
// la entrada estándar una lista `[{m, a}]`. Escribe un JSON con lo contestado.
// Node hace de navegador: guarda la cookie y manda `Origin`, que es lo que un
// navegador hace solo.
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const Enlace = require('../../assets/companion/enlace.js');

const [origen, secreto] = process.argv.slice(2);
let entrada = '';
for await (const trozo of process.stdin) entrada += trozo;
const bateria = JSON.parse(entrada);

let cookie = null;
const lugar = new URL(origen);

const enlace = Enlace.crear({
  fetch: async (ruta, o = {}) => {
    const res = await fetch(origen + ruta, {
      method: o.method, body: o.body,
      headers: { ...(o.headers || {}), Origin: origen, ...(cookie ? { Cookie: cookie } : {}) },
    });
    const puestas = res.headers.getSetCookie();
    if (puestas.length > 0) {
      const par = puestas[0].split(';')[0];
      cookie = par.endsWith('=') ? null : par;
    }
    return res;
  },
  WebSocket: class extends WebSocket {
    constructor(url) { super(url, { headers: { Origin: origen, ...(cookie ? { Cookie: cookie } : {}) } }); }
  },
  lugar: { protocol: lugar.protocol, host: lugar.host },
  poner: (f, ms) => setTimeout(f, ms),
  quitar: (id) => clearTimeout(id),
  recuerdo: { leer: () => false, guardar() {}, borrar() {} },
});

const lista = new Promise((hecho, mal) => {
  const tope = setTimeout(() => mal(new Error('no conectó: ' + JSON.stringify(enlace.estado))), 10000);
  enlace.alCambiar((e) => {
    if (e.fase === Enlace.FASE.lista) { clearTimeout(tope); hecho(); }
  });
});
enlace.empezar(secreto, 'Prueba con Node');
await lista;

const informe = { fase: enlace.estado.fase, papel: enlace.estado.papel, tv: enlace.estado.tv, respuestas: [] };
for (const { m, a } of bateria) informe.respuestas.push(await enlace.llamar(m, a, 5000));
await enlace.salir();
informe.trasSalir = enlace.estado.fase;
process.stdout.write(JSON.stringify(informe));
process.exit(0);
