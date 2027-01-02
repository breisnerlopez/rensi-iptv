/// Clases de datos que salen del aparato hacia el servicio elegido cuando se
/// usa el asistente. Es la lista que cuentan la política de privacidad, la
/// ayuda y el aviso previo; `test/services/assistant/disclosure_test.dart`
/// comprueba que nada sale sin estar aquí y que cada clase está contada.
enum AssistantData {
  /// Lo que la persona dice o escribe.
  request,

  /// Títulos, géneros, años, notas, idioma y duración del catálogo.
  catalog,

  /// Ficha de un título: sinopsis, reparto, director, fecha, temporadas.
  details,

  /// Nombres de categorías (no los de las ocultas ni las que llevan candado).
  categories,

  /// Lo visto (y por dónde va), lo guardado en Mi lista y la lista de deseos.
  activity,

  /// Nombre y valor de los ajustes, salvo los del control parental.
  settings,

  /// Cuántas listas hay y de qué tipo; nunca su nombre ni su dirección.
  sources,

  /// Idioma de la app, si es TV o teléfono, y la fecha.
  device,
}

abstract final class AssistantDisclosure {
  /// Lo que va en cada petición sin que ninguna orden lo pida.
  static const fixed = {AssistantData.request, AssistantData.device};

  /// Lo que nombra el aviso corto que se lee antes de poner la clave.
  static const upFront = {
    AssistantData.request,
    AssistantData.catalog,
    AssistantData.activity,
    AssistantData.settings,
  };

  /// La palabra con la que cada clase aparece en los textos (español, inglés).
  static const words = <AssistantData, (String, String)>{
    AssistantData.request: ('petición', 'request'),
    AssistantData.catalog: ('títulos', 'titles'),
    AssistantData.details: ('sinopsis', 'plot'),
    AssistantData.categories: ('categorías', 'category'),
    AssistantData.activity: ('visto', 'watched'),
    AssistantData.settings: ('ajustes', 'settings'),
    AssistantData.sources: ('cuántas listas', 'how many playlists'),
    AssistantData.device: ('idioma', 'language'),
  };

  /// Cada campo que una orden puede mandar, y de qué clase es. `null`: es
  /// gobierno de la conversación (si fue bien, qué falló, qué valores se
  /// admiten) y no lleva datos de la persona.
  static const fields = <String, AssistantData?>{
    // Catálogo
    'items': AssistantData.catalog,
    'ref': AssistantData.catalog,
    'type': AssistantData.catalog,
    'title': AssistantData.catalog,
    'year': AssistantData.catalog,
    'rating': AssistantData.catalog,
    'genre': AssistantData.catalog,
    'genres': AssistantData.catalog,
    'decades': AssistantData.catalog,
    'language': AssistantData.catalog,
    'minutes': AssistantData.catalog,
    'count': AssistantData.catalog,
    'more_available': AssistantData.catalog,
    'why': AssistantData.catalog,
    'unknown_genre_movie': AssistantData.catalog,
    'unknown_genre_series': AssistantData.catalog,
    // Ficha
    'plot': AssistantData.details,
    'cast': AssistantData.details,
    'director': AssistantData.details,
    'released': AssistantData.details,
    'seasons': AssistantData.details,
    'season': AssistantData.details,
    'episodes': AssistantData.details,
    'episode': AssistantData.details,
    'seasons_note': AssistantData.details,
    // Categorías
    'categories': AssistantData.categories,
    'unknown_category_movie': AssistantData.categories,
    'unknown_category_series': AssistantData.categories,
    // Lo visto y lo guardado
    'watched': AssistantData.activity,
    'progress_percent': AssistantData.activity,
    'favorite': AssistantData.activity,
    'last_watched_episode': AssistantData.activity,
    'deleted': AssistantData.activity,
    // Ajustes
    'settings': AssistantData.settings,
    'setting': AssistantData.settings,
    'id': AssistantData.settings,
    'section': AssistantData.settings,
    'value': AssistantData.settings,
    'before': AssistantData.settings,
    'options': AssistantData.settings,
    'label': AssistantData.settings,
    'min': AssistantData.settings,
    'max': AssistantData.settings,
    'step': AssistantData.settings,
    'allowed': AssistantData.settings,
    // Listas
    'sources': AssistantData.sources,
    'name': AssistantData.sources,
    'active': AssistantData.sources,
    'source': AssistantData.sources,
    // Gobierno
    'ok': null,
    'error': null,
    'hint': null,
    'note': null,
    'kind': null,
    'unchanged': null,
    'unknown': null,
    'screen': null,
    'action': null,
    'account': null,
    'what': null,
  };
}
