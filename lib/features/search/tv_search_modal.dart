import 'package:flutter/material.dart' hide SearchController;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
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
/// TextField support, karaoke toggle (ON by default), and a 2-row horizontal
/// result card grid.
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
  final FocusNode _firstResultFocusNode =
      FocusNode(debugLabel: 'TvSearchFirstResult');
  final FocusNode _firstSuggestionFocusNode =
      FocusNode(debugLabel: 'TvSearchFirstSuggestion');
  final FocusNode _retrySearchFocusNode =
      FocusNode(debugLabel: 'TvSearchRetry');
  bool _fieldFocused = false;

  @override
  void initState() {
    super.initState();
    final String initial = widget.initialQuery?.trim() ?? '';
    _queryController = TextEditingController(text: initial);
    _searchFieldFocusNode.addListener(_onFieldFocusChange);

    if (initial.isNotEmpty) {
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
    final bool isIdle = ref.read(stageControllerProvider).isIdle;

    final _TrackPickAction? action = await showDialog<_TrackPickAction>(
      context: context,
      barrierColor: const Color(0xB3000000),
      builder: (BuildContext dialogContext) {
        return Dialog(
          backgroundColor: kHudSurfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: kHudBorder, width: 1.5),
          ),
          child: SizedBox(
            width: 460,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 96,
                          height: 54,
                          child: Image.network(
                            track.thumbnailUrl,
                            cacheWidth: kThumbnailCacheWidth,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const ColoredBox(
                              color: Color(0xFF21262D),
                              child: Icon(
                                Icons.music_note,
                                color: kTextMuted,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              track.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: kTextPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${track.channelName}  •  ${formatDurationSec(track.durationSec)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: kTextMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        TvFocusButton(
                          label: 'Play Now',
                          icon: Icons.play_arrow,
                          compact: true,
                          autofocus: isIdle,
                          selected: isIdle,
                          onPressed: () => Navigator.of(dialogContext)
                              .pop(_TrackPickAction.playNow),
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: 'Add to Queue',
                          icon: Icons.queue_music,
                          compact: true,
                          autofocus: !isIdle,
                          selected: !isIdle,
                          onPressed: () => Navigator.of(dialogContext)
                              .pop(_TrackPickAction.addToQueue),
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: 'Play Next',
                          icon: Icons.playlist_play,
                          compact: true,
                          onPressed: () => Navigator.of(dialogContext)
                              .pop(_TrackPickAction.playNext),
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: 'Cancel',
                          compact: true,
                          onPressed: () => Navigator.of(dialogContext).pop(),
                        ),
                      ],
                    ),
                  ),
                ],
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
    final SearchState searchState = ref.watch(searchControllerProvider);

    return FocusScope(
      autofocus: true,
      child: ColoredBox(
        color: kModalBackdrop,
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
                          color: kStageBackground,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _fieldFocused ? kFocusCyan : kHudBorder,
                            width: _fieldFocused ? 3.0 : 1.5,
                          ),
                        ),
                        child: TextField(
                          controller: _queryController,
                          focusNode: _searchFieldFocusNode,
                          autofocus:
                              (widget.initialQuery?.trim().isEmpty ?? true),
                          style: const TextStyle(
                            color: kTextPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                          textInputAction: TextInputAction.search,
                          onSubmitted: _submitSearch,
                          decoration: const InputDecoration(
                            hintText: 'Search YouTube songs (or press mic)...',
                            hintStyle: TextStyle(color: kTextMuted),
                            prefixIcon: Icon(Icons.search, color: kFocusCyan),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(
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
                      icon: Icons.mic,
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
                      label: 'Search',
                      icon: Icons.arrow_forward,
                      compact: true,
                      onPressed: () => _submitSearch(),
                    ),
                    const SizedBox(width: 8),
                    TvFocusButton(
                      label: 'Close',
                      icon: Icons.close,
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
                      style: const TextStyle(color: kTextMuted, fontSize: 12),
                    ),
                  ),
                  if (searchState.results.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 12),
                    Text(
                      '${searchState.results.length} results',
                      style: const TextStyle(
                        color: kFocusCyan,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),

              // Results body
              Expanded(
                child: _buildResultsBody(searchState),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultsBody(SearchState searchState) {
    if (searchState.isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(color: kFocusCyan),
            SizedBox(height: 14),
            Text(
              'Searching YouTube...',
              style: TextStyle(color: kTextPrimary, fontSize: 16),
            ),
          ],
        ),
      );
    }

    if (searchState.errorMessage != null) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: kHudSurfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: kStatusRed, width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.error_outline, color: kStatusRed, size: 32),
              const SizedBox(height: 10),
              Text(
                'Search failed: ${searchState.errorMessage}',
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kTextPrimary, fontSize: 14),
              ),
              const SizedBox(height: 14),
              Focus(
                skipTraversal: true,
                canRequestFocus: false,
                onKeyEvent: (FocusNode node, KeyEvent event) {
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    _focusNodeIfAttached(_searchFieldFocusNode);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TvFocusButton(
                  focusNode: _retrySearchFocusNode,
                  label: 'Retry Search',
                  icon: Icons.refresh,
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
                ? Icons.search_off
                : Icons.travel_explore_outlined,
            color: kTextMuted,
            size: 40,
          ),
          const SizedBox(height: 10),
          Text(
            searchState.hasSearched
                ? 'No videos found for "${searchState.query}".'
                : 'Type a song title or pick a quick suggestion below.',
            style: const TextStyle(color: kTextPrimary, fontSize: 16),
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
                    icon: Icons.music_note,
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
        return Focus(
          skipTraversal: true,
          canRequestFocus: false,
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (isTopRow && event.logicalKey == LogicalKeyboardKey.arrowUp) {
              _focusNodeIfAttached(_searchFieldFocusNode);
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
                      errorBuilder: (_, _, _) => const ColoredBox(
                        color: Color(0xFF21262D),
                        child: Center(
                          child: Icon(
                            Icons.music_video,
                            color: kTextMuted,
                            size: 32,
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
                          color: const Color(0xCC0D1117),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          formatDurationSec(track.durationSec),
                          style: const TextStyle(
                            color: kTextPrimary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      track.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: kTextPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.channelName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: kTextMuted,
                        fontSize: 11,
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
