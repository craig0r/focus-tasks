import 'package:meta/meta.dart';

/// A `major.minor.patch[-pre][+build]` version (leading `v` allowed).
/// Build metadata is ignored when comparing; a pre-release sorts before
/// its release (`1.0.0-beta < 1.0.0`).
@immutable
final class AppVersion implements Comparable<AppVersion> {
  const new(this.major, this.minor, this.patch, {this.preRelease});

  static AppVersion? tryParse(String? text) {
    final m = _pattern.firstMatch(text?.trim() ?? '');
    if (m == null) return null;
    return AppVersion(
      int.parse(m[1]!),
      int.parse(m[2] ?? '0'),
      int.parse(m[3] ?? '0'),
      preRelease: m[4],
    );
  }

  static final _pattern = RegExp(
    r'^[vV]?(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  );

  final int major;
  final int minor;
  final int patch;
  final String? preRelease;

  @override
  int compareTo(AppVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    final (pa, pb) = (preRelease, other.preRelease);
    if (pa == pb) return 0;
    if (pa == null) return 1;
    if (pb == null) return -1;
    return pa.compareTo(pb);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease);

  @override
  String toString() =>
      '$major.$minor.$patch${preRelease == null ? '' : '-$preRelease'}';
}

/// A published release, as far as the update check cares.
@immutable
final class ReleaseInfo {
  const new({
    required this.version,
    required this.pageUrl,
    this.installerUrl,
    this.installerAssetUrl,
    this.installerSha256,
    this.notes = '',
  });

  /// From a GitHub "release" JSON object. Null for drafts, pre-releases and
  /// tags that aren't versions.
  static ReleaseInfo? fromGitHub(Map<String, Object?> json) {
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final version = AppVersion.tryParse(json['tag_name'] as String?);
    final page = json['html_url'];
    if (version == null || page is! String) return null;
    String? installer;
    String? assetUrl;
    String? sha256;
    final assets = json['assets'];
    if (assets is List) {
      for (final a in assets) {
        if (a is! Map) continue;
        final name = a['name'];
        final url = a['browser_download_url'];
        if (name is String &&
            url is String &&
            name.toLowerCase().endsWith('.exe') &&
            name.toLowerCase().contains('setup')) {
          installer = url;
          final api = a['url'];
          assetUrl = api is String ? api : null;
          // GitHub publishes "sha256:<hex>" for each asset.
          final digest = a['digest'];
          sha256 = digest is String && digest.startsWith('sha256:')
              ? digest.substring(7).toLowerCase()
              : null;
        }
      }
    }
    final body = json['body'];
    return ReleaseInfo(
      version: version,
      pageUrl: page,
      installerUrl: installer,
      installerAssetUrl: assetUrl,
      installerSha256: sha256,
      notes: body is String ? body : '',
    );
  }

  final AppVersion version;
  final String pageUrl;

  /// The `…Setup….exe` asset, if attached (browser download link).
  final String? installerUrl;

  /// The same asset's API URL: with a token and `Accept:
  /// application/octet-stream` it downloads the file, also from a private
  /// repository.
  final String? installerAssetUrl;

  /// The installer's SHA-256 (lower-case hex) as GitHub reports it.
  final String? installerSha256;
  final String notes;
}

/// [latest] if it is newer than [current] and not the version the user
/// chose to skip; otherwise null.
ReleaseInfo? updateToOffer({
  required AppVersion current,
  required ReleaseInfo? latest,
  AppVersion? skipped,
}) {
  if (latest == null || !(latest.version > current)) return null;
  if (skipped != null && latest.version == skipped) return null;
  return latest;
}
