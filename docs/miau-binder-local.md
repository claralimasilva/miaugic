# Minha coleção (fichário físico, local)

A coleção conta cartas físicas que ainda não estão em decks. O botão Minha
coleção na tela Meus decks abre o fichário. A busca reaproveita o catálogo
já existente; nenhuma nova API é necessária.

- Uma linha por identidade Oracle confirmada e caminho de impressão,
  preservando edição e arte. O total disponível soma impressões somente
  quando o Oracle ID coincide. Cartas antigas sem ID não recebem uma
  correspondência pelo nome.
- A quantidade existente no deck (Tenho) continua independente. Aumentar a
  quantidade possuída em deck principal ou reserva pergunta se retirou
  cartas do fichário: a pessoa escolhe quantas e de quais impressões.
  Cancelar aborta e Não confirma somente a quantidade possuída no deck.
  Ao mover uma carta em avaliação que já tem uma cópia marcada como Tenho,
  a mesma confirmação é exigida se houver cópias livres. Uma retirada
  confirmada nessa movimentação não oferece o desfazer apenas do deck;
  recusar a retirada mantém o desfazer normal. Reduzir Tenho ou remover
  um deck não cria automaticamente cópias físicas no fichário.
- O documento local na chave existente miaugic.decks.local.v1 usa schema 8
  quando existem entradas no fichário. Decks legados 1–7 permanecem
  legíveis e não são convertidos em inventário. Uma única gravação contém
  o deck e o fichário; validação, comparação e readback abrangem o documento
  integral e os escritores do mesmo isolate são serializados. Não é uma
  garantia de transação multi-processo nem de flush físico de SharedPreferences.
  Em confirmação incerta, a interface exige recarregar os dados.
- O backup JSON de decks existente mantém seu contrato de versão 1 e não
  inclui o fichário. Restaurar esse backup não substitui a coleção física.
  Nenhuma integração nova com Conta Miau ou exportação de coleção nesta fase.
  Não desinstale nem limpe os dados do app para manter a coleção local.

Também foi restringida a recomendação automática de terrenos cuja única
habilidade de busca exige tipos básicos impossíveis para a identidade de cor
do comandante. O filtro não altera legalidade, não impede inclusão manual,
nem rejeita busca genérica, utilidade adicional ou metadados desconhecidos.
