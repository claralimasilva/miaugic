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

## Funções locais estimadas

A busca explícita para adicionar uma carta pode aproveitar o texto Oracle em
inglês e todas as faces já presentes na mesma resposta do Scryfall. Nenhuma
consulta adicional é feita ao abrir ou renderizar um deck. O snapshot opcional
`oracleMetadata` fica no objeto da carta (limite de 4096 unidades UTF-16 por
texto, 8192 no conjunto e até oito faces). Um texto ausente, inválido ou uma face
incompleta não gera classificação parcial; sem tipo validado, a função é
indeterminada. O limite anterior do documento inteiro continua valendo.

O esquema permanece 1: cartas antigas são legíveis e ficam como “sem dados”.
Se o usuário adicionar outra cópia via busca explícita e a identidade e tipo
conferirem, a linha pode receber o snapshot que faltava, preservando a arte
escolhida e a quantidade solicitada. Não é uma atualização automática. O
classificador aproxima funções pelo texto; uma carta pode ter várias.
As contagens incluem cópias e comandante, e discriminam as cartas sem dados.
Categorias por tipo e comandante continuam separados. Ainda não há edição
manual de funções nem validação de legalidade.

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

## Arte alternativa e fontes de preço

A aba Decks mantém a impressão original, a identidade Oracle, quantidade, comandante, reserva e classificação. A arte escolhida é uma apresentação local independente (`alternateArt`), persistida somente após confirmação no popup. A versão 3 do documento protege a escolha de clientes antigos; documentos 1/2 continuam legíveis. Restaurar a arte original remove o campo, sem mudar a impressão. O catálogo atual ainda agrega cópias da mesma identidade Oracle e não representa uma impressão diferente por cópia.

Outras artes consultam explicitamente o mesmo endpoint Scryfall de busca, usando `unique=prints`, o cache e limites existentes (até oito resultados da primeira resposta, PT/EN); só aceita candidatos com Oracle ID igual ao da carta. Não pesquisa obras sem identidade confirmada ou toda a biblioteca. A visualização por setas não modifica os dados até confirmação. Sem paginação de todas as artes nesta etapa.

Os detalhes mostram dois controles compactos sob as informações da carta. MYP abre o popup oficial já existente e LigaMagic reutiliza a consulta autorizada de menor edição, ou o link quando indisponível. Não muda o preço de referência ao escolher uma arte; o cadastro da impressão original permanece. A aba Decks não armazena nem inventa preços inline; os valores e limitações permanecem nos respectivos popups, sem consulta automática na lista ou ao abrir detalhes. A autorização e o serviço Liga existentes continuam responsáveis por acesso e cache. Sem sincronização Conta Miau, novos fornecedores ou credenciais.


## Coleção e comentário por ficha (schema local 4)

A quantidade possuída (`owned`) e o comentário (`note`) seguem os nomes e
limites do contrato portátil candidato Miau SDK #14, mas são **somente locais**.
A ausência nos documentos 1/2/3 permanece indeterminada (`null` no modelo,
campo omitido no JSON). Zero possuído e comentário vazio são escolhas
explícitas. Não se deduz propriedade a partir da quantidade no deck.
O schema 4 é usado quando qualquer ficha possui algum dos dois campos; a
leitura exige o schema correspondente e rejeita dados inválidos sem truncar.
A versão anterior rejeita schema 4: seu carregamento sinaliza erro e bloqueia
edições, e a comparação de gravação recusa documentos que não pode decodificar.
Não deve converter à força nem regravar vazio. Remover a última ficha com
metadados pode produzir um documento de schema anterior sem perda de ficha
remanescente; desfazer restaura o snapshot integral e uma nova revisão.

`owned` é inteiro entre zero e a quantidade da ficha. Diminuir quantidade
limita propriedade explícita ao número restante; aumentar não marca novas
cópias como possuídas. `note` aceita texto simples (incluindo quebra de linha,
emoji e tabulação), até 4000 unidades UTF-16, normaliza CR/CRLF na edição e
rejeita caracteres de controle e UTF-16 malformado. Nenhum comentário é HTML
executável, enviado a APIs ou usado para sugestões. A edição usa UUID da ficha
e distingue principal/comandante/reserva; não muda impressão, arte alternativa,
identidade ou quantidade. Uma edição idêntica não avança a revisão.

A persistência JSON local inclui os campos e mantém o mesmo mecanismo de
comparação/readback, não CAS remoto. Importar TXT cria outro deck; listas TXT
não representam coleção nem comentários, e não substituem fichas existentes.
Este modelo não lê o data.json do Obsidian, não ativa Conta Miau, não cria
sincronização, não altera o contrato de transporte e não afirma paridade
portátil entre clientes.
