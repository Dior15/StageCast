import 'package:flutter/material.dart' hide SearchController;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_focus_card.dart';
import '../../data/youtube/stream_extractor.dart';
import '../queue/queue_controller.dart';
import '../stage/track_action_dialog.dart';
import 'search_controller.dart';

const List<String> _kSuggestedSearches = <String>[
  'Bohemian Rhapsody',
  'Mr Brightside',
  'Sweet Caroline',
  'Dont Stop Believin',
  'Shallow',
  'I Want It That Way',
];

/// Full-screen D-pad navigable TV YouTube search modal with voice-to-text
/// TextField support, karaoke toggle (ON by default), 10-foot readable 2-row
/// horizontal card grid, and vertical TV action dialog.
class TvSearchModal extends ConsumerStatefulWidget {
  const TvSearchModal({
    super.key,
    required this.onClose,
    this.initialQuery,
    this.initialFocusVideoId,
    this.fallbackFocusVideoId,
    this.initialFocusMaximize = false,
    this.onTrackPlaybackStarted,
    this.onMaximize,
    this.isMinimized = false,
    this.paintBackdrop = true,
  });

  final VoidCallback onClose;
  final String? initialQuery;
  final String? initialFocusVideoId;
  final String? fallbackFocusVideoId;
  final bool initialFocusMaximize;
  final ValueChanged<YoutubeTrack>? onTrackPlaybackStarted;
  final VoidCallback? onMaximize;
  final bool isMinimized;
  final bool paintBackdrop;

  @override
  ConsumerState<TvSearchModal> createState() => _TvSearchModalState();
}

class _TvSearchModalState extends ConsumerState<TvSearchModal> {
  static const double _kTopBarItemHeight = 48.0;
  static const double _kGridHorizontalPadding = 10.0;
  static const double _kGridVerticalPadding = 8.0;
  static const double _kGridMainAxisSpacing = 14.0;
  static const double _kGridCrossAxisSpacing = 14.0;
  static const double _kGridAspectRatio = 0.72;

  late final TextEditingController _queryController;
  final ScrollController _resultsScrollController = ScrollController();
  final FocusNode _maximizeBtnFocusNode = FocusNode(
    debugLabel: 'TvSearchMaximizeBtn',
  );
  final FocusNode _searchBarFocusNode = FocusNode(debugLabel: 'TvSearchBar');
  final FocusNode _searchFieldFocusNode = FocusNode(
    debugLabel: 'TvSearchTextField',
  );
  final FocusNode _suggestionsFocusNode = FocusNode(
    debugLabel: 'TvSearchSuggestions',
  );
  final FocusNode _karaokeToggleFocusNode = FocusNode(
    debugLabel: 'TvSearchKaraokeToggle',
  );
  final FocusNode _searchBtnFocusNode = FocusNode(
    debugLabel: 'TvSearchSubmitBtn',
  );
  final FocusNode _closeBtnFocusNode = FocusNode(
    debugLabel: 'TvSearchCloseBtn',
  );
  final FocusNode _firstResultFocusNode = FocusNode(
    debugLabel: 'TvSearchFirstResult',
  );
  final List<FocusNode> _extraResultFocusNodes = <FocusNode>[];
  final FocusNode _firstSuggestionFocusNode = FocusNode(
    debugLabel: 'TvSearchFirstSuggestion',
  );
  final FocusNode _retrySearchFocusNode = FocusNode(
    debugLabel: 'TvSearchRetry',
  );
  bool _barFocused = false;
  bool _fieldFocused = false;
  bool _isEditingQuery = false;
  late final bool _initialAutoEdit;
  bool _autoFocusFirstResultOnLoad = false;
  bool _isShowingTrackDialog = false;
  String? _pendingFocusVideoId;
  String? _pendingFallbackFocusVideoId;
  double _lastGridHeight = 0.0;
  int _lastGridCrossAxisCount = 2;

  @override
  void initState() {
    super.initState();
    _pendingFocusVideoId = widget.initialFocusVideoId;
    _pendingFallbackFocusVideoId = widget.fallbackFocusVideoId;
    final String explicitInitial = widget.initialQuery?.trim() ?? '';
    final bool focusMaximize =
        widget.initialFocusMaximize && widget.onMaximize != null;
    _initialAutoEdit =
        !focusMaximize &&
        explicitInitial.isEmpty &&
        _pendingFocusVideoId == null &&
        _pendingFallbackFocusVideoId == null;
    _isEditingQuery = _initialAutoEdit;
    final String persistedQuery = ref
        .read(searchControllerProvider)
        .query
        .trim();
    _queryController = TextEditingController(
      text: explicitInitial.isNotEmpty ? explicitInitial : persistedQuery,
    );
    _searchBarFocusNode.addListener(_onBarFocusChange);
    _searchFieldFocusNode.addListener(_onFieldFocusChange);

    if (focusMaximize) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focusNodeIfAttached(_maximizeBtnFocusNode);
        }
      });
    } else if (explicitInitial.isNotEmpty) {
      _autoFocusFirstResultOnLoad = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(searchControllerProvider.notifier).search(explicitInitial);
        }
      });
    } else if (_pendingFocusVideoId != null ||
        _pendingFallbackFocusVideoId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _restoreResultFocus();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant TvSearchModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onMaximize != null && widget.onMaximize == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final FocusNode? primary = FocusManager.instance.primaryFocus;
        if (primary == null ||
            primary == _maximizeBtnFocusNode ||
            primary.context == null) {
          _focusNodeIfAttached(_searchBarFocusNode);
        }
      });
    }
  }

  void _onBarFocusChange() {
    final bool hasPrimary = _searchBarFocusNode.hasPrimaryFocus;
    if (_barFocused != hasPrimary) {
      setState(() => _barFocused = hasPrimary);
    }
  }

  void _onFieldFocusChange() {
    final bool hasFocus = _searchFieldFocusNode.hasFocus;
    if (_fieldFocused != hasFocus || (!hasFocus && _isEditingQuery)) {
      setState(() {
        _fieldFocused = hasFocus;
        if (!hasFocus) {
          _isEditingQuery = false;
        }
      });
    }
  }

  void _enterEditMode() {
    if (!_isEditingQuery) {
      setState(() => _isEditingQuery = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isEditingQuery) {
        _searchFieldFocusNode.requestFocus();
        _queryController.selection = TextSelection.collapsed(
          offset: _queryController.text.length,
        );
      }
    });
  }

  void _exitEditMode({bool focusBar = false}) {
    if (_isEditingQuery || _fieldFocused) {
      setState(() {
        _isEditingQuery = false;
        _fieldFocused = false;
      });
    }
    if (focusBar) {
      _focusNodeIfAttached(_searchBarFocusNode);
    }
  }

  void _syncExtraResultFocusNodes(int resultCount) {
    final int needed = (resultCount - 1).clamp(0, 10000);
    while (_extraResultFocusNodes.length < needed) {
      final int idx = _extraResultFocusNodes.length + 1;
      _extraResultFocusNodes.add(FocusNode(debugLabel: 'TvSearchResult:$idx'));
    }
    while (_extraResultFocusNodes.length > needed) {
      _extraResultFocusNodes.removeLast().dispose();
    }
  }

  int _findResultIndex(
    List<YoutubeTrack> results,
    String? primaryVideoId,
    String? fallbackVideoId,
  ) {
    if (primaryVideoId != null) {
      final int idx = results.indexWhere(
        (YoutubeTrack t) => t.videoId == primaryVideoId,
      );
      if (idx != -1) return idx;
    }
    if (fallbackVideoId != null) {
      final int idx = results.indexWhere(
        (YoutubeTrack t) => t.videoId == fallbackVideoId,
      );
      if (idx != -1) return idx;
    }
    return -1;
  }

  void _restoreResultFocus() {
    final List<YoutubeTrack> results = ref
        .read(searchControllerProvider)
        .results;
    final int index = _findResultIndex(
      results,
      _pendingFocusVideoId,
      _pendingFallbackFocusVideoId,
    );
    _pendingFocusVideoId = null;
    _pendingFallbackFocusVideoId = null;

    if (index == -1) {
      if (!_focusResultsBody()) {
        _focusNodeIfAttached(_searchBarFocusNode);
      }
      return;
    }

    _syncExtraResultFocusNodes(results.length);
    final FocusNode targetNode = index == 0
        ? _firstResultFocusNode
        : _extraResultFocusNodes[index - 1];

    if (_resultsScrollController.hasClients && _lastGridHeight > 30) {
      final int crossAxisCount = _lastGridCrossAxisCount;
      final double tileHeight = crossAxisCount == 1
          ? (_lastGridHeight - _kGridVerticalPadding * 2)
          : (_lastGridHeight -
                    _kGridVerticalPadding * 2 -
                    _kGridCrossAxisSpacing) /
                2.0;
      final double tileWidth = tileHeight / _kGridAspectRatio;
      final int col = index ~/ crossAxisCount;
      final double colLeft =
          _kGridHorizontalPadding + col * (tileWidth + _kGridMainAxisSpacing);
      final double targetOffset =
          (colLeft +
                  tileWidth / 2 -
                  _resultsScrollController.position.viewportDimension / 2)
              .clamp(0.0, _resultsScrollController.position.maxScrollExtent);
      _resultsScrollController.jumpTo(targetOffset);
    }

    if (targetNode.canRequestFocus && targetNode.context != null) {
      targetNode.requestFocus();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            targetNode.canRequestFocus &&
            targetNode.context != null) {
          targetNode.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _searchBarFocusNode.removeListener(_onBarFocusChange);
    _searchFieldFocusNode.removeListener(_onFieldFocusChange);
    _resultsScrollController.dispose();
    _maximizeBtnFocusNode.dispose();
    _searchBarFocusNode.dispose();
    _searchFieldFocusNode.dispose();
    _suggestionsFocusNode.dispose();
    _karaokeToggleFocusNode.dispose();
    _searchBtnFocusNode.dispose();
    _closeBtnFocusNode.dispose();
    _firstResultFocusNode.dispose();
    for (final FocusNode node in _extraResultFocusNodes) {
      node.dispose();
    }
    _extraResultFocusNodes.clear();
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

  bool _focusResultAt(int targetIndex) {
    final FocusNode node = targetIndex == 0
        ? _firstResultFocusNode
        : _extraResultFocusNodes[targetIndex - 1];
    return _focusNodeIfAttached(node);
  }

  List<FocusNode> _topBarNodes() => <FocusNode>[
    if (widget.onMaximize != null) _maximizeBtnFocusNode,
    _isEditingQuery ? _searchFieldFocusNode : _searchBarFocusNode,
    _searchBtnFocusNode,
    _karaokeToggleFocusNode,
    _closeBtnFocusNode,
  ];

  void _moveTopBarHorizontal({required bool forward}) {
    final List<FocusNode> nodes = _topBarNodes()
        .where((FocusNode n) => n.canRequestFocus && n.context != null)
        .toList(growable: false);
    if (nodes.isEmpty) return;
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    final int idx = primary == null ? -1 : nodes.indexOf(primary);
    if (idx == -1) {
      (forward ? nodes.first : nodes.last).requestFocus();
      return;
    }
    final int targetIdx = forward ? idx + 1 : idx - 1;
    if (targetIdx >= 0 && targetIdx < nodes.length) {
      nodes[targetIdx].requestFocus();
    }
  }

  void _focusTopBarFromBelow() {
    if (_isEditingQuery || _fieldFocused) {
      setState(() {
        _isEditingQuery = false;
        _fieldFocused = false;
      });
    }
    final List<FocusNode> candidates =
        <FocusNode>[
              if (widget.onMaximize != null) _maximizeBtnFocusNode,
              _searchBarFocusNode,
              _searchBtnFocusNode,
              _karaokeToggleFocusNode,
              _closeBtnFocusNode,
            ]
            .where((FocusNode n) => n.canRequestFocus && n.context != null)
            .toList(growable: false);
    if (candidates.isEmpty) return;

    final FocusNode? primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary.context == null) {
      candidates.first.requestFocus();
      return;
    }

    final double centerX = primary.rect.center.dx;
    FocusNode? containing;
    for (final FocusNode candidate in candidates) {
      final Rect rect = candidate.rect;
      if (centerX >= rect.left && centerX <= rect.right) {
        containing = candidate;
        break;
      }
    }
    if (containing != null) {
      containing.requestFocus();
      return;
    }

    FocusNode best = candidates.first;
    double bestDist = (best.rect.center.dx - centerX).abs();
    for (int i = 1; i < candidates.length; i++) {
      final double dist = (candidates[i].rect.center.dx - centerX).abs();
      if (dist < bestDist) {
        best = candidates[i];
        bestDist = dist;
      }
    }
    best.requestFocus();
  }

  List<List<FocusNode>> _groupSuggestionRows() {
    final List<FocusNode> nodes = _suggestionsFocusNode.traversalDescendants
        .where(
          (FocusNode n) =>
              n.canRequestFocus && !n.skipTraversal && n.context != null,
        )
        .toList(growable: false);
    if (nodes.isEmpty) return const <List<FocusNode>>[];

    final List<FocusNode> byY = List<FocusNode>.from(nodes)
      ..sort(
        (FocusNode a, FocusNode b) =>
            a.rect.center.dy.compareTo(b.rect.center.dy),
      );

    final List<List<FocusNode>> rows = <List<FocusNode>>[];
    for (final FocusNode node in byY) {
      final double centerY = node.rect.center.dy;
      if (rows.isEmpty ||
          (centerY - rows.last.first.rect.center.dy).abs() > 16.0) {
        rows.add(<FocusNode>[node]);
      } else {
        rows.last.add(node);
      }
    }
    for (final List<FocusNode> row in rows) {
      row.sort(
        (FocusNode a, FocusNode b) => a.rect.left.compareTo(b.rect.left),
      );
    }
    return rows;
  }

  FocusNode _closestNodeByX(List<FocusNode> row, double targetCenterX) {
    FocusNode best = row.first;
    double bestDist = (best.rect.center.dx - targetCenterX).abs();
    for (int i = 1; i < row.length; i++) {
      final double dist = (row[i].rect.center.dx - targetCenterX).abs();
      if (dist < bestDist) {
        best = row[i];
        bestDist = dist;
      }
    }
    return best;
  }

  bool _focusResultsBody() {
    return _focusNodeIfAttached(_firstResultFocusNode) ||
        _focusNodeIfAttached(_retrySearchFocusNode) ||
        _focusNodeIfAttached(_firstSuggestionFocusNode);
  }

  void _submitSearch([String? overrideQuery]) {
    _pendingFocusVideoId = null;
    _pendingFallbackFocusVideoId = null;
    final String query = (overrideQuery ?? _queryController.text).trim();
    if (overrideQuery != null) {
      _queryController.text = query;
    }
    _autoFocusFirstResultOnLoad = query.isNotEmpty;
    if (_isEditingQuery || _searchFieldFocusNode.hasFocus) {
      _exitEditMode(focusBar: true);
    }
    ref.read(searchControllerProvider.notifier).search(query);
  }

  Future<void> _onTrackSelected(YoutubeTrack track) async {
    if (_isShowingTrackDialog) return;
    final bool isIdle = ref.read(stageControllerProvider).isIdle;
    final TrackPickAction? action;
    _isShowingTrackDialog = true;
    try {
      action = await showTrackActionDialog(
        context,
        track: track,
        isIdle: isIdle,
      );
    } finally {
      _isShowingTrackDialog = false;
    }

    if (!mounted || action == null) return;

    final StageController stageController = ref.read(
      stageControllerProvider.notifier,
    );
    final bool defaultLyricsOn =
        !ref.read(searchControllerProvider).karaokeOnly;

    switch (action) {
      case TrackPickAction.playNow:
        widget.onTrackPlaybackStarted?.call(track);
        widget.onClose();
        await stageController.playNow(
          track,
          defaultLyricsEnabled: defaultLyricsOn,
        );
      case TrackPickAction.addToQueue:
        final bool wasIdle = ref.read(stageControllerProvider).isIdle;
        if (wasIdle) {
          widget.onTrackPlaybackStarted?.call(track);
        }
        await stageController.enqueue(
          track,
          defaultLyricsEnabled: defaultLyricsOn,
        );
        if (wasIdle && mounted) {
          widget.onClose();
        }
      case TrackPickAction.playNext:
        final bool wasIdle = ref.read(stageControllerProvider).isIdle;
        if (wasIdle) {
          widget.onTrackPlaybackStarted?.call(track);
        }
        await stageController.playNext(
          track,
          defaultLyricsEnabled: defaultLyricsOn,
        );
        if (wasIdle && mounted) {
          widget.onClose();
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SearchState>(searchControllerProvider, (
      SearchState? prev,
      SearchState next,
    ) {
      if (_autoFocusFirstResultOnLoad &&
          (prev?.isLoading ?? false) &&
          !next.isLoading) {
        _autoFocusFirstResultOnLoad = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            if (!_focusResultsBody()) {
              _focusNodeIfAttached(_searchBarFocusNode);
            }
          }
        });
      }
    });

    final StageTheme theme = StageTheme.of(context);
    final SearchState searchState = ref.watch(searchControllerProvider);
    final ({String? currentVideoId, List<QueueItem> queue}) stageSelection =
        ref.watch(
      stageControllerProvider.select(
        (StageState s) => (
          currentVideoId: s.currentTrack?.videoId,
          queue: s.queue,
        ),
      ),
    );

    final Widget content = Padding(
      padding: EdgeInsets.fromLTRB(
        kOverscanHorizontal,
        kOverscanVertical,
        kOverscanHorizontal,
        widget.isMinimized ? 8.0 : kOverscanVertical,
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
              if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                if (_searchFieldFocusNode.hasFocus) {
                  final TextSelection selection = _queryController.selection;
                  final int textLen = _queryController.text.length;
                  final bool atEnd =
                      !selection.isValid ||
                      (selection.isCollapsed &&
                          selection.baseOffset >= textLen);
                  if (atEnd) {
                    _focusNodeIfAttached(_searchBtnFocusNode);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                }
                _moveTopBarHorizontal(forward: true);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                if (_searchFieldFocusNode.hasFocus) {
                  final TextSelection selection = _queryController.selection;
                  final bool atStart =
                      !selection.isValid ||
                      (selection.isCollapsed && selection.baseOffset <= 0);
                  if (atStart) {
                    if (widget.onMaximize != null) {
                      _focusNodeIfAttached(_maximizeBtnFocusNode);
                    }
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                }
                _moveTopBarHorizontal(forward: false);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Row(
              children: <Widget>[
                if (widget.onMaximize != null) ...<Widget>[
                  TvFocusButton(
                    focusNode: _maximizeBtnFocusNode,
                    label: 'Maximize',
                    semanticLabel: 'Maximize video player',
                    icon: Icons.open_in_full_rounded,
                    variant: TvButtonVariant.primary,
                    autofocus: widget.initialFocusMaximize,
                    selected: true,
                    compact: true,
                    minHeight: _kTopBarItemHeight,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    onPressed: widget.onMaximize,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Focus(
                    focusNode: _searchBarFocusNode,
                    canRequestFocus: true,
                    skipTraversal: _isEditingQuery,
                    onKeyEvent: (FocusNode node, KeyEvent event) {
                      if (!_searchBarFocusNode.hasPrimaryFocus ||
                          event is! KeyDownEvent) {
                        return KeyEventResult.ignored;
                      }
                      final LogicalKeyboardKey key = event.logicalKey;
                      if (key == LogicalKeyboardKey.select ||
                          key == LogicalKeyboardKey.enter ||
                          key == LogicalKeyboardKey.numpadEnter ||
                          key == LogicalKeyboardKey.space) {
                        _enterEditMode();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _isEditingQuery ? null : _enterEditMode,
                      child: Container(
                        height: _kTopBarItemHeight,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _barFocused && !_isEditingQuery
                              ? theme.focusSurface
                              : theme.stageSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: (_barFocused || _fieldFocused)
                                ? theme.focusAccent
                                : theme.focusAccent.withAlpha(0),
                            width: 3.0,
                          ),
                        ),
                        child: IgnorePointer(
                          ignoring: !_isEditingQuery,
                          child: ExcludeFocus(
                            excluding: !_isEditingQuery,
                            child: TextField(
                              controller: _queryController,
                              focusNode: _searchFieldFocusNode,
                              autofocus: _initialAutoEdit,
                              textAlignVertical: TextAlignVertical.center,
                              style: TextStyle(
                                color: theme.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                              textInputAction: TextInputAction.search,
                              onSubmitted: _submitSearch,
                              decoration: InputDecoration(
                                isDense: true,
                                hintText:
                                    'Search YouTube songs (or press mic)...',
                                hintStyle: TextStyle(color: theme.textMuted),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 20,
                                  color: theme.focusAccent,
                                ),
                                prefixIconConstraints: const BoxConstraints(
                                  minWidth: 42,
                                  minHeight: 42,
                                ),
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.only(
                                  right: 14,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                TvFocusButton(
                  focusNode: _searchBtnFocusNode,
                  label: 'Search',
                  icon: Icons.arrow_forward_rounded,
                  variant: TvButtonVariant.primary,
                  compact: true,
                  minHeight: _kTopBarItemHeight,
                  onPressed: () => _submitSearch(),
                ),
                const SizedBox(width: 8),
                TvFocusButton(
                  focusNode: _karaokeToggleFocusNode,
                  label: searchState.karaokeOnly
                      ? 'Karaoke: ON'
                      : 'Karaoke: OFF',
                  icon: Icons.mic_rounded,
                  variant: TvButtonVariant.secondary,
                  selected: searchState.karaokeOnly,
                  compact: true,
                  minHeight: _kTopBarItemHeight,
                  onPressed: () {
                    final String currentText = _queryController.text.trim();
                    final SearchController ctrl = ref.read(
                      searchControllerProvider.notifier,
                    );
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
                  focusNode: _closeBtnFocusNode,
                  label: 'Close',
                  icon: Icons.close_rounded,
                  variant: TvButtonVariant.subtle,
                  compact: true,
                  minHeight: _kTopBarItemHeight,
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
                      : 'Auto-appending "official audio"  •  D-pad to browse  •  BACK to close',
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
            child: _buildResultsBody(
              theme,
              searchState,
              stageSelection.currentVideoId,
              stageSelection.queue,
            ),
          ),
        ],
      ),
    );

    return FocusScope(
      autofocus: true,
      child: widget.paintBackdrop
          ? ColoredBox(color: theme.modalBackdrop, child: content)
          : content,
    );
  }

  Widget _buildResultsBody(
    StageTheme theme,
    SearchState searchState,
    String? currentVideoId,
    List<QueueItem> queue,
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
                  final LogicalKeyboardKey key = event.logicalKey;
                  if (key == LogicalKeyboardKey.arrowUp) {
                    _focusTopBarFromBelow();
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowDown ||
                      key == LogicalKeyboardKey.arrowLeft ||
                      key == LogicalKeyboardKey.arrowRight) {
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
            focusNode: _suggestionsFocusNode,
            skipTraversal: true,
            canRequestFocus: false,
            onKeyEvent: (FocusNode node, KeyEvent event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              final LogicalKeyboardKey key = event.logicalKey;
              if (key != LogicalKeyboardKey.arrowUp &&
                  key != LogicalKeyboardKey.arrowDown &&
                  key != LogicalKeyboardKey.arrowLeft &&
                  key != LogicalKeyboardKey.arrowRight) {
                return KeyEventResult.ignored;
              }
              final List<List<FocusNode>> rows = _groupSuggestionRows();
              if (rows.isEmpty) {
                return KeyEventResult.handled;
              }
              final FocusNode? primary = FocusManager.instance.primaryFocus;
              int rowIdx = -1;
              int colIdx = -1;
              for (int r = 0; r < rows.length; r++) {
                final int c = primary == null ? -1 : rows[r].indexOf(primary);
                if (c != -1) {
                  rowIdx = r;
                  colIdx = c;
                  break;
                }
              }
              if (rowIdx == -1 || colIdx == -1) {
                rows.first.first.requestFocus();
                return KeyEventResult.handled;
              }

              if (key == LogicalKeyboardKey.arrowLeft) {
                if (colIdx > 0) {
                  rows[rowIdx][colIdx - 1].requestFocus();
                }
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowRight) {
                if (colIdx < rows[rowIdx].length - 1) {
                  rows[rowIdx][colIdx + 1].requestFocus();
                }
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowUp) {
                if (rowIdx > 0) {
                  _closestNodeByX(
                    rows[rowIdx - 1],
                    rows[rowIdx][colIdx].rect.center.dx,
                  ).requestFocus();
                } else {
                  _focusTopBarFromBelow();
                }
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowDown) {
                if (rowIdx < rows.length - 1) {
                  _closestNodeByX(
                    rows[rowIdx + 1],
                    rows[rowIdx][colIdx].rect.center.dx,
                  ).requestFocus();
                }
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: List<Widget>.generate(_kSuggestedSearches.length, (
                int index,
              ) {
                final String suggestion = _kSuggestedSearches[index];
                return TvFocusButton(
                  focusNode: index == 0 ? _firstSuggestionFocusNode : null,
                  label: suggestion,
                  icon: Icons.music_note_rounded,
                  variant: TvButtonVariant.secondary,
                  compact: true,
                  onPressed: () => _submitSearch(suggestion),
                );
              }),
            ),
          ),
        ],
      );
    }

    final Set<String> queuedVideoIds = queue
        .map((QueueItem q) => q.videoId)
        .toSet();
    _syncExtraResultFocusNodes(searchState.results.length);
    final int pendingIndex = _findResultIndex(
      searchState.results,
      _pendingFocusVideoId,
      _pendingFallbackFocusVideoId,
    );

    // 2-row horizontal card grid per TV UI/UX Spec 4.2 (collapses to 1 row
    // if height is very tight, e.g. minimized + large UI scale).
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int crossAxisCount = constraints.maxHeight < 250 ? 1 : 2;
        _lastGridHeight = constraints.maxHeight;
        _lastGridCrossAxisCount = crossAxisCount;
        return GridView.builder(
          controller: _resultsScrollController,
          scrollDirection: Axis.horizontal,
          cacheExtent: 1200,
          padding: const EdgeInsets.symmetric(
            vertical: _kGridVerticalPadding,
            horizontal: _kGridHorizontalPadding,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: _kGridMainAxisSpacing,
            crossAxisSpacing: _kGridCrossAxisSpacing,
            childAspectRatio: _kGridAspectRatio,
          ),
          itemCount: searchState.results.length,
          itemBuilder: (BuildContext context, int index) {
            final YoutubeTrack track = searchState.results[index];
            final bool isTopRow = crossAxisCount == 1 || index.isEven;
            final bool isPlayingNow = currentVideoId == track.videoId;
            final bool isInQueue = queuedVideoIds.contains(track.videoId);
            final int count = searchState.results.length;
            final bool shouldAutofocus =
                pendingIndex >= 0 && index == pendingIndex;

            return Focus(
              skipTraversal: true,
              canRequestFocus: false,
              onKeyEvent: (FocusNode node, KeyEvent event) {
                if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                  return KeyEventResult.ignored;
                }
                final LogicalKeyboardKey key = event.logicalKey;
                if (key == LogicalKeyboardKey.arrowUp) {
                  if (isTopRow) {
                    // Avoid forcing soft keyboard open when browsing up from results.
                    _focusTopBarFromBelow();
                  } else {
                    _focusResultAt(index - 1);
                  }
                  return KeyEventResult.handled;
                }
                if (key == LogicalKeyboardKey.arrowDown) {
                  if (crossAxisCount == 2 && isTopRow && index + 1 < count) {
                    _focusResultAt(index + 1);
                  }
                  return KeyEventResult.handled;
                }
                if (key == LogicalKeyboardKey.arrowLeft) {
                  if (index >= crossAxisCount) {
                    _focusResultAt(index - crossAxisCount);
                  }
                  return KeyEventResult.handled;
                }
                if (key == LogicalKeyboardKey.arrowRight) {
                  final int col = index ~/ crossAxisCount;
                  final int lastCol = (count - 1) ~/ crossAxisCount;
                  if (col < lastCol) {
                    final int target = index + crossAxisCount < count
                        ? index + crossAxisCount
                        : count - 1;
                    _focusResultAt(target);
                  }
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TvFocusCard(
                focusNode: index == 0
                    ? _firstResultFocusNode
                    : _extraResultFocusNodes[index - 1],
                autofocus: shouldAutofocus,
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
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
      },
    );
  }
}
