import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'mesa_results.dart';
import 'victory_cloud_backup.dart';

const _url = String.fromEnvironment('MIAUGIC_SUPABASE_URL');
const _key = String.fromEnvironment('MIAUGIC_SUPABASE_PUBLISHABLE_KEY');
const _client = String.fromEnvironment('MIAUGIC_OAUTH_CLIENT_ID');
const _redirect = String.fromEnvironment('MIAUGIC_OAUTH_REDIRECT_URI');
const _channel = MethodChannel('com.clara.miaugic/conta_miau');

class _AndroidVictorySessionStore implements VictoryCloudSessionStore {
  static const _storage = FlutterSecureStorage();
  static const _sessionKey = 'miaugic.oauth.v1.session';

  @override
  Future<void> clear() => _storage.delete(key: _sessionKey);

  @override
  Future<String?> read() => _storage.read(key: _sessionKey);

  @override
  Future<void> save(String value) =>
      _storage.write(key: _sessionKey, value: value);
}

VictoryCloudBackup? configuredVictoryCloud() {
  if ([_url, _key, _client, _redirect].any((value) => value.isEmpty)) {
    return null;
  }
  final client = http.Client();
  try {
    return VictoryCloudBackup(
      httpClient: client,
      baseUrl: Uri.parse(_url),
      publishableKey: _key,
      clientId: _client,
      redirectUri: Uri.parse(_redirect),
      sessionStore: _AndroidVictorySessionStore(),
    );
  } catch (_) {
    client.close();
    return null;
  }
}

class VictoryCloudDialog extends StatefulWidget {
  const VictoryCloudDialog({
    super.key,
    required this.cloud,
    required this.exportResults,
    required this.restore,
  });

  final VictoryCloudBackup cloud;
  final String? Function() exportResults;
  final Future<String> Function(List<MesaMatchResult>) restore;

  @override
  State<VictoryCloudDialog> createState() => _VictoryCloudDialogState();
}

class _VictoryCloudDialogState extends State<VictoryCloudDialog> {
  String? _operation;
  bool get _busy => _operation != null;
  bool _awaiting = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run('Verificando a conta…', _reconnect);
    });
  }

  Future<String?> _reconnect() async {
    await widget.cloud.restoreSession();
    return null;
  }

  Future<String?> _signOut() async {
    await widget.cloud.signOut();
    _awaiting = false;
    return null;
  }

  Future<void> _run(String operation, Future<String?> Function() action) async {
    if (_busy) return;
    setState(() {
      _operation = operation;
      _notice = null;
    });
    String? notice;
    try {
      notice = await action();
    } on StateError catch (error) {
      notice = error.message;
    } on FormatException {
      notice = 'O backup da nuvem está inválido.';
    } catch (_) {
      notice =
          'Não foi possível concluir. Verifique a conexão e tente de novo.';
    } finally {
      if (mounted) {
        setState(() {
          _operation = null;
          _notice = notice;
        });
      }
    }
  }

  Future<String?> _begin() async {
    await _channel.invokeMethod<String>('take');
    if (!mounted) return null;
    final opened = await launchUrl(
      widget.cloud.begin(),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) throw StateError('Não consegui abrir o navegador.');
    _awaiting = true;
    return 'Complete no navegador, volte aqui e toque em Concluir entrada.';
  }

  Future<String?> _complete() async {
    final result = await _channel.invokeMethod<String>('take');
    if (!mounted) return null;
    if (result == null) return 'O navegador ainda não concluiu a entrada.';
    _awaiting = false;
    await widget.cloud.complete(Uri.parse(result));
    return null;
  }

  Future<bool> _confirm(
    String title,
    String message,
    String action, {
    bool destructive = false,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    )
                  : null,
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<String?> _save() async {
    final payload = widget.exportResults();
    if (payload == null) return 'Não há vitórias para salvar.';
    final existing = await widget.cloud.read();
    if (!mounted) return null;
    if (!await _confirm(
      existing == null ? 'Salvar vitórias?' : 'Substituir a cópia na nuvem?',
      'Somente as vitórias do histórico serão enviadas para esta conta.',
      existing == null ? 'Enviar backup' : 'Substituir backup',
    )) {
      return null;
    }
    if (!mounted) return null;
    setState(() => _operation = 'Enviando backup…');
    await widget.cloud.save(payload, expectedRevision: existing?.revision);
    return 'Cópia salva na Conta Miau.';
  }

  Future<String?> _restore() async {
    final result = await widget.cloud.read();
    if (!mounted) return null;
    if (result == null) return 'Não há backup nesta conta.';
    return widget.restore(result.results);
  }

  Future<String?> _delete() async {
    final existing = await widget.cloud.read();
    if (!mounted) return null;
    if (existing == null) return 'Não há backup nesta conta.';
    if (!await _confirm(
      'Apagar backup da nuvem?',
      'As vitórias no celular serão mantidas.',
      'Apagar backup',
      destructive: true,
    )) {
      return null;
    }
    if (!mounted) return null;
    setState(() => _operation = 'Apagando backup da nuvem…');
    await widget.cloud.delete(existing.revision);
    return 'Cópia na nuvem apagada.';
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.cloud.email;
    return AlertDialog(
      title: const Text('Conta Miau'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'O jogo funciona sem conta. As vitórias só são enviadas quando '
              'você confirma um backup.',
            ),
            if (_notice != null) ...[
              const SizedBox(height: 12),
              Text(_notice!),
            ],
            if (_operation case final operation?) ...[
              const SizedBox(height: 12),
              Semantics(liveRegion: true, child: Text(operation)),
              LinearProgressIndicator(semanticsLabel: operation),
            ],
            const SizedBox(height: 12),
            if (email == null) ...[
              FilledButton(
                onPressed: _busy
                    ? null
                    : _awaiting
                    ? () => _run('Concluindo entrada…', _complete)
                    : () => _run('Abrindo o navegador…', _begin),
                child: Text(
                  _awaiting ? 'Concluir entrada' : 'Entrar na Conta Miau',
                ),
              ),
              if (_awaiting)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _run('Abrindo o navegador…', _begin),
                  child: const Text('Abrir navegador novamente'),
                ),
              if (!_awaiting && _notice != null)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _run('Reconectando à conta…', _reconnect),
                  child: const Text('Tentar reconectar'),
                ),
            ] else ...[
              Text(email),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run('Preparando envio…', _save),
                child: const Text('Fazer backup na nuvem'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _run('Restaurando backup…', _restore),
                child: const Text('Restaurar backup'),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run('Saindo da Conta Miau…', _signOut),
                child: const Text('Sair da Conta Miau'),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run('Verificando backup na nuvem…', _delete),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: const Text('Apagar backup da nuvem'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Fechar'),
        ),
      ],
    );
  }
}
