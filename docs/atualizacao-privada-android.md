# Atualização privada no Miaugic

O APK continua privado no GitHub. O manifesto público continua contendo apenas
schema, app, tag e versionCode. O app não abre a página do GitHub para baixar.
O instalador nativo exige confirmação; a permissão Android para instalar apps
desta fonte só é solicitada após o toque em Baixar no app.

## Pré-requisito, ainda não implantado

No mesmo Supabase da Conta Miau, implantar a função autenticada
`miaugic-private-update`. Somente depois de validar sua autorização e o fluxo
em Android, incluir `--dart-define=MIAUGIC_PRIVATE_UPDATE=true` no build oficial.
As builds existentes ficam desabilitadas e não redirecionam para o navegador.

Contrato da função:
- `GET /functions/v1/miaugic-private-update?tag=vN.N.N` recebe o access token
  da Conta Miau e a chave pública do mesmo projeto. Valide o emissor, sessão,
  público, validade, OAuth client e autorização explícita de download do
  usuário. Uma Conta Miau por si só não dá acesso ao binário. 401 para sessão
  ausente/inválida, 403 para conta sem acesso.
- Obtenha somente o APK oficial `miaugic.apk` da release estável aprovada no
  repositório privado. Use credencial GitHub com leitura do repositório somente no
  servidor, não no APK. Não encaminhe o token da Conta Miau ao GitHub, ao CDN,
  ou ao log. Verifique tag, disponibilidade, SHA-256 e condição de release.
- Retorne o APK como fluxo HTTP 200 sem redirecionar o app, com
  `Content-Type: application/vnd.android.package-archive`, `Content-Length`
  quando conhecido, `X-Miaugic-SHA256` (64 hex minúsculos do release)
  e `Cache-Control: private, no-store`. O servidor também deve usar limitação
  de taxa e não deve criar um link público para o binário.
- Use uma função/infraestrutura compatível com a transferência autenticada
  dos atuais APKs grandes. Teste autorização negativa com duas contas,
  timeout/interrupção, tamanho, Android 8+ e confirmação nativa da instalação
  usando a assinatura oficial. Sem provisionamento nesta alteração.

O Android aceita apenas HTTPS no projeto Supabase configurado, sem redirects.
O download é limitado, verificado por digest, pacote, versão, código
estritamente crescente e mesmo conjunto de signatários do app instalado, antes
de oferecer o instalador. A chave privada de assinatura jamais chega ao app.
