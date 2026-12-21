<div align="center">
  <img src="docs/readme/miaugic.png" width="112" alt="Ícone do Miaugic: um gatinho mágico" />

  <h1>Miaugic</h1>

  <p><strong>Uma mesa de Magic para dividir com os amigos.</strong></p>
  <p>Marque a vida, tire uma dúvida nas regras e volte pra partida.</p>

  <p><strong>Desenvolvido por: Clara Cavalcante</strong></p>
</div>

![Mesão do Miaugic em paisagem, com quatro jogadores e os marcadores de vida, veneno e comandante](docs/readme/mesao-paisagem.webp)

*Renderização do app Flutter com dados de demonstração. Não é uma captura de aparelho físico.*

## Cartas

Receba sugestões do Scryfall enquanto digita ou pesquise manualmente em português ou inglês. Confira a edição e use **Ver na LigaMagic** para abrir a carta direto no navegador. A aba Cartas é independente da escolha de fundos do Mesão. A consulta de preços pode ser habilitada para um piloto privado; para as demais contas, a etiqueta oferece apenas o link oficial.

### Piloto privado de preços

O piloto permanece desligado por padrão. Antes de habilitar, valide a migração privada do cache e os RPCs de reserva. O limite é de seis consultas novas por dia UTC, compartilhado entre as instâncias; sem armazenamento disponível, o servidor não consulta a ReefAPI.

- Configure no servidor, fora do Git, o segredo `MIAUGIC_REEFAPI_KEY` e uma lista `MIAUGIC_PRICE_ALLOWED_USERS` com somente a Conta Miau autorizada. Não inclua identificadores de contas no APK ou no repositório.
- Mantenha desligado até validar: `MIAUGIC_LIGAMAGIC_PRICES_ENABLED` e `MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED` só abrem o piloto quando ambos são `true`. Mantenha `MIAUGIC_PRICE_CALLS_PER_HOUR` com um valor pequeno e positivo como exigência de configuração; o piloto usa o teto global persistente, não a contagem por instância. Acompanhe os créditos no provedor e desligue o piloto se necessário. Não configure recarga automática.
- Quando a nova distribuição privada estiver autorizada, a variável do GitHub `MIAUGIC_LIGAMAGIC_PILOT=true` inclui os dois indicadores no próximo APK assinado elegível. Sem a variável, os dois seguem falsos. O APK nunca inclui a chave ReefAPI. Um APK já instalado sem os indicadores precisa da nova versão assinada.
- Buscar ou digitar não chama a ReefAPI. No APK do piloto, a escolha explícita de uma sugestão ou o toque em **Consultar preço** verifica a autorização. As referências Normal e Foil aparecem juntas no cartão por uma única consulta, quando necessário. A etiqueta **Ver na LigaMagic** abre o link oficial mesmo sem acesso ao piloto.
- Uma consulta válida guarda Normal e Foil juntos por 24 horas; depois disso uma referência anterior pode aparecer como **em cache**, com data, se uma nova consulta não estiver disponível. Sem cache, não há estimativa inventada.
- Para parar imediatamente, desligue no servidor qualquer uma das duas opções de preço; remover a variável do GitHub também desativa futuros APKs. Nenhuma dessas configurações substitui a outra.


## Mesão

O celular fica no meio da mesa. Cada pessoa tem seu próprio placar: toque em **+** ou **−** para ajustar um ponto ou segure para ajustar cinco. Em paisagem, o Android aproveita a tela cheia para a mesa, com as ferramentas no menu central. Em **Configurar mesa**, escolha de **2 a 6 jogadores**, a vida inicial, a disposição dos placares e para que lado eles ficam virados.

- **Tela ligada:** no Android, o Mesão visível impede o desligamento da tela por inatividade. A aba Regras e outros apps seguem o tempo de tela do celular. O botão de bloqueio continua funcionando.
- **Veneno e comandante:** acompanhe os marcadores tocando neles no placar. O dano de combate de um comandante também ajusta a vida; comandante principal e parceiro contam separadamente.
- **Histórico e desfazer:** confira o jogador afetado, o antes e depois e de onde veio o dano de comandante. Desfazer registra a correção sem apagar a jogada original. Reiniciar limpa as jogadas da mesa atual; não apaga os resultados já confirmados. A mesa é salva no dispositivo; o histórico não identifica quem tocou na tela.
- **Resultados das partidas:** abra pelo troféu no topo ou pelo menu do Mesão deitado. Quando só um jogador resta com vida acima de zero, o app identifica o vencedor e pede confirmação. O registro guarda os nomes, o comandante escolhido como fundo (e o parceiro, se houver), data e hora. É possível apagar um resultado por vez, com confirmação.
- **Cópia das vitórias no Android:** no troféu, use **Exportar vitórias** para guardar um JSON em Downloads. Em outra instalação, **Importar vitórias** acrescenta só as partidas que ainda não estão no histórico. O arquivo não inclui a mesa em andamento.
- **Fundo de carta:** deslize para cima no seu placar para abrir **Fundo** e repita o gesto para recolher as ferramentas. Também dá para abrir pela configuração de arte no menu da mesa ou pelos detalhes do jogador. Busque um comandante ou planeswalker em português ou inglês e, se quiser, escolha uma segunda arte para o parceiro. A busca é feita no [Scryfall](https://scryfall.com/); a cor original continua disponível sem imagem.
- **Um miau aos 0:** só o placar daquele jogador escurece e mostra uma frase felinária. Os pontos de vida reais e os botões ficam disponíveis para corrigir qualquer engano.

## Regras

A aba **Regras** tem resumos rápidos em português e uma busca por termos em português, em inglês ou pelo número da regra. Experimente **atropelar**, **trample**, **702.19** ou **903**. Na própria aba, abra **Arquivo de regras** para baixar ou importar o TXT oficial. A busca mostra uma única lista: cada resultado é identificado como **Resumo** ou **Regra oficial**. A pesquisa funciona offline com o arquivo salvo. Toque em **Ver regra** para abrir a referência no mesmo lugar; feche um trecho ou todas as referências sem perder o original. Se o navegador bloquear o download direto, use a importação do arquivo. O [site da Wizards](https://magic.wizards.com/en/rules) tem sempre a edição oficial vigente. Consultar uma regra não reinicia a mesa.

No Android, **Traduzir com Google** usa [tradução do Google no dispositivo](https://developers.google.com/ml-kit/language/translation). O primeiro uso pode baixar os modelos por Wi-Fi. O texto não é enviado para tradução fora do aparelho. As traduções são automáticas, não oficiais, e não têm garantia de exatidão, confiabilidade ou adequação a uma finalidade; em caso de dúvida, use **Ver original** e consulte a Wizards. A atribuição é do [Google Translate](https://cloud.google.com/translate).

<div align="center">
  <img src="docs/readme/regras-retrato.webp" width="300" alt="Aba Regras mostrando o resultado Atropelar para a busca 702.19" />
  <p><em>Renderização do app Flutter: busca por uma regra em retrato.</em></p>
</div>

## Instalação e desenvolvimento

Baixe o Miaugic em [Releases oficiais](https://github.com/claralimasilva/miaugic-downloads/releases/latest). Para a maioria dos celulares atuais, escolha **ARM64**. Se não souber qual escolher, use o **universal**.

No app, vá em **Ajustes → Atualizar**. O Miaugic baixa o APK compatível com o aparelho, quando disponível, e abre o instalador do Android para você confirmar. Para manter seus dados, atualize por cima, sem desinstalar.

Se você usava um dos betas antigos, abra a instalação antiga antes de desinstalar. O Android não migra o histórico para a nova instalação automaticamente. Se o troféu oferecer **Exportar vitórias**, salve o JSON e importe na versão estável.

Com acesso ao repositório e ao Flutter 3.50.3 ou compatível com o `pubspec.yaml`:

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter run             # Android, com aparelho ou emulador
flutter run -d chrome   # Web, para desenvolvimento
```

Para detalhes sobre distribuição e publicação assinada, veja [o guia de release](docs/release.md).

## Créditos

Miaugic é conteúdo de fã não oficial, permitido pela [Política de Conteúdo de Fãs](https://company.wizards.com/en/legal/fancontentpolicy). Não é aprovado nem endossado pela Wizards. Partes dos materiais utilizados são propriedade da Wizards of the Coast. ©Wizards of the Coast LLC.

O catálogo e as imagens são consultados no [Scryfall](https://scryfall.com/). As ilustrações são opcionais, não vêm no APK e têm o crédito de seus artistas no app.
