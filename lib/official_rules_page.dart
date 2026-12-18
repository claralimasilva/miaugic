import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cacheKey = 'miaugic.official-rules-text.v1';
const _maxFileBytes = 2000000;

final _officialText = Uri.https(
  'media.wizards.com',
  '/2026/downloads/MagicCompRules 20261106.txt',
);

final _ruleStart = RegExp(r'^(\d{3}\.\d+[a-z]?)\.?\s+(\S.*)$');
final _newSection = RegExp(r'^(?:\d{3}\.\s|Glossary\s*$|Credits\s*$)');

class IndexedOfficialRule {
  IndexedOfficialRule(this.id, this.text) : searchable = text.toLowerCase();

  final String id;
  final String text;
  final String searchable;
}

List<IndexedOfficialRule> indexOfficialRules(String text) {
  final rules = <IndexedOfficialRule>[];
  final seen = <String>{};
  String? id;
  final paragraph = <String>[];

  void finish() {
    final current = id;
    if (current != null && seen.add(current) && paragraph.isNotEmpty) {
      rules.add(IndexedOfficialRule(current, paragraph.join('\n')));
    }
    id = null;
    paragraph.clear();
  }

  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final match = _ruleStart.firstMatch(line);
    if (match != null) {
      finish();
      id = match.group(1);
      paragraph.add(match.group(2)!);
    } else if (_newSection.hasMatch(line)) {
      finish();
    } else if (id != null) {
      paragraph.add(line);
    }
  }
  finish();
  return rules;
}

const _aliases = {
  'atropelar': 'trample',
  'pilha': 'stack',
  'alcance': 'reach',
  'voar': 'flying',
  'iniciativa': 'first strike',
  'toque mortifero': 'deathtouch',
  'indestrutivel': 'indestructible',
  'vinculo com a vida': 'lifelink',
  'dano de comandante': 'commander damage',
  'marcadores de veneno': 'poison counters',
  'comandante': 'commander',
};

String _normalize(String value) {
  const accented = 'áàâãäéèêëíìîïóòôõöúùûüç';
  const plain = 'aaaaaeeeeiiiiooooouuuuc';
  var result = value.toLowerCase().trim();
  for (var i = 0; i < accented.length; i++) {
    result = result.replaceAll(accented[i], plain[i]);
  }
  return result;
}

List<IndexedOfficialRule> searchOfficialRules(
  List<IndexedOfficialRule> rules,
  String input,
) {
  final query = _normalize(input).replaceFirst(RegExp(r'^regra\s+'), '');
  if (query.isEmpty) return const [];
  final number = query.replaceFirst(RegExp(r'\.$'), '');
  if (RegExp(r'^\d{3}(?:\.\d+[a-z]?)?$').hasMatch(number)) {
    return [
      ...rules.where((rule) => rule.id == number),
      ...rules.where(
        (rule) =>
            rule.id != number &&
            (rule.id.startsWith('$number.') ||
                RegExp('^${RegExp.escape(number)}[a-z]\$').hasMatch(rule.id)),
      ),
    ];
  }
  final words = (_aliases[query] ?? query).split(RegExp(r'\s+'));
  return rules
      .where((rule) => words.every(rule.searchable.contains))
      .toList(growable: false);
}

class MiaugicOfficialRulesPage extends StatefulWidget {
  const MiaugicOfficialRulesPage({
    super.key,
    required this.openSource,
    this.download,
  });

  final VoidCallback openSource;
  final Future<String> Function()? download;

  @override
  State<MiaugicOfficialRulesPage> createState() =>
      _MiaugicOfficialRulesPageState();
}

class _MiaugicOfficialRulesPageState extends State<MiaugicOfficialRulesPage> {
  final _search = TextEditingController();
  List<IndexedOfficialRule> _rules = const [];
  String? _edition, _notice;
  bool _busy = true;
  int _limit = 40;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_cacheKey);
      if (saved != null && mounted) _apply(saved);
    } catch (_) {
      // Keep the starter index available even without a local cache.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _apply(String text) {
    final rules = indexOfficialRules(text);
    if (rules.length < 1000 ||
        !rules.any((rule) => rule.id == '100.1') ||
        !rules.any((rule) => rule.id == '903.1')) {
      throw const FormatException(
        'Arquivo não corresponde às regras completas.',
      );
    }
    final edition = const LineSplitter()
        .convert(text)
        .take(60)
        .firstWhere(
          (line) => line.toLowerCase().contains('effective as of'),
          orElse: () => '',
        );
    setState(() {
      _rules = rules;
      _edition = edition.isEmpty ? null : edition.trim();
      _notice = null;
      _limit = 40;
    });
  }

  Future<void> _load(Future<String?> Function() source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final text = await source();
      if (text == null || !mounted) return;
      if (text.length > _maxFileBytes) throw const FormatException();
      _apply(text);
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!await prefs.setString(_cacheKey, text) && mounted) {
          setState(() => _notice = 'Carregado só para esta sessão.');
        }
      } catch (_) {
        if (mounted) setState(() => _notice = 'Carregado só para esta sessão.');
      }
    } on FormatException {
      if (mounted) {
        setState(
          () => _notice = 'Escolha o TXT das regras completas da Wizards.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice =
              'Não foi possível carregar. Você pode importar o TXT oficial.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _import() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Texto',
          extensions: ['txt'],
          mimeTypes: ['text/plain'],
        ),
      ],
    );
    if (file == null) return null;
    if (await file.length() > _maxFileBytes) throw const FormatException();
    return utf8.decode(await file.readAsBytes());
  }

  Future<String> _download() async {
    final client = http.Client();
    try {
      final res = await client
          .send(http.Request('GET', _officialText))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) throw const FormatException();
      final bytes = <int>[];
      await for (final chunk in res.stream.timeout(
        const Duration(seconds: 15),
      )) {
        if (bytes.length + chunk.length > _maxFileBytes) {
          throw const FormatException();
        }
        bytes.addAll(chunk);
      }
      return utf8.decode(bytes);
    } finally {
      client.close();
    }
  }

  Future<void> _show(IndexedOfficialRule rule) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Regra ${rule.id}'),
      content: SingleChildScrollView(child: SelectableText(rule.text)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final matches = searchOfficialRules(_rules, _search.text);
    final visible = matches.take(_limit).toList(growable: false);
    return Scaffold(
      appBar: AppBar(title: const Text('Regras completas · EN')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                const Text(
                  'Busque no texto oficial em inglês por termo ou número. Ao carregar o arquivo, a consulta fica disponível offline neste aparelho.',
                ),
                if (kIsWeb && _rules.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'No navegador, baixe o TXT na Wizards e use Importar TXT.',
                    ),
                  ),
                if (_edition != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_edition!),
                  ),
                if (_rules.isNotEmpty)
                  Text('${_rules.length} regras numeradas no índice'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    if (!kIsWeb || widget.download != null)
                      FilledButton(
                        key: const ValueKey('download-complete-rules'),
                        onPressed: _busy
                            ? null
                            : () => _load(widget.download ?? _download),
                        child: Text(
                          _rules.isEmpty
                              ? 'Baixar texto oficial'
                              : 'Baixar novamente',
                        ),
                      ),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _load(_import),
                      child: const Text('Importar TXT'),
                    ),
                    TextButton(
                      onPressed: widget.openSource,
                      child: const Text('Abrir fonte na Wizards'),
                    ),
                  ],
                ),
                if (_busy)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Carregando regras',
                  ),
                if (_notice != null) Text(_notice!),
                if (_rules.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  TextField(
                    controller: _search,
                    key: const ValueKey('search-complete-rules'),
                    onChanged: (_) => setState(() => _limit = 40),
                    decoration: const InputDecoration(
                      labelText: 'Buscar nas regras completas',
                      hintText: 'Ex.: 903.10a ou commander damage',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  if (_search.text.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        matches.isEmpty
                            ? 'Nenhuma regra encontrada.'
                            : '${matches.length} resultados',
                      ),
                    ),
                  for (final rule in visible)
                    ListTile(
                      title: Text('Regra ${rule.id}'),
                      subtitle: Text(
                        rule.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => _show(rule),
                    ),
                  if (matches.length > _limit)
                    TextButton(
                      onPressed: () => setState(() => _limit += 40),
                      child: const Text('Mostrar mais'),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
