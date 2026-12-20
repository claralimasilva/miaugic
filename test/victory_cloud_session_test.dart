import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miaugic/victory_cloud_backup.dart';

class _TestSessionStore implements VictoryCloudSessionStore {
  String? value;

  @override
  Future<void> clear() async {
    value = null;
  }

  @override
  Future<String?> read() async => value;

  @override
  Future<void> save(String value) async {
    this.value = value;
  }
}

void main() {
  final project = Uri.parse('https://project.example.test');
  final callback = Uri.parse('https://account.example.test/callback/miaugic');

  VictoryCloudBackup client(
    _TestSessionStore storage,
    Future<http.Response> Function(http.Request) handler,
  ) => VictoryCloudBackup(
    httpClient: MockClient(handler),
    baseUrl: project,
    publishableKey: 'publishable',
    clientId: 'client',
    redirectUri: callback,
    sessionStore: storage,
  );

  http.Response tokens(String refresh) => http.Response(
    jsonEncode({
      'access_token': 'access',
      'refresh_token': refresh,
      'expires_in': 3600,
      'token_type': 'bearer',
    }),
    200,
  );

  http.Response user() => http.Response(
    '{"sub":"owner","email":"a@example.test","email_verified":true}',
    200,
  );

  _TestSessionStore previouslySignedIn() => _TestSessionStore()
    ..value = jsonEncode({
      'owner': 'owner',
      'refresh_token': 'refresh-old',
      'client_id': 'client',
      'project': project.toString(),
    });

  test(
    'sign-in survives process recreation and rotates without upload',
    () async {
      final storage = _TestSessionStore();
      final first = client(storage, (request) async {
        if (request.url.path.endsWith('/token')) return tokens('refresh-old');
        expect(request.url.path, '/auth/v1/oauth/userinfo');
        return user();
      });
      final authorize = first.begin();
      await first.complete(
        callback.replace(
          queryParameters: {
            'code': 'code',
            'state': authorize.queryParameters['state']!,
          },
        ),
      );
      expect(storage.value, contains('refresh-old'));
      expect(storage.value, isNot(contains('access')));
      first.close();

      final paths = <String>[];
      final reopened = client(storage, (request) async {
        paths.add(request.url.path);
        if (request.url.path.endsWith('/token')) {
          expect(request.bodyFields['refresh_token'], 'refresh-old');
          return tokens('refresh-new');
        }
        expect(request.url.path, '/auth/v1/oauth/userinfo');
        expect(storage.value, contains('refresh-new'));
        return user();
      });
      addTearDown(reopened.close);
      expect(await reopened.restoreSession(), isTrue);
      expect(reopened.email, 'a@example.test');
      expect(paths, ['/auth/v1/oauth/token', '/auth/v1/oauth/userinfo']);
      await reopened.signOut();
      expect(storage.value, isNull);
      expect(reopened.email, isNull);
      expect(await reopened.restoreSession(), isFalse);
      expect(paths.length, 2);
    },
  );

  test(
    'offline restore preserves stored refresh token for the next try',
    () async {
      final storage = previouslySignedIn();
      final cloud = client(storage, (_) async {
        throw http.ClientException('offline');
      });
      addTearDown(cloud.close);
      await expectLater(cloud.restoreSession(), throwsException);
      expect(storage.value, contains('refresh-old'));
      expect(cloud.email, isNull);
    },
  );

  test('UserInfo outage keeps the rotated refresh token', () async {
    final storage = previouslySignedIn();
    final cloud = client(storage, (request) async {
      if (request.url.path.endsWith('/token')) return tokens('refresh-rotated');
      return http.Response('Service unavailable', 503);
    });
    addTearDown(cloud.close);
    await expectLater(cloud.restoreSession(), throwsException);
    expect(storage.value, contains('refresh-rotated'));
    expect(cloud.email, isNull);
  });

  test('invalid grant removes the revoked session', () async {
    final storage = previouslySignedIn();
    final cloud = client(
      storage,
      (_) async => http.Response('{"error":"invalid_grant"}', 400),
    );
    addTearDown(cloud.close);
    expect(await cloud.restoreSession(), isFalse);
    expect(storage.value, isNull);
  });
}
