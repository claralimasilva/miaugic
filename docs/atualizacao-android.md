# Atualização Android do Miaugic

O repositório principal pode ser público. Para preservar os links dos aplicativos já instalados, apenas os APKs oficiais assinados continuam no espelho `claralimasilva/miaugic-downloads`. A detecção
continua consultando o mesmo manifesto público com quatro campos.

Após o toque em **Baixar no app**, o Android consulta o release estável exato
`vN.N.N` no GitHub público e procura somente `Miaugic-vN.N.N.apk`. Exige que o
asset esteja carregado e que a API do GitHub forneça SHA-256 e tamanho válidos.
Não há token ou chave no app, nem requisitos de Conta Miau.

O download por HTTPS permite redirecionamento somente ao CDN de assets do
GitHub e informa o progresso dentro do app. Antes de abrir o instalador nativo,
o Android verifica tamanho, digest, pacote, versão/código e mesmo conjunto de
signatários do app instalado. A confirmação de instalação fica com o usuário.
Se o release público correspondente ainda não estiver disponível, a operação
falha sem abrir o navegador ou baixar outro APK.

Verificação em APK oficial: testar download de versão mais recente, corrupção
de digest, tag ausente e certificado diferente, negar a permissão de instalação
e confirmar que a atualização assinada preserva os dados ao instalar por cima.
