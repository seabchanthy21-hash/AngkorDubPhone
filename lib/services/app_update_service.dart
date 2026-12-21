import 'dart:convert';
import 'dart:io';

/// លទ្ធផលពិនិត្យកំណែថ្មី (Update Version) ពី GitHub Repository របស់ AngkorDub Mobile
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersionLabel,
    required this.hasNewerBuild,
    required this.downloadPageUrl,
    required this.summaryMessage,
  });

  final String currentVersion;
  final String latestVersionLabel;
  final bool hasNewerBuild;
  final String downloadPageUrl;
  final String summaryMessage;
}

/// សេវាកម្មពិនិត្យ Update Version ក្នុងផ្ទាំង Settings (ប្រើ GitHub Public API ដោយគ្មាន API Key)
class AppUpdateService {
  static const String currentVersion = '1.3.1';
  static const String repoSlug = 'seabchanthy21-hash/AngkorDubPhone';
  static const String sideStoreSourceUrl =
      'https://raw.githubusercontent.com/$repoSlug/sidestore/source.json';

  Future<AppUpdateInfo> checkForUpdate() async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);

    try {
      // ១. ពិនិត្យ GitHub Latest Release ជាមុន
      final Map<String, dynamic>? release = await _getJson(
        client,
        'https://api.github.com/repos/$repoSlug/releases/latest',
      );
      if (release != null && release['tag_name'] != null) {
        final String tag = release['tag_name'].toString().replaceFirst('v', '');
        final bool newer = _isNewerVersion(tag, currentVersion);
        final String url = (release['html_url'] as String?) ??
            'https://github.com/$repoSlug/releases';
        return AppUpdateInfo(
          currentVersion: currentVersion,
          latestVersionLabel: 'v$tag',
          hasNewerBuild: newer,
          downloadPageUrl: url,
          summaryMessage: newer
              ? 'New release v$tag is available on GitHub!'
              : 'You are on the latest release (v$currentVersion).',
        );
      }

      // ២. បើគ្មាន Release ផ្លូវការ ពិនិត្យ GitHub Actions Build ចុងក្រោយដែលជោគជ័យ
      final Map<String, dynamic>? runsData = await _getJson(
        client,
        'https://api.github.com/repos/$repoSlug/actions/runs?status=success&per_page=1',
      );
      final List<dynamic> runs =
          (runsData?['workflow_runs'] as List<dynamic>?) ?? const <dynamic>[];
      if (runs.isNotEmpty) {
        final Map<String, dynamic> latest = runs.first as Map<String, dynamic>;
        final String runNum = '#${latest['run_number'] ?? '?'}';
        final String sha =
            latest['head_sha']?.toString().substring(0, 7) ?? '';
        final String url = (latest['html_url'] as String?) ??
            'https://github.com/$repoSlug/actions';
        return AppUpdateInfo(
          currentVersion: currentVersion,
          latestVersionLabel: 'CI $runNum ($sha)',
          hasNewerBuild: true,
          downloadPageUrl: url,
          summaryMessage:
              'Latest IPA build: $runNum ($sha). Open link on Windows to download .ipa if newer.',
        );
      }

      return const AppUpdateInfo(
        currentVersion: currentVersion,
        latestVersionLabel: 'v$currentVersion',
        hasNewerBuild: false,
        downloadPageUrl: 'https://github.com/$repoSlug/actions',
        summaryMessage: 'Checked GitHub: running v$currentVersion.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>?> _getJson(HttpClient client, String url) async {
    try {
      final HttpClientRequest req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'AngkorDubMobile/$currentVersion');
      final HttpClientResponse resp = await req.close();
      if (resp.statusCode != 200) return null;
      final String body = await utf8.decodeStream(resp);
      final dynamic decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static bool _isNewerVersion(String remote, String local) {
    final String cleanRemote = remote.split(RegExp(r'[-+]')).first;
    final String cleanLocal = local.split(RegExp(r'[-+]')).first;
    final List<int> r =
        cleanRemote.split('.').map((String s) => int.tryParse(s) ?? 0).toList();
    final List<int> l =
        cleanLocal.split('.').map((String s) => int.tryParse(s) ?? 0).toList();
    final int len = r.length > l.length ? r.length : l.length;
    for (int i = 0; i < len; i++) {
      final int rv = i < r.length ? r[i] : 0;
      final int lv = i < l.length ? l[i] : 0;
      if (rv > lv) return true;
      if (rv < lv) return false;
    }
    return false;
  }
}
