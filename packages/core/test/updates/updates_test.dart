import 'package:core/core.dart';
import 'package:test/test.dart';

AppVersion v(String s) => AppVersion.tryParse(s)!;

void main() {
  group('AppVersion', () {
    test('parses tags, pubspec versions and short forms', () {
      expect(v('v1.2.3').toString(), '1.2.3');
      expect(v('0.9.0+12').toString(), '0.9.0');
      expect(v('2').toString(), '2.0.0');
      expect(v('1.4').toString(), '1.4.0');
      expect(v('1.0.0-beta.2').toString(), '1.0.0-beta.2');
    });

    test('rejects non-versions', () {
      expect(AppVersion.tryParse(null), isNull);
      expect(AppVersion.tryParse('latest'), isNull);
      expect(AppVersion.tryParse('1.2.3.4'), isNull);
      expect(AppVersion.tryParse('release-1'), isNull);
    });

    test('orders numerically, not alphabetically', () {
      expect(v('0.10.0') > v('0.9.9'), isTrue);
      expect(v('1.0.0') > v('0.99.99'), isTrue);
      expect(v('1.2.10') > v('1.2.9'), isTrue);
    });

    test('pre-releases sort before the release; build metadata is ignored', () {
      expect(v('1.0.0') > v('1.0.0-rc.1'), isTrue);
      expect(v('1.0.0-rc.2') > v('1.0.0-rc.1'), isTrue);
      expect(v('1.0.0+5'), v('1.0.0+9'));
    });
  });

  group('ReleaseInfo.fromGitHub', () {
    Map<String, Object?> release({
      String tag = 'v0.9.1',
      bool draft = false,
      bool pre = false,
      List<Map<String, Object?>> assets = const [],
    }) => {
      'tag_name': tag,
      'html_url': 'https://github.com/craig0r/focus-tasks/releases/tag/$tag',
      'draft': draft,
      'prerelease': pre,
      'body': 'Notes',
      'assets': assets,
    };

    test('picks out version, page and the Setup installer', () {
      final r = ReleaseInfo.fromGitHub(
        release(
          assets: [
            {'name': 'checksums.txt', 'browser_download_url': 'https://x/c'},
            {
              'name': 'FocusTasks-Setup-0.9.1.exe',
              'browser_download_url': 'https://x/setup',
              'url': 'https://api.github.com/repos/o/r/releases/assets/7',
              'digest': 'sha256:ABC123',
            },
          ],
        ),
      )!;
      expect(r.version, v('0.9.1'));
      expect(r.pageUrl, endsWith('/tag/v0.9.1'));
      expect(r.installerUrl, 'https://x/setup');
      expect(
        r.installerAssetUrl,
        'https://api.github.com/repos/o/r/releases/assets/7',
      );
      expect(r.installerSha256, 'abc123');
      expect(r.notes, 'Notes');
    });

    test('ignores drafts, pre-releases and non-version tags', () {
      expect(ReleaseInfo.fromGitHub(release(draft: true)), isNull);
      expect(ReleaseInfo.fromGitHub(release(pre: true)), isNull);
      expect(ReleaseInfo.fromGitHub(release(tag: 'nightly')), isNull);
    });

    test('a release without an installer still has its page', () {
      final r = ReleaseInfo.fromGitHub(release())!;
      expect(r.installerUrl, isNull);
      expect(r.pageUrl, isNotEmpty);
    });
  });

  group('updateToOffer', () {
    final latest = ReleaseInfo(version: v('0.9.1'), pageUrl: 'p');

    test('offers only a newer version', () {
      expect(updateToOffer(current: v('0.9.0'), latest: latest), latest);
      expect(updateToOffer(current: v('0.9.1'), latest: latest), isNull);
      expect(updateToOffer(current: v('1.0.0'), latest: latest), isNull);
      expect(updateToOffer(current: v('0.9.0'), latest: null), isNull);
    });

    test('respects a skipped version, but not older skips', () {
      expect(
        updateToOffer(current: v('0.9.0'), latest: latest, skipped: v('0.9.1')),
        isNull,
      );
      expect(
        updateToOffer(current: v('0.9.0'), latest: latest, skipped: v('0.9.0')),
        latest,
      );
    });
  });
}
