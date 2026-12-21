import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/common.dart';

class MyListScreen extends StatefulWidget {
  final List<Map<String, dynamic>> saved;
  final ItemCallback onOpen;
  final ItemCallback onToggleSave;
  final VoidCallback onExplore;

  const MyListScreen({
    super.key,
    required this.saved,
    required this.onOpen,
    required this.onToggleSave,
    required this.onExplore,
  });

  @override
  State<MyListScreen> createState() => _MyListScreenState();
}

class _MyListScreenState extends State<MyListScreen> {
  static const filters = ['all', 'movie', 'series', 'anime'];
  static const labels = {'all': 'All', 'movie': 'Movies', 'series': 'Series', 'anime': 'Anime'};
  String _filter = 'all';

  List<Map<String, dynamic>> get _visible =>
      _filter == 'all' ? widget.saved : widget.saved.where((e) => kindOf(e) == _filter).toList();

  Widget _removeButton(Map<String, dynamic> item) => Padding(
        padding: const EdgeInsets.all(4),
        child: Material(
          color: Colors.black.withValues(alpha: .6),
          shape: const CircleBorder(side: BorderSide(color: hairline)),
          clipBehavior: Clip.antiAlias,
          child: IconButton(
            tooltip: 'Remove from My List',
            onPressed: () => widget.onToggleSave(item),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            iconSize: 20,
            icon: const Icon(Icons.bookmark_remove_rounded, color: Colors.white),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final count = widget.saved.length;
    final visible = _visible;
    return CustomScrollView(physics: const BouncingScrollPhysics(), slivers: [
      SliverToBoxAdapter(
        child: PageHeader(
          title: 'My List',
          subtitle: count == 0 ? 'Your personal watchlist' : '$count saved ${count == 1 ? 'title' : 'titles'}',
        ),
      ),
      if (count == 0)
        SliverFillRemaining(
          hasScrollBody: false,
          child: EmptyState(
            icon: Icons.bookmark_add_outlined,
            title: 'Your list is empty',
            message: 'Tap “My List” on any movie, series or anime and it will wait for you here.',
            actionLabel: 'Find something to watch',
            actionIcon: Icons.travel_explore_rounded,
            onAction: widget.onExplore,
          ),
        )
      else ...[
        SliverToBoxAdapter(
          child: ChipStrip(
            values: filters,
            selected: _filter,
            labelOf: (f) => labels[f] ?? f,
            onSelected: (v) => setState(() => _filter = v),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
        if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.filter_list_off_rounded,
              title: 'Nothing here yet',
              message: 'You have no ${labels[_filter]!.toLowerCase()} saved. Try another filter.',
            ),
          )
        else
          posterGridSliver(
            context,
            visible,
            widget.onOpen,
            cornerBuilder: _removeButton,
          ),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 16)),
    ]);
  }
}
