import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/app_update.dart';

const _apk =
    'https://github.com/claralimasilva/miaugic-downloads/releases/download/v1.10.0/Miaugic-v1.10.0.apk';

MiaugicInstalledBuild _installed({
  String package = miaugicProductionPackage,
  String version = '1.9.9',
  String code = '70',
}) => (packageName: package, version: version, buildNumber: code);

String _manifest({
  String tag = 'v1.10.0',
  int code = 71,
  Object schema = 1,
  String app = 'miaugic',
  Map<String, Object?> extra = const {},
}) => jsonEncode({
  'schema': schema,
  'app': app,
  'tag': tag,
  'versionCode': code,
  ...extra,
});

void main() {
  test(
    'never fetches outside Android release or for preview package',
    () async {
      var packages = 0;
      var fetches = 0;
      Future<MiaugicInstalledBuild> info() async {
        packages++;
        return _installed(package: '$miaugicProductionPackage.preview');
      }

      Future<String> fetch(Uri _) async {
        fetches++;
        return _manifest();
      }

      for (final runtime in [false, true]) {
        final updater = MiaugicAppUpdater(
          isAndroidRelease: () => runtime,
          readPackage: info,
          fetchManifest: fetch,
        );
        expect((await updater.check()).status, MiaugicUpdateStatus.unsupported);
      }
      expect((packages, fetches), (1, 0));
    },
  );

  test('compares version numerically and requires a higher build', () async {
    for (final (version, code, expected) in [
      ('1.9.9', '70', MiaugicUpdateStatus.available),
      ('1.10.0', '70', MiaugicUpdateStatus.unavailable),
      ('1.10.0-rc.1', '70', MiaugicUpdateStatus.available),
      ('1.9.9', '71', MiaugicUpdateStatus.unavailable),
      ('1.11.0', '70', MiaugicUpdateStatus.unavailable),
      ('1.10.0', '71', MiaugicUpdateStatus.current),
      ('1.11.0', '72', MiaugicUpdateStatus.current),
    ]) {
      final updater = MiaugicAppUpdater(
        isAndroidRelease: () => true,
        readPackage: () async => _installed(version: version, code: code),
        fetchManifest: (uri) async {
          expect(
            uri.toString(),
            'https://miaugic-versao.vercel.app/version.json',
          );
          return _manifest();
        },
      );
      final result = await updater.check();
      expect(result.status, expected);
      if (expected == MiaugicUpdateStatus.available) {
        expect(result.release?.apkUrl.toString(), _apk);
      }
    }
  });

  test(
    'accepts only the exact public metadata schema and stable tags',
    () async {
      for (final body in [
        _manifest(schema: 2),
        _manifest(schema: 1.0),
        _manifest(app: 'other'),
        _manifest(tag: '1.10.0'),
        _manifest(tag: 'v1.10.0-rc.1'),
        _manifest(tag: 'v1.10.0\n'),
        _manifest(tag: 'v1.10.0/../../else'),
        _manifest(tag: 'https://example.invalid/v1.10.0'),
        _manifest(code: -1),
        _manifest(code: 2100000001),
        _manifest(extra: {'versionCode': '71'}),
        for (final field in ['apkUrl', 'sourceSha', 'fingerprint', 'digest'])
          _manifest(extra: {field: _apk}),
      ]) {
        final updater = MiaugicAppUpdater(
          isAndroidRelease: () => true,
          readPackage: () async => _installed(),
          fetchManifest: (_) async => body,
        );
        expect((await updater.check()).status, MiaugicUpdateStatus.unavailable);
      }
    },
  );

  test(
    'coalesces in-flight work; failure cache expires conservatively',
    () async {
      var now = DateTime.utc(2026, 12, 18);
      var fetches = 0;
      final first = Completer<String>();
      final updater = MiaugicAppUpdater(
        now: () => now,
        isAndroidRelease: () => true,
        readPackage: () async => _installed(),
        fetchManifest: (_) {
          if (++fetches == 1) return first.future;
          return Future.value(_manifest());
        },
      );
      final a = updater.check();
      final b = updater.check();
      first.complete('invalid');
      expect((await a).status, MiaugicUpdateStatus.unavailable);
      expect((await b).status, MiaugicUpdateStatus.unavailable);
      expect((await updater.check()).status, MiaugicUpdateStatus.unavailable);
      expect(fetches, 1);
      now = now.add(const Duration(minutes: 16));
      expect((await updater.check()).status, MiaugicUpdateStatus.available);
      now = now.add(const Duration(hours: 1));
      expect((await updater.check()).status, MiaugicUpdateStatus.available);
      expect(fetches, 2);
      await updater.check(manual: true);
      expect(fetches, 3);
    },
  );

  testWidgets('startup offers a newer APK but opens only on explicit tap', (
    tester,
  ) async {
    final key = GlobalKey<MiaugicUpdateCheckState>();
    final opened = <Uri>[];
    final download = Completer<String?>();
    final updater = MiaugicAppUpdater(
      isAndroidRelease: () => true,
      readPackage: () async => _installed(),
      fetchManifest: (_) async => _manifest(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MiaugicUpdateCheck(
          key: key,
          updater: updater,
          downloadApk: (release) async {
            opened.add(release.apkUrl);
            return download.future;
          },
          child: const Scaffold(body: Text('Mesão')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Miaugic 1.10.0 disponível.'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tap(find.text('Baixar no app'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    download.complete('installer');
    await tester.pumpAndSettle();
    expect(opened.single.toString(), _apk);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Miaugic 1.10.0 disponível.'), findsNothing);

    await key.currentState!.checkManually();
    await tester.pumpAndSettle();
    expect(find.text('Miaugic 1.10.0 disponível.'), findsOneWidget);
    expect(opened, hasLength(1));
  });
  testWidgets('manual failure does not redirect out of the app', (
    tester,
  ) async {
    final key = GlobalKey<MiaugicUpdateCheckState>();
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: MiaugicUpdateCheck(
          key: key,
          updater: MiaugicAppUpdater(
            isAndroidRelease: () => true,
            readPackage: () async => _installed(),
            fetchManifest: (_) async => throw StateError('offline'),
          ),
          downloadApk: (release) async {
            opened.add(release.apkUrl);
            return 'installer';
          },
          child: const Scaffold(body: Text('Mesão')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Abrir Releases'), findsNothing);
    await key.currentState!.checkManually();
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.text('Abrir Releases'), findsNothing);
    expect(
      find.text('Não foi possível verificar a atualização.'),
      findsOneWidget,
    );
  });
}
