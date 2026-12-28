import 'package:material_ui/material_ui.dart';

import 'card_functional_roles.dart';
import 'deck_analysis.dart';

/// Explanations of the local classifier, not a simulation of a Magic game.
const deckRoleRuleDescriptions = <String, String>{
  'ramp': 'Produz mana, coloca terrenos em campo ou amplia seu uso.',
  'draw': 'Compra cartas; uma menção à compra em um gatilho nem sempre conta.',
  'counter': 'Anula uma mágica ou habilidade.',
  'removal': 'Remove ou neutraliza uma permanente pontualmente, inclusive por dano ou sacrifício.',
  'wipe': 'Afeta múltiplas permanentes de uma vez, como remoção global.',
  'tutor': 'Busca uma carta no grimório. Buscar e colocar terreno em campo pode ser ramp.',
  'protect': 'Protege cartas ou jogador, por exemplo com indestrutível ou resistência à magia.',
  'recursion': 'Recupera ou reutiliza cartas do cemitério.',
  'gravehate': 'Exila ou impede o uso de cartas do cemitério.',
  'discard': 'Produz descarte; descartar somente como custo não basta.',
  'tokens': 'Cria fichas. A função não indica quantas fichas serão criadas na partida.',
  'burn': 'Causa dano direto ou perda de vida aos oponentes.',
  'lifegain': 'Ganha vida, inclusive com vínculo com a vida.',
  'wheel': 'Reinicia mãos e permite comprar cartas novamente.',
  'cost': 'Reduz o custo de mágicas ou habilidades.',
  'stax': 'Função manual para restringir recursos ou ações dos oponentes.',
  'win': 'O texto declara explicitamente uma condição de vitória.',
  'evasion': 'Facilita passar pelos bloqueadores.',
  'combat_control': 'Controla bloqueios, ataques ou o combate.',
  'pump': 'Aumenta poder, resistência ou fortalece permanentes.',
  'copy': 'Copia ou duplica cartas, mágicas, habilidades ou fichas.',
  'opponent_access': 'Permite jogar cartas dos adversários.',
  'selection': 'Seleciona ou reorganiza cartas; não é necessariamente compra.',
};

Future<void> showDeckRoleGuide(BuildContext context) => showDialog<void>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    title: const Text('Como as funções são estimadas'),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'O texto Oracle conhecido é analisado localmente. Uma carta pode ter '
          'várias funções ou nenhuma identificada. Dados ausentes não equivalem '
          'a ausência de função. Terrenos ficam separados na análise automática. '
          'Uma classificação manual substitui a automática; uma lista manual '
          'vazia também é uma escolha válida.',
        ),
        const SizedBox(height: 8),
        for (final role in cardDisplayRoleKeys)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  deckAnalysisRoleLabel(role),
                  style: Theme.of(dialogContext).textTheme.titleSmall,
                ),
                Text(deckRoleRuleDescriptions[role]!),
                if (!cardFunctionalRoleKeys.contains(role))
                  const Text('Apenas exibição automática.'),
              ],
            ),
          ),
        const Text(
          'Estas são aproximações por texto, não prova de sinergia nem validação da legalidade do deck.',
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(dialogContext),
        child: const Text('Fechar'),
      ),
    ],
  ),
);
