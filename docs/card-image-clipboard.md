# Cópia de imagem da carta (Android)

Toque e segure sobre uma imagem já carregada; o toque curto continua abrindo a prévia. Apenas a imagem exibida entra na área de transferência: a miniatura copia os pixels da miniatura; a prévia maior copia os pixels da prévia. A camada Flutter de imagens não conserva necessariamente os bytes comprimidos originais; a exportação PNG é sem perda dos pixels decodificados disponíveis. Não há nova busca de catálogo, gravação no armazenamento compartilhado, cópia de link ou envio externo.

O canal privado `com.clara.miaugic/card_clipboard` aceita somente PNG limitado (8 MiB, 4096 px por lado e 8 megapixels). O aplicativo valida formato, CRC, dimensões e decodificação. O provider exclusivo `<applicationId>.cardclipboard` é não exportado, com concessão URI pelo serviço clipboard; abre somente leitura e apenas a imagem privada. O nome do arquivo é aleatório. A imagem anterior é descartada ao copiar outra com sucesso; imagens antigas são retiradas do cache na próxima inicialização ou cópia. O provider recusa leitura após uma hora, mesmo se Android ainda mostrar a área de transferência em versões antigas. Não há permissão de armazenamento adicional. Aplicativos que não aceitam conteúdo PNG no clipboard não conseguirão colar a imagem. Web e iOS não oferecem esse comando.

A integração cobre Busca, Favoritos, prévia ampliada, grade e detalhes do Decks,
sugestões e comparação de troca. Cada imagem usa a cópia da moldura decodificada
e não consulta o catálogo. No seletor de artes do Decks, o comando só está
disponível quando o quadro atual está estável (sem alvo pendente e sem animação).
O fallback não tem bytes para copiar. O teste de transição confere a identidade
do quadro copiável antes/depois do slide e sua ausência durante carregamento ou
animação.

Validação física pendente: em Android, copiar miniatura e prévia ampliada de duas cartas diferentes e colar em um app que aceite imagens; confirmar que são PNG distintos e correspondem à arte realmente visível; tentar após falha de carregamento, confirmar que o clipboard anterior não foi alterado. Validar rolagem, toque curto e zoom. O teste JVM verifica contrato de PNG/prazo e o teste Flutter usa canal falso; não representam prova cross-app.
