# Melhorias locais do deck

- Abra **Melhorias do deck** em qualquer visualização. É necessário um
  comandante. O app apresenta termos observáveis no texto Oracle e funções
  genéricas do classificador local. Escolha a categoria e busque explicitamente.
  É uma heurística de texto/função/cores, não uma medição de sinergia.
- A API Scryfall usada pelo catálogo recebe somente filtros controlados:
  `commander:<identidade>`, `legal:edh`, `lang:en`, termos `fo:`
  e `order:edhrec`. Este último é ordenação global do catálogo; não há
  pedido à API EDHREC nem envio de lista de deck/identificadores de usuários.
  Fontes: https://edhrec.com/guides/guide-to-scryfall-syntax e
  https://scryfall.com/docs/faqs/i-m-having-trouble-accessing-the-scryfall-api-or-i-m-blocked-17.
- O cliente não confia só na consulta: confere legalidade Commander,
  disponibilidade em papel, identidade de cor e Oracle ID válidos, e
  correspondência literal ou função estimada. Exclui Oracle IDs de principal,
  comandante e reserva e deduplica as páginas. Uma carta antiga sem ID impede
  provar ausência; a tela explica isso e não sugere duplicatas. Se apenas
  faltarem dados de cor no comandante com Oracle ID válido, a consulta de
  dados pode ser feita manualmente e não grava os resultados no deck.
- Cada clique carrega uma página (até 250 linhas por resposta, teto de
  segurança de 500 páginas), por URL própria do host fixo; ignora next_page.
  Usa o intervalo de 150 ms e o Retry-After da busca já existente, cache
  temporário de até 12 páginas por 20 minutos, sem prefetch nem tentativas
  automáticas. Esse cache não limita as sugestões carregadas pelo usuário.
- O orçamento filtra localmente o preço USD não foil da edição retornada
  (valor decimal exato em centavos). Sem orçamento, preço ausente é mostrado
  como indisponível; com orçamento, preço ausente ou acima do limite fica
  de fora. Nenhuma conversão implícita para reais ou chamada MYP/LigaMagic.
- Ao chegar a 100 ou mais cópias ativas, as adições do editor e sugestões
  solicitam selecionar uma linha principal que não seja o comandante ou
  a própria carta. Ambas as imagens são exibidas antes de confirmar a troca
  de uma cópia. Uma única persistência CAS conserva os demais dados,
  reserva e comandante, com revisão +1 e contagem ativa inalterada.
  Não remove cartas automaticamente; um rascunho acima de 100 continua
  intacto até ajuste explícito. Isso não equivale a validar a legalidade
  completa do deck.
- A classificação permanece aproximada. Dados faltantes não significam
  que uma carta não tenha função. Não há Conta Miau, busca remota de deck
  ou preços pagos nesta etapa.
