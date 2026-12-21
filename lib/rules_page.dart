import 'package:material_ui/material_ui.dart';

import 'official_rules_page.dart';
import 'rules_index.dart';

const _resultPageSize = 12;

class MiaugicRulesPage extends StatefulWidget {
  const MiaugicRulesPage({
    super.key,
    required this.onOpenOfficialRules,
    this.downloadOfficialRules,
  });

  final VoidCallback onOpenOfficialRules;
  final Future<String> Function()? downloadOfficialRules;

  @override
  State<MiaugicRulesPage> createState() => _MiaugicRulesPageState();
}

class _MiaugicRulesPageState extends State<MiaugicRulesPage> {
  final _query = TextEditingController();
  MiaugicRuleTopic? _topic;
  var _limit = _resultPageSize;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _searchChanged() => setState(() => _limit = _resultPageSize);

  @override
  Widget build(BuildContext context) => MiaugicOfficialRulesPage(
    openSource: widget.onOpenOfficialRules,
    download: widget.downloadOfficialRules,
    sharedQuery: _query.text,
    combinedBuilder: _buildResults,
  );

  Widget _buildResults(
    Widget archive,
    List<IndexedOfficialRule> official,
    Widget Function(IndexedOfficialRule) buildOfficial,
    bool loadingArchive,
  ) {
    final summaries = searchMiaugicRules(_query.text, topic: _topic);
    final count = summaries.length + official.length;
    final findingOfficial = count == 0 && loadingArchive;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    Widget label(String text) =>
        Text(text, style: theme.textTheme.labelMedium?.copyWith(color: muted));

    final shown = count < _limit ? count : _limit;
    return ListView.builder(
      key: const PageStorageKey('miaugic-rules'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: 1 + (count == 0 ? 1 : shown + (count > shown ? 1 : 0)),
      itemBuilder: (context, index) {
        final Widget item;
        if (index == 0) {
          item = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Regras', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 6),
              const Text(
                'Busque nos resumos em português e nas regras oficiais baixadas.',
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('miaugic-rules-search'),
                controller: _query,
                onChanged: (_) => _searchChanged(),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: 'Buscar regra',
                  hintText: 'Atropelar, trample ou 702.19',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Limpar busca',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _query.clear();
                            _searchChanged();
                          },
                        ),
                ),
              ),
              archive,
              label('Temas dos resumos'),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final topic in [null, ...MiaugicRuleTopic.values])
                    ChoiceChip(
                      label: Text(topic?.label ?? 'Todas'),
                      selected: _topic == topic,
                      onSelected: (_) => setState(() {
                        _topic = topic;
                        _limit = _resultPageSize;
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  findingOfficial
                      ? 'Carregando regras oficiais…'
                      : count == 1
                      ? '1 resultado'
                      : '$count resultados',
                ),
              ),
              const SizedBox(height: 8),
            ],
          );
        } else if (findingOfficial) {
          item = const LinearProgressIndicator();
        } else if (count == 0) {
          item = Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nenhuma regra encontrada',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tente o nome em português ou inglês, ou o número da regra.',
                  ),
                  if (_topic != null)
                    TextButton(
                      onPressed: () => setState(() => _topic = null),
                      child: const Text('Buscar em todos os temas'),
                    ),
                ],
              ),
            ),
          );
        } else if (index > shown) {
          item = TextButton(
            onPressed: () => setState(() => _limit += _resultPageSize),
            child: const Text('Mostrar mais'),
          );
        } else if (index <= summaries.length) {
          final rule = summaries[index - 1];
          item = Card(
            key: ValueKey('summary-rule-${rule.id}'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label('Resumo'),
                  label('Regra ${rule.id} · ${rule.topic.label}'),
                  const SizedBox(height: 4),
                  Text(rule.title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(rule.summary, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          );
        } else {
          item = buildOfficial(official[index - summaries.length - 1]);
        }
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 690),
            child: SizedBox(width: double.infinity, child: item),
          ),
        );
      },
    );
  }
}
