import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_update.dart';
import 'mesa_page.dart';
import 'official_rules_page.dart';
import 'rules_page.dart';

final _officialRules = Uri.https('magic.wizards.com', '/en/rules');
const _mesaWindow = MethodChannel('com.clara.miaugic/mesao_window');

void main() => runApp(const MiaugicApp());

class MiaugicApp extends StatefulWidget {
  const MiaugicApp({super.key, this.openOfficialRules});

  /// Defaults to opening the official source. Tests supply a fake launcher.
  final Future<bool> Function(Uri)? openOfficialRules;

  @override
  State<MiaugicApp> createState() => _MiaugicAppState();
}

class _MiaugicAppState extends State<MiaugicApp> {
  ThemeMode _mode = ThemeMode.system;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Miaugic',
    debugShowCheckedModeBanner: false,
    theme: miauTheme(Brightness.light, palette: MiauPalette.lavender),
    darkTheme: miauTheme(Brightness.dark, palette: MiauPalette.lavender),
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
    ),
  );

  static Future<bool> _launchRules(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);
}

class _MiaugicHome extends StatefulWidget {
  const _MiaugicHome({required this.toggleTheme, required this.launchRules});

  final ValueChanged<Brightness> toggleTheme;
  final Future<bool> Function(Uri) launchRules;

  @override
  State<_MiaugicHome> createState() => _MiaugicHomeState();
}

class _MiaugicHomeState extends State<_MiaugicHome> {
  int _tab = 0;
  final _updater = MiaugicAppUpdater();
  final _updateCheck = GlobalKey<MiaugicUpdateCheckState>();
  final _mesa = GlobalKey<MiaugicMesaPageState>();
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

  @override
  void dispose() {
    if (_immersiveSent) unawaited(_setMesaWindow('setImmersive', false));
    if (_keepScreenOnSent) unawaited(_setMesaWindow('setKeepScreenOn', false));
    super.dispose();
  }

  void _select(int target) {
    if (_tab != target) setState(() => _tab = target);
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
    final mobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final fullTable =
        mobile && MediaQuery.orientationOf(context) == Orientation.landscape;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final homeIsVisible = ModalRoute.isCurrentOf(context) ?? true;
      _syncKeepScreenOn(homeIsVisible && (fullTable || _tab == 0));
      _syncImmersive(
        fullTable &&
            homeIsVisible &&
            MediaQuery.viewInsetsOf(context).bottom == 0,
      );
    }
    return PopScope(
      canPop: _tab == 0 || fullTable,
      onPopInvokedWithResult: (popped, result) {
        if (!popped && _tab != 0) _select(0);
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
            index: fullTable ? 0 : _tab,
            children: [
              MiaugicMesaPage(
                key: _mesa,
                resultsInParent: true,
                onOpenRules: () => _select(1),
                fullTable: fullTable,
              ),
              MiaugicRulesPage(
                onOpenOfficialRules: _openSource,
                onOpenFullIndex: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute<void>(
                    builder: (context) =>
                        MiaugicOfficialRulesPage(openSource: _openSource),
                  ),
                ),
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
                      icon: Icon(Icons.casino_outlined),
                      selectedIcon: Icon(Icons.casino_rounded),
                      label: 'Mesão',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.menu_book_outlined),
                      selectedIcon: Icon(Icons.menu_book_rounded),
                      label: 'Regras',
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
