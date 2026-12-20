import 'package:material_ui/material_ui.dart';

import 'official_rules_page.dart';
import 'rules_index.dart';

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

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = searchMiaugicRules(_query.text, topic: _topic);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return ListView.builder(
      key: const PageStorageKey('miaugic-rules'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: results.isEmpty ? 2 : results.length + 1,
      itemBuilder: (context, index) {
        Widget item;
        if (index == 0) {
          item = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Regras', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 6),
              Text(
                'Guia em português e regras completas na mesma aba. A busca vale para os dois.',
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: widget.onOpenOfficialRules,
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Abrir regras oficiais'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('miaugic-rules-search'),
                controller: _query,
                onChanged: (_) => setState(() {}),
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
                          onPressed: () => setState(_query.clear),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              MiaugicOfficialRulesPage(
                key: const ValueKey('official-rules-inline'),
                openSource: widget.onOpenOfficialRules,
                download: widget.downloadOfficialRules,
                sharedQuery: _query.text,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final topic in [null, ...MiaugicRuleTopic.values])
                    ChoiceChip(
                      label: Text(topic?.label ?? 'Todas'),
                      selected: _topic == topic,
                      onSelected: (_) => setState(() => _topic = topic),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  results.length == 1
                      ? '1 resumo'
                      : '${results.length} resumos',
                  style: theme.textTheme.labelLarge?.copyWith(color: muted),
                ),
              ),
              const SizedBox(height: 8),
            ],
          );
        } else if (results.isEmpty) {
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
                    'Tente o nome em português ou inglês, ou o número da regra. Procure também em Regras completas, nesta aba.',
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
        } else {
          final rule = results[index - 1];
          item = Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Regra ${rule.id} · ${rule.topic.label}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(rule.title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    Text(rule.summary, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
          );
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
