// Resumos originais, conferidos com as Comprehensive Rules da Wizards
// efetivas em 06/11/2026. Consulte a versão vigente em magic.wizards.com/en/rules.
enum MiaugicRuleTopic {
  fundamentos('Fundamentos'),
  combate('Combate'),
  habilidades('Habilidades'),
  commander('Commander');

  const MiaugicRuleTopic(this.label);
  final String label;
}

class MiaugicRule {
  const MiaugicRule(
    this.id,
    this.title,
    this.topic,
    this.aliases,
    this.summary,
  );

  final String id;
  final String title;
  final MiaugicRuleTopic topic;
  final String aliases;
  final String summary;
}

const miaugicRules = [
  MiaugicRule(
    '101',
    'Quando a carta contradiz a regra',
    MiaugicRuleTopic.fundamentos,
    'regra de ouro golden rules cannot pode não pode',
    'Se o texto da carta contradiz uma regra, a carta normalmente prevalece naquele caso. Se um efeito permite algo e outro proíbe a mesma coisa, a proibição prevalece.',
  ),
  MiaugicRule(
    '117',
    'Prioridade e respostas',
    MiaugicRuleTopic.fundamentos,
    'priority timing response responder passar',
    'A prioridade indica quem pode agir. Quando todos passam em sequência, o objeto no topo da pilha resolve. Se a pilha estiver vazia, o jogo avança para a próxima etapa ou fase.',
  ),
  MiaugicRule(
    '115',
    'Alvos',
    MiaugicRuleTopic.fundamentos,
    'alvo target targeting',
    'Escolha os alvos exigidos quando colocar a mágica ou habilidade na pilha. Se nenhum dos seus alvos continuar válido na resolução, ela não resolve. Veja também 608.2b.',
  ),
  MiaugicRule(
    '405',
    'Pilha',
    MiaugicRuleTopic.fundamentos,
    'stack resolução resolve ordem',
    'Em geral, as mágicas e habilidades entram no topo da pilha e resolvem de cima para baixo. Jogar um terreno e ativar uma habilidade de mana não usam a pilha.',
  ),
  MiaugicRule(
    '603',
    'Habilidades desencadeadas',
    MiaugicRuleTopic.habilidades,
    'gatilho trigger triggered ability quando sempre que no início',
    'A habilidade dispara automaticamente quando sua condição acontece. Normalmente vai para a pilha na próxima vez em que alguém receberia prioridade, não no instante do disparo.',
  ),
  MiaugicRule(
    '704',
    'Ações baseadas no estado',
    MiaugicRuleTopic.fundamentos,
    'state based actions sba morrer resistência zero dano letal regra lenda',
    'Antes de dar prioridade, o jogo verifica condições como resistência zero ou dano letal numa criatura. Essas ações não usam a pilha; não se pode responder a elas.',
  ),
  MiaugicRule(
    '302.6',
    'Enjoo de invocação',
    MiaugicRuleTopic.combate,
    'summoning sickness doença invocação virar desvirar atacar',
    'Uma criatura só pode atacar ou usar uma habilidade própria com símbolo de virar ou desvirar no custo se estiver sob seu controle desde o começo do seu turno mais recente, salvo se tiver ímpeto.',
  ),
  MiaugicRule(
    '509',
    'Declarar bloqueadores',
    MiaugicRuleTopic.combate,
    'declare blockers block bloqueio bloqueado',
    'Depois de declarar bloqueadores, retirar um bloqueador não faz sua atacante ficar desbloqueada. Por padrão, a atacante bloqueada sem bloqueadores restantes não causa dano de combate; atropelar pode mudar isso.',
  ),
  MiaugicRule(
    '510',
    'Dano de combate',
    MiaugicRuleTopic.combate,
    'combat damage assign atribuir distribuir bloqueadores',
    'O dano de combate é atribuído e então causado sem usar a pilha. Se houver iniciativa ou golpe duplo nas criaturas participantes, pode haver duas etapas de dano de combate.',
  ),
  MiaugicRule(
    '702.2',
    'Toque mortífero',
    MiaugicRuleTopic.habilidades,
    'toque mortifero deathtouch dano letal',
    'Dano positivo de uma fonte com toque mortífero pode destruir uma criatura na próxima verificação do estado. Ao atribuir dano de combate, 1 ponto com toque mortífero conta como letal.',
  ),
  MiaugicRule(
    '702.4',
    'Golpe duplo',
    MiaugicRuleTopic.habilidades,
    'double strike dano duplo',
    'Uma criatura com golpe duplo pode causar dano tanto na primeira etapa de dano quanto na segunda, se continuar no combate e ainda tiver a habilidade quando for atribuir o segundo dano.',
  ),
  MiaugicRule(
    '702.9',
    'Voar',
    MiaugicRuleTopic.habilidades,
    'flying voo alcance reach evasão',
    'Criaturas com voar só podem ser bloqueadas por criaturas com voar ou alcance. Uma criatura com voar pode bloquear uma atacante sem voar.',
  ),
  MiaugicRule(
    '702.10',
    'Ímpeto',
    MiaugicRuleTopic.habilidades,
    'haste summoning sickness atacar virar',
    'Ímpeto permite atacar e usar habilidades próprias com símbolo de virar ou desvirar no custo mesmo sem controlar a criatura desde o início do turno.',
  ),
  MiaugicRule(
    '702.11',
    'Resistência a magia',
    MiaugicRuleTopic.habilidades,
    'hexproof resistência a mágicas alvo target',
    'Uma permanente com resistência a magia não pode ser alvo de mágicas ou habilidades de oponentes. Isso não a protege de efeitos sem alvo, como destruir todas as criaturas.',
  ),
  MiaugicRule(
    '702.12',
    'Indestrutível',
    MiaugicRuleTopic.habilidades,
    'indestructible destruir destroy dano letal sacrificar exilar',
    'Indestrutível impede destruir a permanente, inclusive por dano letal. Não impede que ela seja sacrificada ou exilada, nem impede uma criatura de ir ao cemitério por resistência zero.',
  ),
  MiaugicRule(
    '702.15',
    'Vínculo com a vida',
    MiaugicRuleTopic.habilidades,
    'lifelink ganhar vida',
    'O controlador de uma fonte com vínculo com a vida ganha vida junto com o dano que ela causa, na mesma quantidade. Isso não é um gatilho separado.',
  ),
  MiaugicRule(
    '702.19',
    'Atropelar',
    MiaugicRuleTopic.combate,
    'trample atropelamento dano excedente bloqueio',
    'Quando ataca, pode atribuir o dano que sobrar ao jogador, planeswalker ou batalha que está atacando, depois de atribuir dano letal a todos os bloqueadores. Atropelar não muda como a criatura causa dano ao bloquear.',
  ),
  MiaugicRule(
    '702.21',
    'Salvaguarda',
    MiaugicRuleTopic.habilidades,
    'ward proteção alvo taxa custo',
    'Se um oponente fizer a permanente com salvaguarda virar alvo de sua mágica ou habilidade, o gatilho de salvaguarda a anula, a menos que aquele oponente pague o custo indicado.',
  ),
  MiaugicRule(
    '903',
    'Commander',
    MiaugicRuleTopic.commander,
    'edh comandante multiplayer multijogador vida deck',
    'No Commander padrão, o deck tem 100 cartas contando o comandante e cada jogador começa com 40 pontos de vida. A identidade de cor do comandante restringe as cartas do deck.',
  ),
  MiaugicRule(
    '903.4',
    'Identidade de cor',
    MiaugicRuleTopic.commander,
    'color identity commander mana deck',
    'Além da cor da carta, a identidade considera símbolos de mana no custo e no texto de regras, indicadores de cor e habilidades que definem cor. Texto explicativo em itálico não conta.',
  ),
  MiaugicRule(
    '903.8',
    'Taxa de comandante',
    MiaugicRuleTopic.commander,
    'commander tax custo zona comando',
    'Ao conjurar seu comandante da zona de comando, some 2 manas genéricos para cada vez anterior em que você conjurou aquela carta dessa zona na partida.',
  ),
  MiaugicRule(
    '903.9',
    'Para onde vai o comandante?',
    MiaugicRuleTopic.commander,
    'command zone comandante cemitério exílio mão grimório',
    'Ao ir para o cemitério ou exílio, o dono pode movê-lo para a zona de comando na próxima verificação do estado. Para mão ou grimório, pode escolher a zona de comando em vez desse destino.',
  ),
  MiaugicRule(
    '903.10a',
    'Dano de comandante',
    MiaugicRuleTopic.commander,
    'commander damage 21 dano combate',
    'Um jogador perde ao acumular 21 ou mais pontos de dano de combate do mesmo comandante ao longo da partida. Dano de comandantes diferentes não se soma para esse limite.',
  ),
];

String _plain(String input) {
  var value = input.toLowerCase();
  for (final entry in const {
    'a': r'[áàâãä]',
    'e': r'[éèêë]',
    'i': r'[íìîï]',
    'o': r'[óòôõö]',
    'u': r'[úùûü]',
    'c': r'[ç]',
  }.entries) {
    value = value.replaceAll(RegExp(entry.value), entry.key);
  }
  return value.replaceAll(RegExp(r'[\u0300-\u036f]'), '');
}

final _numbers = RegExp(r'^\d+(?:\.\d+[a-z]?)*$');
final _tokens = RegExp(r'\d+(?:\.\d+[a-z]?)*|[a-z0-9]+');

List<MiaugicRule> searchMiaugicRules(String query, {MiaugicRuleTopic? topic}) {
  final terms = _tokens.allMatches(_plain(query)).map((m) => m[0]!).toList();
  final results = <(int, MiaugicRule)>[];
  for (final rule in miaugicRules) {
    if (topic != null && rule.topic != topic) continue;
    final title = _plain(rule.title);
    final metadata = _plain('${rule.topic.label} ${rule.aliases}');
    var score = 0;
    var matching = terms.isNotEmpty || query.trim().isEmpty;
    for (final term in terms) {
      if (_numbers.hasMatch(term)) {
        if (rule.id == term) {
          score += 12;
        } else if (rule.id.startsWith('$term.') ||
            RegExp('^${RegExp.escape(rule.id)}[a-z]\$').hasMatch(term)) {
          score += 6;
        } else if (metadata.split(' ').contains(term)) {
          score += 2;
        } else {
          matching = false;
        }
      } else if (title.contains(term)) {
        score += 4;
      } else if (metadata.contains(term) || term == 'regra') {
        score += 2;
      } else {
        matching = false;
      }
    }
    if (matching) results.add((score, rule));
  }
  results.sort((a, b) {
    final score = b.$1.compareTo(a.$1);
    if (score != 0) return score;
    return miaugicRules.indexOf(a.$2).compareTo(miaugicRules.indexOf(b.$2));
  });
  return results.map((result) => result.$2).toList(growable: false);
}
