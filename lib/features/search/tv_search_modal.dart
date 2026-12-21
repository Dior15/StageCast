import 'package:flutter/material.dart' hide SearchController;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_focus_card.dart';
import '../../data/youtube/stream_extractor.dart';
import '../queue/queue_controller.dart';
import 'search_controller.dart';

const List<String> _kSuggestedSearches = <String>[
  'Bohemian Rhapsody',
  'Mr Brightside',
  'Sweet Caroline',
  'Dont Stop Believin',
  'Shallow',
  'I Want It That Way',
];

enum _TrackPickAction { playNow, addToQueue, playNext }

/// Full-screen D-pad navigable TV YouTube search modal with voice-to-text
/// TextField support, karaoke toggle (ON by default), 10-foot readable 2-row
/// horizontal card grid, and vertical TV action dialog.
class TvSearchModal extends ConsumerStatefulWidget {
  const TvSearchModal({
    super.key,
    required this.onClose,
    required this.onToast,
    this.initialQuery,
  });

  final VoidCallback onClose;
  final void Function(String message) onToast;
  final String? initialQuery;

  @override
  ConsumerState<TvSearchModal> createState() => _TvSearchModalState();
}

class _TvSearchModalState extends ConsumerState<TvSearchModal> {
  late final TextEditingController _queryController;
  final FocusNode _searchFieldFocusNode =
      FocusNode(debugLabel: 'TvSearchTextField');
  final FocusNode _karaokeToggleFocusNode =
      FocusNode(debugLabel: 'TvSearchKaraokeToggle');
  final FocusNode _searchBtnFocusNode =
      FocusNode(debugLabel: 'TvSearchSubmitBtn');
  final FocusNode _closeBtnFocusNode =
      FocusNode(debugLabel: 'TvSearchCloseBtn');
  final FocusNode _firstResultFocusNode =
      FocusNode(debugLabel: 'TvSearchFirstResult');
  final FocusNode _firstSuggestionFocusNode =
      FocusNode(debugLabel: 'TvSearchFirstSuggestion');
  final FocusNode _retrySearchFocusNode =
      FocusNode(debugLabel: 'TvSearchRetry');
  bool _fieldFocused = false;
  bool _autoFocusFirstResultOnLoad = false;

  @override
  void initState() {
    super.initState();
    final String initial = widget.initialQuery?.trim() ?? '';
    _queryController = TextEditingController(text: initial);
    _searchFieldFocusNode.addListener(_onFieldFocusChange);

    if (initial.isNotEmpty) {
      _autoFocusFirstResultOnLoad = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(searchControllerProvider.notifier).search(initial);
        }
      });
    }
  }

  void _onFieldFocusChange() {
    if (_fieldFocused != _searchFieldFocusNode.hasFocus) {
      setState(() => _fieldFocused = _searchFieldFocusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _searchFieldFocusNode.removeListener(_onFieldFocusChange);
    _searchFieldFocusNode.dispose();
    _karaokeToggleFocusNode.dispose();
    _searchBtnFocusNode.dispose();
    _closeBtnFocusNode.dispose();
    _firstResultFocusNode.dispose();
    _firstSuggestionFocusNode.dispose();
    _retrySearchFocusNode.dispose();
    _queryController.dispose();
    super.dispose();
  }

  bool _focusNodeIfAttached(FocusNode node) {
    if (node.canRequestFocus && node.context != null) {
      node.requestFocus();
      return true;
    }
    return false;
  }

  bool _focusResultsBody() {
    return _focusNodeIfAttached(_firstResultFocusNode) ||
        _focusNodeIfAttached(_retrySearchFocusNode) ||
        _focusNodeIfAttached(_firstSuggestionFocusNode);
  }

  void _submitSearch([String? overrideQuery]) {
    final String query = (overrideQuery ?? _queryController.text).trim();
    if (overrideQuery != null) {
      _queryController.text = query;
    }
    ref.read(searchControllerProvider.notifier).search(query);
  }

  Future<void> _onTrackSelected(YoutubeTrack track) async {
    final StageTheme theme = StageTheme.of(context);
    final bool isIdle = ref.read(stageControllerProvider).isIdle;

    final _TrackPickAction? action = await showDialog<_TrackPickAction>(
      context: context,
      barrierColor: const Color(0xBD000000),
      builder: (BuildContext dialogContext) {
        return Theme(
          data: theme.toThemeData(),
          child: Dialog(
            backgroundColor: theme.hudSurfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: theme.hudBorderStrong, width: 1.5),
            ),
            child: SizedBox(
              width: 420,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 108,
                            height: 61,
                            child: Image.network(
                              track.thumbnailUrl,
                              cacheWidth: kThumbnailCacheWidth,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => ColoredBox(
                                color: theme.thumbnailFallbackColor,
                                child: Icon(
                                  Icons.music_note_rounded,
                                  color: theme.textMuted,
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                track.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: theme.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${track.channelName}  •  ${formatDurationSec(track.durationSec)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: theme.textSecondary,
                                  fontSize: 12.5,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    TvFocusButton(
                      label: 'Play Now',
                      subtitle: 'Start immediately on the TV stage',
                      icon: Icons.play_arrow_rounded,
                      variant: isIdle
                          ? TvButtonVariant.primary
                          : TvButtonVariant.secondary,
                      autofocus: isIdle,
                      selected: isIdle,
                      expand: true,
                      onPressed: () => Navigator.of(dialogContext)
                          .pop(_TrackPickAction.playNow),
                    ),
                    const SizedBox(height: 8),
                    TvFocusButton(
                      label: 'Add to Queue',
                      subtitle: 'Place at the end of Up Next',
                      icon: Icons.queue_music_rounded,
                      variant: !isIdle
                          ? TvButtonVariant.primary
                          : TvButtonVariant.secondary,
                      autofocus: !isIdle,
                      selected: !isIdle,
                      expand: true,
                      onPressed: () => Navigator.of(dialogContext)
                          .pop(_TrackPickAction.addToQueue),
                    ),
                    const SizedBox(height: 8),
                    TvFocusButton(
                      label: 'Play Next',
                      subtitle: 'Sing right after the current track',
                      icon: Icons.playlist_play_rounded,
                      variant: TvButtonVariant.secondary,
                      expand: true,
                      onPressed: () => Navigator.of(dialogContext)
                          .pop(_TrackPickAction.playNext),
                    ),
                    const SizedBox(height: 8),
                    TvFocusButton(
                      label: 'Cancel',
                      variant: TvButtonVariant.subtle,
                      compact: true,
                      expand: true,
                      onPressed: () => Navigator.of(dialogContext).pop(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;

    final StageController stageController =
        ref.read(stageControllerProvider.notifier);

    switch (action) {
      case _TrackPickAction.playNow:
        widget.onToast('Loading ${track.title}');
        widget.onClose();
        await stageController.playNow(track);
      case _TrackPickAction.addToQueue:
        final bool wasIdle = ref.read(stageControllerProvider).isIdle;
        await stageController.enqueue(track);
        widget.onToast(
          wasIdle ? 'Loading ${track.title}' : 'Added to queue',
        );
        if (wasIdle && mounted) {
          widget.onClose();
        }
      case _TrackPickAction.playNext:
        final bool wasIdle = ref.read(stageControllerProvider).isIdle;
        await stageController.playNext(track);
        widget.onToast(
          wasIdle ? 'Loading ${track.title}' : 'Queued next',
        );
        if (wasIdle && mounted) {
          widget.onClose();
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SearchState>(searchControllerProvider,
        (SearchState? prev, SearchState next) {
      if (_autoFocusFirstResultOnLoad &&
          (prev?.isLoading ?? false) &&
          !next.isLoading &&
          next.results.isNotEmpty) {
        _autoFocusFirstResultOnLoad = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _focusNodeIfAttached(_firstResultFocusNode);
          }
        });
      }
    });

    final StageTheme theme = StageTheme.of(context);
    final SearchState searchState = ref.watch(searchControllerProvider);
    final StageState stageState = ref.watch(stageControllerProvider);

    return FocusScope(
      autofocus: true,
      child: ColoredBox(
        color: theme.modalBackdrop,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: kOverscanHorizontal,
            vertical: kOverscanVertical,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Top search bar (supports native Google TV voice-to-text mic).
              Focus(
                skipTraversal: true,
                canRequestFocus: false,
                onKeyEvent: (FocusNode node, KeyEvent event) {
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                    _focusResultsBody();
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
                      _searchFieldFocusNode.hasFocus) {
                    final TextSelection selection = _queryController.selection;
                    final int textLen = _queryController.text.length;
                    final bool atEnd = !selection.isValid ||
                        (selection.isCollapsed &&
                            selection.baseOffset >= textLen);
                    if (atEnd) {
                      _focusNodeIfAttached(_karaokeToggleFocusNode);
                      return KeyEventResult.handled;
                    }
                  }
                  return KeyEventResult.ignored;
                },
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: theme.stageSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _fieldFocused
                                ? theme.focusAccent
                                : theme.hudBorderStrong,
                            width: _fieldFocused ? 3.0 : 1.5,
                          ),
                        ),
                        child: TextField(
                          controller: _queryController,
                          focusNode: _searchFieldFocusNode,
                          autofocus:
                              (widget.initialQuery?.trim().isEmpty ?? true),
                          style: TextStyle(
                            color: theme.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                          textInputAction: TextInputAction.search,
                          onSubmitted: _submitSearch,
                          decoration: InputDecoration(
                            hintText: 'Search YouTube songs (or press mic)...',
                            hintStyle: TextStyle(color: theme.textMuted),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: theme.focusAccent,
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    TvFocusButton(
                      focusNode: _karaokeToggleFocusNode,
                      label: searchState.karaokeOnly
                          ? 'Karaoke: ON'
                          : 'Karaoke: OFF',
                      icon: Icons.mic_rounded,
                      variant: TvButtonVariant.secondary,
                      selected: searchState.karaokeOnly,
                      compact: true,
                      onPressed: () {
                        final String currentText = _queryController.text.trim();
                        final SearchController ctrl =
                            ref.read(searchControllerProvider.notifier);
                        if (currentText.isNotEmpty &&
                            searchState.query != currentText) {
                          ctrl.toggleKaraokeOnly().then((_) {
                            ctrl.search(currentText);
                          });
                        } else {
                          ctrl.toggleKaraokeOnly();
                        }
                      },
                    ),
                    const SizedBox(width: 8),
                    TvFocusButton(
                      focusNode: _searchBtnFocusNode,
                      label: 'Search',
                      icon: Icons.arrow_forward_rounded,
                      variant: TvButtonVariant.primary,
                      compact: true,
                      onPressed: () => _submitSearch(),
                    ),
                    const SizedBox(width: 8),
                    TvFocusButton(
                      focusNode: _closeBtnFocusNode,
                      label: 'Close',
                      icon: Icons.close_rounded,
                      variant: TvButtonVariant.subtle,
                      compact: true,
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // Status / hint row
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      searchState.karaokeOnly
                          ? 'Auto-appending "karaoke"  •  D-pad to browse  •  BACK to close'
                          : 'Searching all YouTube tracks  •  D-pad to browse  •  BACK to close',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: theme.textMuted, fontSize: 12.5),
                    ),
                  ),
                  if (searchState.results.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 12),
                    Text(
                      '${searchState.results.length} results',
                      style: TextStyle(
                        color: theme.focusAccent,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),

              // Results body
              Expanded(
                child: _buildResultsBody(theme, searchState, stageState),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultsBody(
    StageTheme theme,
    SearchState searchState,
    StageState stageState,
  ) {
    if (searchState.isLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(color: theme.focusAccent),
            const SizedBox(height: 14),
            Text(
              'Searching YouTube...',
              style: TextStyle(
                color: theme.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    if (searchState.errorMessage != null) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: theme.hudSurfaceElevated,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: theme.statusRed, width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.error_outline_rounded,
                color: theme.statusRed,
                size: 34,
              ),
              const SizedBox(height: 10),
              Text(
                'Search failed: ${searchState.errorMessage}',
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.textPrimary, fontSize: 14.5),
              ),
              const SizedBox(height: 16),
              Focus(
                skipTraversal: true,
                canRequestFocus: false,
                onKeyEvent: (FocusNode node, KeyEvent event) {
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    _focusNodeIfAttached(_karaokeToggleFocusNode);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TvFocusButton(
                  focusNode: _retrySearchFocusNode,
                  label: 'Retry Search',
                  icon: Icons.refresh_rounded,
                  variant: TvButtonVariant.primary,
                  compact: true,
                  onPressed: () => _submitSearch(),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!searchState.hasSearched || searchState.results.isEmpty) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Icon(
            searchState.hasSearched
                ? Icons.search_off_rounded
                : Icons.travel_explore_outlined,
            color: theme.textMuted,
            size: 42,
          ),
          const SizedBox(height: 10),
          Text(
            searchState.hasSearched
                ? 'No videos found for "${searchState.query}".'
                : 'Type a song title or pick a quick suggestion below.',
            style: TextStyle(
              color: theme.textPrimary,
              fontSize: 16.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          Focus(
            skipTraversal: true,
            canRequestFocus: false,
            onKeyEvent: (FocusNode node, KeyEvent event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                final bool moved = FocusManager.instance.primaryFocus
                        ?.focusInDirection(TraversalDirection.up) ??
                    false;
                if (!moved) {
                  _focusNodeIfAttached(_searchFieldFocusNode);
                }
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: List<Widget>.generate(
                _kSuggestedSearches.length,
                (int index) {
                  final String suggestion = _kSuggestedSearches[index];
                  return TvFocusButton(
                    focusNode: index == 0 ? _firstSuggestionFocusNode : null,
                    label: suggestion,
                    icon: Icons.music_note_rounded,
                    variant: TvButtonVariant.secondary,
                    compact: true,
                    onPressed: () => _submitSearch(suggestion),
                  );
                },
              ),
            ),
          ),
        ],
      );
    }

    final String? currentVideoId = stageState.currentTrack?.videoId;
    final Set<String> queuedVideoIds =
        stageState.queue.map((QueueItem q) => q.videoId).toSet();

    // 2-row horizontal card grid per TV UI/UX Spec 4.2.
    return GridView.builder(
      scrollDirection: Axis.horizontal,
      cacheExtent: 1200,
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        childAspectRatio: 0.72,
      ),
      itemCount: searchState.results.length,
      itemBuilder: (BuildContext context, int index) {
        final YoutubeTrack track = searchState.results[index];
        final bool isTopRow = index.isEven;
        final bool isPlayingNow = currentVideoId == track.videoId;
        final bool isInQueue = queuedVideoIds.contains(track.videoId);

        return Focus(
          skipTraversal: true,
          canRequestFocus: false,
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (isTopRow && event.logicalKey == LogicalKeyboardKey.arrowUp) {
              // Avoid forcing soft keyboard open when browsing up from results.
              _focusNodeIfAttached(_karaokeToggleFocusNode);
              return KeyEventResult.handled;
            }
            if (!isTopRow && event.logicalKey == LogicalKeyboardKey.arrowDown) {
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: TvFocusCard(
            focusNode: index == 0 ? _firstResultFocusNode : null,
            autofocus: index == 0,
            onPressed: () => _onTrackSelected(track),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      Image.network(
                        track.thumbnailUrl,
                        cacheWidth: kThumbnailCacheWidth,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => ColoredBox(
                          color: theme.thumbnailFallbackColor,
                          child: Center(
                            child: Icon(
                              Icons.music_video_rounded,
                              color: theme.textMuted,
                              size: 32,
                            ),
                          ),
                        ),
                      ),
                      if (isPlayingNow || isInQueue)
                        Positioned(
                          left: 6,
                          top: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: isPlayingNow
                                  ? Color.alphaBlend(
                                      theme.statusGreen.withAlpha(42),
                                      theme.stageBackground.withAlpha(230),
                                    )
                                  : theme.focusSurface.withAlpha(230),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: isPlayingNow
                                    ? theme.statusGreen
                                    : theme.focusAccent,
                                width: 1.0,
                              ),
                            ),
                            child: Text(
                              isPlayingNow ? 'PLAYING' : 'IN QUEUE',
                              style: TextStyle(
                                color: isPlayingNow
                                    ? theme.statusGreen
                                    : theme.focusAccent,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                        ),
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
                            formatDurationSec(track.durationSec),
                            style: const TextStyle(
                              color: Color(0xFFF3F7FF),
                              fontSize: 11.5,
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
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        track.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        track.channelName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
