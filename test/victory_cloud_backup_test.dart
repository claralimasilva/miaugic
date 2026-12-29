import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:miaugic/mesa_results.dart';
import 'package:miaugic/victory_cloud_backup.dart';
import 'package:miaugic/victory_cloud_dialog.dart';

class _DialogCloud extends Fake implements VictoryCloudBackup {
  final upload = Completer<void>();
  final revisions = <int?>[];

  @override
  String get email => 'a@example.test';

  @override
  Future<bool> restoreSession() async => true;

  @override
  Future<({int revision, List<MesaMatchResult> results})> read() async =>
      (revision: 2, results: const <MesaMatchResult>[]);

  @override
  Future<void> save(String payload, {int? expectedRevision}) {
    revisions.add(expectedRevision);
    return upload.future;
  }
}

void main() {
  testWidgets('backup names the pending action and confirms replacement', (
    tester,
  ) async {
    final cloud = _DialogCloud();
    const payload =
        '{"format":"miaugic.match-results","version":1,"results":[]}';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: VictoryCloudDialog(
            cloud: cloud,
            exportResults: () => payload,
            restore: (_) async => 'Restaurado',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Fazer backup na nuvem');
    expect(save, findsOneWidget);
    expect(
      find.widgetWithText(OutlinedButton, 'Restaurar backup'),
      findsOneWidget,
    );
    await tester.tap(save);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(cloud.revisions, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Substituir backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Enviando backup…'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(cloud.revisions, [2]);
    cloud.upload.complete();
    await tester.pumpAndSettle();
    expect(find.text('Cópia salva na Conta Miau.'), findsOneWidget);
  });

  test('signup does not upload; backup uses only the confirmed account', () async {
    final requestMethods = <String>[];
    late VictoryCloudBackup cloud;
    cloud = VictoryCloudBackup(
      httpClient: MockClient((request) async {
        requestMethods.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/token')) {
          expect(request.bodyFields['grant_type'], 'authorization_code');
          expect(request.bodyFields['code_verifier'], isNotEmpty);
          return http.Response(
            '{"access_token":"test-token","refresh_token":"refresh",'
            '"expires_in":3600,"token_type":"bearer"}',
            200,
          );
        }
        if (request.url.path.endsWith('/userinfo')) {
          return http.Response(
            '{"sub":"owner-a","email":"a@example.test","email_verified":true}',
            200,
          );
        }
        expect(request.headers['Authorization'], 'Bearer test-token');
        if (request.method == 'GET') {
          expect(request.url.queryParameters['owner_id'], 'eq.owner-a');
          return http.Response(
            '[{"revision":2,"payload":{"format":'
            '"miaugic.match-results","version":1,"results":[]}}]',
            200,
          );
        }
        expect(request.method, 'PATCH');
        expect(request.url.queryParameters['revision'], 'eq.2');
        final body = jsonDecode(request.body) as Map;
        expect(body['owner_id'], 'owner-a');
        expect(body['revision'], 3);
        return http.Response('[{"revision":3}]', 200);
      }),
      baseUrl: Uri.parse('https://my-project.example.test'),
      publishableKey: 'public-key',
      clientId: 'miaugic-client',
      redirectUri: Uri.parse('https://miau-conta.vercel.app/callback/miaugic'),
    );
    addTearDown(cloud.close);
    await expectLater(cloud.read(), throwsStateError);
    final begin = cloud.begin();
    expect(requestMethods, isEmpty);
    await cloud.complete(
      Uri.parse('https://miau-conta.vercel.app/callback/miaugic').replace(
        queryParameters: {
          'code': 'authorized',
          'state': begin.queryParameters['state']!,
        },
      ),
    );
    expect(requestMethods, [
      'POST /auth/v1/oauth/token',
      'GET /auth/v1/oauth/userinfo',
    ]);
    final remote = await cloud.read();
    expect(remote?.revision, 2);
    await cloud.save(
      '{"format":"miaugic.match-results","version":1,"results":[]}',
      expectedRevision: remote?.revision,
    );
    cloud.signOut();
    await expectLater(cloud.read(), throwsStateError);
    expect(requestMethods.length, 4);
  });
  const priceEnabled =
      bool.fromEnvironment('MIAUGIC_LIGAMAGIC_ENABLED') &&
      bool.fromEnvironment('MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED');

  for (final status in [401, 403, 429, 503]) {
    test(
      'backup HTTP $status only rotates scope for rejected access',
      () async {
        var calls = 0;
        final cloud = await _authenticated((request) async {
          calls++;
          if (request.url.path.contains('/functions/')) {
            return http.Response('{"available":true}', 200);
          }
          return http.Response('{}', status);
        });
        addTearDown(cloud.close);
        if (priceEnabled) {
          expect(await cloud.ligaMagicPilotReady(), isTrue);
          expect(cloud.ligaPriceHistoryAccess, isNotNull);
        }
        final scope = cloud.ligaAccountScope.value;
        final before = calls;
        await expectLater(cloud.read(), throwsStateError);
        expect(calls, before + 1);
        final revoked = status == 401 || status == 403;
        expect(identical(scope, cloud.ligaAccountScope.value), !revoked);
        if (priceEnabled) {
          expect(cloud.ligaPriceHistoryAccess, revoked ? isNull : isNotNull);
        }
      },
    );

    test('price HTTP $status rejects only the active authorization', () async {
      var calls = 0;
      final cloud = await _authenticated((request) async {
        calls++;
        final body = jsonDecode(request.body) as Map;
        return body['mode'] == 'pilot_access'
            ? http.Response('{"available":true}', 200)
            : http.Response('{}', status);
      });
      addTearDown(cloud.close);
      expect(await cloud.ligaMagicPilotReady(), isTrue);
      final scope = cloud.ligaAccountScope.value;
      expect(cloud.ligaPriceHistoryAccess, isNotNull);
      await expectLater(
        cloud.ligaMagicPrice({'mode': 'cheapest_edition'}),
        throwsStateError,
      );
      expect(calls, 2);
      final revoked = status == 401 || status == 403;
      expect(identical(scope, cloud.ligaAccountScope.value), !revoked);
      expect(cloud.ligaPriceHistoryAccess, revoked ? isNull : isNotNull);
    }, skip: !priceEnabled);
  }

  test(
    'an older successful in-flight quote cannot outlive rejected backup',
    () async {
      final pending = Completer<http.Response>();
      final started = Completer<void>();
      final cloud = await _authenticated((request) async {
        if (request.url.path.contains('/functions/')) {
          final body = jsonDecode(request.body) as Map;
          if (body['mode'] == 'pilot_access') {
            return http.Response('{"available":true}', 200);
          }
          started.complete();
          return pending.future;
        }
        return http.Response('{}', 403);
      });
      addTearDown(cloud.close);
      expect(await cloud.ligaMagicPilotReady(), isTrue);
      final quote = cloud.ligaMagicPrice({'mode': 'cheapest_edition'});
      final rejected = expectLater(quote, throwsStateError);
      await started.future;
      await expectLater(cloud.read(), throwsStateError);
      pending.complete(http.Response('{"available":true}', 200));
      await rejected;
      expect(cloud.ligaPriceHistoryAccess, isNull);
    },
    skip: !priceEnabled,
  );
}

Future<VictoryCloudBackup> _authenticated(
  Future<http.Response> Function(http.Request) requestHandler,
) async {
  final cloud = VictoryCloudBackup(
    httpClient: MockClient((request) async {
      if (request.url.path.endsWith('/token')) {
        return http.Response(
          '{"access_token":"synthetic-token","refresh_token":"synthetic-refresh",'
          '"expires_in":3600,"token_type":"bearer"}',
          200,
        );
      }
      if (request.url.path.endsWith('/userinfo')) {
        return http.Response(
          '{"sub":"synthetic-owner","email":"synthetic@example.test",'
          '"email_verified":true}',
          200,
        );
      }
      expect(request.headers['Authorization'], 'Bearer synthetic-token');
      return requestHandler(request);
    }),
    baseUrl: Uri.parse('https://synthetic.supabase.co'),
    publishableKey: 'synthetic-public-key',
    clientId: 'synthetic-client',
    redirectUri: Uri.parse('https://miau-conta.vercel.app/callback/miaugic'),
  );
  final begin = cloud.begin();
  await cloud.complete(
    Uri.parse('https://miau-conta.vercel.app/callback/miaugic').replace(
      queryParameters: {
        'code': 'synthetic-code',
        'state': begin.queryParameters['state']!,
      },
    ),
  );
  return cloud;
}
