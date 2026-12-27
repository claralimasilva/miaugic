# Análise local do deck

O módulo `deck_analysis.dart` calcula estatísticas puras de um LocalDeck,
e `deck_analysis_panel.dart` oferece o painel e o diálogo. Integração: a página Decks abre `showDeckAnalysis(context, deck, openCard: callback)`
por meio do botão Análise do deck. O callback recebe a linha e seção exatas,
fecha os dois diálogos e valida a revisão do deck antes de abrir a ficha.
O resumo rápido de funções usa o mesmo diálogo de contribuintes.

- Principal, comandante e reserva são seções independentes. A linha marcada
  como comandante mantém toda a quantidade cadastrada: nenhum ajuste implícito
  de legalidade. O deck ativo contém principal e comandante, sem reserva.
- A curva usa o valor numérico de mana confirmado pelo catálogo, ponderado
  pela quantidade de cópias. A média exclui terrenos da face da frente e
  cópias com valor ou tipo indeterminado. Uma média parcial indica a amostra
  disponível e nunca inventa zero. Valores fracionários são mantidos.
- Cores das cartas são as cores confirmadas (não a identidade de cor nem
  mana produzida). Várias cores entram em uma categoria multicolorida; lista
  vazia explícita significa incolor; valor ausente significa indisponível.
  A curva usa segmentos dessas mesmas categorias. Tipos múltiplos são uma
  categoria combinada da face da frente, para somar cada cópia só uma vez.
- Funções reutilizam o classificador local. Uma cópia pode ter várias funções.
  Uma função estimada exibe as linhas exatas, quantidade e seção ao tocar;
  opcionalmente abre a ficha original pelo callback fornecido pelo host.
  Falta de texto/tipo não é classificação negativa. O painel não consulta
  fornecedores nem altera cartas.
- O snapshot opcional analysisMetadata de MesaCardArt guarda apenas cmc
  numérico finito, colors e color_identity quando os campos já existem na
  resposta Scryfall da busca explícita do editor ou coleção do importador.
  A análise usa os dados da carta original, nunca da arte alternativa.
  O JSON anterior continua legível; metadados ausentes ou inválidos ficam
  indisponíveis. Não há migração, atualizações em lote nem novas chamadas.

Casos antigos com valor de mana/cores ausentes continuam mostrando dados
parciais. Um botão futuro de atualização explícita deve conferir identidade
e preservar dados locais; não há atualização automática nesta etapa.
