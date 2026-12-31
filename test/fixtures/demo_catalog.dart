/// Catálogo de demostración: 40 películas, 20 series y 12 canales INVENTADOS.
///
/// Es el único origen permitido de lo que se publica (README, sitio, tiendas).
/// Sin carátulas: se pintan con `RensiTitleArt`. Nunca añadas aquí una obra, una
/// marca o un canal reales, ni nada que venga de la lista de un proveedor.
library;

class DemoTitle {
  const DemoTitle(this.title, this.year, this.size, this.rating, this.genre);

  final String title;
  final int year;

  /// Minutos en las películas; temporadas en las series.
  final int size;
  final double rating;
  final String genre;
}

class DemoChannel {
  const DemoChannel(this.number, this.name, this.group);

  final int number;
  final String name;
  final String group;
}

const List<DemoTitle> demoMovies = [
  DemoTitle('El faro de Orzán', 2024, 108, 7.4, 'Drama'),
  DemoTitle('Kilómetro sin nombre', 2023, 96, 6.8, 'Suspense'),
  DemoTitle('La casa de los relojes parados', 2025, 117, 7.9, 'Misterio'),
  DemoTitle('Tormenta sobre Vallehondo', 2022, 124, 6.5, 'Acción'),
  DemoTitle('Cartas a Villaluz', 2021, 101, 7.2, 'Romance'),
  DemoTitle('Los últimos del Mirlo', 2024, 133, 7.7, 'Aventura'),
  DemoTitle('Una orquesta para Celeste', 2020, 94, 7.0, 'Comedia'),
  DemoTitle('Sal y ceniza en Punta Brava', 2023, 112, 6.9, 'Drama'),
  DemoTitle('Protocolo Nenúfar', 2025, 121, 7.1, 'Ciencia ficción'),
  DemoTitle('El inventor de domingos', 2019, 89, 7.6, 'Comedia'),
  DemoTitle('Frontera de vidrio negro', 2022, 118, 6.7, 'Suspense'),
  DemoTitle('Doce peldaños y un gato', 2024, 87, 7.3, 'Animación'),
  DemoTitle('La mecánica del rocío', 2021, 105, 7.8, 'Drama'),
  DemoTitle('Rumbo a Isla Tejada', 2023, 99, 6.4, 'Aventura'),
  DemoTitle('El archivo Montepardo', 2025, 128, 7.5, 'Misterio'),
  DemoTitle('Nadie riega los geranios', 2020, 92, 6.6, 'Comedia'),
  DemoTitle('Planeta Quimbaya', 2024, 136, 7.0, 'Ciencia ficción'),
  DemoTitle('El peso exacto de la lluvia', 2022, 110, 8.0, 'Drama'),
  DemoTitle('Operación Hojalata', 2019, 103, 6.3, 'Acción'),
  DemoTitle('Las hermanas Artigal', 2023, 115, 7.4, 'Drama'),
  DemoTitle('Bajo el puente de Marol', 2021, 98, 6.9, 'Suspense'),
  DemoTitle('Nico y la ballena de papel', 2025, 81, 7.7, 'Animación'),
  DemoTitle('El turno de las lechuzas', 2024, 107, 6.8, 'Terror'),
  DemoTitle('Veinte minutos de Bruma', 2020, 90, 6.2, 'Terror'),
  DemoTitle('Crónica del tren amarillo', 2022, 122, 7.6, 'Aventura'),
  DemoTitle('Una temporada en Lomaverde', 2023, 104, 7.1, 'Romance'),
  DemoTitle('Silencio en la cabina 9', 2025, 97, 7.0, 'Suspense'),
  DemoTitle('La receta de la abuela Otilia', 2019, 93, 7.2, 'Comedia'),
  DemoTitle('Cobre de Valdemarta', 2024, 126, 7.3, 'Drama'),
  DemoTitle('Los jardineros de Marte', 2021, 119, 6.9, 'Ciencia ficción'),
  DemoTitle('El guardián del Páramo Alto', 2022, 131, 7.5, 'Aventura'),
  DemoTitle('Tres maletas y media', 2020, 88, 6.7, 'Comedia'),
  DemoTitle('La sombra del tamarindo', 2023, 109, 7.4, 'Misterio'),
  DemoTitle('Señal desde Aldebarán Dos', 2025, 127, 7.2, 'Ciencia ficción'),
  DemoTitle('Costa Zafiro', 2019, 100, 6.1, 'Acción'),
  DemoTitle('Memorias de un semáforo', 2024, 84, 7.8, 'Animación'),
  DemoTitle('Invierno en la calle Olmedal', 2021, 113, 7.0, 'Drama'),
  DemoTitle('La noche que cantó el pozo', 2022, 95, 6.6, 'Terror'),
  DemoTitle('Azul Cartagrama', 2023, 106, 7.3, 'Romance'),
  DemoTitle('El mapa de las cosas pequeñas', 2025, 111, 7.9, 'Aventura'),
];

const List<DemoTitle> demoSeries = [
  DemoTitle('Los de Valdemora', 2023, 3, 7.8, 'Drama'),
  DemoTitle('Estación Lince', 2024, 2, 7.5, 'Ciencia ficción'),
  DemoTitle('Turno de guardia en Hojarasca', 2021, 4, 7.1, 'Drama'),
  DemoTitle('La agencia Peñascal', 2022, 3, 7.4, 'Misterio'),
  DemoTitle('Marea baja, marea alta', 2025, 1, 7.0, 'Romance'),
  DemoTitle('Cocina de barrio con Lupita Sol', 2020, 5, 7.3, 'Cocina'),
  DemoTitle('El club de los faroles', 2024, 2, 7.9, 'Aventura'),
  DemoTitle('Inspectora Arrabal', 2019, 6, 7.6, 'Suspense'),
  DemoTitle('Pequeños gigantes del huerto', 2023, 2, 7.2, 'Infantil'),
  DemoTitle('Distrito Magnolia', 2025, 1, 7.7, 'Drama'),
  DemoTitle('Cinco sillas vacías', 2022, 2, 8.1, 'Misterio'),
  DemoTitle('Robots de recreo', 2021, 3, 7.0, 'Animación'),
  DemoTitle('La ruta de las salinas', 2024, 1, 7.4, 'Documental'),
  DemoTitle('Hotel Mirabrisa', 2020, 4, 6.8, 'Comedia'),
  DemoTitle('Ondas perdidas', 2023, 2, 7.5, 'Ciencia ficción'),
  DemoTitle('Capitanas de Puerto Gris', 2025, 1, 7.3, 'Aventura'),
  DemoTitle('Oficios que se apagan', 2019, 3, 8.0, 'Documental'),
  DemoTitle('El vecino del séptimo C', 2022, 3, 6.9, 'Comedia'),
  DemoTitle('Crónicas de Altozarza', 2024, 2, 7.8, 'Fantasía'),
  DemoTitle('Madrugadores', 2021, 2, 6.7, 'Comedia'),
];

const List<DemoChannel> demoChannels = [
  DemoChannel(1, 'Noticias 1', 'Noticias'),
  DemoChannel(2, 'Noticias 2', 'Noticias'),
  DemoChannel(3, 'Deportes A', 'Deportes'),
  DemoChannel(4, 'Deportes B', 'Deportes'),
  DemoChannel(5, 'Cine Clásico Demo', 'Cine'),
  DemoChannel(6, 'Cine Noche Demo', 'Cine'),
  DemoChannel(7, 'Series Demo', 'Series'),
  DemoChannel(8, 'Infantil Demo', 'Infantil'),
  DemoChannel(9, 'Música Demo', 'Música'),
  DemoChannel(10, 'Naturaleza Demo', 'Documentales'),
  DemoChannel(11, 'Cocina Demo', 'Estilo de vida'),
  DemoChannel(12, 'Canal Local Demo', 'General'),
];
