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
import 'screens/omnisave_screen.dart';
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
  static const homeTab = 0, exploreTab = 1, animeTab = 2, listTab = 3, downloadsTab = 4, omniSaveTab = 5;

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
      case downloadsTab:
        return DownloadsScreen(
          request: apiRequest,
          enabled: _live,
          active: _tab == downloadsTab,
          onBrowse: () => _select(exploreTab),
        );
      case omniSaveTab:
        return OmniSaveScreen(request: apiRequest, enabled: _live);
      default:
        return const SizedBox.shrink();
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
            children: [for (var i = 0; i < 6; i++) _screen(i)],
          ),
          bottomNavigationBar: _NightFlixNavigationBar(
            selectedIndex: _tab,
            savedCount: _saved.length,
            onSelected: _select,
          ),
        ),
      );
}


class _NightFlixNavigationBar extends StatelessWidget {
  final int selectedIndex;
  final int savedCount;
  final ValueChanged<int> onSelected;

  const _NightFlixNavigationBar({
    required this.selectedIndex,
    required this.savedCount,
    required this.onSelected,
  });

  static const _items = <({String label, IconData icon, IconData activeIcon})>[
    (label: 'Home', icon: Icons.home_outlined, activeIcon: Icons.home_rounded),
    (label: 'Explore', icon: Icons.travel_explore_outlined, activeIcon: Icons.travel_explore_rounded),
    (label: 'Anime', icon: Icons.movie_filter_outlined, activeIcon: Icons.movie_filter_rounded),
    (label: 'My List', icon: Icons.bookmark_border_rounded, activeIcon: Icons.bookmark_rounded),
    (label: 'Downloads', icon: Icons.file_download_outlined, activeIcon: Icons.file_download_done_rounded),
    (label: 'OmniSave', icon: Icons.bookmark_add_outlined, activeIcon: Icons.bookmark_add_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 7, 12, 8),
      child: Container(
        height: 68,
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFF171A23),
          borderRadius: BorderRadius.circular(23),
          border: Border.all(color: Colors.white.withValues(alpha: .075)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .32),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          children: [
            for (var i = 0; i < _items.length; i++)
              Expanded(
                child: _NavigationItem(
                  item: _items[i],
                  selected: selectedIndex == i,
                  count: i == 3 ? savedCount : 0,
                  onTap: () => onSelected(i),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  final ({String label, IconData icon, IconData activeIcon}) item;
  final bool selected;
  final int count;
  final VoidCallback onTap;

  const _NavigationItem({
    required this.item,
    required this.selected,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = const Color(0xFFFF4651);
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: Tooltip(
        message: item.label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: selected ? activeColor.withValues(alpha: .13) : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      selected ? item.activeIcon : item.icon,
                      size: selected ? 25 : 23,
                      color: selected ? activeColor : const Color(0xFF9298A7),
                    ),
                    if (count > 0)
                      Positioned(
                        right: -10,
                        top: -7,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 15, minHeight: 15),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: activeColor,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF171A23), width: 1.4),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            count > 99 ? '99+' : '$count',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  style: TextStyle(
                    color: selected ? Colors.white : const Color(0xFF9298A7),
                    fontSize: 10,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    letterSpacing: .15,
                  ),
                  child: Text(item.label, maxLines: 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
