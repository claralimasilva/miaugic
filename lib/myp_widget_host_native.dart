import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show StandardMessageCodec;
import 'package:material_ui/material_ui.dart';

import 'myp_widget_document.dart';

Widget buildMypWidget(BuildContext context, String productId) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (defaultTargetPlatform != TargetPlatform.android ||
      mypWidgetDocument(productId, dark: dark) == null) {
    return const Center(
      child: Text('Abra a edição no MYP Cards para ver os preços.'),
    );
  }
  return AndroidView(
    key: ValueKey((productId, dark)),
    viewType: 'miaugic/mypcards-widget',
    creationParams: {'id': productId, 'dark': dark},
    creationParamsCodec: const StandardMessageCodec(),
  );
}
