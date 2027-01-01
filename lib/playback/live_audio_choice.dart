/// La pista de sonido que mpv pondría con «Automático» y sin idioma preferido:
/// la que el canal marca como predeterminada y, si no marca ninguna, la primera.
/// `null` si no hay pistas.
String? autoAudioTrackId(List<({String id, bool isDefault})> tracks) {
  if (tracks.isEmpty) return null;
  for (final t in tracks) {
    if (t.isDefault) return t.id;
  }
  return tracks.first.id;
}
