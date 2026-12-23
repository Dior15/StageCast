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
class HomeVideoShelf extends StatefulWidget {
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
    this.canLoadMore = false,
    this.isLoadingMore = false,
    this.loadMoreError,
    this.onLoadMore,
  });

  final String title;
  final String defaultChipLabel;
  final Color? defaultChipAccent;
  final List<HomeShelfCardData> items;
  final bool isLoading;
  final String? errorMessage;
  final String? emptyMessage;
  final bool canLoadMore;
  final bool isLoadingMore;
  final String? loadMoreError;
  final FocusNode rowFocusNode;
  final FocusNode firstItemFocusNode;
  final Set<String> queuedVideoIds;
  final ValueChanged<HomeShelfCardData> onItemPressed;
  final VoidCallback? onRetry;
  final VoidCallback? onLoadMore;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;

  @override
  State<HomeVideoShelf> createState() => HomeVideoShelfState();
}

class HomeVideoShelfState extends State<HomeVideoShelf> {
  static const double _kRailHeight = 206.0;
  static const double _kCardWidth = 232.0;
  static const double _kLoadMoreCardWidth = 168.0;
  static const double _kThumbHeight = 114.0;
  static const double _kHorizontalPadding = 8.0;
  static const double _kItemGap = 12.0;

  final ScrollController _scrollController = ScrollController();
  final List<FocusNode> _extraFocusNodes = <FocusNode>[];
  late final FocusNode _loadMoreFocusNode;
  int? _pendingFocusIndexAfterLoadMore;

  bool get _showLoadMoreTile =>
      widget.onLoadMore != null &&
      (widget.canLoadMore ||
          widget.isLoadingMore ||
          widget.loadMoreError != null);

  @override
  void initState() {
    super.initState();
    _loadMoreFocusNode = FocusNode(debugLabel: '${widget.title}:LoadMore');
    _syncExtraFocusNodes();
  }

  @override
  void didUpdateWidget(covariant HomeVideoShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncExtraFocusNodes();
    if (_pendingFocusIndexAfterLoadMore != null &&
        widget.items.length > _pendingFocusIndexAfterLoadMore!) {
      final int targetIndex = _pendingFocusIndexAfterLoadMore!;
      _pendingFocusIndexAfterLoadMore = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || targetIndex >= widget.items.length) return;
        final FocusNode target = _focusNodeForIndex(targetIndex);
        if (target.canRequestFocus && target.context != null) {
          target.requestFocus();
        }
      });
    } else if (oldWidget.isLoadingMore && !widget.isLoadingMore) {
      _pendingFocusIndexAfterLoadMore = null;
      if (!_showLoadMoreTile &&
          _loadMoreFocusNode.hasFocus &&
          widget.items.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || widget.items.isEmpty) return;
          final FocusNode last = _focusNodeForIndex(widget.items.length - 1);
          if (last.canRequestFocus && last.context != null) {
            last.requestFocus();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _loadMoreFocusNode.dispose();
    for (final FocusNode node in _extraFocusNodes) {
      node.dispose();
    }
    _extraFocusNodes.clear();
    super.dispose();
  }

  void _handleLoadMorePressed() {
    if (widget.isLoadingMore || widget.onLoadMore == null) return;
    _pendingFocusIndexAfterLoadMore = widget.items.length;
    widget.onLoadMore!.call();
  }

  void _syncExtraFocusNodes() {
    final int needed = (widget.items.length - 1).clamp(0, 10000);
    while (_extraFocusNodes.length < needed) {
      final int idx = _extraFocusNodes.length + 1;
      _extraFocusNodes.add(
        FocusNode(debugLabel: '${widget.title}:$idx'),
      );
    }
    while (_extraFocusNodes.length > needed) {
      _extraFocusNodes.removeLast().dispose();
    }
  }

  FocusNode _focusNodeForIndex(int index) {
    if (index == 0) return widget.firstItemFocusNode;
    return _extraFocusNodes[index - 1];
  }

  /// Scrolls horizontally to bring [videoId] into view and requests D-pad focus
  /// on that card. Returns `true` if a matching card was found in this shelf.
  bool focusVideo(String videoId, {String? singerName}) {
    int index = -1;
    if (singerName != null) {
      index = widget.items.indexWhere(
        (HomeShelfCardData item) =>
            item.track.videoId == videoId && item.singerName == singerName,
      );
    }
    if (index == -1) {
      index = widget.items.indexWhere(
        (HomeShelfCardData item) => item.track.videoId == videoId,
      );
    }
    if (index == -1) return false;

    _syncExtraFocusNodes();
    final FocusNode target = _focusNodeForIndex(index);

    if (_scrollController.hasClients) {
      final double cardCenter =
          _kHorizontalPadding + index * (_kCardWidth + _kItemGap) + _kCardWidth / 2;
      final double targetOffset =
          (cardCenter - _scrollController.position.viewportDimension / 2)
              .clamp(0.0, _scrollController.position.maxScrollExtent);
      _scrollController.jumpTo(targetOffset);
    }

    if (target.canRequestFocus && target.context != null) {
      target.requestFocus();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && target.canRequestFocus && target.context != null) {
          target.requestFocus();
        }
      });
    }
    return true;
  }

  bool _moveHorizontal({required bool forward}) {
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    final List<FocusNode> nodes = widget.rowFocusNode.traversalDescendants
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
      widget.onMoveUp();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      widget.onMoveDown();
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
    final Color chipAccent = widget.defaultChipAccent ?? theme.textMuted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              widget.title,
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
                color: widget.defaultChipAccent != null
                    ? theme.focusSurface
                    : theme.stageSurfaceElevated,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: widget.defaultChipAccent != null
                      ? theme.selectedBorder
                      : theme.hudBorder,
                  width: 1.0,
                ),
              ),
              child: Text(
                widget.defaultChipLabel,
                style: TextStyle(
                  color: chipAccent,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            if (widget.isLoading && widget.items.isNotEmpty) ...<Widget>[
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
    if (widget.isLoading && widget.items.isEmpty) {
      return SizedBox(
        height: _kRailHeight,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(
            vertical: 8,
            horizontal: _kHorizontalPadding,
          ),
          itemCount: 4,
          separatorBuilder: (_, _) => const SizedBox(width: _kItemGap),
          itemBuilder: (_, _) => _buildPlaceholderCard(theme),
        ),
      );
    }

    if (widget.errorMessage != null && widget.items.isEmpty) {
      return Focus(
        focusNode: widget.rowFocusNode,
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
                    widget.errorMessage!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.onRetry != null) ...<Widget>[
                  const SizedBox(width: 14),
                  TvFocusButton(
                    focusNode: widget.firstItemFocusNode,
                    label: 'Retry',
                    icon: Icons.refresh_rounded,
                    variant: TvButtonVariant.primary,
                    compact: true,
                    onPressed: widget.onRetry,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (widget.items.isEmpty && !_showLoadMoreTile) {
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
                  widget.emptyMessage ?? 'No videos available right now.',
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

    _syncExtraFocusNodes();
    final bool showLoadMore = _showLoadMoreTile;

    return Focus(
      focusNode: widget.rowFocusNode,
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: _handleRowKeyEvent,
      child: SizedBox(
        height: _kRailHeight,
        child: ListView.separated(
          controller: _scrollController,
          scrollDirection: Axis.horizontal,
          cacheExtent: 2000,
          padding: const EdgeInsets.symmetric(
            vertical: 8,
            horizontal: _kHorizontalPadding,
          ),
          itemCount: widget.items.length + (showLoadMore ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(width: _kItemGap),
          itemBuilder: (BuildContext context, int index) {
            if (index == widget.items.length) {
              return _buildLoadMoreCard(theme);
            }
            final HomeShelfCardData item = widget.items[index];
            final bool isInQueue =
                widget.queuedVideoIds.contains(item.track.videoId);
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
                focusNode: _focusNodeForIndex(index),
                onPressed: () => widget.onItemPressed(item),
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

  Widget _buildLoadMoreCard(StageTheme theme) {
    final FocusNode focusNode =
        widget.items.isEmpty ? widget.firstItemFocusNode : _loadMoreFocusNode;
    final bool hasError =
        !widget.isLoadingMore && widget.loadMoreError != null;

    return SizedBox(
      width: _kLoadMoreCardWidth,
      child: TvFocusCard(
        focusNode: focusNode,
        onPressed: widget.isLoadingMore ? null : _handleLoadMorePressed,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (widget.isLoadingMore) ...<Widget>[
              SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  color: theme.focusAccent,
                  strokeWidth: 2.8,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Loading...',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ] else if (hasError) ...<Widget>[
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: theme.stageSurface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: theme.statusRed,
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  Icons.refresh_rounded,
                  color: theme.statusRed,
                  size: 26,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Retry',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.loadMoreError!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: theme.textSecondary,
                  fontSize: 11,
                  height: 1.2,
                ),
              ),
            ] else ...<Widget>[
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: theme.focusSurface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: theme.selectedBorder,
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  Icons.add_rounded,
                  color: theme.focusAccent,
                  size: 28,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Load More',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'More videos',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textSecondary,
                  fontSize: 11.5,
                ),
              ),
            ],
          ],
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
