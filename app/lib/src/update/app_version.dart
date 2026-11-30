/// The version this build reports. Release builds pass `--dart-define=APP_VERSION=<tag>` (the
/// release workflow does it from the git tag); a local build without it reports a dev version
/// that always counts as older than any release.
const appVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '0.0.0-dev',
);

const projectOwner = 'Yueby';
const projectRepo = 'driftless';
const projectUrl = 'https://github.com/$projectOwner/$projectRepo';

/// A semantic version such as `1.2.3` or `1.2.3-rc.1`; a leading `v` is ignored.
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, [this.preRelease = '']);

  final int major;
  final int minor;
  final int patch;

  /// Empty for a final release. Any pre-release sorts before the same final version.
  final String preRelease;

  static AppVersion? tryParse(String text) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) return null;
    return AppVersion(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      match[4] ?? '',
    );
  }

  static final _pattern = RegExp(
    r'^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  );

  @override
  int compareTo(AppVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    if (preRelease == other.preRelease) return 0;
    if (preRelease.isEmpty) return 1;
    if (other.preRelease.isEmpty) return -1;
    return _comparePreRelease(preRelease, other.preRelease);
  }

  /// Identifier-wise comparison from the semver spec: numbers compare numerically and sort
  /// before words; a longer list wins when the shared prefix is equal.
  static int _comparePreRelease(String a, String b) {
    final left = a.split('.');
    final right = b.split('.');
    for (var i = 0; i < left.length && i < right.length; i++) {
      final x = int.tryParse(left[i]);
      final y = int.tryParse(right[i]);
      final order = switch ((x, y)) {
        (final int x, final int y) => x.compareTo(y),
        (int(), null) => -1,
        (null, int()) => 1,
        _ => left[i].compareTo(right[i]),
      };
      if (order != 0) return order;
    }
    return left.length.compareTo(right.length);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease);

  @override
  String toString() =>
      '$major.$minor.$patch${preRelease.isEmpty ? '' : '-$preRelease'}';
}
