import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:miaugic/victory_cloud_backup.dart';

void main() {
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
}
