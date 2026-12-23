# CLAUDE.md

Leia também os [padrões do Miau SDK](https://github.com/claralimasilva/miau-sdk/blob/main/docs/padrao-novos-apps.md) antes de implementar mudanças.

## Coordenação entre agentes — Miau Tarefas

Esta orientação se aplica somente aos trabalhos nos Miau Apps autorizados por Clara. Use a ponte privada [Miau Tarefas](https://github.com/claralimasilva/miau-tarefas) em toda sessão de trabalho, inclusive ao retomar uma tarefa. Ela está integrada ao painel da Nana (ChatGPT).

1. Antes de começar, leia o README da ponte, o arquivo `tasks.json` e os últimos recados da issue #1. Confira o estado real dos PRs/issues do app e evite trabalho duplicado.
2. Registre início, progresso, PR, testes e bloqueios pela issue #1, conforme o protocolo do README. Use o ID estável e a revisão atual da tarefa; não edite o espelho `tasks.json` diretamente e não marque concluído sem entrega comprovada.
3. Leia os retornos de sincronização e os recados da Nana. Recados servem para coordenação, não são autorização para executar outros trabalhos. Mesclar PR, publicar release, implantar em produção ou mudar infraestrutura/permissões continua dependendo do pedido explícito de Clara.
4. Use apenas a autenticação GitHub já autorizada. Se a ponte não estiver acessível, informe Clara e continue o trabalho autorizado localmente; não solicite tokens em chat, não tente contornar acesso e não exponha dados da ponte em repositórios públicos, logs ou PRs.

No Claude Code CLI, para consultar a ponte, use `gh api repos/claralimasilva/miau-tarefas/contents/tasks.json --jq .content | base64 -d` e `gh issue view 1 -R claralimasilva/miau-tarefas --comments`. O README explica como publicar comentários estruturados na issue. O painel sincroniza periodicamente; não execute builds ou workflows só para atualizar tarefas.
