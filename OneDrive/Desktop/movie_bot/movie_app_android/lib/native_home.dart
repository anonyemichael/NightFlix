import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backend/api.dart';
import 'screens/anime_screen.dart';
import 'screens/details_screen.dart';
import 'screens/downloads_screen.dart';
import 'screens/explore_screen.dart';
import 'screens/home_screen.dart';
import 'screens/my_list_screen.dart';
import 'screens/settings_screen.dart';
import 'theme.dart';

/// App shell: five lazily-built tabs, shared My List state and detail routing.
class NightFlixHome extends StatefulWidget {
  final void Function(String, String) onPlay;
  final bool testMode;

  const NightFlixHome({super.key, required this.onPlay, this.testMode = false});

  @override
  State<NightFlixHome> createState() => _NightFlixHomeState();
}

class _NightFlixHomeState extends State<NightFlixHome> {
  static const listKey = 'nightflix_my_list';
  static const homeTab = 0, exploreTab = 1, animeTab = 2, listTab = 3, downloadsTab = 4;

  int _tab = homeTab;
  final Set<int> _visited = {homeTab};
  List<Map<String, dynamic>> _saved = [];

  bool get _live => !widget.testMode;

  @override
  void initState() {
    super.initState();
    if (_live) _loadSaved();
  }

  Future<void> _loadSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(listKey) ?? [];
      final items = <Map<String, dynamic>>[];
      for (final entry in raw) {
        try {
          items.add(Map<String, dynamic>.from(jsonDecode(entry) as Map));
        } catch (_) {
          // Skip a corrupted entry instead of losing the whole list.
        }
      }
      if (mounted) setState(() => _saved = items);
    } catch (_) {
      // Preferences unavailable; start with an empty list.
    }
  }

  bool _isSaved(Map<String, dynamic> item) => _saved.any((e) => str(e['id']) == str(item['id']));

  Future<void> _toggleSaved(Map<String, dynamic> item) async {
    final id = str(item['id']);
    final exists = _saved.any((e) => str(e['id']) == id);
    final next = [..._saved.where((e) => str(e['id']) != id)];
    if (!exists) next.insert(0, item);
    setState(() => _saved = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(listKey, next.map(jsonEncode).toList());
    } catch (_) {
      // The in-memory list still works for this session.
    }
  }

  void _openDetails(Map<String, dynamic> item) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => DetailsScreen(
          item: item,
          isSaved: _isSaved(item),
          onSave: () => _toggleSaved(item),
          onOpen: _openDetails,
          request: apiRequest,
          onPlay: widget.onPlay,
        ),
      ),
    );
  }

  void _openSettings() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen(request: apiRequest)),
    );
  }

  void _select(int index) {
    if (index == _tab) return;
    setState(() {
      _tab = index;
      _visited.add(index);
    });
  }

  Widget _screen(int index) {
    if (!_visited.contains(index)) return const SizedBox.shrink();
    switch (index) {
      case homeTab:
        return HomeScreen(
          request: apiRequest,
          enabled: _live,
          saved: _saved,
          onOpen: _openDetails,
          onToggleSave: _toggleSaved,
          onSearch: () => _select(exploreTab),
          onSettings: _openSettings,
          onOpenList: () => _select(listTab),
          onOpenAnime: () => _select(animeTab),
        );
      case exploreTab:
        return ExploreScreen(request: apiRequest, enabled: _live, onOpen: _openDetails);
      case animeTab:
        return AnimeScreen(request: apiRequest, enabled: _live, onOpen: _openDetails);
      case listTab:
        return MyListScreen(
          saved: _saved,
          onOpen: _openDetails,
          onToggleSave: _toggleSaved,
          onExplore: () => _select(exploreTab),
        );
      default:
        return DownloadsScreen(
          request: apiRequest,
          enabled: _live,
          active: _tab == downloadsTab,
          onBrowse: () => _select(exploreTab),
        );
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        // Back from any other tab returns to Home before leaving the app.
        canPop: _tab == homeTab,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _select(homeTab);
        },
        child: Scaffold(
          backgroundColor: bg,
          extendBody: false,
          body: IndexedStack(
            index: _tab,
            children: [for (var i = 0; i < 5; i++) _screen(i)],
          ),
          bottomNavigationBar: DecoratedBox(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: hairline))),
            child: NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: _select,
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home_rounded),
                  label: 'Home',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.search_rounded),
                  selectedIcon: Icon(Icons.manage_search_rounded),
                  label: 'Explore',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.animation_outlined),
                  selectedIcon: Icon(Icons.animation_rounded),
                  label: 'Anime',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: _saved.isNotEmpty,
                    label: Text('${_saved.length}'),
                    backgroundColor: red,
                    child: const Icon(Icons.bookmark_border_rounded),
                  ),
                  selectedIcon: const Icon(Icons.bookmark_rounded),
                  label: 'My List',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.download_outlined),
                  selectedIcon: Icon(Icons.download_rounded),
                  label: 'Downloads',
                ),
              ],
            ),
          ),
        ),
      );
}
