# Rendimiento en TV

Medido con `tool/perf/perf_tv.py` y las balizas `FRAME` de la app QA (ver `docs/QA.md`).
Un cuadro es tardío si pasa de 16,7 ms. `dumpsys gfxinfo` no sirve: Flutter dibuja en
su propia superficie y ahí no salen sus cuadros.

## Punto de partida (TV de 55", Android 12, 32 bits, 31-12)

Una pasada por motor, siempre Impeller primero: la diferencia entre motores puede
estar inflada por las carátulas ya guardadas.

| | Meta | Impeller | Skia |
|---|---|---|---|
| Arranque en frío hasta el foco | ≤ 4000 ms | 1359 | 1311 |
| Primer póster del catálogo | < 1500 ms | 194 | 189 |
| Ficha, hasta el foco | ≤ 500 ms | 118–153 | — |
| Búsqueda, por letra | ≤ 2000 la 1.ª, ≤ 500 después | 379; máx. 344 | — |
| Memoria explorando | < 450 MB | 162 | 164 |
| Catálogo, ABAJO mantenida: tardíos | < 5 % | **93 %** | **50 %** |
| Inicio, ABAJO mantenida: tardíos | < 10 % | **71 %** | **68 %** |

## Los tres mayores costes

1. **Construir el catálogo con la tecla mantenida** (`build` p90 72–100 ms). Corregido
   y ya está integrado: 0 cuadros tardíos con la tecla mantenida (018).
2. **Construir Inicio** (`build` p90 35–52 ms con la tecla mantenida). Cada fila que
   entraba montaba sus 13 tarjetas en un solo cuadro, aunque caben unas siete.
3. **Dibujar con Impeller** (`raster` p50 19–21 ms, ya por encima de un cuadro).

## Qué se ha cambiado

**Inicio.** El carril construye una tarjeta de más por lado y no una pantalla entera
(`RemoteList.ahead`), y las tarjetas de una fila que entra se montan de dos en dos por
cuadro (`StagedCard`), o de cuatro en cuatro si la cola crece; la que va a recibir el foco no
espera y, mientras, las demás son un bloque de color.

| ABAJO mantenida, 20 filas (test) | Antes | Después |
|---|---|---|
| Widgets construidos en el peor cuadro | 531 | 244 |
| Carátulas montadas en el peor cuadro | 12 | 3 |
| Carátulas montadas en total | 240 | 180 |

Lo vigila `test/navigation/home_performance_test.dart`. Mover el foco dentro de una
fila ya costaba poco (30 widgets, ninguna carátula) y no se ha tocado.

**Carátulas.** En TV la imagen se pinta como relleno de un rectángulo redondeado, con
el filo como malla: sin recorte, sin trazo y sin la capa del fundido de entrada. Que eso
baje el `raster` se comprobó en la TV (abajo), junto con el cambio de Inicio.

## Después, en la TV

TV de 55", orden A D D A, las cuatro pasadas con Impeller. Tardíos de cada pasada; `raster`
en ms (p50, mediana).

| | Tardíos antes | Tardíos después | `raster` antes → después |
|---|---|---|---|
| Inicio, ABAJO mantenida | 80 % y 28 % | 8 % y 4 % | 9,5 → 5,4 |
| Inicio, ARRIBA mantenida | 73 % y 12 % | 4 % y 4 % | 11,8 → 5,4 |
| Inicio, ABAJO de una en una | 81 % y 83 % | 10 % y 7 % | 22,2 → 7,7 |
| Catálogo, ABAJO de una en una | 88 % y 84 % | 14 % y 10 % | 22,1 → 8,3 |
| Catálogo, ABAJO mantenida | 7 % y 49 % | 8 % y 14 % | 9,7 → 7,9 |

`build` p90 en Inicio con ABAJO mantenida: 6,8 ms. La mejora firme está en las
pulsaciones sueltas; con la tecla mantenida «antes» varió demasiado entre pasadas, y en el
catálogo mantenido no hay mejora clara. Bordes iguales a la vista. Con la tecla
mantenida, casi todas las carátulas son bloques de color hasta soltarla. Quedan cuadros
largos sueltos (`build` p99 de 75 ms en el catálogo).

## Motor de dibujo

Sin decidir. Hace falta la comparación alternada (`perf_tv.py SERIE comparar`): tres
pasadas por motor y carátulas ya vistas en ambos.

## Letras que faltan en negrita

Fallo intermitente en la TV de 55": 1 de 6 siembras desde cero con Impeller sobre Vulkan;
0 de 2 con Skia, que con esa frecuencia no demuestra nada. Reabrir la app lo curó. Sin
confirmar la causa. El motor de fábrica no se cambia hasta comparar unas 20 siembras por
motor.
