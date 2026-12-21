# Cotação LigaMagic no Miaugic (candidata; não implantada)

O cliente consulta a função apenas por impressão (edição + número de colecionador)
e acabamento. Resposta: `schema:1`, `currency:"BRL"`, `priceCents` inteiro
ou null, `observedAt` UTC, `url` da ficha. O preço mínimo é indicativo e
não inclui frete; não é preço de venda realizada nem garantia de estoque.
Não inferir edição ou acabamento quando a origem não permite correspondência exata.

[Referência ReefAPI](https://reefapi.com/docs/ligamagic) e [OpenAPI](https://api.reefapi.com/openapi/ligamagic.json)
documentam o endpoint. A demonstração pública de Lightning Bolt confirmou
a estrutura `data.card` e `data.editions[]`: o parser exige nome exato
(local ou inglês), `edition_code` e `number`, e lê apenas `min_brl` do
acabamento solicitado em `price_guide`. Ofertas individuais não entram no
cálculo. A fixture é sintética e não comprova a integração autenticada.
Antes de ativar, validar essa integração com autorização e comparar resultados
normal/foil e os identificadores do Scryfall com a LigaMagic. Diferenças de
edição ou numeração retornam indisponível, sem fallback por nome.

Confirme também autorização/termos da LigaMagic antes de disponibilizar os
dados a usuários. A [ReefAPI](https://reefapi.com/terms) exige respeitar
termos de terceiros. Não criar conta, contratar ou ativar cobrança sem aprovação.
O endpoint card custa quatro créditos por chamada conforme documentação.

Ativação futura somente com identidade Supabase existente, allowlist explícita
(`MIAUGIC_PRICE_ALLOWED_USERS`), chave exclusiva no servidor (`MIAUGIC_REEFAPI_KEY`),
`MIAUGIC_PRICE_CALLS_PER_HOUR` explícito e flag `MIAUGIC_LIGAMAGIC_PRICES_ENABLED=true`.
A flag fica desabilitada por padrão. O cache e o limite horários são por worker,
não globais; para piloto, usar apenas créditos pré-pagos, sem recarga, e confirmar
o limite de conta do fornecedor. Antes de ampliar acesso, adicionar limite
global durável para prevenir gasto entre diferentes workers.
