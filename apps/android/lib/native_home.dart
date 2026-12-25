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
      case downloadsTab:
        return DownloadsScreen(
          request: apiRequest,
          enabled: _live,
          active: _tab == downloadsTab,
          onBrowse: () => _select(exploreTab),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final desktop = constraints.maxWidth >= 900;
    return PopScope(
        // Back from any other tab returns to Home before leaving the app.
        canPop: _tab == homeTab,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _select(homeTab);
        },
        child: Scaffold(
          backgroundColor: bg,
          extendBody: false,
          body: Row(children: [
            if (desktop) _DesktopNavigation(selectedIndex: _tab, savedCount: _saved.length,
              onSelected: _select, onSettings: _openSettings),
            Expanded(child: IndexedStack(index: _tab,
              children: [for (var i = 0; i < 5; i++) _screen(i)])),
          ]),
          bottomNavigationBar: desktop ? null : _NightFlixNavigationBar(
            selectedIndex: _tab,
            savedCount: _saved.length,
            onSelected: _select,
          ),
        ),
      );
  });
}

class _DesktopNavigation extends StatelessWidget {
  final int selectedIndex, savedCount;
  final ValueChanged<int> onSelected;
  final VoidCallback onSettings;
  const _DesktopNavigation({required this.selectedIndex, required this.savedCount,
    required this.onSelected, required this.onSettings});
  static const items = <({String label, IconData icon})>[
    (label:'Home', icon:Icons.home_rounded), (label:'Explore', icon:Icons.travel_explore_rounded),
    (label:'Anime', icon:Icons.movie_filter_rounded), (label:'My List', icon:Icons.bookmark_rounded),
    (label:'Downloads', icon:Icons.file_download_rounded),
  ];
  @override Widget build(BuildContext context) => Container(width:228,
    decoration: BoxDecoration(color:const Color(0xFF11131B), border:Border(right:BorderSide(color:Colors.white.withValues(alpha:.07)))),
    child: SafeArea(child: Column(crossAxisAlignment:CrossAxisAlignment.stretch, children:[
      const Padding(padding:EdgeInsets.fromLTRB(24,26,16,30), child:Text('NIGHTFLIX',style:TextStyle(color:Colors.white,fontSize:19,fontWeight:FontWeight.w900,letterSpacing:2))),
      for(var i=0;i<items.length;i++) Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:3), child: ListTile(
        selected:selectedIndex==i, shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12)),
        selectedTileColor:red.withValues(alpha:.15), leading:Icon(items[i].icon,color:selectedIndex==i?red:Colors.white60),
        title:Text(items[i].label,style:TextStyle(color:selectedIndex==i?Colors.white:Colors.white70,fontWeight:selectedIndex==i?FontWeight.w700:FontWeight.w500)),
        trailing:i==3&&savedCount>0?Text('$savedCount',style:const TextStyle(color:Colors.white54)):null,
        onTap:()=>onSelected(i))),
      const Spacer(), ListTile(leading:const Icon(Icons.settings_outlined,color:Colors.white60),title:const Text('Settings',style:TextStyle(color:Colors.white70)),onTap:onSettings),
      const SizedBox(height:12),
    ])));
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
    (label: 'Downloads', icon: Icons.file_download_outlined, activeIcon: Icons.file_download_rounded),
  ];

  // Concentric geometry: outer radius (28) - uniform padding (5) = inner pill radius (23)
  static const double _outerRadius = 28;
  static const double _inset = 5;
  static const double _innerRadius = _outerRadius - _inset;
  static const double _barHeight = 66;

  @override
  Widget build(BuildContext context) {
    final safeIndex = selectedIndex.clamp(0, _items.length - 1);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      child: Container(
        height: _barHeight,
        decoration: BoxDecoration(
          color: const Color(0xFF161822),
          borderRadius: BorderRadius.circular(_outerRadius),
          border: Border.all(color: Colors.white.withValues(alpha: .08), width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .38),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_outerRadius),
          child: Material(
            color: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(_inset),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final itemWidth = constraints.maxWidth / _items.length;
                  return Stack(
                    children: [
                      // Single smooth sliding active indicator pill (concentric with outer capsule)
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        left: itemWidth * safeIndex,
                        top: 0,
                        bottom: 0,
                        width: itemWidth,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: red.withValues(alpha: .18),
                            borderRadius: BorderRadius.circular(_innerRadius),
                            border: Border.all(
                              color: red.withValues(alpha: .34),
                              width: 0.9,
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < _items.length; i++)
                            Expanded(
                              child: _NavigationItem(
                                item: _items[i],
                                selected: safeIndex == i,
                                count: i == 3 ? savedCount : 0,
                                radius: _innerRadius,
                                onTap: () => onSelected(i),
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  final ({String label, IconData icon, IconData activeIcon}) item;
  final bool selected;
  final int count;
  final double radius;
  final VoidCallback onTap;

  const _NavigationItem({
    required this.item,
    required this.selected,
    required this.count,
    required this.radius,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = redSoft;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        splashColor: red.withValues(alpha: .14),
        highlightColor: red.withValues(alpha: .07),
        hoverColor: Colors.white.withValues(alpha: .05),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedScale(
                    scale: selected ? 1.06 : 1.0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      selected ? item.activeIcon : item.icon,
                      size: 22,
                      color: selected ? activeColor : const Color(0xFF9399A8),
                    ),
                  ),
                  if (count > 0)
                    Positioned(
                      right: -9,
                      top: -6,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 15, minHeight: 15),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: red,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF161822), width: 1.4),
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
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  style: TextStyle(
                    color: selected ? Colors.white : const Color(0xFF9399A8),
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    letterSpacing: .1,
                  ),
                  child: Text(item.label, maxLines: 1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
