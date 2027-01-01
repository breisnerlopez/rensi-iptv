import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/playback/image_subtitles.dart' show kOwnEngine;

/// Programa o fuente de terceros que viaja en la app y que Flutter no conoce:
/// `LicenseRegistry` ya reúne por su cuenta los paquetes Dart y la licencia de
/// Rensi (con el autor del proyecto original).
///
/// Si cambia la versión de `media_kit_libs_android_video`, hay que revisar esta
/// lista y `NOTICE`: `test/legal/licenses_test.dart` lo avisa.
@immutable
class LegalComponent {
  const LegalComponent({
    required this.name,
    required this.license,
    required this.source,
    required this.texts,
    this.version = '',
    this.note = '',
  });

  final String name;
  final String version;

  /// Identificador SPDX.
  final String license;

  /// Dónde está el código de esa versión exacta.
  final String source;

  /// Textos completos, en `assets/`.
  final List<String> texts;
  final String note;

  /// Lo primero que se lee en su página.
  String get header => [
    [name, if (version.isNotEmpty) version].join(' '),
    'License: $license',
    'Source code: $source',
    if (note.isNotEmpty) note,
  ].join('\n\n');
}

const _dir = 'assets/licencias';
const _lgpl3 = ['$_dir/LGPL-3.0.txt', '$_dir/GPL-3.0.txt'];

/// Guiones con los que se compiló el libmpv que se distribuye.
const libmpvBuildScripts =
    'https://github.com/media-kit/libmpv-android-video-build/tree/v1.1.7';

const _lgplNote = kOwnEngine ? _ownNote : _stockNote;

/// La libmpv de `tool/motor/`: la misma, con cambios nuestros.
const _ownNote =
    'Dynamically linked as libmpv.so, built without GPL components. MODIFIED by '
    'Rensi in December 2026: mpv hands image subtitles over to the app and can '
    'filter the stream before decoding, and FFmpeg has extra components and one '
    'new bitstream filter. The patches, build options and script are in '
    'https://github.com/breisnerlopez/rensi-iptv, folder tool/motor, at the tag '
    'of this version; the complete source code is attached to the release. They '
    'are based on $libmpvBuildScripts. You may replace the library with your own '
    'build: Rensi is open source and can be rebuilt and re-signed.';

const _stockNote =
    'Dynamically linked as libmpv.so, built without GPL components. The exact '
    'build scripts and patches are published at $libmpvBuildScripts. You may '
    'replace the library with your own build: Rensi is open source and can be '
    'rebuilt and re-signed.';

const legalComponents = <LegalComponent>[
  LegalComponent(
    name: 'mpv (libmpv)',
    version: '0.36.0-549-g78d43740f5',
    license: 'LGPL-2.1-or-later',
    source:
        'https://github.com/mpv-player/mpv/tree/'
        '78d43740f52db817d98bcf24fb30a76ab6fa13ff',
    texts: ['$_dir/LGPL-2.1.txt'],
    note: _lgplNote,
  ),
  LegalComponent(
    name: 'FFmpeg',
    version: '6.0',
    license: 'LGPL-3.0-or-later',
    source: 'https://github.com/FFmpeg/FFmpeg/tree/n6.0',
    texts: _lgpl3,
    note: _lgplNote,
  ),
  LegalComponent(
    name: 'FriBidi',
    version: '1.0.12',
    license: 'LGPL-2.1-or-later',
    source: 'https://github.com/fribidi/fribidi/tree/v1.0.12',
    texts: ['$_dir/LGPL-2.1.txt'],
    note: _lgplNote,
  ),
  LegalComponent(
    name: 'libass',
    version: '0.17.1',
    license: 'ISC',
    source: 'https://github.com/libass/libass/tree/0.17.1',
    texts: ['$_dir/libass.txt'],
  ),
  LegalComponent(
    name: 'dav1d',
    version: '1.2.0',
    license: 'BSD-2-Clause',
    source: 'https://code.videolan.org/videolan/dav1d/-/tree/1.2.0',
    texts: ['$_dir/dav1d.txt'],
  ),
  LegalComponent(
    name: 'FreeType',
    version: '2.13.0',
    license: 'FTL',
    source: 'https://github.com/freetype/freetype/tree/VER-2-13-0',
    texts: ['$_dir/freetype.txt'],
  ),
  LegalComponent(
    name: 'HarfBuzz',
    version: '7.2.0',
    license: 'MIT-Modern-Variant',
    source: 'https://github.com/harfbuzz/harfbuzz/tree/7.2.0',
    texts: ['$_dir/harfbuzz.txt'],
  ),
  LegalComponent(
    name: 'libxml2',
    version: '2.10.3',
    license: 'MIT',
    source: 'https://github.com/GNOME/libxml2/tree/v2.10.3',
    texts: ['$_dir/libxml2.txt'],
  ),
  LegalComponent(
    name: 'Mbed TLS',
    version: '3.4.0',
    license: 'Apache-2.0',
    source: 'https://github.com/Mbed-TLS/mbedtls/tree/v3.4.0',
    texts: ['$_dir/Apache-2.0.txt'],
  ),
  LegalComponent(
    name: 'libmpv-android-video-build',
    version: '1.1.7',
    license: 'MIT',
    source: libmpvBuildScripts,
    texts: ['$_dir/libmpv-android.txt'],
  ),
  LegalComponent(
    name: 'AndroidX, Kotlin',
    license: 'Apache-2.0',
    source: 'https://github.com/androidx/androidx',
    texts: ['$_dir/Apache-2.0.txt'],
    note:
        'Also under this license: Media3, Guava, Gson, Okio, Tink, ReLinker '
        'and Kotlin coroutines.',
  ),
  LegalComponent(
    name: 'desugar_jdk_libs (OpenJDK)',
    version: '2.1.4',
    license: 'GPL-2.0-only WITH Classpath-exception-2.0',
    source:
        'https://github.com/google/desugar_jdk_libs/tree/'
        '50d9c1fb3e85fa4c00161525a45484f712c1f003',
    texts: ['$_dir/GPL-2.0-CE.txt'],
    note:
        'Compiled by D8 into the app so that java.time works on older '
        'Android versions. The Classpath Exception allows linking it from an '
        'app under another license.',
  ),
  LegalComponent(
    name: 'hls.js',
    version: '1.4.10',
    license: 'Apache-2.0',
    source: 'https://github.com/video-dev/hls.js/tree/v1.4.10',
    texts: ['$_dir/hls.js.txt', '$_dir/Apache-2.0.txt'],
    note:
        'Bundled by the media_kit package for its web player; not u'
        'sed on Android.',
  ),
  LegalComponent(
    name: 'Bricolage Grotesque',
    license: 'OFL-1.1',
    source: 'https://github.com/ateliertriay/bricolage',
    texts: ['assets/fonts/OFL-BricolageGrotesque.txt'],
  ),
  LegalComponent(
    name: 'Hanken Grotesk',
    license: 'OFL-1.1',
    source: 'https://github.com/marcologous/hanken-grotesk',
    texts: ['assets/fonts/OFL-HankenGrotesk.txt'],
  ),
];

bool _registered = false;

/// Añade [legalComponents] al registro de Flutter. Se puede llamar más de una
/// vez; no lee nada hasta que alguien abre las licencias.
void registerRensiLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    for (final c in legalComponents) {
      final texts = [for (final t in c.texts) await rootBundle.loadString(t)];
      yield LicenseEntryWithLineBreaks([
        c.name,
      ], [c.header, ...texts].join('\n\n'));
    }
  });
}

/// Un programa con todos sus textos de licencia.
@immutable
class LicensedPackage {
  const LicensedPackage(this.name, this.entries);
  final String name;
  final List<LicenseEntry> entries;
}

/// Agrupa el registro por programa: primero Rensi, luego lo que viaja fuera de
/// los paquetes Dart y después el resto por orden alfabético.
Future<List<LicensedPackage>> loadLicenses([Stream<LicenseEntry>? from]) async {
  registerRensiLicenses();
  final byName = <String, List<LicenseEntry>>{};
  await for (final e in from ?? LicenseRegistry.licenses) {
    for (final p in e.packages) {
      (byName[p] ??= []).add(e);
    }
  }
  final own = [for (final c in legalComponents) c.name];
  int rank(String n) {
    if (n == 'rensi_iptv') return -1;
    final i = own.indexOf(n);
    return i < 0 ? own.length : i;
  }

  final names = byName.keys.toList()
    ..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.toLowerCase().compareTo(b.toLowerCase());
    });
  return [
    for (final n in names)
      LicensedPackage(n == 'rensi_iptv' ? 'Rensi IPTV' : n, byName[n]!),
  ];
}
