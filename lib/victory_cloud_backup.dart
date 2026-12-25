import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:http/http.dart' as http;

import 'mesa_results.dart';
import 'mesa_results_backup.dart';
import 'miau_oauth_client.dart';

abstract interface class VictoryCloudSessionStore {
  Future<String?> read();
  Future<void> save(String value);
  Future<void> clear();
}

class VictoryCloudBackup {
  VictoryCloudBackup({
    required this.httpClient,
    required this.baseUrl,
    required this.publishableKey,
    required String clientId,
    required Uri redirectUri,
    this.sessionStore,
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
  final VictoryCloudSessionStore? sessionStore;
  static Future<void> _sessionWrites = Future<void>.value();
  final MiauOAuthClient _oauth;
  MiauOAuthAttempt? _pending;
  String? _accessToken;
  ({String id, String email})? _identity;
  String? get email => _identity?.email;
  int _epoch = 0;
  final _ligaScope = ValueNotifier<Object>(Object());
  ValueListenable<Object> get ligaAccountScope => _ligaScope;
  DateTime? _expiresAt;

  Uri begin() {
    _resetMemory();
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
    await _serialized(() async {
      if (epoch != _epoch) throw StateError('A sessão mudou.');
      final user = session['user'] as Map;
      await _persist(
        owner: user['id'] as String,
        refreshToken: session['refresh_token'] as String,
      );
      if (epoch != _epoch) throw StateError('A sessão mudou.');
      _accept(session);
    });
  }

  Future<T> _serialized<T>(Future<T> Function() run) {
    final next = _sessionWrites.then((_) => run());
    _sessionWrites = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  Future<void> _persist({
    required String owner,
    required String refreshToken,
  }) async {
    await sessionStore?.save(
      jsonEncode({
        'owner': owner,
        'refresh_token': refreshToken,
        'client_id': _oauth.clientId,
        'project': baseUrl.toString(),
      }),
    );
  }

  void _accept(Map<String, dynamic> session) {
    final user = session['user'] as Map;
    final id = user['id'] as String;
    if (_identity?.id != id) _ligaScope.value = Object();
    _identity = (id: id, email: user['email'] as String);
    _accessToken = session['access_token'] as String;
    _expiresAt = DateTime.now().add(
      Duration(seconds: (session['expires_in'] as num).toInt()),
    );
  }

  bool get _hasFreshAccess =>
      _accessToken != null &&
      (_expiresAt?.isAfter(DateTime.now().add(const Duration(seconds: 30))) ??
          false);

  Future<bool> restoreSession() {
    if (_hasFreshAccess) return Future.value(true);
    final generation = _epoch;
    return _serialized(() async {
      if (generation != _epoch || _pending != null) return false;
      if (_hasFreshAccess) return true;
      final raw = await sessionStore?.read();
      if (raw == null) return false;
      final Object? saved;
      try {
        saved = jsonDecode(raw);
      } on FormatException {
        return false;
      }
      if (saved is! Map ||
          saved['client_id'] != _oauth.clientId ||
          saved['project'] != baseUrl.toString() ||
          saved['owner'] is! String ||
          saved['refresh_token'] is! String) {
        return false;
      }
      final owner = saved['owner'] as String;
      final refresh = saved['refresh_token'] as String;
      if (owner.isEmpty || refresh.isEmpty) return false;
      try {
        final session = await _oauth.refresh(
          refresh,
          expectedUser: owner,
          onRotation: (token) => _persist(owner: owner, refreshToken: token),
        );
        if (generation != _epoch) return false;
        _accept(session);
        return true;
      } on MiauOAuthSessionRejected {
        await sessionStore?.clear();
        if (generation == _epoch) _resetMemory();
        return false;
      }
    });
  }

  void _resetMemory() {
    _epoch++;
    _pending = null;
    _accessToken = null;
    _expiresAt = null;
    _identity = null;
    _ligaReadiness = null;
    _ligaScope.value = Object();
  }

  Future<void> signOut() {
    _resetMemory();
    return _serialized(() async {
      await sessionStore?.clear();
    });
  }

  void close() {
    _resetMemory();
    httpClient.close();
    _ligaScope.dispose();
  }

  /// Retire readiness and all outstanding requests for the affected session.
  /// A stale response must not revoke a newly rotated token or another owner.
  void _rejectLigaAccess({
    required int epoch,
    required String owner,
    required String token,
    required int status,
  }) {
    if (_epoch != epoch || _identity?.id != owner || _accessToken != token) {
      return;
    }
    _epoch++;
    _ligaReadiness = null;
    if (status == 401) {
      _accessToken = null;
      _expiresAt = null;
    }
    _ligaScope.value = Object();
  }

  Future<http.Response> _request(
    String method, {
    required String owner,
    required String token,
    required int epoch,
    int? revision,
    Map<String, Object?>? data,
  }) async {
    if (_epoch != epoch) throw StateError('A sessão mudou.');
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
    final streamed = await httpClient
        .send(request)
        .timeout(const Duration(seconds: 15));
    final status = streamed.statusCode;
    if (status == 401 || status == 403) {
      _rejectLigaAccess(
        epoch: epoch,
        owner: owner,
        token: token,
        status: status,
      );
      await streamed.stream.listen(null).cancel();
      throw StateError('Acesso indisponível. Entre novamente na Conta Miau.');
    }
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
    if (streamed.statusCode == 409) {
      throw StateError('O backup mudou. Consulte a versão atual.');
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw StateError('Não foi possível acessar o backup na nuvem.');
    }
    return http.Response.bytes(bytes, streamed.statusCode);
  }

  ({int epoch, String owner, DateTime until, bool allowed})? _ligaReadiness;

  /// A scoped local-history key, not an OAuth token or raw user identifier.
  /// Read-only: never restores a session or contacts the pilot endpoint.
  ({String key, DateTime expiresAt})? get ligaPriceHistoryAccess {
    if (!const bool.fromEnvironment('MIAUGIC_LIGAMAGIC_ENABLED') ||
        !const bool.fromEnvironment('MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED')) {
      return null;
    }
    final readiness = _ligaReadiness;
    final owner = _identity?.id;
    final now = DateTime.now();
    if (readiness == null ||
        !readiness.allowed ||
        owner == null ||
        owner.isEmpty ||
        readiness.epoch != _epoch ||
        readiness.owner != owner ||
        !_hasFreshAccess ||
        !now.isBefore(readiness.until)) {
      return null;
    }
    final sessionDeadline = _expiresAt!.subtract(const Duration(seconds: 30));
    final deadline = sessionDeadline.isBefore(readiness.until)
        ? sessionDeadline
        : readiness.until;
    if (!now.isBefore(deadline)) return null;
    final key = sha256
        .convert(
          utf8.encode(jsonEncode([baseUrl.toString(), _oauth.clientId, owner])),
        )
        .toString();
    return (key: key, expiresAt: deadline);
  }

  Future<bool> ligaMagicPilotReady() async {
    if (!const bool.fromEnvironment('MIAUGIC_LIGAMAGIC_ENABLED') ||
        !const bool.fromEnvironment('MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED')) {
      return false;
    }
    final active = await _session();
    final cached = _ligaReadiness;
    final now = DateTime.now();
    if (cached != null &&
        cached.epoch == active.epoch &&
        cached.owner == active.owner &&
        now.isBefore(cached.until)) {
      return cached.allowed;
    }
    final result = await ligaMagicPrice({'mode': 'pilot_access'});
    if (_epoch != active.epoch || _identity?.id != active.owner) return false;
    final allowed = result is Map && result['available'] == true;
    _ligaReadiness = (
      epoch: active.epoch,
      owner: active.owner,
      until: DateTime.now().add(Duration(seconds: allowed ? 45 : 10)),
      allowed: allowed,
    );
    return allowed;
  }

  Future<Object?> ligaMagicPrice(Map<String, String> card) async {
    if (!const bool.fromEnvironment('MIAUGIC_LIGAMAGIC_ENABLED') ||
        ((card['mode'] == 'cheapest_edition' ||
                card['mode'] == 'pilot_access') &&
            !const bool.fromEnvironment(
              'MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED',
            ))) {
      throw StateError('Consulta indisponível.');
    }
    if (baseUrl.scheme != 'https' ||
        !RegExp(r'^[a-z0-9]+\.supabase\.co$').hasMatch(baseUrl.authority)) {
      throw StateError('Consulta indisponível.');
    }
    final active = await _session();
    final request =
        http.Request(
            'POST',
            baseUrl.replace(path: '/functions/v1/miaugic-ligamagic-price'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'apikey': publishableKey,
            'Authorization': 'Bearer ${active.token}',
            'Content-Type': 'application/json',
          })
          ..body = jsonEncode(card);
    // Best-edition pricing includes Edge auth, a 15s Reef call and up to
    // three short database operations. Keep readiness and legacy unchanged.
    final timeout = Duration(
      seconds: card['mode'] == 'cheapest_edition' ? 30 : 15,
    );
    final watch = Stopwatch()..start();
    final result = await httpClient.send(request).timeout(timeout);
    if (result.statusCode != 200) {
      if (result.statusCode == 401 || result.statusCode == 403) {
        _rejectLigaAccess(
          epoch: active.epoch,
          owner: active.owner,
          token: active.token,
          status: result.statusCode,
        );
      }
      await result.stream.listen(null).cancel();
      throw StateError('Consulta indisponível.');
    }
    final bytes = <int>[];
    await for (final chunk in result.stream.timeout(timeout)) {
      if (bytes.length + chunk.length > 8192 || watch.elapsed > timeout) {
        throw const FormatException();
      }
      bytes.addAll(chunk);
    }
    if (_epoch != active.epoch) throw StateError('A sessão mudou.');
    return jsonDecode(utf8.decode(bytes));
  }

  Future<({String owner, String token, int epoch})> _session() async {
    if (!_hasFreshAccess) await restoreSession();
    final owner = _identity?.id;
    final token = _accessToken;
    if (owner == null || token == null) {
      throw StateError('Entre na Conta Miau.');
    }
    return (owner: owner, token: token, epoch: _epoch);
  }

  Future<({int revision, List<MesaMatchResult> results})?> read() async {
    final session = await _session();
    final response = await _request(
      'GET',
      owner: session.owner,
      token: session.token,
      epoch: session.epoch,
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
    final session = await _session();
    // Validate positions and format before anything leaves the device.
    decodeMesaResultsBackup(utf8.encode(payload));
    final response = await _request(
      expectedRevision == null ? 'POST' : 'PATCH',
      owner: session.owner,
      token: session.token,
      epoch: session.epoch,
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
    final session = await _session();
    final response = await _request(
      'DELETE',
      owner: session.owner,
      token: session.token,
      epoch: session.epoch,
      revision: expectedRevision,
    );
    final rows = jsonDecode(response.body);
    if (rows is! List || rows.length != 1) {
      throw StateError('O backup mudou. Consulte a versão atual.');
    }
  }
}
