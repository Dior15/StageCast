import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_keycap_hint.dart';
import '../../core/tv_stepper_pill.dart';
import '../../core/tv_ui_scale_box.dart';
import '../../data/db/app_database.dart';
import '../../data/youtube/stream_extractor.dart';
import '../../player/karaoke_player_controller.dart';
import '../../player/karaoke_video_surface.dart';
import '../../server/local_remote_server.dart';
import '../queue/queue_controller.dart';
import '../queue/stage_drawer.dart';
import '../search/tv_search_modal.dart';
import '../settings/app_settings.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_modal.dart';
import 'home_feed_controller.dart';
import 'home_video_shelf.dart';
import 'lyrics_overlay.dart';
import 'track_action_dialog.dart';
import 'transition_banner.dart';

/// Primary 10-foot StageCast TV screen implementing the Midnight Lounge Idle
/// stage with scrollable video shelves, full-screen native SurfaceView playback,
/// 3-second auto-hide HUD with compact stepper pills, 380dp side drawer, TV
/// search modal, and Google TV remote keymap.
class StageScreen extends ConsumerStatefulWidget {
  const StageScreen({super.key});

  @override
  ConsumerState<StageScreen> createState() => _StageScreenState();
}

class _StageScreenState extends ConsumerState<StageScreen> {
  final FocusNode _rootFocusNode = FocusNode(debugLabel: 'StageScreenRoot');
  final FocusNode _idleTopRowFocusNode = FocusNode(debugLabel: 'IdleTopRow');
  final FocusNode _hudTopRowFocusNode = FocusNode(debugLabel: 'HudTopRow');
  final FocusNode _errorRowFocusNode = FocusNode(debugLabel: 'ErrorOverlayRow');
  final FocusNode _hudTransportRowFocusNode =
      FocusNode(debugLabel: 'HudTransportRow');
  final FocusNode _hudStageRowFocusNode =
      FocusNode(debugLabel: 'HudStageRow');
  final FocusNode _playPauseFocusNode = FocusNode(debugLabel: 'HudPlayPause');
  final FocusNode _hudSearchFocusNode = FocusNode(debugLabel: 'HudSearchBtn');
  final FocusNode _hudKeyPillFocusNode = FocusNode(debugLabel: 'HudKeyPill');
  final FocusNode _errorRetryFocusNode = FocusNode(debugLabel: 'ErrorRetryBtn');
  final FocusNode _idleSearchFocusNode = FocusNode(debugLabel: 'IdleSearchBtn');
  final ScrollController _idleScrollController = ScrollController();
  final FocusNode _karaokeRowFocusNode =
      FocusNode(debugLabel: 'IdleKaraokeRow');
  final FocusNode _firstKaraokeFocusNode =
      FocusNode(debugLabel: 'IdleKaraoke0');
  final FocusNode _songsRowFocusNode = FocusNode(debugLabel: 'IdleSongsRow');
  final FocusNode _firstSongFocusNode = FocusNode(debugLabel: 'IdleSong0');
  final FocusNode _recentRowFocusNode = FocusNode(debugLabel: 'IdleRecentRow');
  final FocusNode _firstRecentFocusNode = FocusNode(debugLabel: 'IdleRecent0');

  bool _hudVisible = true;
  bool _hudStepperAdjusting = false;
  bool _drawerOpen = false;
  StageDrawerTab _drawerTab = StageDrawerTab.queue;
  bool _searchOpen = false;
  bool _settingsOpen = false;
  bool _isShowingTrackDialog = false;
  String? _searchInitialQuery;
  String? _toastMessage;

  Timer? _hudHideTimer;
  Timer? _toastTimer;
  Timer? _rightLongPressTimer;
  bool _rightLongPressActive = false;
  bool _rightLongPressTriggered = false;
  DateTime? _lastBackPressedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(homeFeedProvider.notifier).loadIfNeeded());
      }
    });
  }

  @override
  void dispose() {
    _hudHideTimer?.cancel();
    _toastTimer?.cancel();
    _rightLongPressTimer?.cancel();
    _idleScrollController.dispose();
    _rootFocusNode.dispose();
    _idleTopRowFocusNode.dispose();
    _hudTopRowFocusNode.dispose();
    _errorRowFocusNode.dispose();
    _hudTransportRowFocusNode.dispose();
    _hudStageRowFocusNode.dispose();
    _playPauseFocusNode.dispose();
    _hudSearchFocusNode.dispose();
    _hudKeyPillFocusNode.dispose();
    _errorRetryFocusNode.dispose();
    _idleSearchFocusNode.dispose();
    _karaokeRowFocusNode.dispose();
    _firstKaraokeFocusNode.dispose();
    _songsRowFocusNode.dispose();
    _firstSongFocusNode.dispose();
    _recentRowFocusNode.dispose();
    _firstRecentFocusNode.dispose();
    super.dispose();
  }

  bool _moveHorizontalInRow(FocusNode rowNode, {required bool forward}) {
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    final List<FocusNode> nodes = rowNode.traversalDescendants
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

  bool _focusNearestInRow(FocusNode targetRowNode) {
    final List<FocusNode> nodes = targetRowNode.traversalDescendants
        .where((FocusNode n) => n.canRequestFocus && !n.skipTraversal)
        .toList(growable: false);
    if (nodes.isEmpty) return false;
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    if (primary == null) {
      nodes.first.requestFocus();
      return true;
    }
    final double targetCenterX = primary.rect.center.dx;
    FocusNode best = nodes.first;
    double bestDist = (best.rect.center.dx - targetCenterX).abs();
    for (int i = 1; i < nodes.length; i++) {
      final double dist = (nodes[i].rect.center.dx - targetCenterX).abs();
      if (dist < bestDist) {
        best = nodes[i];
        bestDist = dist;
      }
    }
    best.requestFocus();
    return true;
  }

  bool _hasErrorOverlay(StageState state) =>
      !state.isRecoveringStream &&
      (state.extractionError != null || state.playback.errorMessage != null);

  bool _focusNodeIfAttached(FocusNode node) {
    if (node.canRequestFocus && node.context != null) {
      node.requestFocus();
      return true;
    }
    return false;
  }

  bool _isDirectionalKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;

  bool _recoverFocusIfLost(StageState state) {
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary != _rootFocusNode) {
      return false;
    }
    if (state.isIdle) {
      return _focusNodeIfAttached(_idleSearchFocusNode);
    }
    if (_hasErrorOverlay(state) && _focusNodeIfAttached(_errorRetryFocusNode)) {
      return true;
    }
    if (_hudVisible) {
      return _focusNodeIfAttached(_playPauseFocusNode);
    }
    return false;
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toastMessage = message);
    _toastTimer = Timer(kToastDuration, () {
      if (mounted) {
        setState(() => _toastMessage = null);
      }
    });
  }

  void _onStepperAdjustModeChanged(bool adjusting) {
    if (_hudStepperAdjusting != adjusting) {
      setState(() => _hudStepperAdjusting = adjusting);
    }
    if (adjusting) {
      _hudHideTimer?.cancel();
    } else {
      _scheduleHudAutoHide();
    }
  }

  void _scheduleHudAutoHide([StageState? overrideState]) {
    _hudHideTimer?.cancel();
    final Duration? autoHideDuration =
        ref.read(appSettingsProvider).hudAutoHideDuration;
    if (autoHideDuration == null) {
      return;
    }
    final StageState state = overrideState ?? ref.read(stageControllerProvider);
    final bool hasError =
        state.extractionError != null || state.playback.errorMessage != null;
    if (!state.isIdle &&
        _hudVisible &&
        !_hudStepperAdjusting &&
        !_drawerOpen &&
        !_searchOpen &&
        !_settingsOpen &&
        state.playback.isPlaying &&
        !hasError) {
      _hudHideTimer = Timer(autoHideDuration, () {
        if (mounted &&
            _hudVisible &&
            !_hudStepperAdjusting &&
            !_drawerOpen &&
            !_searchOpen &&
            !_settingsOpen) {
          _setHudVisible(false);
        }
      });
    }
  }

  void _setHudVisible(bool visible, {bool focusPlayPause = true}) {
    if (_hudVisible != visible || (!visible && _hudStepperAdjusting)) {
      setState(() {
        _hudVisible = visible;
        if (!visible) _hudStepperAdjusting = false;
      });
    }
    if (visible) {
      _scheduleHudAutoHide();
      if (focusPlayPause) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _hudVisible &&
              !_drawerOpen &&
              !_searchOpen &&
              !_settingsOpen) {
            _playPauseFocusNode.requestFocus();
          }
        });
      }
    } else {
      _hudHideTimer?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_drawerOpen && !_searchOpen && !_settingsOpen) {
          _rootFocusNode.requestFocus();
        }
      });
    }
  }

  void _openSearch([String? initialQuery]) {
    _hudHideTimer?.cancel();
    setState(() {
      _searchInitialQuery = initialQuery;
      _searchOpen = true;
      _drawerOpen = false;
      _settingsOpen = false;
      _hudStepperAdjusting = false;
    });
  }

  void _closeSearch() {
    setState(() {
      _searchOpen = false;
      _searchInitialQuery = null;
    });
    _restoreFocusAfterOverlayClosed();
  }

  void _openDrawer([StageDrawerTab tab = StageDrawerTab.queue]) {
    _hudHideTimer?.cancel();
    setState(() {
      _drawerTab = tab;
      _drawerOpen = true;
      _searchOpen = false;
      _settingsOpen = false;
      _hudStepperAdjusting = false;
    });
  }

  void _closeDrawer() {
    setState(() => _drawerOpen = false);
    _restoreFocusAfterOverlayClosed();
  }

  void _openSettings() {
    _hudHideTimer?.cancel();
    setState(() {
      _settingsOpen = true;
      _drawerOpen = false;
      _searchOpen = false;
      _hudStepperAdjusting = false;
    });
  }

  void _closeSettings() {
    setState(() => _settingsOpen = false);
    _restoreFocusAfterOverlayClosed();
  }

  void _restoreFocusAfterOverlayClosed() {
    final StageState state = ref.read(stageControllerProvider);
    if (state.isIdle) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_drawerOpen && !_searchOpen && !_settingsOpen) {
          _idleSearchFocusNode.requestFocus();
        }
      });
    } else if (_hudVisible) {
      _scheduleHudAutoHide(state);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _hudVisible &&
            !_drawerOpen &&
            !_searchOpen &&
            !_settingsOpen) {
          _playPauseFocusNode.requestFocus();
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_drawerOpen && !_searchOpen && !_settingsOpen) {
          _rootFocusNode.requestFocus();
        }
      });
    }
  }

  void _handleBackNavigation() {
    final StageState state = ref.read(stageControllerProvider);
    if (_settingsOpen) {
      _closeSettings();
      return;
    }
    if (_searchOpen) {
      _closeSearch();
      return;
    }
    if (_drawerOpen) {
      _closeDrawer();
      return;
    }
    if (!state.isIdle && _hudVisible) {
      _setHudVisible(false);
      return;
    }

    final DateTime now = DateTime.now();
    final DateTime? previous = _lastBackPressedAt;
    if (previous != null && now.difference(previous) <= kDoubleBackExitWindow) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPressedAt = now;
    _showToast('Press BACK again to exit');
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final LogicalKeyboardKey key = event.logicalKey;

    if (event is KeyUpEvent && key == LogicalKeyboardKey.arrowRight) {
      if (_rightLongPressActive) {
        _rightLongPressTimer?.cancel();
        final bool shouldSeek = !_rightLongPressTriggered;
        _rightLongPressActive = false;
        _rightLongPressTriggered = false;
        if (shouldSeek && !_searchOpen && !_drawerOpen && !_settingsOpen) {
          final StageState state = ref.read(stageControllerProvider);
          if (!state.isIdle && !_hudVisible) {
            ref.read(stageControllerProvider.notifier).seekRelative(10000);
            _showToast('Seek +10s');
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final bool isDown = event is KeyDownEvent;
    final bool isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) {
      return KeyEventResult.ignored;
    }

    // Back / Escape hierarchy handled uniformly across modals, drawer, HUD, and exit.
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      if (isDown) {
        _handleBackNavigation();
      }
      return KeyEventResult.handled;
    }

    if (_searchOpen || _drawerOpen || _settingsOpen) {
      return KeyEventResult.ignored;
    }

    final StageState state = ref.read(stageControllerProvider);
    final StageController controller =
        ref.read(stageControllerProvider.notifier);

    if (_hudVisible && !state.isIdle) {
      _scheduleHudAutoHide(state);
    }

    if (isRepeat) {
      if (!state.isIdle && !_hudVisible) {
        if (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space ||
            _isDirectionalKey(key)) {
          return KeyEventResult.handled;
        }
      }
      if ((state.isIdle || _hudVisible) &&
          _isDirectionalKey(key) &&
          _recoverFocusIfLost(state)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if ((state.isIdle || _hudVisible) &&
        _isDirectionalKey(key) &&
        _recoverFocusIfLost(state)) {
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (state.isIdle) return KeyEventResult.ignored;
      if (!_hudVisible) {
        _setHudVisible(true);
      } else {
        controller.togglePlayPause();
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.mediaRewind) {
      if (!state.isIdle) {
        controller.seekRelative(-10000);
        if (!_hudVisible) {
          _showToast('Seek -10s');
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.mediaFastForward) {
      if (!state.isIdle) {
        controller.seekRelative(10000);
        if (!_hudVisible) {
          _showToast('Seek +10s');
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.mediaTrackNext) {
      if (!state.isIdle) {
        controller.skipToNext();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.find ||
        key == LogicalKeyboardKey.browserSearch) {
      _openSearch();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info ||
        key == LogicalKeyboardKey.guide) {
      _openDrawer(StageDrawerTab.queue);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.settings) {
      _openSettings();
      return KeyEventResult.handled;
    }

    // Hidden-HUD active playback shortcuts per TV UI/UX Spec 4.3.
    if (!state.isIdle && !_hudVisible) {
      if (key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.space) {
        _setHudVisible(true);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        controller.stepPitch(1).then((_) {
          if (mounted) {
            final int st = ref.read(stageControllerProvider).playback.semitones;
            _showToast('Key: ${formatSemitones(st)}');
          }
        });
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        controller.stepPitch(-1).then((_) {
          if (mounted) {
            final int st = ref.read(stageControllerProvider).playback.semitones;
            _showToast('Key: ${formatSemitones(st)}');
          }
        });
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        controller.seekRelative(-10000);
        _showToast('Seek -10s');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _rightLongPressTimer?.cancel();
        _rightLongPressActive = true;
        _rightLongPressTriggered = false;
        _rightLongPressTimer = Timer(kLongPressRightThreshold, () {
          if (mounted && _rightLongPressActive) {
            _rightLongPressTriggered = true;
            _openDrawer(StageDrawerTab.queue);
          }
        });
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  bool _focusFirstAvailableShelf(
    List<(FocusNode row, FocusNode first)> candidates,
  ) {
    for (final (FocusNode row, FocusNode first) in candidates) {
      if (_focusNodeIfAttached(first)) {
        return true;
      }
      final List<FocusNode> nodes = row.traversalDescendants
          .where((FocusNode n) => n.canRequestFocus && !n.skipTraversal)
          .toList()
        ..sort((FocusNode a, FocusNode b) => a.rect.left.compareTo(b.rect.left));
      if (nodes.isNotEmpty) {
        nodes.first.requestFocus();
        return true;
      }
    }
    return false;
  }

  void _focusIdleHeaderAndScrollTop() {
    _focusNodeIfAttached(_idleSearchFocusNode);
    if (_idleScrollController.hasClients && _idleScrollController.offset > 0) {
      unawaited(
        _idleScrollController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  Future<void> _onHomeTrackSelected(HomeShelfCardData item) async {
    final StageState stageState = ref.read(stageControllerProvider);
    final StageController stageController =
        ref.read(stageControllerProvider.notifier);

    if (stageState.queue.isEmpty) {
      await stageController.playNow(
        item.track,
        singerName: item.singerName,
        defaultLyricsEnabled: item.defaultLyricsEnabled,
      );
      return;
    }

    if (_isShowingTrackDialog) return;
    final TrackPickAction? action;
    _isShowingTrackDialog = true;
    try {
      action = await showTrackActionDialog(
        context,
        track: item.track,
        isIdle: stageState.isIdle,
      );
    } finally {
      _isShowingTrackDialog = false;
    }
    if (!mounted || action == null) return;

    switch (action) {
      case TrackPickAction.playNow:
        await stageController.playNow(
          item.track,
          singerName: item.singerName,
          defaultLyricsEnabled: item.defaultLyricsEnabled,
        );
      case TrackPickAction.addToQueue:
        await stageController.enqueue(
          item.track,
          singerName: item.singerName,
          playIfIdle: false,
          defaultLyricsEnabled: item.defaultLyricsEnabled,
        );
      case TrackPickAction.playNext:
        await stageController.playNext(
          item.track,
          singerName: item.singerName,
          playIfIdle: false,
          defaultLyricsEnabled: item.defaultLyricsEnabled,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AppSettings>(appSettingsProvider,
        (AppSettings? prev, AppSettings next) {
      if (prev?.hudAutoHideSeconds != next.hudAutoHideSeconds) {
        _scheduleHudAutoHide();
      }
    });

    ref.listen<StageState>(stageControllerProvider,
        (StageState? prev, StageState next) {
      final bool wasIdle = prev?.isIdle ?? true;
      final bool wasPlaying = prev?.playback.isPlaying ?? false;
      final String? prevTrackId = prev?.currentTrack?.id;
      final bool hadError = prev != null && _hasErrorOverlay(prev);
      final bool hasError = _hasErrorOverlay(next);

      if (wasIdle && !next.isIdle) {
        _setHudVisible(true, focusPlayPause: true);
      } else if (!wasIdle && next.isIdle) {
        _hudHideTimer?.cancel();
        if (!_hudVisible || _hudStepperAdjusting) {
          setState(() {
            _hudVisible = true;
            _hudStepperAdjusting = false;
          });
        }
      } else if (prevTrackId != next.currentTrack?.id && !next.isIdle) {
        _setHudVisible(true, focusPlayPause: true);
      } else if (!hadError && hasError && !next.isIdle) {
        _hudHideTimer?.cancel();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_drawerOpen && !_searchOpen && !_settingsOpen) {
            _focusNodeIfAttached(_errorRetryFocusNode);
          }
        });
      } else if (!wasPlaying && next.playback.isPlaying) {
        _scheduleHudAutoHide(next);
      } else if (wasPlaying && !next.playback.isPlaying) {
        _hudHideTimer?.cancel();
      }
    });

    final AppSettings settings = ref.watch(appSettingsProvider);
    final StageTheme theme = settings.theme;
    final StageState state = ref.watch(stageControllerProvider);
    final RemoteServerInfo serverInfo = ref.watch(remoteServerInfoProvider);
    final bool needsThemeOverride =
        Theme.of(context).extension<StageTheme>()?.id != theme.id;

    final Widget scaffold = PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) {
          _handleBackNavigation();
        }
      },
      child: Scaffold(
        backgroundColor: theme.stageBackground,
        body: Focus(
          focusNode: _rootFocusNode,
          skipTraversal: true,
          onKeyEvent: _handleKeyEvent,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // Native hardware SurfaceView MUST stay unscaled at 1:1 full-screen.
              if (!state.isIdle)
                const ExcludeFocus(
                  child: KaraokeVideoSurface(),
                ),

              // All Flutter TV UI overlays scale inside TvUiScaleBox.
              TvUiScaleBox(
                scale: settings.uiScale,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    // Base stage layer: Idle ambient stage OR playback overlays.
                    ExcludeFocus(
                      excluding: _drawerOpen || _searchOpen || _settingsOpen,
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          if (state.isIdle)
                            _buildIdleStage(
                              theme,
                              settings,
                              state,
                              serverInfo,
                            )
                          else ...<Widget>[
                            if ((state.currentTrack?.lyricsEnabled ?? false) &&
                                !_hasErrorOverlay(state))
                              LyricsOverlay(
                                lyrics: state.activeLyrics,
                                isLoading: state.isLoadingLyrics,
                                positionMs: state.playback.positionMs,
                                isPlaying: state.playback.isPlaying,
                                tempo: state.playback.tempo,
                                avSyncOffsetMs: state.playback.avSyncOffsetMs,
                                textScale: settings.lyricsTextScale,
                                highlightMode: settings.lyricsHighlightMode,
                                hudVisible: _hudVisible &&
                                    !_drawerOpen &&
                                    !_searchOpen &&
                                    !_settingsOpen,
                              ),
                            if (state.outroTransition != null &&
                                !_hasErrorOverlay(state) &&
                                !_drawerOpen &&
                                !_searchOpen &&
                                !_settingsOpen)
                              TransitionBanner(
                                transition: state.outroTransition!,
                                hudVisible: _hudVisible,
                              ),
                            if (state.isRecoveringStream ||
                                state.isResolvingStream ||
                                (state.playback.status ==
                                        KaraokePlaybackStatus.buffering &&
                                    state.extractionError == null &&
                                    state.playback.errorMessage == null))
                              _buildLoadingIndicator(theme),
                            if (_hasErrorOverlay(state))
                              _buildErrorOverlay(theme, state),
                            if (_hudVisible &&
                                !_drawerOpen &&
                                !_searchOpen &&
                                !_settingsOpen)
                              _buildPlaybackHud(theme, settings, state),
                            if (!_hudVisible &&
                                !_drawerOpen &&
                                !_searchOpen &&
                                !_settingsOpen &&
                                state.showQrBadge)
                              _buildCornerBadge(
                                theme,
                                settings,
                                state,
                                serverInfo,
                              ),
                          ],
                        ],
                      ),
                    ),

                    // Right-aligned 380dp Side Drawer inside overscan bounds.
                    if (_drawerOpen && !_searchOpen && !_settingsOpen)
                      Padding(
                        padding: tvOverscanPadding(settings.uiScale),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: StageDrawer(
                            initialTab: _drawerTab,
                            onClose: _closeDrawer,
                            onOpenSearch: () => _openSearch(),
                            onOpenSettings: _openSettings,
                          ),
                        ),
                      ),

                    // Full-screen TV Search modal.
                    if (_searchOpen && !_settingsOpen)
                      TvSearchModal(
                        initialQuery: _searchInitialQuery,
                        onClose: _closeSearch,
                      ),

                    // Full-screen 2-pane Settings modal.
                    if (_settingsOpen)
                      SettingsModal(
                        onClose: _closeSettings,
                      ),

                    // Instant center-screen toast for D-pad key/seek/queue actions.
                    if (_toastMessage != null)
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 26,
                              vertical: 13,
                            ),
                            decoration: BoxDecoration(
                              color: theme.hudSurfaceElevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: theme.focusAccent,
                                width: 2.5,
                              ),
                            ),
                            child: Text(
                              _toastMessage!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.focusAccent,
                                fontSize: 23,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (needsThemeOverride) {
      return Theme(data: theme.toThemeData(), child: scaffold);
    }
    return scaffold;
  }

  Widget _buildIdleStage(
    StageTheme theme,
    AppSettings settings,
    StageState state,
    RemoteServerInfo serverInfo,
  ) {
    final bool remoteEnabled = settings.remoteServerEnabled;
    final String? serverUrl = remoteEnabled ? serverInfo.url : null;
    final int guestCount = serverInfo.connectedClients;
    final String guestLabel =
        '$guestCount phone${guestCount == 1 ? '' : 's'} connected';
    final HomeFeedState homeFeed = ref.watch(homeFeedProvider);
    final Set<String> queuedVideoIds =
        state.queue.map((QueueItem q) => q.videoId).toSet();

    final List<HomeShelfCardData> karaokeItems = homeFeed.karaokeTracks
        .map(
          (YoutubeTrack t) => HomeShelfCardData(
            track: t,
            badgeLabel: 'KARAOKE',
            subtitle: t.channelName,
            defaultLyricsEnabled: false,
          ),
        )
        .toList(growable: false);

    final List<HomeShelfCardData> songItems = homeFeed.songTracks
        .map(
          (YoutubeTrack t) => HomeShelfCardData(
            track: t,
            badgeLabel: 'LYRICS ON',
            badgeAccent: theme.focusAccent,
            subtitle: t.channelName,
            defaultLyricsEnabled: true,
          ),
        )
        .toList(growable: false);

    final List<HomeShelfCardData> recentItems = state.recentFavorites
        .map(
          (RecentFavorite fav) => HomeShelfCardData(
            track: fav.toYoutubeTrack(),
            badgeLabel: 'RECENT',
            secondaryBadge: fav.semitoneOffset != 0
                ? 'Key ${formatKeyShort(fav.semitoneOffset)}'
                : (fav.lyricsDefault ? 'LYRICS ON' : null),
            subtitle: fav.channelName.isNotEmpty
                ? '${fav.singerName} • ${fav.channelName}'
                : fav.singerName,
            singerName: fav.singerName,
            defaultLyricsEnabled: fav.lyricsDefault,
          ),
        )
        .toList(growable: false);

    final List<(FocusNode row, FocusNode first)> allShelves =
        <(FocusNode row, FocusNode first)>[
      (_karaokeRowFocusNode, _firstKaraokeFocusNode),
      (_songsRowFocusNode, _firstSongFocusNode),
      (_recentRowFocusNode, _firstRecentFocusNode),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.stageBackground,
        gradient: RadialGradient(
          center: const Alignment(-0.75, -0.8),
          radius: 1.35,
          colors: <Color>[
            theme.ambientPrimaryGlow,
            theme.ambientMidStop,
            theme.stageBackground,
          ],
          stops: const <double>[0.0, 0.45, 1.0],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // Subtle secondary stage glow (single static gradient pass).
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.88, 0.85),
                radius: 1.0,
                colors: <Color>[
                  theme.ambientSecondaryGlow,
                  theme.stageBackground.withAlpha(0),
                ],
                stops: const <double>[0.0, 0.72],
              ),
            ),
          ),
          Padding(
            padding: tvOverscanPadding(settings.uiScale),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Pinned Top Header Bar
                Focus(
                  focusNode: _idleTopRowFocusNode,
                  skipTraversal: true,
                  canRequestFocus: false,
                  onKeyEvent: (FocusNode node, KeyEvent event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      _moveHorizontalInRow(
                        _idleTopRowFocusNode,
                        forward: false,
                      );
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      _moveHorizontalInRow(
                        _idleTopRowFocusNode,
                        forward: true,
                      );
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      _focusFirstAvailableShelf(allShelves);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[
                              theme.logoGradientStart,
                              theme.logoGradientEnd,
                            ],
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: theme.focusAccent,
                            width: 1.5,
                          ),
                        ),
                        child: Icon(
                          Icons.mic_external_on_rounded,
                          color: theme.focusAccent,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              'StageCast TV',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.textPrimary,
                                fontSize: 23,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                                height: 1.1,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Living Room Karaoke Stage',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.textMuted,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                TvFocusButton(
                                  focusNode: _idleSearchFocusNode,
                                  label: 'Search YouTube',
                                  icon: Icons.search_rounded,
                                  variant: TvButtonVariant.primary,
                                  compact: true,
                                  autofocus: true,
                                  selected: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 8,
                                  ),
                                  onPressed: () => _openSearch(),
                                ),
                                const SizedBox(width: 8),
                                TvFocusButton(
                                  label: 'Refresh',
                                  icon: Icons.refresh_rounded,
                                  variant: TvButtonVariant.secondary,
                                  compact: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 8,
                                  ),
                                  onPressed: () {
                                    unawaited(
                                      ref
                                          .read(homeFeedProvider.notifier)
                                          .refresh(),
                                    );
                                  },
                                ),
                                const SizedBox(width: 8),
                                TvFocusButton(
                                  label: 'Controls (${state.queue.length})',
                                  icon: Icons.tune_rounded,
                                  variant: TvButtonVariant.secondary,
                                  compact: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 8,
                                  ),
                                  onPressed: () =>
                                      _openDrawer(StageDrawerTab.queue),
                                ),
                                const SizedBox(width: 8),
                                TvFocusButton(
                                  label: 'Settings',
                                  icon: Icons.settings_rounded,
                                  variant: TvButtonVariant.secondary,
                                  compact: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 8,
                                  ),
                                  onPressed: _openSettings,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Vertically scrollable home feed: Hero QR + 3 video shelves
                Expanded(
                  child: SingleChildScrollView(
                    controller: _idleScrollController,
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        // Guest QR / Solo TV Hero Card (non-focusable, scrolls up)
                        ExcludeFocus(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: <Color>[
                                  theme.heroCardGradientStart,
                                  theme.heroCardGradientEnd,
                                ],
                              ),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: theme.hudBorderStrong,
                                width: 1.2,
                              ),
                            ),
                            child: Row(
                              children: <Widget>[
                                // Left: QR Code OR Solo TV icon block
                                if (!remoteEnabled)
                                  Container(
                                    width: 118,
                                    height: 118,
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: theme.stageBackground,
                                      borderRadius: BorderRadius.circular(13),
                                      border: Border.all(
                                        color: theme.hudBorder,
                                        width: 1.2,
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: <Widget>[
                                        Icon(
                                          Icons.phonelink_off_rounded,
                                          color: theme.focusAccent,
                                          size: 30,
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          'Solo TV Mode',
                                          textAlign: TextAlign.center,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: theme.textMuted,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            height: 1.2,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else if (serverUrl != null)
                                  Container(
                                    padding: const EdgeInsets.all(7),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                    child: QrImageView(
                                      data: serverUrl,
                                      version: QrVersions.auto,
                                      size: 104,
                                      padding: EdgeInsets.zero,
                                      backgroundColor: Colors.white,
                                    ),
                                  )
                                else
                                  Container(
                                    width: 118,
                                    height: 118,
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: theme.stageBackground,
                                      borderRadius: BorderRadius.circular(13),
                                      border: Border.all(
                                        color: theme.hudBorder,
                                        width: 1.2,
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: <Widget>[
                                        Icon(
                                          serverInfo.errorMessage != null
                                              ? Icons.wifi_off_rounded
                                              : Icons.wifi_find_rounded,
                                          color: serverInfo.errorMessage != null
                                              ? theme.statusRed
                                              : theme.focusAccent,
                                          size: 28,
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          serverInfo.errorMessage ??
                                              'Waiting for Wi-Fi / LAN IP...',
                                          textAlign: TextAlign.center,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: theme.textMuted,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            height: 1.2,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                const SizedBox(width: 22),

                                // Right: Clear welcome copy, LAN link, and remote hints
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: theme.focusSurface,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: theme.selectedBorder,
                                            width: 1.0,
                                          ),
                                        ),
                                        child: Text(
                                          remoteEnabled
                                              ? 'GUEST PHONE REMOTE'
                                              : 'SOLO TV MODE',
                                          style: TextStyle(
                                            color: theme.focusAccent,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.9,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        remoteEnabled
                                            ? 'Scan with your phone to queue a song'
                                            : 'Phone Remote Off',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: theme.textPrimary,
                                          fontSize: 19,
                                          fontWeight: FontWeight.w800,
                                          height: 1.15,
                                          letterSpacing: -0.2,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        !remoteEnabled
                                            ? 'Control everything with your TV remote. Re-enable anytime in Settings > Phone Remote.'
                                            : serverUrl != null
                                                ? 'Same Wi-Fi, no app install required. Or open this link on any phone:'
                                                : 'Connect this TV to Wi-Fi so guests can scan and control the stage.',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: theme.textSecondary,
                                          fontSize: 12,
                                          height: 1.2,
                                        ),
                                      ),
                                      if (remoteEnabled) ...<Widget>[
                                        const SizedBox(height: 7),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: <Widget>[
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 11,
                                                vertical: 5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: theme.stageBackground,
                                                borderRadius:
                                                    BorderRadius.circular(9),
                                                border: Border.all(
                                                  color: serverUrl != null
                                                      ? theme.selectedBorder
                                                      : theme.hudBorder,
                                                  width: 1.2,
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: <Widget>[
                                                  Icon(
                                                    serverUrl != null
                                                        ? Icons.link_rounded
                                                        : Icons
                                                            .hourglass_top_rounded,
                                                    size: 15,
                                                    color: serverUrl != null
                                                        ? theme.focusAccent
                                                        : theme.textMuted,
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Flexible(
                                                    child: Text(
                                                      serverUrl ??
                                                          'Server starting on port ${serverInfo.port}...',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: serverUrl != null
                                                            ? theme.focusAccent
                                                            : theme.textMuted,
                                                        fontSize: 12.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        letterSpacing: 0.2,
                                                        fontFeatures: const <FontFeature>[
                                                          FontFeature
                                                              .tabularFigures(),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (serverUrl != null)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: theme.stageBackground,
                                                  borderRadius:
                                                      BorderRadius.circular(9),
                                                  border: Border.all(
                                                    color: guestCount > 0
                                                        ? theme.statusGreen
                                                        : theme.hudBorder,
                                                    width: 1.2,
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: <Widget>[
                                                    Container(
                                                      width: 8,
                                                      height: 8,
                                                      decoration: BoxDecoration(
                                                        color: guestCount > 0
                                                            ? theme.statusGreen
                                                            : theme.textMuted,
                                                        shape: BoxShape.circle,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Text(
                                                      guestLabel,
                                                      style: TextStyle(
                                                        color: guestCount > 0
                                                            ? theme.statusGreen
                                                            : theme
                                                                .textSecondary,
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      const TvKeycapHintBar(
                                        spacing: 12,
                                        items: <TvKeycapItem>[
                                          TvKeycapItem(
                                            keyLabel: 'OK',
                                            actionLabel: 'HUD',
                                          ),
                                          TvKeycapItem(
                                            keyLabel: '▲/▼',
                                            actionLabel: 'Key ±1',
                                          ),
                                          TvKeycapItem(
                                            keyLabel: '◄/►',
                                            actionLabel: 'Seek ±10s',
                                          ),
                                          TvKeycapItem(
                                            keyLabel: 'MENU',
                                            actionLabel: 'Controls',
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Row 1: Karaoke Suggestions (Lyrics default OFF)
                        HomeVideoShelf(
                          title: 'KARAOKE SUGGESTIONS',
                          defaultChipLabel: 'LYRICS OFF',
                          items: karaokeItems,
                          isLoading: homeFeed.isLoadingKaraoke,
                          errorMessage: homeFeed.karaokeError,
                          rowFocusNode: _karaokeRowFocusNode,
                          firstItemFocusNode: _firstKaraokeFocusNode,
                          queuedVideoIds: queuedVideoIds,
                          onItemPressed: _onHomeTrackSelected,
                          onRetry: () => unawaited(
                            ref.read(homeFeedProvider.notifier).retryKaraoke(),
                          ),
                          onMoveUp: _focusIdleHeaderAndScrollTop,
                          onMoveDown: () => _focusFirstAvailableShelf(
                            <(FocusNode, FocusNode)>[
                              (_songsRowFocusNode, _firstSongFocusNode),
                              (_recentRowFocusNode, _firstRecentFocusNode),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Row 2: Songs (Lyrics default ON, Vocal Cut stays OFF)
                        HomeVideoShelf(
                          title: 'SONGS',
                          defaultChipLabel: 'LYRICS ON',
                          defaultChipAccent: theme.focusAccent,
                          items: songItems,
                          isLoading: homeFeed.isLoadingSongs,
                          errorMessage: homeFeed.songsError,
                          rowFocusNode: _songsRowFocusNode,
                          firstItemFocusNode: _firstSongFocusNode,
                          queuedVideoIds: queuedVideoIds,
                          onItemPressed: _onHomeTrackSelected,
                          onRetry: () => unawaited(
                            ref.read(homeFeedProvider.notifier).retrySongs(),
                          ),
                          onMoveUp: () {
                            if (!_focusFirstAvailableShelf(
                              <(FocusNode, FocusNode)>[
                                (_karaokeRowFocusNode, _firstKaraokeFocusNode),
                              ],
                            )) {
                              _focusIdleHeaderAndScrollTop();
                            }
                          },
                          onMoveDown: () => _focusFirstAvailableShelf(
                            <(FocusNode, FocusNode)>[
                              (_recentRowFocusNode, _firstRecentFocusNode),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Row 3: Recent Plays (recalls saved singer preferences)
                        HomeVideoShelf(
                          title: 'RECENT PLAYS',
                          defaultChipLabel: 'RECENTLY SUNG',
                          items: recentItems,
                          emptyMessage:
                              'Sing a song from Karaoke, Songs, or Search to see your Recent Plays here.',
                          rowFocusNode: _recentRowFocusNode,
                          firstItemFocusNode: _firstRecentFocusNode,
                          queuedVideoIds: queuedVideoIds,
                          onItemPressed: _onHomeTrackSelected,
                          onMoveUp: () {
                            if (!_focusFirstAvailableShelf(
                              <(FocusNode, FocusNode)>[
                                (_songsRowFocusNode, _firstSongFocusNode),
                                (_karaokeRowFocusNode, _firstKaraokeFocusNode),
                              ],
                            )) {
                              _focusIdleHeaderAndScrollTop();
                            }
                          },
                          onMoveDown: () {},
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingIndicator(StageTheme theme) {
    return IgnorePointer(
      child: Center(
        child: SizedBox(
          width: 44,
          height: 44,
          child: CircularProgressIndicator(
            color: theme.focusAccent,
            strokeWidth: 4.0,
          ),
        ),
      ),
    );
  }

  Widget _buildErrorOverlay(StageTheme theme, StageState state) {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    final String errorText =
        state.extractionError ?? state.playback.errorMessage ?? 'Playback error';

    return Center(
      child: Focus(
        focusNode: _errorRowFocusNode,
        skipTraversal: true,
        canRequestFocus: false,
        onKeyEvent: (FocusNode node, KeyEvent event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _moveHorizontalInRow(_errorRowFocusNode, forward: false);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _moveHorizontalInRow(_errorRowFocusNode, forward: true);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            if (_hudVisible) {
              _focusNodeIfAttached(_hudSearchFocusNode);
            }
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            if (_hudVisible) {
              _focusNodeIfAttached(_playPauseFocusNode);
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: theme.hudSurfaceElevated,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: theme.statusRed, width: 1.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.error_outline_rounded,
                color: theme.statusRed,
                size: 36,
              ),
              const SizedBox(height: 10),
              Text(
                errorText,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textPrimary,
                  fontSize: 15,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TvFocusButton(
                    focusNode: _errorRetryFocusNode,
                    label: 'Retry',
                    icon: Icons.refresh_rounded,
                    variant: TvButtonVariant.primary,
                    compact: true,
                    autofocus: true,
                    onPressed: () => controller.retryCurrentTrack(),
                  ),
                  const SizedBox(width: 12),
                  TvFocusButton(
                    label: state.hasNext ? 'Skip Next' : 'Back to Stage',
                    icon: state.hasNext
                        ? Icons.skip_next_rounded
                        : Icons.home_rounded,
                    variant: TvButtonVariant.secondary,
                    compact: true,
                    onPressed: () => controller.skipToNext(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCornerBadge(
    StageTheme theme,
    AppSettings settings,
    StageState state,
    RemoteServerInfo serverInfo,
  ) {
    final String? serverUrl =
        settings.remoteServerEnabled ? serverInfo.url : null;
    final bool hasKeyShift = state.playback.semitones != 0;
    final bool hasTempoShift = (state.playback.tempo - 1.0).abs() >= 0.005;

    return Positioned(
      top: kOverscanVertical,
      right: kOverscanHorizontal,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
          color: theme.cornerBadgeSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.hudBorder, width: 1.2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (hasKeyShift) ...<Widget>[
                      _HudPill(
                        label: 'Key ${formatSemitones(state.playback.semitones)}',
                        color: theme.focusAccent,
                      ),
                      const SizedBox(width: 5),
                    ],
                    if (hasTempoShift) ...<Widget>[
                      _HudPill(
                        label: '${state.playback.tempo.toStringAsFixed(2)}x',
                        color: theme.textPrimary,
                      ),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      'Queue: ${state.queue.length}',
                      style: TextStyle(
                        color: theme.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
                if (serverUrl != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    serverUrl,
                    style: TextStyle(
                      color: theme.focusAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 3),
                Text(
                  'OK: HUD',
                  style: TextStyle(
                    color: theme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            if (serverUrl != null) ...<Widget>[
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xEBFFFFFF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: QrImageView(
                  data: serverUrl,
                  version: QrVersions.auto,
                  size: 68,
                  padding: EdgeInsets.zero,
                  backgroundColor: Colors.transparent,
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: Color(0xFF080B12),
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Color(0xFF080B12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPlaybackHud(
    StageTheme theme,
    AppSettings settings,
    StageState state,
  ) {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    final KaraokePlaybackState playback = state.playback;
    final QueueItem? track = state.currentTrack;

    final int durationMs = playback.durationMs > 0
        ? playback.durationMs
        : (track?.durationSec ?? 0) * 1000;
    final double progress = durationMs > 0
        ? (playback.positionMs / durationMs).clamp(0.0, 1.0)
        : 0.0;
    final bool hasTempoShift = (playback.tempo - 1.0).abs() >= 0.005;

    return Padding(
      padding: tvOverscanPadding(settings.uiScale),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Slim Top "Now Playing" Bar
          Focus(
            focusNode: _hudTopRowFocusNode,
            skipTraversal: true,
            canRequestFocus: false,
            onKeyEvent: (FocusNode node, KeyEvent event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                _moveHorizontalInRow(_hudTopRowFocusNode, forward: false);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                _moveHorizontalInRow(_hudTopRowFocusNode, forward: true);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                if (_hasErrorOverlay(state) &&
                    _focusNodeIfAttached(_errorRetryFocusNode)) {
                  return KeyEventResult.handled;
                }
                _focusNodeIfAttached(_playPauseFocusNode);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: theme.hudSurface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: theme.hudBorder, width: 1.2),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: theme.focusSurface,
                      borderRadius: BorderRadius.circular(9),
                      border:
                          Border.all(color: theme.selectedBorder, width: 1.0),
                    ),
                    child: Icon(
                      Icons.music_note_rounded,
                      color: theme.focusAccent,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          track?.title ?? 'StageCast TV',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: theme.textPrimary,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          track != null
                              ? '${track.singerName}  •  ${track.channelName}'
                              : '',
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
                  const SizedBox(width: 10),
                  _HudPill(
                    label: 'KEY ${formatSemitones(playback.semitones)}',
                    color: playback.semitones != 0
                        ? theme.focusAccent
                        : theme.textMuted,
                  ),
                  if (hasTempoShift) ...<Widget>[
                    const SizedBox(width: 6),
                    _HudPill(
                      label: '${playback.tempo.toStringAsFixed(2)}x',
                      color: theme.focusAccent,
                    ),
                  ],
                  if (track?.vocalCut ?? false) ...<Widget>[
                    const SizedBox(width: 6),
                    _HudPill(
                      label: track!.vocalVolume <= 0.005
                          ? 'VOCAL CUT'
                          : 'VOCALS ${formatVocalVolume(track.vocalVolume)}',
                      color: theme.statusAmber,
                    ),
                  ],
                  if (track?.lyricsEnabled ?? false) ...<Widget>[
                    const SizedBox(width: 6),
                    _HudPill(
                      label: 'LYRICS',
                      color: theme.focusAccent,
                    ),
                  ],
                  const SizedBox(width: 10),
                  TvFocusButton(
                    focusNode: _hudSearchFocusNode,
                    label: 'Search',
                    icon: Icons.search_rounded,
                    variant: TvButtonVariant.secondary,
                    compact: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),
                    onFocusChange: (_) => _scheduleHudAutoHide(),
                    onPressed: () => _openSearch(),
                  ),
                  const SizedBox(width: 8),
                  TvFocusButton(
                    label: state.showQrBadge ? 'QR: ON' : 'QR: OFF',
                    icon: Icons.qr_code_2_rounded,
                    variant: TvButtonVariant.subtle,
                    selected: state.showQrBadge,
                    compact: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),
                    onFocusChange: (_) => _scheduleHudAutoHide(),
                    onPressed: () {
                      controller.toggleQrBadge();
                      _scheduleHudAutoHide();
                    },
                  ),
                ],
              ),
            ),
          ),

          // Streamlined Bottom Control Dock (no Hide HUD button; auto-hide configurable)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 11),
            decoration: BoxDecoration(
              color: theme.hudSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.hudBorder, width: 1.2),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Progress track
                Row(
                  children: <Widget>[
                    Text(
                      formatDurationMs(playback.positionMs),
                      style: TextStyle(
                        color: theme.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 8,
                          backgroundColor: theme.progressTrackColor,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            theme.focusAccent,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      formatDurationMs(durationMs),
                      style: TextStyle(
                        color: theme.textMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 11),

                // Row 1: Primary Transport (5 stops)
                Focus(
                  focusNode: _hudTransportRowFocusNode,
                  skipTraversal: true,
                  canRequestFocus: false,
                  onKeyEvent: (FocusNode node, KeyEvent event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      _moveHorizontalInRow(
                        _hudTransportRowFocusNode,
                        forward: false,
                      );
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      _moveHorizontalInRow(
                        _hudTransportRowFocusNode,
                        forward: true,
                      );
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      if (_hasErrorOverlay(state) &&
                          _focusNodeIfAttached(_errorRetryFocusNode)) {
                        return KeyEventResult.handled;
                      }
                      _focusNodeIfAttached(_hudSearchFocusNode);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      if (!_focusNearestInRow(_hudStageRowFocusNode)) {
                        _focusNodeIfAttached(_hudKeyPillFocusNode);
                      }
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        TvFocusButton(
                          label: 'Restart',
                          icon: Icons.replay_rounded,
                          variant: TvButtonVariant.subtle,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.restartCurrent();
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 10),
                        TvFocusButton(
                          label: '-10s',
                          icon: Icons.replay_10_rounded,
                          variant: TvButtonVariant.secondary,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.seekRelative(-10000);
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 12),
                        TvFocusButton(
                          focusNode: _playPauseFocusNode,
                          label: playback.isPlaying ? 'Pause' : 'Play',
                          icon: playback.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          variant: TvButtonVariant.primary,
                          autofocus: true,
                          selected: true,
                          compact: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 9,
                          ),
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.togglePlayPause();
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 12),
                        TvFocusButton(
                          label: '+10s',
                          icon: Icons.forward_10_rounded,
                          variant: TvButtonVariant.secondary,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.seekRelative(10000);
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 10),
                        TvFocusButton(
                          label: state.hasNext ? 'Next' : 'Stage',
                          icon: state.hasNext
                              ? Icons.skip_next_rounded
                              : Icons.stop_rounded,
                          variant: TvButtonVariant.secondary,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.skipToNext();
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Row 2: Compact Stage Strip (5 stops: Key, Tempo, Vocals, Lyrics, Queue)
                Focus(
                  focusNode: _hudStageRowFocusNode,
                  skipTraversal: true,
                  canRequestFocus: false,
                  onKeyEvent: (FocusNode node, KeyEvent event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (_hudStepperAdjusting) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      _moveHorizontalInRow(
                        _hudStageRowFocusNode,
                        forward: false,
                      );
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      _moveHorizontalInRow(
                        _hudStageRowFocusNode,
                        forward: true,
                      );
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      if (!_focusNearestInRow(_hudTransportRowFocusNode)) {
                        _focusNodeIfAttached(_playPauseFocusNode);
                      }
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        TvStepperPill(
                          focusNode: _hudKeyPillFocusNode,
                          label: 'Key',
                          valueText: formatSemitones(playback.semitones),
                          icon: Icons.music_note_rounded,
                          isModified: playback.semitones != 0,
                          canDecrement: playback.semitones > kMinSemitones,
                          canIncrement: playback.semitones < kMaxSemitones,
                          onAdjustModeChanged: _onStepperAdjustModeChanged,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onDecrement: () async {
                            await controller.stepPitch(-1);
                            _scheduleHudAutoHide();
                          },
                          onIncrement: () async {
                            await controller.stepPitch(1);
                            _scheduleHudAutoHide();
                          },
                          onReset: () async {
                            await controller.setPitch(0);
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 8),
                        TvStepperPill(
                          label: 'Tempo',
                          valueText: '${playback.tempo.toStringAsFixed(2)}x',
                          icon: Icons.speed_rounded,
                          isModified: hasTempoShift,
                          canDecrement: playback.tempo > kMinTempo,
                          canIncrement: playback.tempo < kMaxTempo,
                          onAdjustModeChanged: _onStepperAdjustModeChanged,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onDecrement: () async {
                            await controller.stepTempo(-kTempoStep);
                            _scheduleHudAutoHide();
                          },
                          onIncrement: () async {
                            await controller.stepTempo(kTempoStep);
                            _scheduleHudAutoHide();
                          },
                          onReset: () async {
                            await controller.setTempo(1.0);
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 8),
                        TvStepperPill(
                          label: 'Vocals',
                          valueText: (track?.vocalCut ?? false)
                              ? formatVocalVolume(track!.vocalVolume)
                              : 'OFF',
                          icon: (track?.vocalCut ?? false)
                              ? Icons.mic_off_rounded
                              : Icons.mic_rounded,
                          isModified: track?.vocalCut ?? false,
                          canDecrement:
                              (track?.effectiveVocalVolume ?? kMaxVocalVolume) >
                                  kMinVocalVolume + 0.005,
                          canIncrement:
                              (track?.effectiveVocalVolume ?? kMaxVocalVolume) <
                                  kMaxVocalVolume - 0.005,
                          onAdjustModeChanged: (bool adjusting) {
                            _onStepperAdjustModeChanged(adjusting);
                            if (adjusting &&
                                !(ref
                                        .read(stageControllerProvider)
                                        .currentTrack
                                        ?.vocalCut ??
                                    false)) {
                              unawaited(controller.setVocalCut(true));
                            }
                          },
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onDecrement: () async {
                            await controller.stepVocalVolume(-kVocalVolumeStep);
                            _scheduleHudAutoHide();
                          },
                          onIncrement: () async {
                            await controller.stepVocalVolume(kVocalVolumeStep);
                            _scheduleHudAutoHide();
                          },
                          onReset: () async {
                            await controller.setVocalCut(false);
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: (track?.lyricsEnabled ?? false)
                              ? 'Lyrics: ON'
                              : 'Lyrics: OFF',
                          icon: (track?.lyricsEnabled ?? false)
                              ? Icons.subtitles_rounded
                              : Icons.subtitles_off_rounded,
                          variant: TvButtonVariant.secondary,
                          selected: track?.lyricsEnabled ?? false,
                          compact: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () async {
                            final bool next = !(track?.lyricsEnabled ?? false);
                            await controller.setLyricsEnabled(next);
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: 'Queue (${state.queue.length})',
                          icon: Icons.queue_music_rounded,
                          variant: TvButtonVariant.secondary,
                          compact: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () => _openDrawer(StageDrawerTab.queue),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),

                // Dynamic keycap hint footer
                Center(
                  child: TvKeycapHintBar(
                    alignment: WrapAlignment.center,
                    spacing: 16,
                    items: _hudStepperAdjusting
                        ? const <TvKeycapItem>[
                            TvKeycapItem(
                              keyLabel: '◄/►',
                              actionLabel: 'Adjust',
                            ),
                            TvKeycapItem(keyLabel: '▼', actionLabel: 'Reset'),
                            TvKeycapItem(
                              keyLabel: 'OK / BACK',
                              actionLabel: 'Done',
                            ),
                          ]
                        : const <TvKeycapItem>[
                            TvKeycapItem(keyLabel: 'OK', actionLabel: 'Select'),
                            TvKeycapItem(
                              keyLabel: 'MENU',
                              actionLabel: 'Controls',
                            ),
                            TvKeycapItem(keyLabel: 'BACK', actionLabel: 'Hide'),
                          ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HudPill extends StatelessWidget {
  const _HudPill({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.stageBackground,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color, width: 1.2),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
