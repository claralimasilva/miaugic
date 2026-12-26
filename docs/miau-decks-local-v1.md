# Decks locais do Miaugic — esquema candidato v1

Primeira etapa em separado do Mesão, preços e favoritos. O aplicativo usa o
catálogo Scryfall que já existe, somente mediante busca solicitada. Nome,
quantidades, categorias e comandante são locais; não há envio para Conta Miau,
validação de legalidade, importação, exclusão de deck ou sugestão de cartas.

Chave local `miaugic.decks.local.v1`, documento `{schema: 1, decks: [...]}`.
Cada deck tem UUID v4 estável, nome, revisão local crescente, referência do
comandante por UUID da linha e linhas com UUID v4 estável e identidade de catálogo separada (`oracle:<uuid>`, senão
`printing:<caminho completo validado>` preservando a rota de impressão do catálogo, incluindo o idioma se presente; o caminho é identidade conservadora local e não pretende ser ID universal de edição),
uma chave de impressão separada e snapshot validado de MesaCardArt e quantidade inteira positiva. A escolha de
outra impressão da mesma identidade não substitui a arte já salva. A revisão
local é diagnóstico, não revisão remota nem relógio global. Não se deduz
permissão de comandante pelo tipo: legalidade e múltiplos comandantes são etapas
posteriores. A remoção da última cópia limpa a referência do comandante.

O armazenamento rejeita o documento inteiro quando inválido, versão futura ou
identidades duplicadas; não o regrava vazio. Após gravação, a tela exige leitura persistida idêntica (reload do cache); falha ou estado concorrente bloqueia novas edições até recarregar. A comparação local não é uma transação nem substitui CAS de servidor. O método de save deste MVP recebe
apenas estado local editado por uma única tela, nunca uma biblioteca remota.

## Compatibilidade futura com Miau Decks no Obsidian

O README 0.3.19 descreve data.json no cofre, decks, comentários, cartas de
Commander/Sideboard, artes e preços. Esta etapa não lê nem altera esse arquivo.
Antes de sincronizar, implementar mapeamento explícito dos modelos, preservar
UUID atribuído na primeira migração e dados ainda sem representação (por exemplo
sideboard, comentários, propriedade e edição preferida). Nunca fundir decks
por nome. Não usar o snapshot local como substituição integral remota.

Contrato a validar em fixture antes de usar Conta Miau: proprietário obtido de
sessão verificada; identidades UUID independentes de deck e de linha nos dois
clientes; operação UUID idempotente por conta e versão de base/compare-and-set
remota; atualização por operações, sem sobrescrever alterações concorrentes;
conservar conflitos e apresentar resolução ao usuário; lápides/tombstones
permanecem até política confirmada de retenção e restauração; revisão remota
monotônica e trilha de idempotência devem sobreviver a restaurações. Exclusão
não está implementada neste MVP. Nenhum dado real, API ou migração é alterado.
