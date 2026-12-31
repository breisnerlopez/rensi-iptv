final List<Map<String, dynamic>> supportedLanguages = [
  {'code': 'tr', 'name': 'Türkçe'},
  {'code': 'en', 'name': 'English'},
  {'code': 'es', 'name': 'Español'},
  {'code': 'de', 'name': 'Deutsch'},
  {'code': 'pt', 'name': 'Português'},
  {'code': 'ru', 'name': 'Русский'},
  {'code': 'fr', 'name': 'Français'},
  {'code': 'zh', 'name': '中文'},
  {'code': 'ar', 'name': 'العربية'},
  {'code': 'hi', 'name': 'हिन्दी'},
];

/// Idiomas cuyos textos ha revisado una persona. Los demás son traducción
/// automática: Ajustes → Idioma lo dice con `acc_machine_translated`.
const Set<String> reviewedLanguages = {'en', 'es'};
