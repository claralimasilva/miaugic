# Releases Android do Miaugic

A branch principal é `main`. Abra PRs a partir de branches como `batch/02-colecao` ou `hotfix/ajuste-busca`. O PR valida formatação, análise e testes com Flutter 3.50.3, usando apenas leitura do repositório. A publicação olha exclusivamente para um push bem-sucedido em `main` no repositório oficial, nunca para o código de um PR não mesclado.

## Primeiro, teste em privado

Distribua o APK de teste fora de Releases. Deixe `MIAUGIC_RELEASE_ENABLED` inexistente ou diferente de `true` até decidir que o Miaugic está pronto para publicação. Um APK assinado para depuração não pode ser atualizado por cima com outra chave Android; exporte os dados antes de desinstalar essa versão de teste, ou teste desde o começo com a mesma chave que usará nos APKs oficiais.

## Linha privada atualizável

O workflow **Miaugic Android beta privado** não publica automaticamente. Depois
do merge em `main`, ele só publica por execução manual, em repositório privado,
com os códigos de versão sempre crescentes e o pacote fixo
`com.clara.miaugic.privatebeta`. A primeira instalação dessa linha fica ao lado
dos Betas 2/3; não desinstale os antigos achando que o histórico migrou.

A chave fica nos secrets do ambiente GitHub **miaugic-private-beta**, limitado
à branch `main`. No seu próprio computador, com Java (`keytool`) e GitHub CLI
já autenticado na conta dona do repositório, rode `bash scripts/configurar-beta.sh`.
O script pede a senha sem mostrá-la, guarda o keystore fora do repositório, não
sobrescreve uma configuração ativa e não publica APK. Guarde uma cópia offline
do arquivo e da senha. Não envie nada em chat ou commit.

Secrets: `MIAUGIC_BETA_KEYSTORE_BASE64` (arquivo PKCS#12 em Base64),
`MIAUGIC_BETA_KEYSTORE_PASSWORD`, `MIAUGIC_BETA_KEY_ALIAS` e
`MIAUGIC_BETA_KEY_PASSWORD`. Variable: `MIAUGIC_BETA_CERT_SHA256` (impressão
do certificado público, não do APK). Nunca use a chave de depuração como
alternativa se um segredo estiver ausente ou se o certificado divergir.

No troféu, exporte um JSON para Downloads como cópia adicional. O importador
reúne as partidas com as que já existem, sem substituir registros. Os Betas
antigos sem exportação só mostram os dados dentro da instalação original.

## Habilitar as próximas publicações

Em **Settings → Secrets and variables → Actions** no GitHub, configure:

- Segredos: `MIAUGIC_ANDROID_KEYSTORE_BASE64` (conteúdo inteiro do keystore codificado em base64), `MIAUGIC_ANDROID_KEYSTORE_PASSWORD`, `MIAUGIC_ANDROID_KEY_ALIAS` e `MIAUGIC_ANDROID_KEY_PASSWORD`.
- Variável: `MIAUGIC_ANDROID_CERT_SHA256`, o SHA-256 do **certificado público de assinatura**, com ou sem dois-pontos. Não é o checksum do APK.
- Por último, a variável `MIAUGIC_RELEASE_ENABLED=true`. Não coloque senhas nem o keystore na branch nem no chat. Guarde uma cópia privada da chave permanente.

Configure esses valores **antes** do push com a versão a publicar. O projeto usa a versão e o código do `pubspec.yaml`, por exemplo `0.1.1+2`. Aumente ambos a cada versão que quer publicar, inclusive em hotfixes. Não há commits automáticos de versão. Use as proteções de `main` para exigir o check `flutter` antes do merge.

## O que sai

Quando o checkout testado ainda é exatamente o HEAD de `main`, o APK é construído sem acesso à chave. Após assinar com a chave oficial, a rotina confirma o certificado, o pacote Android e a versão. Uma etapa separada verifica os três arquivos e abre a release como rascunho antes de torná-la pública:

- `miaugic.apk`
- `miaugic.apk.sha256`
- `version.json`, com `version`, `versionCode` e `apkUrl`, no caminho `releases/latest/download/version.json` que o app consulta. O manifesto também identifica o commit e o certificado da versão.

As releases ficam serializadas e nunca sobrescrevem arquivos de uma release publicada. Uma tentativa repetida do mesmo commit não publica outra cópia. Se uma execução deixar um rascunho incompleto, confirme que ele realmente não foi público, exclua apenas esse rascunho e rode novamente o workflow, desde que o commit ainda seja `main`. Não reutilize uma tag já publicada, não troque o certificado e não baixe o código Android da versão.
