import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'myp_widget_document.dart';

Widget buildMypWidget(BuildContext context, String productId) {
  final html = mypWidgetDocument(
    productId,
    dark: Theme.of(context).brightness == Brightness.dark,
  );
  if (html == null) return const Text('Edição MYP inválida.');
  return HtmlElementView.fromTagName(
    key: ValueKey(html),
    tagName: 'iframe',
    onElementCreated: (element) {
      final frame = element as web.HTMLIFrameElement;
      frame.setAttribute('sandbox', 'allow-scripts');
      frame.setAttribute('title', 'Preço oficial do MYP Cards');
      frame.setAttribute('referrerpolicy', 'no-referrer');
      frame.style.border = '0';
      frame.style.width = '100%';
      frame.style.height = '100%';
      frame.setAttribute('srcdoc', html);
    },
  );
}
