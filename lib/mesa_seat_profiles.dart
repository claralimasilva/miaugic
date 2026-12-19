import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mesa_card_art.dart';
import 'mesa_results.dart';

const _profilesKey = 'miaugic.mesao.perfis.v1';
const _profilesLimit = 24;

class MesaSeatProfile {
  const MesaSeatProfile({
    required this.name,
    required this.art,
    required this.partnerArt,
    required this.hasPartner,
  });

  final String name;
  final MesaCardArt? art, partnerArt;
  final bool hasPartner;

  String get description => [
    if (art != null) art!.name,
    if (hasPartner && partnerArt != null) partnerArt!.name,
  ].join(' + ');

  Map<String, Object?> toJson() => {
    'name': name,
    'art': art?.toJson(),
    'partner': partnerArt?.toJson(),
    'hasPartner': hasPartner,
  };

  static MesaSeatProfile? fromJson(Object? raw) {
    if (raw is! Map || raw['name'] is! String) return null;
    final name = normalizeMesaPlayerName(raw['name'] as String);
    if (name == null) return null;
    return MesaSeatProfile(
      name: name,
      art: MesaCardArt.fromJson(raw['art']),
      partnerArt: MesaCardArt.fromJson(raw['partner']),
      hasPartner: raw['hasPartner'] == true,
    );
  }
}

/// Manages only saved name/art presets. A preset never contains life or history.
Future<MesaSeatProfile?> showMesaSeatProfiles(
  BuildContext context, {
  required MesaSeatProfile current,
}) async {
  final prefs = await SharedPreferences.getInstance();
  if (!context.mounted) return null;
  final raw = prefs.getString(_profilesKey);
  final data = raw == null ? const [] : jsonDecode(raw);
  final saved = data is List
      ? data
            .take(_profilesLimit)
            .map(MesaSeatProfile.fromJson)
            .nonNulls
            .toList()
      : <MesaSeatProfile>[];
  final selection = await showDialog<({bool save, MesaSeatProfile? profile})>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Perfis dos jogadores'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Guarde o nome e o fundo de ${current.name} para outra partida.',
          ),
          if (saved.isNotEmpty) ...[
            const Divider(),
            const Text('Ou aplique um perfil salvo:'),
            for (final profile in saved)
              ListTile(
                title: Text(profile.name),
                subtitle: profile.description.isEmpty
                    ? null
                    : Text(profile.description),
                onTap: () =>
                    Navigator.pop(context, (save: false, profile: profile)),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            save: true,
            profile: null as MesaSeatProfile?,
          )),
          child: const Text('Salvar perfil atual'),
        ),
      ],
    ),
  );
  if (selection == null) return null;
  if (!selection.save) return selection.profile;

  final record = jsonEncode(current.toJson());
  final unique = [
    current.toJson(),
    for (final existing in saved)
      if (jsonEncode(existing.toJson()) != record) existing.toJson(),
  ].take(_profilesLimit).toList();
  final written = await prefs.setString(_profilesKey, jsonEncode(unique));
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(written ? 'Perfil salvo.' : 'Não foi possível salvar.'),
      ),
    );
  }
  return null;
}
