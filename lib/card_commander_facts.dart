/// Canonical catalog evidence used only for a second commander designation.
/// Missing or incomplete catalog data never proves eligibility.
class CardCommanderFacts {
  const CardCommanderFacts._(this.keywords);

  final List<String> keywords;

  static CardCommanderFacts? fromCatalog(Object? value) {
    if (value is! Map ||
        value['object'] != 'card' ||
        value['legalities'] is! Map ||
        (value['legalities'] as Map)['commander'] != 'legal' ||
        value['games'] is! List ||
        !(value['games'] as List).contains('paper')) {
      return null;
    }
    return fromJson({'keywords': value['keywords'], 'paperLegal': true});
  }

  static CardCommanderFacts? fromJson(Object? value) {
    if (value is! Map || value['paperLegal'] != true) return null;
    final raw = value['keywords'];
    if (raw is! List ||
        raw.length > 100 ||
        raw.any(
          (item) =>
              item is! String ||
              item.isEmpty ||
              item.length > 80 ||
              RegExp(r'[\x00-\x1f\x7f]').hasMatch(item),
        )) {
      return null;
    }
    return CardCommanderFacts._(
      List.unmodifiable(raw.cast<String>().map((word) => word.toLowerCase())),
    );
  }

  Map<String, Object> toJson() => {'paperLegal': true, 'keywords': keywords};
}
