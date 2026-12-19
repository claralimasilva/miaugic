import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'mesa_results.dart';
import 'mesa_results_backup.dart';
import 'miau_oauth_client.dart';

class VictoryCloudBackup {
  VictoryCloudBackup({
    required this.httpClient,
    required this.baseUrl,
    required this.publishableKey,
    required String clientId,
    required Uri redirectUri,
  }) : _oauth = MiauOAuthClient(
         httpClient,
         clientId: clientId,
         redirectUri: redirectUri,
         projectUrl: baseUrl,
         publishableKey: publishableKey,
       );

  final http.Client httpClient;
  final Uri baseUrl;
  final String publishableKey;
  final MiauOAuthClient _oauth;
  MiauOAuthAttempt? _pending;
  String? _accessToken;
  ({String id, String email})? _identity;
  String? get email => _identity?.email;
  int _epoch = 0;

  Uri begin() {
    signOut();
    final attempt = _oauth.begin();
    _pending = attempt;
    return attempt.authorizationUri;
  }

  Future<void> complete(Uri callback) async {
    final attempt = _pending;
    if (attempt == null) throw StateError('Comece uma nova entrada.');
    _pending = null;
    final epoch = _epoch;
    final session = await _oauth.complete(attempt, callback);
    if (epoch != _epoch) throw StateError('A sessão mudou.');
    final user = session['user'] as Map;
    _identity = (id: user['id'] as String, email: user['email'] as String);
    _accessToken = session['access_token'] as String;
  }

  void signOut() {
    _epoch++;
    _pending = null;
    _accessToken = null;
    _identity = null;
  }

  void close() {
    signOut();
    httpClient.close();
  }

  Future<http.Response> _request(
    String method, {
    required String owner,
    required String token,
    int? revision,
    Map<String, Object?>? data,
  }) async {
    final request =
        http.Request(
            method,
            baseUrl.replace(
              path: '/rest/v1/miaugic_victory_backups',
              queryParameters: {
                if (method != 'POST') 'owner_id': 'eq.$owner',
                if (revision != null) 'revision': 'eq.$revision',
                'select': method == 'GET' ? 'revision,payload' : 'revision',
              },
            ),
          )
          ..followRedirects = false
          ..headers.addAll({
            'apikey': publishableKey,
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
            if (method != 'GET') 'Prefer': 'return=representation',
          });
    if (data != null) request.body = jsonEncode(data);
    final epoch = _epoch;
    final streamed = await httpClient
        .send(request)
        .timeout(const Duration(seconds: 15));
    final bytes = <int>[];
    await for (final chunk in streamed.stream.timeout(
      const Duration(seconds: 15),
    )) {
      if (bytes.length + chunk.length > mesaResultsBackupMaxBytes + 4096) {
        throw const FormatException('Resposta grande demais.');
      }
      bytes.addAll(chunk);
    }
    if (_epoch != epoch) throw StateError('A sessão mudou.');
    if (streamed.statusCode == 401 || streamed.statusCode == 403) {
      throw StateError('Acesso indisponível. Entre novamente na Conta Miau.');
    }
    if (streamed.statusCode == 409) {
      throw StateError('O backup mudou. Consulte a versão atual.');
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw StateError('Não foi possível acessar o backup na nuvem.');
    }
    return http.Response.bytes(bytes, streamed.statusCode);
  }

  ({String owner, String token}) _session() {
    final owner = _identity?.id;
    final token = _accessToken;
    if (owner == null || token == null) {
      throw StateError('Entre na Conta Miau.');
    }
    return (owner: owner, token: token);
  }

  Future<({int revision, List<MesaMatchResult> results})?> read() async {
    final session = _session();
    final response = await _request(
      'GET',
      owner: session.owner,
      token: session.token,
    );
    final rows = jsonDecode(utf8.decode(response.bodyBytes));
    if (rows is List && rows.isEmpty) return null;
    if (rows is! List || rows.length != 1 || rows.single is! Map) {
      throw const FormatException('Backup da nuvem inválido.');
    }
    final row = rows.single as Map;
    final revision = row['revision'];
    if (revision is! int || revision < 1) {
      throw const FormatException('Revisão inválida.');
    }
    return (
      revision: revision,
      results: decodeMesaResultsBackup(utf8.encode(jsonEncode(row['payload']))),
    );
  }

  Future<void> save(String payload, {int? expectedRevision}) async {
    final session = _session();
    // Validate positions and format before anything leaves the device.
    decodeMesaResultsBackup(utf8.encode(payload));
    final response = await _request(
      expectedRevision == null ? 'POST' : 'PATCH',
      owner: session.owner,
      token: session.token,
      revision: expectedRevision,
      data: {
        'owner_id': session.owner,
        'payload': jsonDecode(payload),
        'revision': (expectedRevision ?? 0) + 1,
        'uploaded_at': DateTime.now().toUtc().toIso8601String(),
      },
    );
    final rows = jsonDecode(response.body);
    if (rows is! List || rows.length != 1) {
      throw StateError('O backup mudou. Consulte a versão atual.');
    }
  }

  Future<void> delete(int expectedRevision) async {
    final session = _session();
    final response = await _request(
      'DELETE',
      owner: session.owner,
      token: session.token,
      revision: expectedRevision,
    );
    final rows = jsonDecode(response.body);
    if (rows is! List || rows.length != 1) {
      throw StateError('O backup mudou. Consulte a versão atual.');
    }
  }
}
