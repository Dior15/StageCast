import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_focus_card.dart';
import '../../data/youtube/stream_extractor.dart';

/// Display and playback payload for a single card in a [HomeVideoShelf].
@immutable
class HomeShelfCardData {
  const HomeShelfCardData({
    required this.track,
    required this.badgeLabel,
    required this.subtitle,
    required this.defaultLyricsEnabled,
    this.badgeAccent,
    this.secondaryBadge,
    this.singerName = 'Host',
  });

  final YoutubeTrack track;
  final String badgeLabel;
  final Color? badgeAccent;
  final String subtitle;
  final String? secondaryBadge;
  final String singerName;
  final bool defaultLyricsEnabled;
}

/// Reusable horizontal 10-foot video shelf used on the Idle Home page.
///
/// Enforces `cacheWidth: 320` on thumbnails, static loading placeholders (no
/// idle animations), zero `BackdropFilter`/`Opacity` layers, unclipped `1.04x`
/// focus scaling, and row-isolated horizontal D-pad traversal.
class HomeVideoShelf extends StatelessWidget {
  const HomeVideoShelf({
    super.key,
    required this.title,
    required this.defaultChipLabel,
    required this.items,
    required this.rowFocusNode,
    required this.firstItemFocusNode,
    required this.queuedVideoIds,
    required this.onItemPressed,
    required this.onMoveUp,
    required this.onMoveDown,
    this.defaultChipAccent,
    this.isLoading = false,
    this.errorMessage,
    this.emptyMessage,
    this.onRetry,
  });

  final String title;
  final String defaultChipLabel;
  final Color? defaultChipAccent;
  final List<HomeShelfCardData> items;
  final bool isLoading;
  final String? errorMessage;
  final String? emptyMessage;
  final FocusNode rowFocusNode;
  final FocusNode firstItemFocusNode;
  final Set<String> queuedVideoIds;
  final ValueChanged<HomeShelfCardData> onItemPressed;
  final VoidCallback? onRetry;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;

  static const double _kRailHeight = 206.0;
  static const double _kCardWidth = 232.0;
  static const double _kThumbHeight = 114.0;

  bool _moveHorizontal({required bool forward}) {
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    final List<FocusNode> nodes = rowFocusNode.traversalDescendants
        .where((FocusNode n) => n.canRequestFocus && !n.skipTraversal)
        .toList()
      ..sort((FocusNode a, FocusNode b) => a.rect.left.compareTo(b.rect.left));
    if (nodes.isEmpty) return false;
    final int idx = primary == null ? -1 : nodes.indexOf(primary);
    if (idx == -1) {
      (forward ? nodes.first : nodes.last).requestFocus();
      return true;
    }
    final int targetIdx = forward ? idx + 1 : idx - 1;
    if (targetIdx >= 0 && targetIdx < nodes.length) {
      nodes[targetIdx].requestFocus();
    }
    return true;
  }

  KeyEventResult _handleRowKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      onMoveUp();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      onMoveDown();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _moveHorizontal(forward: false);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _moveHorizontal(forward: true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final Color chipAccent = defaultChipAccent ?? theme.textMuted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              title,
              style: TextStyle(
                color: theme.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.9,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: defaultChipAccent != null
                    ? theme.focusSurface
                    : theme.stageSurfaceElevated,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: defaultChipAccent != null
                      ? theme.selectedBorder
                      : theme.hudBorder,
                  width: 1.0,
                ),
              ),
              child: Text(
                defaultChipLabel,
                style: TextStyle(
                  color: chipAccent,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            if (isLoading && items.isNotEmpty) ...<Widget>[
              const SizedBox(width: 8),
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  color: theme.focusAccent,
                  strokeWidth: 2.0,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        _buildBody(theme),
      ],
    );
  }

  Widget _buildBody(StageTheme theme) {
    if (isLoading && items.isEmpty) {
      return SizedBox(
        height: _kRailHeight,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
          itemCount: 4,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, _) => _buildPlaceholderCard(theme),
        ),
      );
    }

    if (errorMessage != null && items.isEmpty) {
      return Focus(
        focusNode: rowFocusNode,
        skipTraversal: true,
        canRequestFocus: false,
        onKeyEvent: _handleRowKeyEvent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Container(
            height: 112,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: theme.stageSurfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.statusRed, width: 1.2),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.cloud_off_rounded,
                  color: theme.statusRed,
                  size: 26,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    errorMessage!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (onRetry != null) ...<Widget>[
                  const SizedBox(width: 14),
                  TvFocusButton(
                    focusNode: firstItemFocusNode,
                    label: 'Retry',
                    icon: Icons.refresh_rounded,
                    variant: TvButtonVariant.primary,
                    compact: true,
                    onPressed: onRetry,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Container(
          height: 84,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: theme.stageSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.hudBorder, width: 1.0),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.history_rounded,
                color: theme.textMuted,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  emptyMessage ?? 'No videos available right now.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.textMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Focus(
      focusNode: rowFocusNode,
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: _handleRowKeyEvent,
      child: SizedBox(
        height: _kRailHeight,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          cacheExtent: 2000,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (BuildContext context, int index) {
            final HomeShelfCardData item = items[index];
            final bool isInQueue = queuedVideoIds.contains(item.track.videoId);
            final String badgeText = isInQueue ? 'IN QUEUE' : item.badgeLabel;
            final Color badgeBorder = isInQueue
                ? theme.focusAccent
                : (item.badgeAccent ?? theme.hudBorderStrong);
            final Color badgeFg = isInQueue
                ? theme.focusAccent
                : (item.badgeAccent ?? theme.textPrimary);

            return SizedBox(
              width: _kCardWidth,
              child: TvFocusCard(
                focusNode: index == 0 ? firstItemFocusNode : null,
                onPressed: () => onItemPressed(item),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(
                      height: _kThumbHeight,
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          Image.network(
                            item.track.thumbnailUrl,
                            cacheWidth: kThumbnailCacheWidth,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => ColoredBox(
                              color: theme.thumbnailFallbackColor,
                              child: Center(
                                child: Icon(
                                  Icons.music_video_rounded,
                                  color: theme.textMuted,
                                  size: 30,
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 6,
                            top: 6,
                            right: 6,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isInQueue
                                        ? theme.focusSurface.withAlpha(235)
                                        : const Color(0xD9080B12),
                                    borderRadius: BorderRadius.circular(5),
                                    border: Border.all(
                                      color: badgeBorder,
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Text(
                                    badgeText,
                                    style: TextStyle(
                                      color: badgeFg,
                                      fontSize: 9.0,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                                if (item.secondaryBadge != null) ...<Widget>[
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme.focusSurface.withAlpha(235),
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(
                                          color: theme.selectedBorder,
                                          width: 1.0,
                                        ),
                                      ),
                                      child: Text(
                                        item.secondaryBadge!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: theme.focusAccent,
                                          fontSize: 9.0,
                                          fontWeight: FontWeight.w800,
                                          fontFeatures: const <FontFeature>[
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (item.track.durationSec > 0)
                            Positioned(
                              right: 6,
                              bottom: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xD9080B12),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  formatDurationSec(item.track.durationSec),
                                  style: const TextStyle(
                                    color: Color(0xFFF3F7FF),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              item.track.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                height: 1.18,
                              ),
                            ),
                            Text(
                              item.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.textSecondary,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPlaceholderCard(StageTheme theme) {
    return Container(
      width: _kCardWidth,
      decoration: BoxDecoration(
        color: theme.stageSurfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.hudBorder, width: 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            height: _kThumbHeight,
            color: theme.thumbnailFallbackColor,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Container(
                    height: 12,
                    width: 170,
                    decoration: BoxDecoration(
                      color: theme.thumbnailFallbackColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  Container(
                    height: 10,
                    width: 110,
                    decoration: BoxDecoration(
                      color: theme.thumbnailFallbackColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
