import 'package:flutter/foundation.dart';

/// Versión de la app: `2.24.0`, `v2.24.0-beta.2`, `2.24.0-qa`.
@immutable
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, [this.pre = const []]);

  final int major, minor, patch;

  /// Partes de la prerelease: `['beta', '2']`. Vacío en una versión final.
  final List<String> pre;

  bool get isPrerelease => pre.isNotEmpty;

  static final _format = RegExp(
    r'^v?(\d{1,6})\.(\d{1,6})(?:\.(\d{1,6}))?(?:-([0-9A-Za-z.\-]+))?(?:\+.*)?$',
  );

  /// Null si [text] no es una versión.
  static AppVersion? tryParse(String text) {
    final m = _format.firstMatch(text.trim());
    if (m == null) return null;
    // `-qa` es el sufijo de la variante de pruebas, no una prerelease.
    final suffix = (m[4] ?? '').replaceAll(RegExp(r'(^|-)qa$'), '');
    return AppVersion(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3] ?? '0'),
      suffix.isEmpty ? const [] : suffix.split('.'),
    );
  }

  @override
  int compareTo(AppVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    // 2.24.0-rc.1 es ANTERIOR a 2.24.0.
    if (pre.isEmpty || other.pre.isEmpty) {
      return (pre.isEmpty ? 1 : 0).compareTo(other.pre.isEmpty ? 1 : 0);
    }
    for (var i = 0; i < pre.length && i < other.pre.length; i++) {
      final a = int.tryParse(pre[i]), b = int.tryParse(other.pre[i]);
      final c = a != null && b != null
          ? a.compareTo(b)
          : a != null
          ? -1 // Los números van antes que las palabras (SemVer).
          : b != null
          ? 1
          : pre[i].compareTo(other.pre[i]);
      if (c != 0) return c;
    }
    return pre.length.compareTo(other.pre.length);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, Object.hashAll(pre));

  @override
  String toString() =>
      '$major.$minor.$patch${pre.isEmpty ? '' : '-${pre.join('.')}'}';
}

/// La app instalada.
@immutable
class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.version,
    required this.versionCode,
  });

  final String packageName;
  final AppVersion version;
  final int versionCode;

  bool get isQa => packageName.endsWith('.qa');

  /// N de `X.Y.Z+N`. Con un APK por ABI, Flutter suma 1000, 2000… al código de
  /// versión según el procesador; la variante QA usa una marca de tiempo entera.
  int get build => isQa ? versionCode : versionCode % 1000;
}
