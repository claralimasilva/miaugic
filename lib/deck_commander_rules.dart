import 'mesa_card_art.dart';

String _front(String value) => value.split('//').first.trim();
String _frontType(MesaCardArt card) => _front(card.typeLine ?? '');
String _headType(MesaCardArt card) => _frontType(card).split('—').first.trim();
String _subTypes(MesaCardArt card) {
  final parts = _frontType(card).split('—');
  return parts.length == 2 ? parts.last.trim() : '';
}

String _frontText(MesaCardArt card) =>
    card.oracleMetadata?.faces.firstOrNull ?? card.oracleMetadata?.text ?? '';
bool _paperLegal(MesaCardArt card) =>
    card.commanderFacts != null &&
    card.oracleId != null &&
    card.analysisMetadata?.colorIdentity != null &&
    card.typeLine != null &&
    card.oracleMetadata != null;
bool _legendaryCreature(MesaCardArt card) =>
    RegExp(r'\blegendary\b', caseSensitive: false).hasMatch(_headType(card)) &&
    RegExp(r'\bcreature\b', caseSensitive: false).hasMatch(_headType(card));

bool eligibleSingleCommander(MesaCardArt card) =>
    _paperLegal(card) &&
    (_legendaryCreature(card) ||
        RegExp(
          r'\bcan be your commander\b',
          caseSensitive: false,
        ).hasMatch(_frontText(card)));

bool _keyword(MesaCardArt card, String keyword, String oraclePhrase) =>
    card.commanderFacts?.keywords.contains(keyword) == true &&
    RegExp(
      '^${RegExp.escape(oraclePhrase)}(?: \\(.*|\$)',
      caseSensitive: false,
      multiLine: true,
    ).hasMatch(_frontText(card));

Set<String> _partnersWith(MesaCardArt card) =>
    RegExp(
          r'^Partner with (.+?)(?: \(|$)',
          caseSensitive: false,
          multiLine: true,
        )
        .allMatches(_frontText(card))
        .map((m) => m.group(1)!.trim().toLowerCase())
        .toSet();

bool _plainPartner(MesaCardArt card) =>
    _partnersWith(card).isEmpty && _keyword(card, 'partner', 'Partner');

bool _background(MesaCardArt card) =>
    RegExp(
      r'\blegendary\s+enchantment\b',
      caseSensitive: false,
    ).hasMatch(_headType(card)) &&
    RegExp(r'\bbackground\b', caseSensitive: false).hasMatch(_subTypes(card));

bool _doctor(MesaCardArt card) =>
    _legendaryCreature(card) &&
    RegExp(
      r'^(Time Lord Doctor|Doctor Time Lord)$',
      caseSensitive: false,
    ).hasMatch(_subTypes(card));

bool validCommanderPair(MesaCardArt first, MesaCardArt second) {
  if (!_paperLegal(first) ||
      !_paperLegal(second) ||
      first.oracleId == second.oracleId) {
    return false;
  }
  if (eligibleSingleCommander(first) && eligibleSingleCommander(second)) {
    if (_plainPartner(first) && _plainPartner(second)) return true;
    if (_keyword(first, 'friends forever', 'Friends forever') &&
        _keyword(second, 'friends forever', 'Friends forever')) {
      return true;
    }
    if (_partnersWith(first)
            .contains(_front(second.catalogName).toLowerCase()) &&
        _partnersWith(second)
            .contains(_front(first.catalogName).toLowerCase())) {
      return true;
    }
    if ((_keyword(first, "doctor's companion", "Doctor's companion") &&
            _doctor(second)) ||
        (_keyword(second, "doctor's companion", "Doctor's companion") &&
            _doctor(first))) {
      return true;
    }
  }
  return (eligibleSingleCommander(first) &&
          _keyword(first, 'choose a background', 'Choose a Background') &&
          _background(second)) ||
      (eligibleSingleCommander(second) &&
          _keyword(second, 'choose a background', 'Choose a Background') &&
          _background(first));
}
