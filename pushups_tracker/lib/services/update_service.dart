import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A version as written in pubspec.yaml / a release tag: `1.2.3` or `v1.2.3`.
/// Build metadata (`+4`, `-beta`) is ignored for ordering.
class AppVersion implements Comparable<AppVersion> {
  final int major;
  final int minor;
  final int patch;
  final String raw;

  const AppVersion(this.major, this.minor, this.patch, this.raw);

  static AppVersion? tryParse(String input) {
    var text = input.trim();
    if (text.startsWith('v') || text.startsWith('V')) text = text.substring(1);
    text = text.split('+').first.split('-').first;
    final parts = text.split('.');
    if (parts.isEmpty || parts.length > 3) return null;
    final numbers = <int>[];
    for (final part in parts) {
      final n = int.tryParse(part.trim());
      if (n == null) return null;
      numbers.add(n);
    }
    while (numbers.length < 3) {
      numbers.add(0);
    }
    return AppVersion(numbers[0], numbers[1], numbers[2], input.trim());
  }

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  String toString() => '$major.$minor.$patch';
}

/// True when [latest] (a release tag) is a newer version than [current].
bool isNewerVersion(String current, String latest) {
  final a = AppVersion.tryParse(current);
  final b = AppVersion.tryParse(latest);
  if (a == null || b == null) return false;
  return b > a;
}

/// One GitHub release the app can update to.
class UpdateInfo {
  final String version; // normalized, e.g. 1.1.0
  final String tag;
  final String title;
  final String notes;
  final String pageUrl;
  final String apkUrl;
  final String apkName;
  final int apkBytes;
  final DateTime? publishedAt;

  const UpdateInfo({
    required this.version,
    required this.tag,
    required this.title,
    required this.notes,
    required this.pageUrl,
    required this.apkUrl,
    required this.apkName,
    required this.apkBytes,
    this.publishedAt,
  });

  String get sizeLabel => apkBytes <= 0 ? '' : '${(apkBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);

  @override
  String toString() => message;
}

enum UpdatePhase { downloading, installing, done, failed }

class UpdateProgress {
  final UpdatePhase phase;
  final int? percent;
  final String? message;

  const UpdateProgress(this.phase, {this.percent, this.message});

  double? get fraction => percent == null ? null : (percent! / 100).clamp(0.0, 1.0);
}

/// Checks the project's public GitHub releases for a newer APK and installs it
/// in place (sideloaded build: Android shows its own confirmation screen).
class UpdateService {
  static const String defaultRepo = 'alePani-70/pushups-tracker';

  final String repo;

  /// Injectable for tests: returns the response body for a GitHub API URL.
  final Future<String> Function(Uri uri)? _fetchJson;

  /// Injectable for tests: returns the installed app version.
  final Future<String> Function()? _versionProvider;

  String? _currentVersion;
  bool _checking = false;

  UpdateService({this.repo = defaultRepo, Future<String> Function(Uri)? fetchJson, Future<String> Function()? versionProvider})
      : _fetchJson = fetchJson,
        _versionProvider = versionProvider;

  Future<String> currentVersion() async {
    if (_currentVersion != null) return _currentVersion!;
    if (_versionProvider != null) return _currentVersion = await _versionProvider();
    final info = await PackageInfo.fromPlatform();
    return _currentVersion = info.version;
  }

  Map<String, String> get _headers => {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Konatus-Android',
      };

  Future<String> _httpGet(Uri uri) async {
    if (_fetchJson != null) return _fetchJson(uri);
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      _headers.forEach(request.headers.set);
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw UpdateException('GitHub returned ${response.statusCode}. Try again later.');
      }
      return body;
    } on SocketException catch (e) {
      throw UpdateException('No connection: $e');
    } finally {
      client.close(force: true);
    }
  }

  Uri get _latestReleaseUri => Uri.parse('https://api.github.com/repos/$repo/releases/latest');

  /// Returns the newer release, or null when the app is up to date.
  Future<UpdateInfo?> check() async {
    if (_checking) return null;
    _checking = true;
    try {
      final body = await _httpGet(_latestReleaseUri);
      final tag = jsonDecode(body) as Map<String, dynamic>;
      if (tag['draft'] == true || tag['prerelease'] == true) return null;
      final tagName = tag['tag_name'] as String?;
      if (tagName == null) return null;
      final current = await currentVersion();
      if (!isNewerVersion(current, tagName)) return null;

      final assets = (tag['assets'] as List? ?? const []).cast<Map<String, dynamic>>();
      final apks = assets
          .where((a) => (a['name'] as String? ?? '').toLowerCase().endsWith('.apk'))
          .toList();
      if (apks.isEmpty) {
        throw const UpdateException('This release has no APK attached.');
      }
      final pick = apks.firstWhere(
        (a) => (a['name'] as String).contains('arm64-v8a'),
        orElse: () => apks.firstWhere(
          (a) => (a['name'] as String).contains('universal'),
          orElse: () => apks.first,
        ),
      );
      final version = AppVersion.tryParse(tagName);
      return UpdateInfo(
        version: version?.toString() ?? tagName,
        tag: tagName,
        title: (tag['name'] as String?)?.trim().isNotEmpty == true ? tag['name'] as String : tagName,
        notes: tag['body'] as String? ?? '',
        pageUrl: tag['html_url'] as String? ?? 'https://github.com/$repo/releases',
        apkUrl: pick['browser_download_url'] as String,
        apkName: pick['name'] as String,
        apkBytes: (pick['size'] as num?)?.toInt() ?? 0,
        publishedAt: DateTime.tryParse(tag['published_at'] as String? ?? ''),
      );
    } finally {
      _checking = false;
    }
  }

  /// Downloads [info]'s APK and hands it to Android's installer.
  Stream<UpdateProgress> downloadAndInstall(UpdateInfo info) {
    final controller = StreamController<UpdateProgress>();
    controller.onListen = () {
      OtaUpdate()
          .execute(info.apkUrl, destinationFilename: info.apkName)
          .listen(
        (event) {
          final value = int.tryParse(event.value ?? '');
          switch (event.status) {
            case OtaStatus.DOWNLOADING:
              controller.add(UpdateProgress(UpdatePhase.downloading, percent: value));
              break;
            case OtaStatus.INSTALLING:
              controller.add(UpdateProgress(UpdatePhase.installing, percent: value));
              break;
            case OtaStatus.INSTALLATION_DONE:
              controller.add(const UpdateProgress(UpdatePhase.done));
              break;
            case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
              controller.add(const UpdateProgress(UpdatePhase.failed,
                  message: 'Permission denied: allow Konatus to install apps.'));
              break;
            case OtaStatus.DOWNLOAD_ERROR:
              controller.add(const UpdateProgress(UpdatePhase.failed, message: 'Download failed.'));
              break;
            case OtaStatus.INSTALLATION_ERROR:
              controller.add(const UpdateProgress(UpdatePhase.failed, message: 'Installation failed.'));
              break;
            case OtaStatus.CHECKSUM_ERROR:
              controller.add(const UpdateProgress(UpdatePhase.failed, message: 'The downloaded file is corrupt.'));
              break;
            case OtaStatus.ALREADY_RUNNING_ERROR:
              controller.add(const UpdateProgress(UpdatePhase.failed, message: 'An update is already running.'));
              break;
            case OtaStatus.CANCELED:
              controller.add(const UpdateProgress(UpdatePhase.failed, message: 'Update cancelled.'));
              break;
            case OtaStatus.INTERNAL_ERROR:
              controller.add(UpdateProgress(UpdatePhase.failed, message: event.value ?? 'Error interno.'));
              break;
          }
        },
        onError: (Object error) =>
            controller.add(UpdateProgress(UpdatePhase.failed, message: '$error')),
        onDone: () => controller.close(),
      );
    };
    return controller.stream;
  }

  static String _dismissedKey(String version) => 'update.dismissed.$version';

  Future<bool> isDismissed(String version) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_dismissedKey(version)) ?? false;
  }

  Future<void> dismiss(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_dismissedKey(version), true);
  }
}
