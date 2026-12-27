# Funções estimadas v2: proposta local e fronteira do contrato

O classificador local v2 é integrado ao editor, análise e sugestões apenas para exibição e contagens derivadas em memória. Não muda banco, storage, exportação, Conta Miau, servidor ou o contrato portátil.

| ID (derivado para exibição) | Rótulo PT-BR | Evidência sintética |
| --- | --- | --- |
| evasion | Evasão | Flying, shadow, menace ou bloqueio explicitamente impedido. Trample isolado não indica evasão. |
| combat_control | Controle de combate | Tap direcionado a criaturas, goad, restrição de atacar/bloquear ou atraso de desvirar associado a alvo. Um custo de tap não é controle. |
| pump | Fortalecimento | Bônus positivos de poder/resistência, contadores +1/+1, exalted, prowess ou megamorph como habilidade explícita. |
| copy | Cópia e duplicação | Copiar mágica/habilidade/permanente ou gatilho que ocorre uma vez adicional. Um evento de copiar não implica que a carta fornece cópia. |
| opponent_access | Acesso a cartas adversárias | Permissão explícita de conjurar/jogar carta de zona adversária ou carta exilada de proprietário adversário. Não confundir com compra ou exílio sem permissão. |
| selection | Seleção de cartas | Scry, surveil, ou olhar/revelar topo e escolher/reordenar cartas; visibilidade passiva não é seleção nem compra. |

O ID existente `win` passa a ser estimado *apenas na API derivada v2* quando o efeito diz literalmente `you win the game`. Não estimar combo, condição de vitória de outra pessoa, menção ao evento, ou stax. `stax` continua exclusivamente manual. Regeneração, dano variável, sacrifício e hate de cemitério continuam nas categorias legadas ampliadas no lote anterior.

Os padrões são deliberadamente conservadores, em inglês Oracle, não um simulador de Magic. Podem omitir cartas cujo texto não seja explícito; não inferem a intenção estratégica completa de um deck. Os exemplos são sintéticos, não transcrições ou afirmações da Oracle atual de cartas reais. As notas oficiais da Wizards para [Modern Horizons 2](https://magic.wizards.com/en/news/feature/modern-horizons-2-release-notes-2021-06-04), [Strixhaven e Commander 2021](https://magic.wizards.com/en/news/feature/strixhaven-school-mages-and-commander-2021-edition-release-notes-2021-04-16), [Theros Beyond Death](https://magic.wizards.com/en/news/feature/theros-beyond-death-release-notes-2020-01-10) e [Time Spiral Remastered](https://magic.wizards.com/en/news/feature/time-spiral-remastered-release-notes-2021-03-23) sustentam as distinções mecânicas de acesso a carta adversária, gatilho adicional, condição explícita de vitória e regeneração/evasão. Não copiamos texto Oracle de cartas. Uma consulta de catálogo bloqueada/ausente não pode virar classificação.

## Separação de APIs

- `cardFunctionalRoleKeys`, `sanitizeCardRoles`, `assignedCardRoles` e `autoCardRoles` mantêm o comportamento/validação v1 do candidato anterior. A lista de 17 IDs legados não muda.
- `cardDisplayRoleKeys` inclui os seis IDs extras, para interface/contagens. `autoCardRolesV2` deriva roles em memória; não persistir ou exportar essa lista em `functions`.
- `assignedCardDisplayRoles` usa automático se manual for null; override vazio [] permanece vazio, override manual válido da lista v1 vence por completo. Um manual inválido/desconhecido/duplicado é recusado sem descartar os dados. A UI deve capturar o erro e preservar o objeto original.
- `DeckCard.functionalRoles` deriva com `autoCardRolesV2`, e o resumo, a análise, a ficha e as sugestões usam os rótulos/contagens de `cardDisplayRoleKeys` (com fallback defensivo). O rótulo de `win` é Vitória / finalização. Não usar o conjunto de display para seleção manual nem para serializar. Terrenos conhecidos continuam em categoria de terreno, e ausência de Oracle/tipo continua indisponível. Não há suporte manual persistido no modelo móvel do candidato atual.
- As seis categorias novas e a vitória literal também têm buscas manuais de catálogo por termos Oracle fechados e filtro local pela função estimada. Não há filtro de stax automático nem alegação de cobertura completa ou sinergia específica.

## Compatibilidade futura, não implementada

SDK [PR 14, contrato Decks v1](https://github.com/claralimasilva/miau-sdk/blob/5eb60b2a37106b3f2d58e2e4360891c0c8dcb3be/docs/deck-sync-v1.md) (proposta aberta) limita `functions` às 17 chaves e recusa esquema ou campos futuros no envelope inteiro. Miau Decks [PR 5](https://github.com/claralimasilva/miau-decks/pull/5), HEAD 19149110aa044bf699a86dddc9dd0563cf035232: o validador de sync rejeita IDs fora de v1; sanitização local em edição/reimportação antiga pode filtrar IDs que desconhece. Portanto não ativar sync, não embutir novos IDs em listas manuais v1, nem usar sanitizadores de UI para ler dados persistidos/remotos.

Se houver edição manual das novas funções em versão posterior, requer contrato portátil/RPC schema 2 e negociação de versão simultânea SDK, servidor, plugin, extensão e Miaugic. Preservar UUID, revisão, base, outbox e envelope original (inclusive null versus [] e IDs novos); clientes v1 recusam v2 inteiro antes de editar, aplicar ou reconciliar, sem downgrade/truncamento silencioso. Migração consensual e atômica com backup, validação cruzada e casos de replay/revogação/CAS, conflitos e round-trip sem perdas. Não enviar Oracle, cache, dados pessoais extras, imagem ou chaves de API. Só habilitar sincronização após revisão de contrato e testes descartáveis dos consumidores, serviço e compatibilidade.

Testes do candidato: conjunto v1 inalterado, ordem de display, override manual estrito, seis funções com contraexemplos e vitória literal somente derivada, contribuintes exatos no diálogo, busca explícita por função e round-trip sem gravação de novos IDs. A compilação/CI não é afirmada por esta documentação.
