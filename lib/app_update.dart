import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

const miaugicProductionPackage = 'com.clara.miaugic.privatebeta';
final miaugicUpdateManifest = Uri.parse(
  'https://miaugic-versao.vercel.app/version.json',
);

final miaugicReleases = Uri.https(
  'github.com',
  '/claralimasilva/miaugic/releases',
);

typedef MiaugicInstalledBuild = ({
  String packageName,
  String version,
  String buildNumber,
});

enum MiaugicUpdateStatus { unsupported, unavailable, current, available }

class MiaugicUpdateRelease {
  const MiaugicUpdateRelease._(this.version, this.versionCode, this.apkUrl);

  final String version;
  final int versionCode;
  final Uri apkUrl;
}

typedef MiaugicUpdateResult = ({
  MiaugicUpdateStatus status,
  MiaugicUpdateRelease? release,
});

class MiaugicAppUpdater {
  MiaugicAppUpdater({
    bool Function()? isAndroidRelease,
    Future<MiaugicInstalledBuild> Function()? readPackage,
    Future<String> Function(Uri)? fetchManifest,
    DateTime Function()? now,
  }) : _isAndroidRelease = isAndroidRelease ?? _productionRuntime,
       _readPackage = readPackage ?? _readInstalledBuild,
       _fetchManifest = fetchManifest ?? _getManifest,
       _now = now ?? DateTime.now;

  final bool Function() _isAndroidRelease;
  final Future<MiaugicInstalledBuild> Function() _readPackage;
  final Future<String> Function(Uri) _fetchManifest;
  final DateTime Function() _now;

  Future<MiaugicUpdateResult>? _inFlight;
  MiaugicUpdateResult? _last;
  DateTime? _checkedAt;

  static bool _productionRuntime() =>
      kReleaseMode &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  static Future<MiaugicInstalledBuild> _readInstalledBuild() async {
    final package = await PackageInfo.fromPlatform();
    return (
      packageName: package.packageName,
      version: package.version,
      buildNumber: package.buildNumber,
    );
  }

  static Future<String> _getManifest(Uri uri) async {
    final client = http.Client();
    try {
      final response = await client
          .send(http.Request('GET', uri)..followRedirects = false)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > 16 * 1024) {
        throw const FormatException('Manifesto indisponível.');
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 8),
      )) {
        if (bytes.length + chunk.length > 16 * 1024) {
          throw const FormatException('Manifesto muito longo.');
        }
        bytes.addAll(chunk);
      }
      return utf8.decode(bytes);
    } finally {
      client.close();
    }
  }

  Future<MiaugicUpdateResult> check({bool manual = false}) async {
    if (!_isAndroidRelease()) return _result(MiaugicUpdateStatus.unsupported);
    final pending = _inFlight;
    if (pending != null) return pending;
    final last = _last;
    final checkedAt = _checkedAt;
    if (!manual && last != null && checkedAt != null) {
      final elapsed = _now().difference(checkedAt);
      final cooldown = last.status == MiaugicUpdateStatus.unavailable
          ? const Duration(minutes: 15)
          : const Duration(hours: 6);
      if (!elapsed.isNegative && elapsed < cooldown) return last;
    }

    final check = _checkInstalled();
    _inFlight = check;
    try {
      final result = await check;
      _checkedAt = _now();
      _last = result;
      return result;
    } finally {
      _inFlight = null;
    }
  }

  Future<MiaugicUpdateResult> _checkInstalled() async {
    try {
      final installed = await _readPackage();
      if (installed.packageName != miaugicProductionPackage) {
        return _result(MiaugicUpdateStatus.unsupported);
      }
      final installedVersion = _parseVersion(installed.version);
      final installedCode = int.tryParse(installed.buildNumber);
      if (installedVersion == null ||
          installedCode == null ||
          installedCode <= 0 ||
          installedCode > 2100000000) {
        return _result(MiaugicUpdateStatus.unavailable);
      }
      final raw = await _fetchManifest(miaugicUpdateManifest)
          .timeout(const Duration(seconds: 12));
      if (raw.length > 16 * 1024) {
        return _result(MiaugicUpdateStatus.unavailable);
      }
      final decoded = jsonDecode(raw);
      if (decoded
          case {
            'schema': final int schema,
            'app': 'miaugic',
            'tag': final String tag,
            'versionCode': final int versionCode,
          }
          when schema == 1 && decoded.length == 4 && tag.startsWith('v')) {
        final version = tag.substring(1);
        final releaseVersion = _parseVersion(version);
        if (releaseVersion == null ||
            releaseVersion.prerelease ||
            versionCode <= 0 ||
            versionCode > 2100000000) {
          return _result(MiaugicUpdateStatus.unavailable);
        }
        final comparison = _compareVersion(releaseVersion, installedVersion);
        final buildComparison = versionCode.compareTo(installedCode);
        if (comparison.sign != buildComparison.sign) {
          return _result(MiaugicUpdateStatus.unavailable);
        }
        if (comparison > 0) {
          return (
            status: MiaugicUpdateStatus.available,
            release: MiaugicUpdateRelease._(
              version,
              versionCode,
              Uri.https(
                'github.com',
                '/claralimasilva/miaugic/releases/download/$tag/miaugic.apk',
              ),
            ),
          );
        }
        return _result(MiaugicUpdateStatus.current);
      }
    } catch (_) {
      // No network or invalid metadata should never interrupt app startup.
    }
    return _result(MiaugicUpdateStatus.unavailable);
  }

  static MiaugicUpdateResult _result(MiaugicUpdateStatus status) =>
      (status: status, release: null);
}

typedef _Version = ({List<int> numbers, bool prerelease});
final _versionFormat = RegExp(
  r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
  r'(-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
);

_Version? _parseVersion(String value) {
  if (value.length > 64) return null;
  final match = _versionFormat.firstMatch(value);
  if (match == null || match.end != value.length) return null;
  final numbers = [for (var i = 1; i <= 3; i++) int.tryParse(match[i]!)];
  if (numbers.contains(null)) return null;
  return (numbers: numbers.cast<int>(), prerelease: match[4] != null);
}

int _compareVersion(_Version first, _Version second) {
  for (var i = 0; i < first.numbers.length; i++) {
    final compare = first.numbers[i].compareTo(second.numbers[i]);
    if (compare != 0) return compare;
  }
  if (first.prerelease == second.prerelease) return 0;
  return first.prerelease ? -1 : 1;
}

/// Wrap the app's Scaffold (under its MaterialApp) to enable lifecycle checks.
class MiaugicUpdateCheck extends StatefulWidget {
  const MiaugicUpdateCheck({
    super.key,
    required this.updater,
    required this.child,
    this.openApk,
  });

  final MiaugicAppUpdater updater;
  final Widget child;
  final Future<bool> Function(Uri)? openApk;

  @override
  State<MiaugicUpdateCheck> createState() => MiaugicUpdateCheckState();
}

class MiaugicUpdateCheckState extends State<MiaugicUpdateCheck>
    with WidgetsBindingObserver {
  int? _notifiedCode;
  bool _checking = false;
  bool _manualRequested = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_check());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) unawaited(_check());
  }

  Future<void> checkManually() => _check(manual: true);

  Future<void> _check({bool manual = false}) async {
    if (!mounted) return;
    _manualRequested |= manual;
    if (_checking) return;
    _checking = true;
    try {
      final result = await widget.updater.check(manual: manual);
      if (!mounted) return;
      final userRequested = _manualRequested;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      final release = result.release;
      if (release != null) {
        if (!userRequested && _notifiedCode == release.versionCode) return;
        _notifiedCode = release.versionCode;
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Miaugic ${release.version} disponível. Entre no GitHub para baixar.',
            ),
            action: SnackBarAction(
              label: 'Abrir no GitHub',
              onPressed: () => unawaited(_open(release.apkUrl)),
            ),
          ),
        );
      } else if (userRequested) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(switch (result.status) {
              MiaugicUpdateStatus.current =>
                'Você já tem a versão mais recente.',
              MiaugicUpdateStatus.unsupported => 'A busca de APK está disponível na versão oficial para Android.',
              _ => 'Não foi possível verificar a atualização.',
            }),
            action: result.status == MiaugicUpdateStatus.unavailable
                ? SnackBarAction(
                    label: 'Abrir Releases',
                    onPressed: () => unawaited(_open(miaugicReleases)),
                  )
                : null,
          ),
        );
      }
    } finally {
      _checking = false;
      _manualRequested = false;
    }
  }

  Future<void> _open(Uri uri) async {
    var opened = false;
    try {
      opened =
          await (widget.openApk?.call(uri) ??
              launchUrl(uri, mode: LaunchMode.externalApplication));
    } catch (_) {
      // The user can try again from the manual check.
    }
    if (!mounted || opened) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Não foi possível abrir o GitHub.')),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
