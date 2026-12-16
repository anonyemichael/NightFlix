import 'package:flutter/material.dart';

import '../backend/api.dart';
import '../theme.dart';

typedef ItemCallback = void Function(Map<String, dynamic> item);

String yearOf(Map<String, dynamic> item) {
  final raw = str(item['year']).isNotEmpty ? str(item['year']) : str(item['releaseInfo']);
  return raw.length >= 4 ? raw.substring(0, 4) : raw;
}

String ratingOf(Map<String, dynamic> item) {
  final value = double.tryParse(str(item['imdbRating']));
  return value == null || value <= 0 ? '' : value.toStringAsFixed(1);
}

String typeLabel(Map<String, dynamic> item) {
  switch (str(item['type']).toLowerCase()) {
    case 'series':
      return 'Series';
    case 'anime':
      return 'Anime';
    case 'movie':
      return 'Movie';
    default:
      final raw = str(item['type']).isEmpty ? str(item['format']) : str(item['type']);
      return raw.isEmpty ? 'Title' : raw[0].toUpperCase() + raw.substring(1).toLowerCase();
  }
}

String kindOf(Map<String, dynamic> item) {
  final type = str(item['type']).toLowerCase();
  if (type == 'series') return 'series';
  if (type == 'anime' || str(item['id']).startsWith('anilist:')) return 'anime';
  return 'movie';
}

InputDecoration nfInput(String hint, {IconData? icon, Widget? suffix}) => InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: muted),
      prefixIcon: icon == null ? null : Icon(icon, color: muted),
      suffixIcon: suffix,
      filled: true,
      fillColor: panel,
      contentPadding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: redSoft, width: 1.2),
      ),
    );

void showNfSnack(BuildContext context, String message, {SnackBarAction? action}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(message), action: action));
}

/// Network image with a fade-in, a dark placeholder and a graceful error state.
class NfImage extends StatelessWidget {
  final String url;
  final BoxFit fit;
  final Alignment alignment;
  final int? cacheWidth;
  final IconData icon;

  const NfImage(
    this.url, {
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.cacheWidth,
    this.icon = Icons.movie_outlined,
  });

  Widget _fallback() => Container(
        color: panel,
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white24, size: 34),
      );

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) return _fallback();
    return Stack(fit: StackFit.expand, children: [
      const ColoredBox(color: panel),
      Image.network(
        url,
        fit: fit,
        alignment: alignment,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, sync) => sync
            ? child
            : AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOut,
                child: child,
              ),
        errorBuilder: (_, __, ___) => _fallback(),
      ),
    ]);
  }
}

class ShimmerBox extends StatefulWidget {
  final double? width;
  final double? height;
  final double radius;
  const ShimmerBox({super.key, this.width, this.height, this.radius = 14});

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox> with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            gradient: LinearGradient(
              begin: Alignment(-1.6 + 3 * _controller.value, 0),
              end: Alignment(-0.6 + 3 * _controller.value, 0),
              colors: const [panel, panelHigh, panel],
            ),
          ),
        ),
      );
}

class RatingBadge extends StatelessWidget {
  final String rating;
  const RatingBadge(this.rating, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .66),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.star_rounded, color: gold, size: 14),
          const SizedBox(width: 3),
          Text(rating, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
        ]),
      );
}

class PosterCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final VoidCallback onTap;
  final double? width;
  final int? rank;
  final Widget? corner;
  final VoidCallback? onLongPress;

  const PosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.width,
    this.rank,
    this.corner,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final name = str(item['name']).isEmpty ? 'Untitled' : str(item['name']);
    final year = yearOf(item);
    final rating = ratingOf(item);
    final radius = BorderRadius.circular(14);
    final card = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Stack(fit: StackFit.expand, children: [
          ClipRRect(borderRadius: radius, child: NfImage(str(item['poster']), cacheWidth: 420)),
          DecoratedBox(decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: hairline))),
          if (rank != null)
            Positioned(
              left: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(9, 3, 11, 3),
                decoration: const BoxDecoration(
                  color: red,
                  borderRadius: BorderRadius.only(topRight: Radius.circular(12), bottomLeft: Radius.circular(14)),
                ),
                child: Text('$rank', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13)),
              ),
            ),
          if (rating.isNotEmpty) Positioned(left: 6, top: 6, child: RatingBadge(rating)),
          if (corner != null) Positioned(right: 2, top: 2, child: corner!),
          Positioned.fill(
            child: Material(
              color: Colors.transparent,
              child: InkWell(borderRadius: radius, onTap: onTap, onLongPress: onLongPress),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 8),
      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
      const SizedBox(height: 2),
      Text(year.isEmpty ? typeLabel(item) : '$year • ${typeLabel(item)}',
          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 12)),
    ]);
    final semantic = Semantics(
      button: true,
      label: '$name${year.isEmpty ? '' : ', $year'}${rating.isEmpty ? '' : ', rated $rating'}',
      child: card,
    );
    return width == null ? semantic : SizedBox(width: width, child: semantic);
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  const SectionHeader(this.title, {super.key, this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 8, 6),
        child: Row(children: [
          Expanded(
            child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: .2)),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(actionLabel!, style: const TextStyle(color: redSoft)),
                const Icon(Icons.chevron_right_rounded, color: redSoft, size: 20),
              ]),
            ),
        ]),
      );
}

/// A titled, horizontally scrolling row of posters.
class PosterRow extends StatelessWidget {
  final String title;
  final List<Map<String, dynamic>> items;
  final ItemCallback onOpen;
  final bool loading;
  final bool ranked;
  final String? actionLabel;
  final VoidCallback? onAction;

  const PosterRow({
    super.key,
    required this.title,
    required this.items,
    required this.onOpen,
    this.loading = false,
    this.ranked = false,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    if (!loading && items.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionHeader(title, actionLabel: actionLabel, onAction: onAction),
      SizedBox(
        height: 226,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          itemCount: loading ? 6 : items.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => loading
              ? const ShimmerBox(width: 122, radius: 14)
              : PosterCard(item: items[i], width: 122, rank: ranked ? i + 1 : null, onTap: () => onOpen(items[i])),
        ),
      ),
    ]);
  }
}

/// A poster grid sliver that adapts the column count to the screen width.
SliverPadding posterGridSliver(
  BuildContext context,
  List<Map<String, dynamic>> items,
  ItemCallback onOpen, {
  Widget Function(Map<String, dynamic> item)? cornerBuilder,
  bool ranked = false,
  EdgeInsets padding = const EdgeInsets.fromLTRB(16, 8, 16, 24),
}) {
  final width = MediaQuery.sizeOf(context).width;
  final columns = (width / 124).floor().clamp(3, 7);
  return SliverPadding(
    padding: padding,
    sliver: SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        childAspectRatio: .52,
        crossAxisSpacing: 12,
        mainAxisSpacing: 14,
      ),
      itemCount: items.length,
      itemBuilder: (_, i) => PosterCard(
        item: items[i],
        rank: ranked ? i + 1 : null,
        corner: cornerBuilder?.call(items[i]),
        onTap: () => onOpen(items[i]),
      ),
    ),
  );
}

SliverPadding gridSkeletonSliver(BuildContext context, {int count = 12}) {
  final width = MediaQuery.sizeOf(context).width;
  final columns = (width / 124).floor().clamp(3, 7);
  return SliverPadding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    sliver: SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        childAspectRatio: .52,
        crossAxisSpacing: 12,
        mainAxisSpacing: 14,
      ),
      itemCount: count,
      itemBuilder: (_, __) => const ShimmerBox(radius: 14),
    ),
  );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData actionIcon;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.actionIcon = Icons.refresh_rounded,
  });

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: panel,
                border: Border.all(color: hairline),
                boxShadow: [BoxShadow(color: red.withValues(alpha: .12), blurRadius: 30)],
              ),
              child: Icon(icon, color: Colors.white54, size: 38),
            ),
            const SizedBox(height: 18),
            Text(title, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center,
                style: const TextStyle(color: muted, fontSize: 14, height: 1.45)),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 20),
              FilledButton.icon(onPressed: onAction, icon: Icon(actionIcon), label: Text(actionLabel!)),
            ],
          ]),
        ),
      );
}

class NfChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  const NfChip({super.key, required this.label, required this.selected, required this.onTap, this.icon});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: label,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Material(
            color: selected ? red : panel,
            shape: StadiumBorder(side: BorderSide(color: selected ? red : hairline)),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (icon != null) ...[Icon(icon, size: 16, color: Colors.white), const SizedBox(width: 6)],
                  Text(label,
                      style: TextStyle(
                        color: selected ? Colors.white : Colors.white70,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      )),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Horizontal strip of chips.
class ChipStrip extends StatelessWidget {
  final List<String> values;
  final String selected;
  final ValueChanged<String> onSelected;
  final String Function(String)? labelOf;
  final EdgeInsets padding;

  const ChipStrip({
    super.key,
    required this.values,
    required this.selected,
    required this.onSelected,
    this.labelOf,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: padding,
          itemCount: values.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) => Center(
            child: NfChip(
              label: labelOf == null ? values[i] : labelOf!(values[i]),
              selected: values[i] == selected,
              onTap: () => onSelected(values[i]),
            ),
          ),
        ),
      );
}

class Pill extends StatelessWidget {
  final String text;
  final IconData? icon;
  final Color? iconColor;
  const Pill(this.text, {super.key, this.icon, this.iconColor});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: hairline),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 14, color: iconColor ?? Colors.white70), const SizedBox(width: 5)],
          Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}

/// Round translucent icon button that stays readable on top of artwork.
class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  const GlassIconButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.color});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(4),
        child: Material(
          color: Colors.black.withValues(alpha: .45),
          shape: const CircleBorder(side: BorderSide(color: hairline)),
          clipBehavior: Clip.antiAlias,
          child: IconButton(
            tooltip: tooltip,
            onPressed: onPressed,
            iconSize: 22,
            icon: Icon(icon, color: color ?? Colors.white),
          ),
        ),
      );
}

/// Page title block used by the tabs that don't have a hero.
class PageHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Widget> actions;
  const PageHeader({super.key, required this.title, required this.subtitle, this.actions = const []});

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(18, MediaQuery.paddingOf(context).top + 14, 8, 10),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: .2)),
              const SizedBox(height: 2),
              Text(subtitle, style: const TextStyle(color: muted, fontSize: 14)),
            ]),
          ),
          ...actions,
        ]),
      );
}

class BrandMark extends StatelessWidget {
  final double size;
  const BrandMark({super.key, this.size = 34});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .3),
          border: Border.all(color: hairline),
          boxShadow: [BoxShadow(color: red.withValues(alpha: .25), blurRadius: 14)],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size * .28),
          child: Image.asset(
            'assets/branding/app_icon.png',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const ColoredBox(
              color: red,
              child: Icon(Icons.play_arrow_rounded, color: Colors.white),
            ),
          ),
        ),
      );
}
