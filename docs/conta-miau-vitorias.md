# Conta Miau para o histórico do Miaugic (candidata)

Este PR adiciona o adaptador Android e os controles do troféu, sem ativá-los em produção. O login e o backup ficam desativados sem os quatro parâmetros públicos do build; o token de renovação fica apenas no armazenamento seguro do Android. A conta é restaurada ao abrir o painel do troféu. Nenhuma vitória é enviada nessa restauração. A Conta Miau exige autenticação com sessão e consentimento próprios do app; `MiauAccountHooks` no Miau SDK não é um cliente OAuth/Supabase. O arquivo SQL é candidato, fora do caminho de migrações automáticas.

## Configuração do build de homologação

Usar somente `MIAUGIC_SUPABASE_URL`, `MIAUGIC_SUPABASE_PUBLISHABLE_KEY`, `MIAUGIC_OAUTH_CLIENT_ID` e `MIAUGIC_OAUTH_REDIRECT_URI` públicos. O cliente oficial do pacote `com.clara.miaugic.privatebeta` usa `https://miau-conta.vercel.app/callback/miaugic` por App Links com a assinatura permanente. O portal precisa incluir o cliente na tela de consentimento e manter o caminho e o certificado em `/.well-known/assetlinks.json`. Não aceitar redirecionamento para esquema customizado, pacote/certificado de outro app ou código duplicado por uma página intermediária.

## Próximas etapas

1. O cliente público **miaugic** é separado no projeto compartilhado Conta Miau. O APK oficial e o beta privado compartilham pacote e a mesma assinatura permanente. O fluxo oficial usa navegador, HTTPS, PKCE e token de renovação no armazenamento seguro, com renovação ao abrir a Conta Miau. Não embutir segredo de cliente nem chave de serviço. Registrar cliente e rota **somente** para `miaugic_victory_backups` na guarda OAuth, com consentimento prévio, preservando os demais apps.
2. Expor no troféu **Fazer backup na nuvem** e **Restaurar backup** após login opcional. Nada sai do aparelho só por entrar na Conta Miau. Manter exportação/importação local. Enviar exclusivamente o envelope `miaugic.match-results` de `mesa_results_backup.dart` verificando tamanho e limite do arquivo; não enviar Mesão ativo, vida ou histórico de jogadas. Preservar quem venceu, quando e comandantes/parceiro já gravados.
3. Para não substituir o backup remoto silenciosamente, obter a revisão e confirmar a substituição, usando atualização condicional pela revisão lida (zero linhas = mudou; recarregar e confirmar de novo). Restauração usa o decodificador e merge local de #4, recusa dados inválidos e excesso de partidas, nunca esvazia o histórico local. A saída da conta cancela a operação e não apaga vitórias; não aplicar resposta iniciada para sessão diferente. Permitir apagar o backup da nuvem separadamente.
4. Antes do deploy, validar a visibilidade da tabela e a ordem da allowlist no PostgREST com o estado real da Conta Miau em homologação. O SQL candidato, isolado, não registra cliente nem libera rota. A política exige usuário proprietário **e** cliente autorizado do Miaugic. Sessões genéricas sem cliente não serão aceitas.

## Matriz de validação antes de ligar

- Sem login não há envio; sem rede Mesão e troféu continuam funcionando.
- Contas A e B no mesmo app não acessam a linha uma da outra; outro app e sessão genérica são recusados inclusive com o mesmo usuário.
- Backup de A, login no aparelho B, restauração preserva vencedor, data/hora, comandante/parceiro e registros locais; importar duas vezes não duplica; falha ou arquivo malformado não apaga o histórico.
- Duas revisões concorrentes: uma não substitui a outra em silêncio. Testar sair/trocar conta durante upload e restore.
- Confirmar remoção isolada da nuvem sem apagar vitórias locais e fluxo offline intacto.
