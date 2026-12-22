# Releases Android do Miaugic

A branch principal é `main`. Abra PRs a partir de branches como `batch/02-colecao` ou `hotfix/ajuste-busca`. O PR valida formatação, análise e testes com Flutter 3.50.3, usando apenas leitura do repositório. A publicação olha exclusivamente para um push bem-sucedido em `main` no repositório oficial, nunca para o código de um PR não mesclado.

## Primeiro, teste em privado

Distribua o APK de teste fora de Releases. Versões abaixo de `1.0.0` nunca são publicadas como estáveis. Um APK assinado para depuração não pode ser atualizado por cima com outra chave Android; exporte os dados antes de desinstalar essa versão de teste, ou teste desde o começo com a mesma chave que usará nos APKs oficiais.

## Linha legada de testes privados

O workflow **Miaugic Android beta privado** não publica automaticamente. Depois
do merge em `main`, ele só publica por execução manual, em repositório privado,
com os códigos de versão sempre crescentes. A opção de execução manual
**Só validar a assinatura, sem publicar** vem ligada. Tanto beta quanto estável usam o pacote fixo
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

A linha estável reutiliza **os quatro segredos e a variável de certificado do mesmo ambiente `miaugic-private-beta`**, sem recriar ou copiar a chave para outro lugar. Se existir beta publicado na linha de assinatura permanente, o workflow exige o mesmo pacote, o mesmo certificado e um `versionCode` maior. Sem um beta nessa linha, a primeira versão estável usa diretamente a chave permanente já configurada; ela não consegue importar automaticamente dados dos betas antigos com outro pacote ou chave.

A primeira estável é `1.0.0` (`versionCode` 2000). Depois de uma mudança do app aprovada e mesclada em `main`, o workflow calcula o próximo patch e um `versionCode` maior a partir do manifesto da release assinada anterior. Não reescreve `pubspec.yaml`: o build recebe os dois números calculados e a publicação confirma que APK, tag e manifesto concordam. Uma mudança só em documentação, testes ou CI não gera APK, a menos que o PR aumente explicitamente os dois números. Para escolher uma nova versão maior ou menor, ajuste os dois números em `pubspec.yaml`; o workflow valida que a versão avança. O repositório principal pode ser público; a publicação estável aceita apenas o `main` do repositório oficial e nunca publica builds de PR. O workflow legado de beta fica bloqueado quando o repositório é público. Para pausar a distribuição, configure a variável de repositório `MIAUGIC_RELEASE_ENABLED=false` em **Settings → Secrets and variables → Actions → Variables**. Use a proteção de `main` para exigir o check `flutter`.

## Verificar o build sem publicar

O check **Miaugic Android ABI smoke** compila o APK universal e os três APKs por ABI com a chave de depuração do runner, sem acesso à chave oficial ou publicação de artefatos. Verifica pacote, código de versão igual e ABI real nos APKs.

## O que sai

Quando o checkout testado ainda é exatamente o HEAD de `main`, os APKs são construídos sem acesso à chave. Cada variante usa o mesmo `versionCode`, pacote e certificado oficial; a opção Gradle `force-version-code-ignoring-abi=true` desativa o deslocamento de código da divisão `--split-per-abi`. O workflow confirma também as bibliotecas empacotadas para cada ABI. Uma etapa separada valida toda a família antes de disponibilizar a release oficial:

- `miaugic.apk` universal, no mesmo endereço de antes.
- `miaugic-arm64-v8a.apk`, `miaugic-armeabi-v7a.apk` e `miaugic-x86_64.apk`, cada um com uma ABI.
- `apk-variants.json`, com pacote, versão, `versionCode`, certificado e ABI(s), tamanho e SHA-256 de cada APK.
- `miaugic.apk.sha256`
- `version.json`, com `version`, `versionCode` e `apkUrl`, no caminho `releases/latest/download/version.json` que o app consulta. O manifesto também identifica o commit e o certificado da versão.

As releases ficam serializadas e nunca sobrescrevem arquivos de uma release publicada. Uma tentativa repetida do mesmo commit não publica outra cópia. Se uma execução deixar um rascunho incompleto, confirme que ele realmente não foi público, exclua apenas esse rascunho e rode novamente o workflow, desde que o commit ainda seja `main`. Não reutilize uma tag já publicada, não troque o certificado e não baixe o código Android da versão.

## Espelho público de downloads (opcional)

A automação não precisa de outro build. Antes de avançar o feed, ela revalida os APKs baixados da release estável oficial e publica apenas os quatro binários no repositório público separado `claralimasilva/miaugic-downloads`. Nunca publica ZIP de Actions, certificado, checksums, manifestos, logs ou código-fonte no espelho. O GitHub exibe ZIP/tar de código automaticamente em Releases: no espelho são somente do repositório de downloads. O código-fonte tem seu próprio repositório.

Para habilitar, a dona deve criar um GitHub App com **Contents: read/write** e nenhuma outra permissão elevada, instalá-lo somente em `miaugic-downloads` e configurar `MIAUGIC_MIRROR_APP_ID` e o segredo `MIAUGIC_MIRROR_APP_PRIVATE_KEY` no ambiente protegido `miaugic-private-beta`. Só depois habilite `MIAUGIC_PUBLIC_MIRROR_ENABLED=true`. Não cole a chave em chat ou workflow. Sem essa configuração, a release oficial continua normal, mas o feed não avança automaticamente. Um rascunho incompleto criado pela automação pode ser retomado se os assets existentes conferirem; qualquer divergência bloqueia a operação, sem apagar nem sobrescrever nada.
