String? mypWidgetDocument(String id, {required bool dark}) {
  if (!RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(id)) return null;
  final theme = dark ? 'escuro' : 'claro';
  return '''
<!doctype html><html lang="pt-BR"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src https://mypcards.com/js/embed.js; frame-src https://mypcards.com; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<style>
            .widget-help{font:14px sans-serif;padding:12px;color:CanvasText;background:Canvas}
            [data-myp-carta]:not(:empty) + .widget-help{display:none}
            </style><body style="margin:0;overflow:auto">
<div data-myp-carta="$id" data-myp-layout="horizontal" data-myp-imagem="nao" data-myp-tema="$theme" data-myp-alinhamento="esquerda"></div><p class="widget-help">Se o widget não carregar, use o link da edição no MYP Cards.</p>
<script src="https://mypcards.com/js/embed.js" async></script>
</body></html>''';
}
