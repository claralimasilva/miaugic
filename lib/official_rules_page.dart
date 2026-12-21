import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'rules_translation.dart';

const _cacheKey = 'miaugic.official-rules-text.v1';
const _maxFileBytes = 2000000;
const _rulePageSize = 6;

final _officialText = Uri.https(
  'media.wizards.com',
  '/2026/downloads/MagicCompRules 20261106.txt',
);

final _ruleStart = RegExp(r'^(\d{3}\.\d+[a-z]?)\.?\s+(\S.*)$');
final _sectionStart = RegExp(r'^([1-9]\d{2})\.\s+(\S.*)$');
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
    final match = _ruleStart.firstMatch(line) ?? _sectionStart.firstMatch(line);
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
  'proliferar': 'proliferate',
  'proliferacao': 'proliferate',
  'prolifere': 'proliferate',
  'impeto': 'haste',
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

typedef RulesTranslationModels = ({
  Future<bool> Function() ready,
  Future<void> Function() download,
});

typedef CombinedRulesBuilder = Widget Function(
  Widget archive,
  List<IndexedOfficialRule> matches,
  Widget Function(IndexedOfficialRule) buildResult,
  bool loadingArchive,
);

class MiaugicOfficialRulesPage extends StatefulWidget {
  const MiaugicOfficialRulesPage({
    super.key,
    required this.openSource,
    this.download,
    this.sharedQuery,
    this.combinedBuilder,
    this.translate,
  });

  final VoidCallback openSource;
  final Future<String> Function()? download;
  final String? sharedQuery;
  final CombinedRulesBuilder? combinedBuilder;
  final Future<String> Function(String)? translate;

  @override
  State<MiaugicOfficialRulesPage> createState() =>
      _MiaugicOfficialRulesPageState();
}

class _MiaugicOfficialRulesPageState extends State<MiaugicOfficialRulesPage> {
  final _search = TextEditingController();
  List<IndexedOfficialRule> _rules = const [];
  String? _edition, _notice;
  bool _busy = true;
  int _limit = _rulePageSize;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void didUpdateWidget(covariant MiaugicOfficialRulesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sharedQuery != widget.sharedQuery) _limit = _rulePageSize;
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
      _limit = _rulePageSize;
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

  @override
  Widget build(BuildContext context) {
    final embedded = widget.sharedQuery != null;
    final query = widget.sharedQuery ?? _search.text;
    final matches = searchOfficialRules(_rules, query);
    final visible = matches.take(_limit).toList(growable: false);
    final byId = {for (final rule in _rules) rule.id: rule};
    final translate =
        widget.translate ??
        (MiaugicRulesTranslation.available
            ? MiaugicRulesTranslation.translate
            : null);
    final showingResults = query.trim().isNotEmpty && _rules.isNotEmpty;
    final fileControls = <Widget>[
      const Text(
        'Baixe ou importe o arquivo para consultar as regras offline.',
      ),
      if (kIsWeb && _rules.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'No navegador, baixe o TXT na Wizards e use Importar TXT.',
          ),
        ),
      if (_edition != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(_edition!)),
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
                _rules.isEmpty ? 'Baixar texto oficial' : 'Baixar novamente',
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
        const LinearProgressIndicator(semanticsLabel: 'Carregando regras'),
      if (_notice != null) Text(_notice!),
    ];
    Widget resultCard(IndexedOfficialRule rule) => Card(
      key: ValueKey('official-rule-${rule.id}-${rule.text}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Regra oficial',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            OfficialRuleTrail(
              original: rule,
              index: byId,
              translate: translate,
              models: widget.translate == null && translate != null
                  ? (
                      ready: MiaugicRulesTranslation.modelsReady,
                      download: MiaugicRulesTranslation.prepareModels,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
    final archive = ExpansionTile(
      key: const PageStorageKey('official-rules-archive'),
      title: const Text('Arquivo de regras'),
      subtitle: Text(
        _busy
            ? 'Carregando arquivo…'
            : _rules.isEmpty
            ? 'Baixe ou importe para consultar offline'
            : 'Disponível offline',
      ),
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: fileControls,
    );
    final combinedBuilder = widget.combinedBuilder;
    if (combinedBuilder != null) {
      return combinedBuilder(archive, matches, resultCard, _busy);
    }
    final children = <Widget>[
      if (showingResults)
        ExpansionTile(
          title: const Text('Arquivo de regras'),
          children: fileControls,
        )
      else
        ...fileControls,
      if (_rules.isNotEmpty) ...[
        const SizedBox(height: 14),
        if (!embedded)
          TextField(
            controller: _search,
            key: const ValueKey('search-complete-rules'),
            onChanged: (_) => setState(() => _limit = _rulePageSize),
            decoration: const InputDecoration(
              labelText: 'Buscar nas regras completas',
              hintText: 'Ex.: 903.10a ou commander damage',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        if (query.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              matches.isEmpty
                  ? 'Nenhuma regra encontrada.'
                  : '${matches.length} resultados',
            ),
          ),
        for (final rule in visible) resultCard(rule),
        if (matches.length > _limit)
          TextButton(
            onPressed: () => setState(() => _limit += _rulePageSize),
            child: const Text('Mostrar mais'),
          ),
      ],
    ];
    if (embedded) {
      if (showingResults) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
      }
      return ExpansionTile(
        title: const Text('Regras completas'),
        subtitle: Text(
          _rules.isEmpty
              ? 'Baixe para consultar offline'
              : 'Disponível offline',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: children,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Regras completas')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: children,
            ),
          ),
        ),
      ),
    );
  }
}

final _ruleReference = RegExp(
  r'\b(?:see|refer to|ver|veja|consulte)\s+(?:also\s+)?(?:rules?|sections?|regra|se[cç][aã]o)\s+(\d{3}(?:\.\d+[a-z]?)?)(?=[\s.,;:)\u201d]|$)',
  caseSensitive: false,
);

List<String> officialRuleReferences(String text) => _ruleReference
    .allMatches(text)
    .map((match) => match.group(1)!.toLowerCase())
    .toSet()
    .toList();

class OfficialRuleTrail extends StatefulWidget {
  const OfficialRuleTrail({
    super.key,
    required this.original,
    required this.index,
    this.translate,
    this.models,
  });

  final IndexedOfficialRule original;
  final Map<String, IndexedOfficialRule> index;
  final Future<String> Function(String)? translate;
  final RulesTranslationModels? models;

  @override
  State<OfficialRuleTrail> createState() => _OfficialRuleTrailState();
}

class _OfficialRuleTrailState extends State<OfficialRuleTrail> {
  late final _trail = [widget.original];

  @override
  Widget build(BuildContext context) {
    final firstVisible = _trail.length > 3 ? _trail.length - 3 : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_trail.length > 1)
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => setState(() => _trail.removeLast()),
                child: const Text('Fechar este trecho'),
              ),
              TextButton(
                onPressed: () =>
                    setState(() => _trail.removeRange(1, _trail.length)),
                child: const Text('Fechar todas as referências'),
              ),
            ],
          ),
        if (firstVisible > 0)
          Text('$firstVisible trecho(s) anterior(es) recolhido(s)'),
        for (
          var position = firstVisible;
          position < _trail.length;
          position++
        ) ...[
          if (position > firstVisible) const Divider(),
          _RuleText(
            key: ValueKey(_trail[position].id),
            rule: _trail[position],
            translate: widget.translate,
            models: widget.models,
          ),
          Wrap(
            spacing: 6,
            children: [
              for (final id in {
                ...officialRuleReferences(_trail[position].text),
                if (_trail[position].id.length == 3)
                  ...widget.index.keys
                      .where(
                        (k) =>
                            k.startsWith('${_trail[position].id}.') &&
                            RegExp(r'^\d{3}\.\d+$').hasMatch(k),
                      )
                      .take(18),
              })
                if (widget.index.containsKey(id)) _reference(position, id),
            ],
          ),
        ],
      ],
    );
  }

  Widget _reference(int position, String id) {
    final ancestor = _trail.take(position + 1).any((item) => item.id == id);
    final open = position + 1 < _trail.length && _trail[position + 1].id == id;
    return TextButton.icon(
      onPressed: ancestor
          ? null
          : () => setState(() {
              _trail.removeRange(position + 1, _trail.length);
              if (!open) _trail.add(widget.index[id]!);
            }),
      icon: Icon(open ? Icons.expand_less : Icons.expand_more),
      label: Text(
        ancestor
            ? 'Regra $id já aberta'
            : open
            ? 'Recolher regra $id'
            : 'Ver regra $id',
      ),
    );
  }
}

class _RuleText extends StatefulWidget {
  const _RuleText({
    super.key,
    required this.rule,
    required this.translate,
    this.models,
  });

  final IndexedOfficialRule rule;
  final Future<String> Function(String)? translate;
  final RulesTranslationModels? models;

  @override
  State<_RuleText> createState() => _RuleTextState();
}

enum _TranslationStage { checking, downloading, translating }

class _RuleTextState extends State<_RuleText> {
  String? _translation;
  bool _showOriginal = true, _needsDownload = false;
  _TranslationStage? _stage, _failure;

  Future<void> _showTranslation({bool download = false}) async {
    final translate = widget.translate;
    if (translate == null || _stage != null) return;
    if (_translation != null) {
      setState(() => _showOriginal = false);
      return;
    }
    setState(() {
      _stage = _TranslationStage.checking;
      _failure = null;
    });
    try {
      final models = widget.models;
      if (models != null) {
        if (download) {
          setState(() => _stage = _TranslationStage.downloading);
          await models.download();
        } else {
          try {
            final ready = await models.ready();
            if (!mounted) return;
            if (!ready) {
              setState(() => _needsDownload = true);
              return;
            }
          } catch (_) {
            if (mounted) {
              setState(() {
                _needsDownload = true;
                _failure = _TranslationStage.checking;
              });
            }
            return;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _stage = _TranslationStage.translating;
        _needsDownload = false;
      });
      final text = await translate(widget.rule.text);
      if (!mounted) return;
      if (text.trim().isEmpty) throw StateError('empty translation');
      setState(() {
        _translation = text;
        _showOriginal = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failure = _stage);
    } finally {
      if (mounted) setState(() => _stage = null);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              'Regra ${widget.rule.id}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          TextButton(
            onPressed:
                _stage != null || (_showOriginal && widget.translate == null)
                ? null
                : _showOriginal
                ? _showTranslation
                : () => setState(() => _showOriginal = true),
            child: Semantics(
              label: widget.translate == null
                  ? 'Inglês, texto original'
                  : _showOriginal
                  ? 'Inglês, tocar para ler em português'
                  : 'Português, tocar para ler em inglês',
              excludeSemantics: true,
              child: Text(_showOriginal ? 'EN' : 'PT'),
            ),
          ),
        ],
      ),
      Text(_showOriginal ? widget.rule.text : _translation!),
      if (_stage case final stage?)
        Text(switch (stage) {
          _TranslationStage.checking => 'Verificando os idiomas…',
          _TranslationStage.downloading => 'Baixando português…',
          _TranslationStage.translating => 'Traduzindo no celular…',
        }),
      if (_showOriginal && _needsDownload && _stage == null) ...[
        if (_failure == null)
          const Text(
            'Na primeira vez, o Miaugic baixa os arquivos de idioma pelo Wi-Fi. '
            'Não é preciso instalar outro app.',
          ),
        TextButton(
          onPressed: () => _showTranslation(download: true),
          child: Text(switch (_failure) {
            _TranslationStage.checking => 'Preparar português por Wi-Fi',
            _TranslationStage.downloading => 'Tentar baixar novamente',
            _ => 'Baixar português',
          }),
        ),
      ],
      if (!_showOriginal) ...[
        const Text('Traduzido pelo Google · não oficial'),
        Image.asset(
          'assets/branding/google-translate-text-attribution.png',
          height: 18,
          semanticLabel: 'Powered by Google Translate',
        ),
      ],
      if (_failure case final failure?) ...[
        Text(switch (failure) {
          _TranslationStage.checking =>
            'A verificação automática falhou. Você ainda pode preparar o português por Wi-Fi.',
          _TranslationStage.downloading => 'O download dos arquivos de idioma falhou. O original segue disponível.',
          _TranslationStage.translating =>
            'Os arquivos de idioma estão disponíveis, mas a tradução falhou.',
        }),
        if (!_needsDownload && _stage == null)
          TextButton(
            onPressed: _showTranslation,
            child: const Text('Tentar traduzir novamente'),
          ),
      ],
    ],
  );
}
