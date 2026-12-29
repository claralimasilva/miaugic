import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_update.dart';
import 'cards_page.dart';
import 'decks_page.dart';
import 'mesa_card_art.dart';
import 'mesa_page.dart';
import 'miaugic_theme.dart';
import 'rules_page.dart';

final _officialRules = Uri.https('magic.wizards.com', '/en/rules');
const _mesaWindow = MethodChannel('com.clara.miaugic/mesao_window');

void main() => runApp(const MiaugicApp());

class MiaugicApp extends StatefulWidget {
  const MiaugicApp({
    super.key,
    this.openOfficialRules,
    this.cardSearch,
    this.openCardLink,
  });

  /// Defaults to opening the official source. Tests supply a fake launcher.
  final Future<bool> Function(Uri)? openOfficialRules;
  final MesaArtSearch? cardSearch;
  final Future<bool> Function(Uri)? openCardLink;

  @override
  State<MiaugicApp> createState() => _MiaugicAppState();
}

class _MiaugicAppState extends State<MiaugicApp> {
  ThemeMode _mode = ThemeMode.system;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Miaugic',
    debugShowCheckedModeBanner: false,
    theme: miaugicTheme(Brightness.light),
    darkTheme: miaugicTheme(Brightness.dark),
    themeMode: _mode,
    supportedLocales: const [Locale('pt', 'BR'), Locale('en')],
    locale: const Locale('pt', 'BR'),
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: _MiaugicHome(
      toggleTheme: (brightness) => setState(
        () => _mode = brightness == Brightness.dark
            ? ThemeMode.light
            : ThemeMode.dark,
      ),
      launchRules: widget.openOfficialRules ?? _launchRules,
      cardSearch: widget.cardSearch,
      openCardLink: widget.openCardLink ?? _launchRules,
    ),
  );

  static Future<bool> _launchRules(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);
}

class _MiaugicHome extends StatefulWidget {
  const _MiaugicHome({
    required this.toggleTheme,
    required this.launchRules,
    required this.cardSearch,
    required this.openCardLink,
  });

  final ValueChanged<Brightness> toggleTheme;
  final Future<bool> Function(Uri) launchRules;
  final MesaArtSearch? cardSearch;
  final Future<bool> Function(Uri) openCardLink;

  @override
  State<_MiaugicHome> createState() => _MiaugicHomeState();
}

enum _MesaOrientation { automatic, full, normal }

class _MiaugicHomeState extends State<_MiaugicHome> {
  static const _cardsTab = 0;
  static const _mesaTab = 1;
  static const _rulesTab = 2;
  static const _decksTab = 3;
  int _tab = _mesaTab;
  final _updater = MiaugicAppUpdater();
  final _updateCheck = GlobalKey<MiaugicUpdateCheckState>();
  final _mesa = GlobalKey<MiaugicMesaPageState>();
  final _decks = GlobalKey<MiaugicDecksPageState>();
  _MesaOrientation _mesaOrientation = _MesaOrientation.automatic;
  bool _immersiveRequested = false;
  bool _immersiveSent = false;
  bool _keepScreenOnRequested = false;
  bool _keepScreenOnSent = false;

  void _syncImmersive(bool enabled) {
    if (_immersiveRequested == enabled) return;
    _immersiveRequested = enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _immersiveSent == _immersiveRequested) return;
      _immersiveSent = _immersiveRequested;
      unawaited(_setMesaWindow('setImmersive', _immersiveSent));
    });
  }

  void _syncKeepScreenOn(bool enabled) {
    if (_keepScreenOnRequested == enabled) return;
    _keepScreenOnRequested = enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _keepScreenOnSent == _keepScreenOnRequested) return;
      _keepScreenOnSent = _keepScreenOnRequested;
      unawaited(_setMesaWindow('setKeepScreenOn', _keepScreenOnSent));
    });
  }

  Future<void> _setMesaWindow(String method, bool enabled) async {
    try {
      await _mesaWindow.invokeMethod<void>(method, enabled);
    } on MissingPluginException {
      // Widget tests and non-native hosts can still show the full-table layout.
    } on PlatformException catch (error) {
      debugPrint('Não foi possível alterar a janela da mesa: ${error.code}');
    }
  }

  bool get _mobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  // Explicit table mode owns only this screen's orientation. Leaving Mesão
  // or disposing the home restores the app's original unrestricted policy.
  Future<void> _requestOrientation(_MesaOrientation mode) async {
    try {
      await SystemChrome.setPreferredOrientations(switch (mode) {
        _MesaOrientation.automatic => const <DeviceOrientation>[],
        _MesaOrientation.full => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
        _MesaOrientation.normal => const [DeviceOrientation.portraitUp],
      });
    } on PlatformException catch (error) {
      // Some Android 16 devices ignore orientation requests. The screen
      // remains usable in the actual viewport, with an explicit exit.
      debugPrint('Não foi possível alterar a orientação: ${error.code}');
    } on MissingPluginException {
      // Non-native test hosts may lack the orientation service.
    }
  }

  void _setMesaOrientation(_MesaOrientation mode) {
    if (!_mobile || _mesaOrientation == mode) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _mesaOrientation = mode;
      _tab = _mesaTab;
    });
    unawaited(_requestOrientation(mode));
  }

  @override
  void dispose() {
    if (_mesaOrientation != _MesaOrientation.automatic) {
      unawaited(_requestOrientation(_MesaOrientation.automatic));
    }
    if (_immersiveSent) unawaited(_setMesaWindow('setImmersive', false));
    if (_keepScreenOnSent) unawaited(_setMesaWindow('setKeepScreenOn', false));
    super.dispose();
  }

  void _select(int target) {
    if (_tab == target) return;
    FocusScope.of(context).unfocus();
    final restoreOrientation =
        target != _mesaTab && _mesaOrientation != _MesaOrientation.automatic;
    setState(() {
      _tab = target;
      if (restoreOrientation) _mesaOrientation = _MesaOrientation.automatic;
    });
    if (restoreOrientation) {
      unawaited(_requestOrientation(_MesaOrientation.automatic));
    }
  }

  Future<void> _openSource() async {
    var opened = false;
    try {
      opened = await widget.launchRules(_officialRules);
    } catch (_) {
      // The offline index remains available if there is no external browser.
    }
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Não foi possível abrir a fonte oficial.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final mobile = _mobile;
    final fullTable =
        mobile &&
        (_mesaOrientation == _MesaOrientation.full ||
            (_mesaOrientation == _MesaOrientation.automatic &&
                MediaQuery.orientationOf(context) == Orientation.landscape));
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final homeIsVisible = ModalRoute.isCurrentOf(context) ?? true;
      _syncKeepScreenOn(homeIsVisible && (fullTable || _tab == _mesaTab));
      _syncImmersive(
        fullTable &&
            homeIsVisible &&
            MediaQuery.viewInsetsOf(context).bottom == 0,
      );
    }
    return PopScope(
      canPop: !fullTable && _tab == _mesaTab,
      onPopInvokedWithResult: (popped, result) {
        if (popped) return;
        if (fullTable) {
          _setMesaOrientation(_MesaOrientation.normal);
        } else if (_tab != _mesaTab) {
          if (_tab == _decksTab &&
              (_decks.currentState?.backToDeckList() ?? false)) {
            return;
          }
          _select(_mesaTab);
        }
      },
      child: MiaugicUpdateCheck(
        key: _updateCheck,
        updater: _updater,
        child: Scaffold(
          appBar: fullTable
              ? null
              : AppBar(
                  titleSpacing: 16,
                  title: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.pets_rounded,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 9),
                      const Flexible(
                        child: Text(
                          'Miaugic',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Resultados das partidas',
                      onPressed: () => _mesa.currentState?.showResults(),
                      icon: const Icon(Icons.emoji_events_outlined),
                    ),
                    if (!kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.android)
                      IconButton(
                        tooltip: 'Verificar atualização',
                        onPressed: () =>
                            _updateCheck.currentState?.checkManually(),
                        icon: const Icon(Icons.system_update_outlined),
                      ),
                    IconButton(
                      tooltip: dark ? 'Tema claro' : 'Tema escuro',
                      onPressed: () => widget.toggleTheme(theme.brightness),
                      icon: Icon(
                        dark
                            ? Icons.light_mode_outlined
                            : Icons.dark_mode_outlined,
                      ),
                    ),
                  ],
                ),
          body: IndexedStack(
            index: fullTable ? _mesaTab : _tab,
            children: [
              MiaugicCardsPage(
                active: !fullTable && _tab == _cardsTab,
                onUseInDeck: (card) async {
                  final page = _decks.currentState;
                  if (page != null) await page.useSearchedCard(card);
                },
                search: widget.cardSearch,
                open: widget.openCardLink,
                priceScope: () => _mesa.currentState?.ligaMagicAccountScope,
                priceHistoryAccess: () =>
                    _mesa.currentState?.ligaPriceHistoryAccess,
                authorizePrices: () async {
                  final mesa = _mesa.currentState;
                  return mesa == null
                      ? false
                      : await mesa.canUseLigaMagicPilot();
                },
                ligaPrice:
                    const bool.fromEnvironment('MIAUGIC_LIGAMAGIC_ENABLED') &&
                        const bool.fromEnvironment(
                          'MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED',
                        )
                    ? (card) async {
                        final mesa = _mesa.currentState;
                        if (mesa == null) {
                          throw StateError('Consulta indisponível.');
                        }
                        return mesa.lookupLowestLigaMagicPrice(card);
                      }
                    : null,
              ),
              MiaugicMesaPage(
                key: _mesa,
                resultsInParent: true,
                onOpenRules: () => _select(_rulesTab),
                fullTable: fullTable,
                onEnterFullTable: mobile
                    ? () => _setMesaOrientation(_MesaOrientation.full)
                    : null,
                onExitFullTable: mobile
                    ? () => _setMesaOrientation(_MesaOrientation.normal)
                    : null,
              ),
              MiaugicRulesPage(onOpenOfficialRules: _openSource),
              MiaugicDecksPage(
                key: _decks,
                search: widget.cardSearch,
                open: widget.openCardLink,
                authorizePrices: () async {
                  final mesa = _mesa.currentState;
                  return mesa == null
                      ? false
                      : await mesa.canUseLigaMagicPilot();
                },
                ligaPrice:
                    const bool.fromEnvironment('MIAUGIC_LIGAMAGIC_ENABLED') &&
                        const bool.fromEnvironment(
                          'MIAUGIC_LIGAMAGIC_BEST_EDITION_ENABLED',
                        )
                    ? (card) async {
                        final mesa = _mesa.currentState;
                        if (mesa == null) {
                          throw StateError('Consulta indisponível.');
                        }
                        return mesa.lookupLowestLigaMagicPrice(card);
                      }
                    : null,
              ),
            ],
          ),
          bottomNavigationBar: fullTable
              ? null
              : NavigationBar(
                  height: 66,
                  selectedIndex: _tab,
                  onDestinationSelected: _select,
                  destinations: const [
                    NavigationDestination(
                      key: ValueKey(_cardsTab),
                      icon: Icon(Icons.style_outlined),
                      selectedIcon: Icon(Icons.style_rounded),
                      label: 'Cartas',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.casino_outlined),
                      selectedIcon: Icon(Icons.casino_rounded),
                      label: 'Mesão',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.menu_book_outlined),
                      selectedIcon: Icon(Icons.menu_book_rounded),
                      label: 'Regras',
                    ),
                    NavigationDestination(
                      key: ValueKey(_decksTab),
                      icon: Icon(Icons.collections_bookmark_outlined),
                      selectedIcon: Icon(Icons.collections_bookmark_rounded),
                      label: 'Decks',
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
