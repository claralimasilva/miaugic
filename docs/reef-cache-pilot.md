# ReefAPI: armazenamento local do piloto no servidor

Esta proposta é **inativa**: não aplica SQL a um projeto, não altera o handler e não faz chamadas ReefAPI. O SQL em `supabase/candidates` só deve ser aplicado mediante aprovação separada, depois de validar com um banco descartável. A configuração não guarda IDs ou chaves do piloto no repositório.

- O handler verifica a sessão real e o identificador na allowlist **antes** de usar o armazenamento. O cliente não chama estas RPCs: apenas o servidor, com uma chave Supabase elevada em segredo. As tabelas vivem em esquema privado, sem acesso direto inclusive para a role do adaptador. As RPCs usam `SECURITY DEFINER`, referências qualificadas, caminho vazio e permissão somente para a role de serviço.
- O servidor fornece a chave canônica da base selecionada (SHA-256 lowercase de modo/versão e nome exato normalizado). Normal e Foil chegam juntos, cada um com o preço em centavos e sua própria edição. Não há preços por vendedor, link, texto cru, consulta livre ou ID do usuário no armazenamento.
- `claim(key)`: `hit` até 24h; `claimed` tem um token e reserva uma das consultas diárias antes da chamada externa; `pending` cobre reserva ativa/erro recente; `capped` significa 6 reservas já debitadas no dia UTC. A data de observação vem do banco. Em estados diferentes de `hit`, qualquer valor retornado é anterior e deve ser marcado como desatualizado. Valores de 7 dias ou mais não são exibidos.
- O handler deve iniciar o upstream imediatamente após `claimed`, com timeout de 15s, sem retry. `finish(key,token,quote)` devolve `false` quando a reserva não existe/venceu e o handler não deve enviar o resultado recém-buscado. Use `null` para erro/sem preço (pausa por uma hora, sem liberar a vaga diária); não sobrescreve a cotação anterior. A reserva vence em 45s e a operação é protegida pelo token.
- O workflow usa apenas um PostgreSQL descartável e respostas HTTP fictícias. Não contém chave de serviço real, deploy ou tarefa de produção.

Referência: [funções de banco e permissões no Supabase](https://supabase.com/docs/guides/database/functions) e [uso de chaves somente no servidor](https://supabase.com/docs/guides/getting-started/api-keys).

### Limites da consulta

O cliente espera até 30s pela resposta de melhor edição (15s nos demais modos). A função tem até 5s para autenticar, até 3s por operação do cache, e até 15s para Reef. A reserva de 45s começa após a aquisição e continua protegida pelo token. O limite de inatividade HTTP da [Supabase hospedada](https://supabase.com/docs/guides/functions/limits) é 150s, não o orçamento do aplicativo.

Mesmo com a janela maior, HTTP 429/5xx, timeout, envelope inválido, título diferente ou falta de preço Normal/Foil ainda podem impedir uma cotação. Uma reserva em pausa antes do diagnóstico não distingue a sua causa. Não limpar a pausa nem repetir automaticamente para testar.
