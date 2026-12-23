import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_keycap_hint.dart';
import '../../core/tv_motion.dart';
import '../../core/tv_stepper_pill.dart';
import '../../core/tv_ui_scale_box.dart';
import '../../data/db/app_database.dart';
import '../../data/lyrics/lyrics_models.dart';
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

enum _PlaybackOrigin { home, search }

enum _HomeShelfKind { karaoke, songs, recent }

enum _BackSource { keyEvent, popRoute }

/// Primary 10-foot StageCast TV screen implementing the Midnight Lounge Idle
/// stage with scrollable video shelves, full-screen native SurfaceView playback,
/// 3-second auto-hide HUD with compact stepper pills, 380dp side drawer, TV
/// search modal, and Google TV remote keymap.
class StageScreen extends ConsumerStatefulWidget {
  const StageScreen({super.key});

  @override
  ConsumerState<StageScreen> createState() => _StageScreenState();
}

class _StageScreenState extends ConsumerState<StageScreen>
    with SingleTickerProviderStateMixin {
  final FocusNode _rootFocusNode = FocusNode(debugLabel: 'StageScreenRoot');
  final FocusNode _idleTopRowFocusNode = FocusNode(debugLabel: 'IdleTopRow');
  final FocusNode _hudTopRowFocusNode = FocusNode(debugLabel: 'HudTopRow');
  final FocusNode _errorRowFocusNode = FocusNode(debugLabel: 'ErrorOverlayRow');
  final FocusNode _hudTransportRowFocusNode =
      FocusNode(debugLabel: 'HudTransportRow');
  final FocusNode _hudStageRowFocusNode =
      FocusNode(debugLabel: 'HudStageRow');
  final FocusNode _playPauseFocusNode = FocusNode(debugLabel: 'HudPlayPause');
  final FocusNode _hudMinimizeFocusNode =
      FocusNode(debugLabel: 'HudMinimizeBtn');
  final FocusNode _hudSearchFocusNode = FocusNode(debugLabel: 'HudSearchBtn');
  final FocusNode _hudKeyPillFocusNode = FocusNode(debugLabel: 'HudKeyPill');
  final FocusNode _errorRetryFocusNode = FocusNode(debugLabel: 'ErrorRetryBtn');
  final FocusNode _idleSearchFocusNode = FocusNode(debugLabel: 'IdleSearchBtn');
  final FocusNode _homeMaximizeFocusNode =
      FocusNode(debugLabel: 'HomeMaximizeBtn');
  final GlobalKey<NavigatorState> _workspaceNavigatorKey =
      GlobalKey<NavigatorState>(debugLabel: 'StageWorkspaceNav');
  final ScrollController _idleScrollController = ScrollController();
  final GlobalKey<HomeVideoShelfState> _karaokeShelfKey =
      GlobalKey<HomeVideoShelfState>();
  final GlobalKey<HomeVideoShelfState> _songsShelfKey =
      GlobalKey<HomeVideoShelfState>();
  final GlobalKey<HomeVideoShelfState> _recentShelfKey =
      GlobalKey<HomeVideoShelfState>();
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
  double _hudBottomDockHeight = LyricsOverlay.defaultHudDockHeight;
  bool _isMinimized = false;
  bool _restoreLyricsOffOnMaximize = false;
  bool _drawerOpen = false;
  StageDrawerTab _drawerTab = StageDrawerTab.queue;
  bool _searchOpen = false;
  bool _settingsOpen = false;
  bool _isShowingTrackDialog = false;
  bool _videoSurfaceCreated = false;
  int _searchSessionId = 0;
  int _drawerSessionId = 0;
  GlobalKey<SettingsModalState> _settingsModalKey =
      GlobalKey<SettingsModalState>(debugLabel: 'SettingsModal');
  int _homeReturnTick = 0;
  late final AnimationController _veilController;
  late final CurvedAnimation _veilCurved;
  bool _veilActive = false;
  bool _veilHoldingForSurface = false;
  int _veilMaxAlpha = 255;
  Timer? _veilFallbackTimer;
  String? _searchInitialQuery;
  String? _searchFocusVideoId;
  String? _searchFallbackFocusVideoId;
  _PlaybackOrigin _lastPlaybackOrigin = _PlaybackOrigin.home;
  _HomeShelfKind? _lastHomeShelf;
  String? _lastHomeSingerName;
  String? _lastPlayedVideoId;
  _HomeShelfKind? _pendingHomeReturnShelf;
  String? _pendingHomeReturnVideoId;
  String? _pendingHomeReturnFallbackVideoId;
  String? _pendingHomeReturnSingerName;
  String? _toastMessage;

  Timer? _hudHideTimer;
  Timer? _toastTimer;
  Timer? _rightLongPressTimer;
  bool _rightLongPressActive = false;
  bool _rightLongPressTriggered = false;
  static const Duration _kBackDedupWindow = Duration(milliseconds: 250);
  DateTime? _lastBackPressedAt;
  bool _backKeyIsDown = false;
  DateTime? _lastBackKeyDownAt;
  DateTime? _lastBackKeyUpAt;
  _BackSource? _lastBackSource;
  DateTime? _lastBackHandledAt;

  @override
  void initState() {
    super.initState();
    _veilController = AnimationController(
      vsync: this,
      duration: kTvMotionVideoVeil,
      reverseDuration: kTvMotionVideoVeil,
      value: 0.0,
    );
    _veilCurved = CurvedAnimation(
      parent: _veilController,
      curve: kTvCurveEnter,
    );
    _veilController.addStatusListener(_handleVeilStatus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(homeFeedProvider.notifier).loadIfNeeded());
      }
    });
  }

  void _handleVeilStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        !_veilHoldingForSurface &&
        _veilActive &&
        mounted) {
      setState(() => _veilActive = false);
    }
  }

  void _startVideoEnterVeil() {
    _veilFallbackTimer?.cancel();
    final Duration veilDuration = tvMotionDuration(
      context,
      kTvMotionVideoVeil,
      type: TvMotionScaleType.transition,
    );
    if (veilDuration == Duration.zero) {
      _veilActive = false;
      _veilHoldingForSurface = false;
      _veilController.value = 0.0;
      return;
    }
    _veilActive = true;
    _veilMaxAlpha = 255;
    _veilController.reverseDuration = veilDuration;
    _veilController.value = 1.0;
    if (defaultTargetPlatform == TargetPlatform.android &&
        !_videoSurfaceCreated) {
      _veilHoldingForSurface = true;
      _veilFallbackTimer = Timer(kTvMotionVideoVeil, () {
        if (mounted && _veilHoldingForSurface) {
          _releaseVideoVeil();
        }
      });
    } else {
      _veilHoldingForSurface = false;
      _veilController.reverse();
    }
  }

  void _releaseVideoVeil() {
    _veilFallbackTimer?.cancel();
    if (!_veilHoldingForSurface) return;
    _veilHoldingForSurface = false;
    final Duration veilDuration = tvMotionDuration(
      context,
      kTvMotionVideoVeil,
      type: TvMotionScaleType.transition,
    );
    if (veilDuration == Duration.zero) {
      _veilController.value = 0.0;
      if (_veilActive && mounted) {
        setState(() => _veilActive = false);
      }
      return;
    }
    _veilController.reverseDuration = veilDuration;
    _veilController.reverse();
  }

  void _startHomeReturnVeil() {
    _veilFallbackTimer?.cancel();
    _veilHoldingForSurface = false;
    final Duration veilDuration = tvMotionDuration(
      context,
      const Duration(milliseconds: 180),
      type: TvMotionScaleType.transition,
    );
    if (veilDuration == Duration.zero) {
      _veilActive = false;
      _veilController.value = 0.0;
      return;
    }
    _veilActive = true;
    _veilMaxAlpha = 200;
    _veilController.reverseDuration = veilDuration;
    _veilController.value = 1.0;
    _veilController.reverse();
  }

  @override
  void dispose() {
    _hudHideTimer?.cancel();
    _toastTimer?.cancel();
    _rightLongPressTimer?.cancel();
    _veilFallbackTimer?.cancel();
    _veilController.removeStatusListener(_handleVeilStatus);
    _veilCurved.dispose();
    _veilController.dispose();
    _idleScrollController.dispose();
    _rootFocusNode.dispose();
    _idleTopRowFocusNode.dispose();
    _hudTopRowFocusNode.dispose();
    _errorRowFocusNode.dispose();
    _hudTransportRowFocusNode.dispose();
    _hudStageRowFocusNode.dispose();
    _playPauseFocusNode.dispose();
    _hudMinimizeFocusNode.dispose();
    _hudSearchFocusNode.dispose();
    _hudKeyPillFocusNode.dispose();
    _errorRetryFocusNode.dispose();
    _idleSearchFocusNode.dispose();
    _homeMaximizeFocusNode.dispose();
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

  bool _hasOpenWorkspaceDialog() =>
      _workspaceNavigatorKey.currentState?.canPop() ?? false;

  void _popAllWorkspaceDialogs() {
    _workspaceNavigatorKey.currentState
        ?.popUntil((Route<dynamic> route) => route.isFirst);
  }

  bool _recoverFocusIfLost(StageState state) {
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary != _rootFocusNode) {
      return false;
    }
    if (state.isIdle || _isMinimized) {
      return _focusNodeIfAttached(_idleSearchFocusNode) ||
          _focusNodeIfAttached(_homeMaximizeFocusNode);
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

  void _onHudBottomDockHeightChanged(double height) {
    if (!mounted || (height - _hudBottomDockHeight).abs() <= 0.5) return;
    setState(() => _hudBottomDockHeight = height);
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
        !_isMinimized &&
        _hudVisible &&
        !_hudStepperAdjusting &&
        !_drawerOpen &&
        !_searchOpen &&
        !_settingsOpen &&
        state.playback.isPlaying &&
        !hasError) {
      _hudHideTimer = Timer(autoHideDuration, () {
        if (mounted &&
            !_isMinimized &&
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
      if (!_searchOpen) {
        _searchSessionId++;
      }
      _searchInitialQuery = initialQuery;
      _searchFocusVideoId = null;
      _searchFallbackFocusVideoId = null;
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
      _searchFocusVideoId = null;
      _searchFallbackFocusVideoId = null;
    });
    _restoreFocusAfterOverlayClosed();
  }

  void _exitMinimizedForNewTrack() {
    setState(() {
      _isMinimized = false;
      _restoreLyricsOffOnMaximize = false;
      _searchOpen = false;
      _drawerOpen = false;
      _settingsOpen = false;
      _hudStepperAdjusting = false;
      _videoSurfaceCreated = false;
    });
    _startVideoEnterVeil();
  }

  void _recordSearchPlaybackOrigin(YoutubeTrack track) {
    final bool wasMinimized = _isMinimized;
    _lastPlaybackOrigin = _PlaybackOrigin.search;
    _lastHomeShelf = null;
    _lastHomeSingerName = null;
    _lastPlayedVideoId = track.videoId;
    if (wasMinimized) {
      _exitMinimizedForNewTrack();
    }
  }

  void _minimizePlayer() {
    final StageState state = ref.read(stageControllerProvider);
    if (state.isIdle || _isMinimized || _hasErrorOverlay(state)) return;

    _hudHideTimer?.cancel();
    final bool wasLyricsEnabled = state.currentTrack?.lyricsEnabled ?? false;
    _restoreLyricsOffOnMaximize = !wasLyricsEnabled;
    if (!wasLyricsEnabled) {
      unawaited(
        ref
            .read(stageControllerProvider.notifier)
            .setLyricsEnabled(true, persistPref: false),
      );
    }

    final String? primaryVideoId =
        state.currentTrack?.videoId ?? _lastPlayedVideoId;
    final String? fallbackVideoId = _lastPlayedVideoId;
    final String? currentSingerName = state.currentTrack?.singerName;

    if (_lastPlaybackOrigin == _PlaybackOrigin.search) {
      _pendingHomeReturnShelf = null;
      _pendingHomeReturnVideoId = null;
      _pendingHomeReturnFallbackVideoId = null;
      _pendingHomeReturnSingerName = null;
      setState(() {
        _isMinimized = true;
        if (!_searchOpen) {
          _searchSessionId++;
        }
        _searchOpen = true;
        _searchInitialQuery = null;
        _searchFocusVideoId = primaryVideoId;
        _searchFallbackFocusVideoId = fallbackVideoId;
        _drawerOpen = false;
        _settingsOpen = false;
        _hudStepperAdjusting = false;
        _videoSurfaceCreated = false;
      });
      return;
    }

    _pendingHomeReturnShelf = _lastHomeShelf;
    _pendingHomeReturnVideoId = primaryVideoId;
    _pendingHomeReturnFallbackVideoId = fallbackVideoId;
    _pendingHomeReturnSingerName = currentSingerName ?? _lastHomeSingerName;
    setState(() {
      _isMinimized = true;
      _searchOpen = false;
      _drawerOpen = false;
      _settingsOpen = false;
      _hudStepperAdjusting = false;
      _videoSurfaceCreated = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreHomeFocusAfterVideoExit();
    });
  }

  void _maximizePlayer() {
    final StageState state = ref.read(stageControllerProvider);
    if (!_isMinimized || state.isIdle) return;

    final bool shouldTurnLyricsOff = _restoreLyricsOffOnMaximize;
    _restoreLyricsOffOnMaximize = false;
    _popAllWorkspaceDialogs();
    setState(() {
      _isMinimized = false;
      _searchOpen = false;
      _drawerOpen = false;
      _settingsOpen = false;
      _hudStepperAdjusting = false;
      _hudVisible = true;
      _videoSurfaceCreated = false;
    });
    _startVideoEnterVeil();
    _setHudVisible(true, focusPlayPause: true);
    if (shouldTurnLyricsOff) {
      unawaited(
        ref
            .read(stageControllerProvider.notifier)
            .setLyricsEnabled(false, persistPref: false),
      );
    }
  }

  void _openDrawer([StageDrawerTab tab = StageDrawerTab.queue]) {
    _hudHideTimer?.cancel();
    setState(() {
      if (!_drawerOpen) {
        _drawerSessionId++;
      }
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
      if (!_settingsOpen) {
        _settingsModalKey =
            GlobalKey<SettingsModalState>(debugLabel: 'SettingsModal');
      }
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
    if (state.isIdle || _isMinimized) {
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

  void _handleBackNavigation({required _BackSource source}) {
    final DateTime now = DateTime.now();
    if (source == _BackSource.popRoute) {
      final bool fromActiveKey = (_backKeyIsDown &&
              _lastBackKeyDownAt != null &&
              now.difference(_lastBackKeyDownAt!) < const Duration(seconds: 2)) ||
          (_lastBackKeyUpAt != null &&
              now.difference(_lastBackKeyUpAt!) < _kBackDedupWindow);
      if (fromActiveKey) {
        return;
      }
    }
    if (_lastBackSource != null &&
        _lastBackSource != source &&
        _lastBackHandledAt != null &&
        now.difference(_lastBackHandledAt!) < _kBackDedupWindow) {
      return;
    }
    _lastBackSource = source;
    _lastBackHandledAt = now;

    final StageState state = ref.read(stageControllerProvider);
    if (_hasOpenWorkspaceDialog()) {
      _lastBackPressedAt = null;
      _workspaceNavigatorKey.currentState!.pop();
      return;
    }
    if (_settingsOpen) {
      _lastBackPressedAt = null;
      if (_settingsModalKey.currentState?.handleBack() ?? false) {
        return;
      }
      _closeSettings();
      return;
    }
    if (_searchOpen) {
      _lastBackPressedAt = null;
      _closeSearch();
      return;
    }
    if (_drawerOpen) {
      _lastBackPressedAt = null;
      _closeDrawer();
      return;
    }
    if (_isMinimized && !state.isIdle) {
      _lastBackPressedAt = null;
      _maximizePlayer();
      return;
    }
    if (!state.isIdle) {
      _lastBackPressedAt = null;
      if (_hudVisible &&
          !_hasErrorOverlay(state) &&
          !state.isResolvingStream &&
          !state.isRecoveringStream) {
        _setHudVisible(false);
        return;
      }
      _exitVideoToPreviousScreen(state);
      return;
    }

    final DateTime? previous = _lastBackPressedAt;
    if (previous != null && now.difference(previous) <= kDoubleBackExitWindow) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPressedAt = now;
    _showToast('Press BACK again to exit');
  }

  void _exitVideoToPreviousScreen(StageState state) {
    final String? primaryVideoId =
        state.currentTrack?.videoId ?? _lastPlayedVideoId;
    final String? fallbackVideoId = _lastPlayedVideoId;
    final String? currentSingerName = state.currentTrack?.singerName;
    _hudHideTimer?.cancel();

    if (_lastPlaybackOrigin == _PlaybackOrigin.search) {
      _pendingHomeReturnShelf = null;
      _pendingHomeReturnVideoId = null;
      _pendingHomeReturnFallbackVideoId = null;
      _pendingHomeReturnSingerName = null;
      setState(() {
        if (!_searchOpen) {
          _searchSessionId++;
        }
        _searchOpen = true;
        _searchInitialQuery = null;
        _searchFocusVideoId = primaryVideoId;
        _searchFallbackFocusVideoId = fallbackVideoId;
        _drawerOpen = false;
        _settingsOpen = false;
        _hudStepperAdjusting = false;
        _hudVisible = true;
        _videoSurfaceCreated = false;
      });
      unawaited(ref.read(stageControllerProvider.notifier).stopAndReturnIdle());
      return;
    }

    _pendingHomeReturnShelf = _lastHomeShelf;
    _pendingHomeReturnVideoId = primaryVideoId;
    _pendingHomeReturnFallbackVideoId = fallbackVideoId;
    _pendingHomeReturnSingerName = currentSingerName ?? _lastHomeSingerName;
    unawaited(ref.read(stageControllerProvider.notifier).stopAndReturnIdle());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreHomeFocusAfterVideoExit();
    });
  }

  GlobalKey<HomeVideoShelfState> _shelfKeyForKind(_HomeShelfKind kind) {
    return switch (kind) {
      _HomeShelfKind.karaoke => _karaokeShelfKey,
      _HomeShelfKind.songs => _songsShelfKey,
      _HomeShelfKind.recent => _recentShelfKey,
    };
  }

  void _restoreHomeFocusAfterVideoExit() {
    if (!mounted ||
        _searchOpen ||
        _drawerOpen ||
        _settingsOpen ||
        (!ref.read(stageControllerProvider).isIdle && !_isMinimized)) {
      return;
    }
    final _HomeShelfKind? preferredShelf = _pendingHomeReturnShelf;
    final String? primaryVideoId = _pendingHomeReturnVideoId;
    final String? fallbackVideoId = _pendingHomeReturnFallbackVideoId;
    final String? singerName = _pendingHomeReturnSingerName;
    _pendingHomeReturnShelf = null;
    _pendingHomeReturnVideoId = null;
    _pendingHomeReturnFallbackVideoId = null;
    _pendingHomeReturnSingerName = null;

    final List<_HomeShelfKind> orderedShelves = <_HomeShelfKind>[
      ?preferredShelf,
      for (final _HomeShelfKind kind in _HomeShelfKind.values)
        if (kind != preferredShelf) kind,
    ];

    if (primaryVideoId != null) {
      for (final _HomeShelfKind kind in orderedShelves) {
        final bool focused =
            _shelfKeyForKind(kind).currentState?.focusVideo(
                  primaryVideoId,
                  singerName: kind == _HomeShelfKind.recent ? singerName : null,
                ) ??
                false;
        if (focused) return;
      }
    }

    if (fallbackVideoId != null && fallbackVideoId != primaryVideoId) {
      for (final _HomeShelfKind kind in orderedShelves) {
        final bool focused =
            _shelfKeyForKind(kind).currentState?.focusVideo(
                  fallbackVideoId,
                  singerName: kind == _HomeShelfKind.recent ? singerName : null,
                ) ??
                false;
        if (focused) return;
      }
    }

    _focusNodeIfAttached(_idleSearchFocusNode);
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
            final int seekSec = ref.read(appSettingsProvider).seekStepSeconds;
            ref
                .read(stageControllerProvider.notifier)
                .seekRelative(seekSec * 1000);
            _showToast('Seek +${seekSec}s');
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Back / Escape hierarchy handled uniformly across modals, drawer, HUD, and exit.
    // Consume KeyDown, KeyRepeat, and KeyUp so Android's Activity.onKeyUp never
    // treats KEYCODE_BACK release as unhandled and fires a duplicate popRoute.
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      if (event is KeyDownEvent) {
        _backKeyIsDown = true;
        _lastBackKeyDownAt = DateTime.now();
        _handleBackNavigation(source: _BackSource.keyEvent);
      } else if (event is KeyUpEvent) {
        _backKeyIsDown = false;
        _lastBackKeyUpAt = DateTime.now();
      }
      return KeyEventResult.handled;
    }

    final bool isDown = event is KeyDownEvent;
    final bool isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) {
      return KeyEventResult.ignored;
    }

    if (_hasOpenWorkspaceDialog() ||
        _searchOpen ||
        _drawerOpen ||
        _settingsOpen) {
      return KeyEventResult.ignored;
    }

    final StageState state = ref.read(stageControllerProvider);
    final StageController controller =
        ref.read(stageControllerProvider.notifier);

    if (_hudVisible && !state.isIdle && !_isMinimized) {
      _scheduleHudAutoHide(state);
    }

    if (isRepeat) {
      if (!state.isIdle && !_hudVisible && !_isMinimized) {
        if (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space ||
            _isDirectionalKey(key)) {
          return KeyEventResult.handled;
        }
      }
      if ((state.isIdle || _isMinimized || _hudVisible) &&
          _isDirectionalKey(key) &&
          _recoverFocusIfLost(state)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if ((state.isIdle || _isMinimized || _hudVisible) &&
        _isDirectionalKey(key) &&
        _recoverFocusIfLost(state)) {
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (state.isIdle) return KeyEventResult.ignored;
      if (_isMinimized) {
        controller.togglePlayPause();
      } else if (!_hudVisible) {
        _setHudVisible(true);
      } else {
        controller.togglePlayPause();
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.mediaRewind) {
      if (!state.isIdle) {
        final int seekSec = ref.read(appSettingsProvider).seekStepSeconds;
        controller.seekRelative(-seekSec * 1000);
        if (!_hudVisible) {
          _showToast('Seek -${seekSec}s');
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.mediaFastForward) {
      if (!state.isIdle) {
        final int seekSec = ref.read(appSettingsProvider).seekStepSeconds;
        controller.seekRelative(seekSec * 1000);
        if (!_hudVisible) {
          _showToast('Seek +${seekSec}s');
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
    if (!state.isIdle && !_hudVisible && !_isMinimized) {
      if (key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.space) {
        _setHudVisible(true);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        if (!ref.read(appSettingsProvider).quickKeyStepEnabled) {
          return KeyEventResult.handled;
        }
        controller.stepPitch(1).then((_) {
          if (mounted) {
            final int st = ref.read(stageControllerProvider).playback.semitones;
            _showToast('Key: ${formatSemitones(st)}');
          }
        });
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        if (!ref.read(appSettingsProvider).quickKeyStepEnabled) {
          return KeyEventResult.handled;
        }
        controller.stepPitch(-1).then((_) {
          if (mounted) {
            final int st = ref.read(stageControllerProvider).playback.semitones;
            _showToast('Key: ${formatSemitones(st)}');
          }
        });
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        final int seekSec = ref.read(appSettingsProvider).seekStepSeconds;
        controller.seekRelative(-seekSec * 1000);
        _showToast('Seek -${seekSec}s');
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
    if (!_focusNearestInRow(_idleTopRowFocusNode)) {
      _focusNodeIfAttached(_idleSearchFocusNode);
    }
    if (_idleScrollController.hasClients && _idleScrollController.offset > 0) {
      final Duration duration = tvMotionDuration(
        context,
        const Duration(milliseconds: 180),
        type: TvMotionScaleType.animator,
      );
      if (duration == Duration.zero) {
        _idleScrollController.jumpTo(0.0);
      } else {
        unawaited(
          _idleScrollController.animateTo(
            0.0,
            duration: duration,
            curve: Curves.easeOut,
          ),
        );
      }
    }
  }

  Future<void> _onHomeTrackSelected(
    _HomeShelfKind shelf,
    HomeShelfCardData item,
  ) async {
    final StageState stageState = ref.read(stageControllerProvider);
    final StageController stageController =
        ref.read(stageControllerProvider.notifier);

    if (stageState.isIdle && stageState.queue.isEmpty) {
      _lastPlaybackOrigin = _PlaybackOrigin.home;
      _lastHomeShelf = shelf;
      _lastHomeSingerName = item.singerName;
      _lastPlayedVideoId = item.track.videoId;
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
      final BuildContext dialogContext =
          _workspaceNavigatorKey.currentContext ?? context;
      action = await showTrackActionDialog(
        dialogContext,
        track: item.track,
        isIdle: stageState.isIdle,
      );
    } finally {
      _isShowingTrackDialog = false;
    }
    if (!mounted || action == null) return;

    switch (action) {
      case TrackPickAction.playNow:
        final bool wasMinimized = _isMinimized;
        _lastPlaybackOrigin = _PlaybackOrigin.home;
        _lastHomeShelf = shelf;
        _lastHomeSingerName = item.singerName;
        _lastPlayedVideoId = item.track.videoId;
        if (wasMinimized) {
          _exitMinimizedForNewTrack();
        }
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
        _startVideoEnterVeil();
        _setHudVisible(true, focusPlayPause: true);
      } else if (!wasIdle && next.isIdle) {
        _hudHideTimer?.cancel();
        if (!_searchOpen) {
          _homeReturnTick++;
          _startHomeReturnVeil();
        } else {
          _veilFallbackTimer?.cancel();
          _veilHoldingForSurface = false;
          _veilActive = false;
          _veilController.value = 0.0;
        }
        if (_isMinimized ||
            _restoreLyricsOffOnMaximize ||
            !_hudVisible ||
            _hudStepperAdjusting ||
            _videoSurfaceCreated) {
          setState(() {
            _isMinimized = false;
            _restoreLyricsOffOnMaximize = false;
            _hudVisible = true;
            _hudStepperAdjusting = false;
            _videoSurfaceCreated = false;
          });
        }
      } else if (prevTrackId != next.currentTrack?.id && !next.isIdle) {
        if (_isMinimized) {
          final bool nextLyricsEnabled =
              next.currentTrack?.lyricsEnabled ?? false;
          _restoreLyricsOffOnMaximize = !nextLyricsEnabled;
          if (!nextLyricsEnabled) {
            unawaited(
              ref
                  .read(stageControllerProvider.notifier)
                  .setLyricsEnabled(true, persistPref: false),
            );
          }
        } else {
          _setHudVisible(true, focusPlayPause: true);
        }
      } else if (!hadError && hasError && !next.isIdle) {
        _hudHideTimer?.cancel();
        if (_isMinimized) {
          _popAllWorkspaceDialogs();
          setState(() {
            _isMinimized = false;
            _restoreLyricsOffOnMaximize = false;
            _searchOpen = false;
            _drawerOpen = false;
            _settingsOpen = false;
            _hudStepperAdjusting = false;
            _hudVisible = true;
            _videoSurfaceCreated = false;
          });
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_drawerOpen && !_searchOpen && !_settingsOpen) {
            _focusNodeIfAttached(_errorRetryFocusNode);
          }
        });
      } else if (_isMinimized &&
          !next.isIdle &&
          !(next.currentTrack?.lyricsEnabled ?? false) &&
          (prev?.currentTrack?.lyricsEnabled ?? false)) {
        unawaited(
          ref
              .read(stageControllerProvider.notifier)
              .setLyricsEnabled(true, persistPref: false),
        );
      } else if (!wasPlaying && next.playback.isPlaying && !_isMinimized) {
        _scheduleHudAutoHide(next);
      } else if (wasPlaying && !next.playback.isPlaying) {
        _hudHideTimer?.cancel();
      }
    });

    final AppSettings settings = ref.watch(appSettingsProvider);
    final StageTheme theme = settings.theme;
    final StageState state = ref.watch(stageControllerProvider);
    final RemoteServerInfo serverInfo = ref.watch(remoteServerInfoProvider);
    final KaraokePlayerController playerController =
        ref.read(karaokePlayerControllerProvider);

    final bool isFullscreenPlayback = !state.isIdle && !_isMinimized;
    final bool showHomeStage = state.isIdle || _isMinimized;
    final bool showHud = isFullscreenPlayback &&
        _hudVisible &&
        !_drawerOpen &&
        !_searchOpen &&
        !_settingsOpen;
    final bool showFullscreenLyrics = isFullscreenPlayback &&
        (state.currentTrack?.lyricsEnabled ?? false) &&
        !_hasErrorOverlay(state);
    final bool showMinimizedLyrics =
        _isMinimized && !state.isIdle && !_hasErrorOverlay(state);
    final bool showBanner = isFullscreenPlayback &&
        state.outroTransition != null &&
        !_hasErrorOverlay(state) &&
        !_drawerOpen &&
        !_searchOpen &&
        !_settingsOpen;
    final bool showError = isFullscreenPlayback && _hasErrorOverlay(state);
    final bool showCornerBadge = isFullscreenPlayback &&
        !_hudVisible &&
        !_drawerOpen &&
        !_searchOpen &&
        !_settingsOpen &&
        settings.remoteServerEnabled &&
        state.showQrBadge;
    final bool showDrawer = _drawerOpen && !_searchOpen && !_settingsOpen;
    final bool showSearch = _searchOpen && !_settingsOpen;
    final EdgeInsets overscan = tvOverscanPadding(settings.uiScale);
    final EdgeInsets workspaceOverscan = EdgeInsets.fromLTRB(
      overscan.left,
      overscan.top,
      overscan.right,
      _isMinimized ? 8.0 : overscan.bottom,
    );

    final Widget workspaceStack = Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // Base stage layer: Idle/Minimized ambient stage OR playback overlays.
        ExcludeFocus(
          excluding: _drawerOpen || _searchOpen || _settingsOpen,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (showHomeStage)
                TvOneShotSlideScale(
                  triggerKey: _homeReturnTick,
                  beginScale: 0.975,
                  duration: const Duration(milliseconds: 200),
                  animateOnMount: _homeReturnTick > 0,
                  child: _buildIdleStage(
                    theme,
                    settings,
                    state,
                    serverInfo,
                  ),
                )
              else if ((defaultTargetPlatform != TargetPlatform.android ||
                      _videoSurfaceCreated) &&
                  (state.isRecoveringStream ||
                      state.isResolvingStream ||
                      (state.playback.status ==
                              KaraokePlaybackStatus.buffering &&
                          state.extractionError == null &&
                          state.playback.errorMessage == null)))
                _buildLoadingIndicator(theme),

              // Synced lyrics bar (glides with HUD + slides in/out on toggle).
              Positioned.fill(
                child: TvAnimatedPresence(
                  visible: showFullscreenLyrics,
                  enterDuration: const Duration(milliseconds: 180),
                  exitDuration: kTvMotionTab,
                  transitionBuilder: (
                    BuildContext context,
                    Animation<double> animation,
                    Widget child,
                  ) =>
                      SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0.0, 0.20),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                  child: !isFullscreenPlayback
                      ? null
                      : Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            LyricsOverlay(
                              lyrics: state.activeLyrics,
                              isLoading: state.isLoadingLyrics,
                              positionMs: state.playback.positionMs,
                              playbackListenable: playerController,
                              isPlaying: state.playback.isPlaying,
                              tempo: state.playback.tempo,
                              avSyncOffsetMs: state.playback.avSyncOffsetMs,
                              lyricsTimingOffsetMs:
                                  settings.lyricsTimingOffsetMs,
                              backgroundColor:
                                  settings.lyricsBackgroundStyle.backgroundColor,
                              showCountdownDots: settings.showLyricsCountdown,
                              textScale: settings.lyricsTextScale,
                              highlightMode: settings.lyricsHighlightMode,
                              hudVisible: showHud,
                              uiScale: settings.uiScale,
                              hudDockHeight: _hudBottomDockHeight,
                            ),
                          ],
                        ),
                ),
              ),

              // Smart outro "Up Next" banner.
              Positioned.fill(
                child: TvAnimatedPresence(
                  visible: showBanner,
                  enterDuration: kTvMotionStandard,
                  exitDuration: kTvMotionModalExit,
                  transitionBuilder: (
                    BuildContext context,
                    Animation<double> animation,
                    Widget child,
                  ) =>
                      SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0.0, -1.2),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                  child: state.outroTransition == null
                      ? null
                      : Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            TransitionBanner(
                              transition: state.outroTransition!,
                              hudVisible: _hudVisible,
                              uiScale: settings.uiScale,
                            ),
                          ],
                        ),
                ),
              ),

              // Single-quad stage veil for smooth video enter / Home return.
              if (_veilActive)
                IgnorePointer(
                  child: ExcludeFocus(
                    child: AnimatedBuilder(
                      animation: _veilCurved,
                      builder: (BuildContext context, Widget? _) {
                        final int alpha = (_veilMaxAlpha * _veilCurved.value)
                            .round()
                            .clamp(0, 255);
                        return ColoredBox(
                          color: theme.stageBackground.withAlpha(alpha),
                        );
                      },
                    ),
                  ),
                ),

              // Playback error card.
              TvAnimatedPresence(
                visible: showError,
                enterDuration: const Duration(milliseconds: 170),
                exitDuration: const Duration(milliseconds: 120),
                transitionBuilder: (
                  BuildContext context,
                  Animation<double> animation,
                  Widget child,
                ) =>
                    ScaleTransition(
                  scale: Tween<double>(begin: 0.93, end: 1.0)
                      .animate(animation),
                  child: child,
                ),
                child: showError ? _buildErrorOverlay(theme, state) : null,
              ),

              // Playback HUD top bar & bottom dock slide independently.
              Padding(
                padding: overscan,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TvAnimatedPresence(
                      visible: showHud,
                      enterDuration: kTvMotionStandard,
                      exitDuration: kTvMotionModalExit,
                      transitionBuilder: (
                        BuildContext context,
                        Animation<double> animation,
                        Widget child,
                      ) =>
                          SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.0, -1.6),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                      child: _buildPlaybackHudTopBar(
                        theme,
                        settings,
                        state,
                      ),
                    ),
                    TvAnimatedPresence(
                      visible: showHud,
                      enterDuration: kTvMotionStandard,
                      exitDuration: kTvMotionModalExit,
                      transitionBuilder: (
                        BuildContext context,
                        Animation<double> animation,
                        Widget child,
                      ) =>
                          SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.0, 1.35),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                      child: _buildPlaybackHudBottomDock(
                        theme,
                        settings,
                        state,
                      ),
                    ),
                  ],
                ),
              ),

              // Top-right corner QR badge when HUD is hidden.
              Positioned(
                top: overscan.top,
                right: overscan.right,
                child: TvAnimatedPresence(
                  visible: showCornerBadge,
                  enterDuration: const Duration(milliseconds: 180),
                  exitDuration: kTvMotionTab,
                  transitionBuilder: (
                    BuildContext context,
                    Animation<double> animation,
                    Widget child,
                  ) =>
                      SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0.25, -0.25),
                      end: Offset.zero,
                    ).animate(animation),
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.92, end: 1.0)
                          .animate(animation),
                      alignment: Alignment.topRight,
                      child: child,
                    ),
                  ),
                  child: _buildCornerBadge(
                    theme,
                    settings,
                    state,
                    serverInfo,
                  ),
                ),
              ),
            ],
          ),
        ),

        // Right-aligned 380dp Side Drawer inside overscan bounds.
        TvAnimatedPresence(
          visible: showDrawer,
          enterDuration: kTvMotionModalEnter,
          exitDuration: const Duration(milliseconds: 155),
          transitionBuilder: (
            BuildContext context,
            Animation<double> animation,
            Widget child,
          ) =>
              Stack(
            fit: StackFit.expand,
            children: <Widget>[
              AnimatedBuilder(
                animation: animation,
                builder: (BuildContext context, Widget? _) {
                  final double t = animation.value.clamp(0.0, 1.0);
                  return ColoredBox(
                    color: Color.lerp(
                      const Color(0x00000000),
                      const Color(0x66000000),
                      t,
                    )!,
                  );
                },
              ),
              SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(1.06, 0.0),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ],
          ),
          child: Padding(
            padding: workspaceOverscan,
            child: Align(
              alignment: Alignment.centerRight,
              child: StageDrawer(
                key: ValueKey<int>(_drawerSessionId),
                initialTab: _drawerTab,
                isMinimized: _isMinimized,
                onPlayNowFromQueue:
                    _isMinimized ? _exitMinimizedForNewTrack : null,
                onClose: _closeDrawer,
                onOpenSearch: () => _openSearch(),
                onOpenSettings: _openSettings,
                onSfxTriggered: (String label) => _showToast('SFX: $label'),
              ),
            ),
          ),
        ),

        // Full-screen TV Search modal.
        TvAnimatedPresence(
          visible: showSearch,
          enterDuration: kTvMotionModalEnter,
          exitDuration: kTvMotionModalExit,
          scaleType: TvMotionScaleType.window,
          transitionBuilder: (
            BuildContext context,
            Animation<double> animation,
            Widget child,
          ) =>
              TvModalBackdropTransition(
            animation: animation,
            backdropColor: theme.modalBackdrop,
            child: child,
          ),
          child: TvSearchModal(
            key: ValueKey<int>(_searchSessionId),
            paintBackdrop: false,
            initialQuery: _searchInitialQuery,
            initialFocusVideoId: _searchFocusVideoId,
            fallbackFocusVideoId: _searchFallbackFocusVideoId,
            isMinimized: _isMinimized,
            onMaximize: _isMinimized ? _maximizePlayer : null,
            onTrackPlaybackStarted: _recordSearchPlaybackOrigin,
            onClose: _closeSearch,
          ),
        ),

        // Full-screen 2-pane Settings modal.
        TvAnimatedPresence(
          visible: _settingsOpen,
          enterDuration: kTvMotionModalEnter,
          exitDuration: kTvMotionModalExit,
          scaleType: TvMotionScaleType.window,
          transitionBuilder: (
            BuildContext context,
            Animation<double> animation,
            Widget child,
          ) =>
              TvModalBackdropTransition(
            animation: animation,
            backdropColor: theme.modalBackdrop,
            child: child,
          ),
          child: SettingsModal(
            key: _settingsModalKey,
            paintBackdrop: false,
            isMinimized: _isMinimized,
            onClose: _closeSettings,
          ),
        ),

        // Center-screen toast for D-pad key/seek/queue actions.
        TvAnimatedPresence(
          visible: _toastMessage != null,
          enterDuration: const Duration(milliseconds: 130),
          exitDuration: const Duration(milliseconds: 110),
          transitionBuilder: (
            BuildContext context,
            Animation<double> animation,
            Widget child,
          ) =>
              SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.0, 0.14),
              end: Offset.zero,
            ).animate(animation),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.90, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: _toastMessage == null
              ? null
              : IgnorePointer(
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
        ),
      ],
    );

    final Widget scaffold = PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) {
          _handleBackNavigation(source: _BackSource.popRoute);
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
              if (isFullscreenPlayback)
                ExcludeFocus(
                  child: KaraokeVideoSurface(
                    onSurfaceCreated: () {
                      if (!mounted) return;
                      if (!_videoSurfaceCreated) {
                        setState(() => _videoSurfaceCreated = true);
                      }
                      _releaseVideoVeil();
                    },
                  ),
                ),

              // All Flutter TV UI overlays scale inside TvUiScaleBox.
              TvUiScaleBox(
                scale: settings.uiScale,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: ClipRect(
                        child: LayoutBuilder(
                          builder: (
                            BuildContext context,
                            BoxConstraints constraints,
                          ) {
                            return MediaQuery(
                              data: MediaQuery.of(context).copyWith(
                                size: constraints.biggest,
                              ),
                              child: _WorkspaceContentScope(
                                content: workspaceStack,
                                child: NotificationListener<
                                    NavigationNotification>(
                                  // Nested workspace Navigator must not leak
                                  // canHandlePop: false past StageScreen's
                                  // PopScope(canPop: false) to WidgetsApp.
                                  onNotification: (_) => true,
                                  child: Navigator(
                                    key: _workspaceNavigatorKey,
                                    onGenerateRoute: (_) =>
                                        PageRouteBuilder<void>(
                                      opaque: false,
                                      transitionDuration: Duration.zero,
                                      reverseTransitionDuration: Duration.zero,
                                      pageBuilder: (
                                        BuildContext routeContext,
                                        Animation<double> _,
                                        Animation<double> _,
                                      ) =>
                                          _WorkspaceContentScope.of(
                                        routeContext,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    if (showMinimizedLyrics)
                      LyricsOverlay(
                        docked: true,
                        uiScale: settings.uiScale,
                        lyrics: state.activeLyrics,
                        isLoading: state.isLoadingLyrics,
                        positionMs: state.playback.positionMs,
                        playbackListenable: playerController,
                        isPlaying: state.playback.isPlaying,
                        tempo: state.playback.tempo,
                        avSyncOffsetMs: state.playback.avSyncOffsetMs,
                        lyricsTimingOffsetMs: settings.lyricsTimingOffsetMs,
                        backgroundColor:
                            settings.lyricsBackgroundStyle.backgroundColor,
                        showCountdownDots: settings.showLyricsCountdown,
                        textScale: settings.lyricsTextScale,
                        highlightMode: settings.lyricsHighlightMode,
                        hudVisible: false,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final MediaQueryData mq = MediaQuery.of(context);
    final Widget reducedMotionRoot = settings.reduceAnimations
        ? TvMotionScope(
            scales: TvMotionScales.disabled,
            child: MediaQuery(
              data: mq.copyWith(disableAnimations: true),
              child: scaffold,
            ),
          )
        : scaffold;
    return Theme(data: theme.toThemeData(), child: reducedMotionRoot);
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
    final Set<String> recentVideoIds = state.recentFavorites
        .map((RecentFavorite fav) => fav.videoId.trim())
        .where((String id) => id.isNotEmpty)
        .toSet();
    final List<YoutubeTrack> visibleKaraoke =
        homeFeed.visibleKaraokeTracks(recentVideoIds);
    final List<YoutubeTrack> visibleSongs =
        homeFeed.visibleSongTracks(recentVideoIds);

    final List<HomeShelfCardData> karaokeItems = visibleKaraoke
        .map(
          (YoutubeTrack t) => HomeShelfCardData(
            track: t,
            badgeLabel: 'KARAOKE',
            subtitle: t.channelName,
            defaultLyricsEnabled: false,
          ),
        )
        .toList(growable: false);

    final List<HomeShelfCardData> songItems = visibleSongs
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
      if (settings.showHomeRecentPlays)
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
            padding: EdgeInsets.fromLTRB(
              tvOverscanPadding(settings.uiScale).left,
              tvOverscanPadding(settings.uiScale).top,
              tvOverscanPadding(settings.uiScale).right,
              _isMinimized ? 8.0 : tvOverscanPadding(settings.uiScale).bottom,
            ),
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
                      if (_isMinimized)
                        Expanded(
                          flex: 2,
                          child: TvFocusButton(
                            focusNode: _homeMaximizeFocusNode,
                            label: 'Maximize',
                            subtitle: state.currentTrack?.title ??
                                'Playing in background',
                            semanticLabel: 'Maximize video player',
                            icon: Icons.open_in_full_rounded,
                            variant: TvButtonVariant.primary,
                            selected: true,
                            compact: true,
                            expand: true,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            onPressed: _maximizePlayer,
                          ),
                        )
                      else ...<Widget>[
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
                      ],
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
                                  autofocus:
                                      _pendingHomeReturnVideoId == null &&
                                          _pendingHomeReturnFallbackVideoId ==
                                              null,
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
                                  label: '',
                                  semanticLabel: 'Settings',
                                  icon: Icons.settings_rounded,
                                  variant: TvButtonVariant.secondary,
                                  compact: true,
                                  padding: const EdgeInsets.all(8),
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
                                      if (settings.showRemoteHints) ...<Widget>[
                                        const SizedBox(height: 8),
                                        TvKeycapHintBar(
                                          spacing: 12,
                                          items: <TvKeycapItem>[
                                            const TvKeycapItem(
                                              keyLabel: 'OK',
                                              actionLabel: 'HUD',
                                            ),
                                            if (settings.quickKeyStepEnabled)
                                              const TvKeycapItem(
                                                keyLabel: '▲/▼',
                                                actionLabel: 'Key ±1',
                                              ),
                                            TvKeycapItem(
                                              keyLabel: '◄/►',
                                              actionLabel:
                                                  'Seek ±${settings.seekStepSeconds}s',
                                            ),
                                            const TvKeycapItem(
                                              keyLabel: 'MENU',
                                              actionLabel: 'Controls',
                                            ),
                                          ],
                                        ),
                                      ],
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
                          key: _karaokeShelfKey,
                          title: 'KARAOKE SUGGESTIONS',
                          defaultChipLabel: 'LYRICS OFF',
                          items: karaokeItems,
                          isLoading: homeFeed.isLoadingKaraoke,
                          errorMessage: homeFeed.karaokeError,
                          emptyMessage:
                              'All loaded karaoke videos are in Recent Plays.',
                          canLoadMore:
                              homeFeed.canLoadMoreKaraoke(recentVideoIds),
                          isLoadingMore: homeFeed.isLoadingMoreKaraoke,
                          loadMoreError: homeFeed.karaokeLoadMoreError,
                          onLoadMore: () => unawaited(
                            ref
                                .read(homeFeedProvider.notifier)
                                .loadMoreKaraoke(),
                          ),
                          rowFocusNode: _karaokeRowFocusNode,
                          firstItemFocusNode: _firstKaraokeFocusNode,
                          queuedVideoIds: queuedVideoIds,
                          onItemPressed: (HomeShelfCardData item) =>
                              _onHomeTrackSelected(_HomeShelfKind.karaoke, item),
                          onRetry: () => unawaited(
                            ref.read(homeFeedProvider.notifier).retryKaraoke(),
                          ),
                          onMoveUp: _focusIdleHeaderAndScrollTop,
                          onMoveDown: () => _focusFirstAvailableShelf(
                            <(FocusNode, FocusNode)>[
                              (_songsRowFocusNode, _firstSongFocusNode),
                              if (settings.showHomeRecentPlays)
                                (_recentRowFocusNode, _firstRecentFocusNode),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Row 2: Songs (Lyrics default ON, Vocal Cut stays OFF)
                        HomeVideoShelf(
                          key: _songsShelfKey,
                          title: 'SONGS',
                          defaultChipLabel: 'LYRICS ON',
                          defaultChipAccent: theme.focusAccent,
                          items: songItems,
                          isLoading: homeFeed.isLoadingSongs,
                          errorMessage: homeFeed.songsError,
                          emptyMessage:
                              'All loaded songs are in Recent Plays.',
                          canLoadMore:
                              homeFeed.canLoadMoreSongs(recentVideoIds),
                          isLoadingMore: homeFeed.isLoadingMoreSongs,
                          loadMoreError: homeFeed.songsLoadMoreError,
                          onLoadMore: () => unawaited(
                            ref.read(homeFeedProvider.notifier).loadMoreSongs(),
                          ),
                          rowFocusNode: _songsRowFocusNode,
                          firstItemFocusNode: _firstSongFocusNode,
                          queuedVideoIds: queuedVideoIds,
                          onItemPressed: (HomeShelfCardData item) =>
                              _onHomeTrackSelected(_HomeShelfKind.songs, item),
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
                          onMoveDown: settings.showHomeRecentPlays
                              ? () => _focusFirstAvailableShelf(
                                    <(FocusNode, FocusNode)>[
                                      (
                                        _recentRowFocusNode,
                                        _firstRecentFocusNode,
                                      ),
                                    ],
                                  )
                              : () {},
                        ),
                        if (settings.showHomeRecentPlays) ...<Widget>[
                          const SizedBox(height: 12),

                          // Row 3: Recent Plays (recalls saved singer preferences)
                          HomeVideoShelf(
                            key: _recentShelfKey,
                            title: 'RECENT PLAYS',
                            defaultChipLabel: 'RECENTLY SUNG',
                            items: recentItems,
                            emptyMessage:
                                'Sing a song from Karaoke, Songs, or Search to see your Recent Plays here.',
                            rowFocusNode: _recentRowFocusNode,
                            firstItemFocusNode: _firstRecentFocusNode,
                            queuedVideoIds: queuedVideoIds,
                            onItemPressed: (HomeShelfCardData item) =>
                                _onHomeTrackSelected(
                                    _HomeShelfKind.recent, item),
                            onMoveUp: () {
                              if (!_focusFirstAvailableShelf(
                                <(FocusNode, FocusNode)>[
                                  (_songsRowFocusNode, _firstSongFocusNode),
                                  (
                                    _karaokeRowFocusNode,
                                    _firstKaraokeFocusNode,
                                  ),
                                ],
                              )) {
                                _focusIdleHeaderAndScrollTop();
                              }
                            },
                            onMoveDown: () {},
                          ),
                        ],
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

    return Container(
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
    );
  }

  String? _lyricsSyncInfoLabel(StageState state) {
    final QueueItem? track = state.currentTrack;
    if (track == null || !track.lyricsEnabled) return null;
    if (state.isLoadingLyrics) return 'Loading lyrics...';
    final SyncedLyrics? lyrics = state.activeLyrics;
    if (lyrics == null || lyrics.lines.isEmpty) return null;
    if (lyrics.source == LyricsSource.youtubeCaptions) {
      return 'YouTube Captions';
    }
    return lyrics.granularity == LyricsTimingGranularity.wordSynced
        ? 'Per-Word Sync'
        : 'Per-Line Sync';
  }

  Widget _buildPlaybackHudTopBar(
    StageTheme theme,
    AppSettings settings,
    StageState state,
  ) {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    final QueueItem? track = state.currentTrack;
    final String trackSubtitle =
        track != null ? '${track.singerName}  •  ${track.channelName}' : '';
    final String? lyricsSyncLabel = _lyricsSyncInfoLabel(state);

    return Focus(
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
        key: const ValueKey<String>('playback_hud_top_bar'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: theme.hudSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.hudBorder, width: 1.2),
        ),
        child: Row(
          children: <Widget>[
            TvFocusButton(
              focusNode: _hudMinimizeFocusNode,
              label: 'Minimize',
              icon: Icons.keyboard_arrow_down_rounded,
              variant: TvButtonVariant.secondary,
              compact: true,
              padding: const EdgeInsets.symmetric(
                horizontal: 11,
                vertical: 7,
              ),
              onFocusChange: (_) => _scheduleHudAutoHide(),
              onPressed: _hasErrorOverlay(state) ? null : _minimizePlayer,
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
                  if (lyricsSyncLabel == null)
                    Text(
                      trackSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.textSecondary,
                        fontSize: 12,
                      ),
                    )
                  else
                    LayoutBuilder(
                      builder: (
                        BuildContext context,
                        BoxConstraints constraints,
                      ) {
                        final bool isLoading = state.isLoadingLyrics;
                        return Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                trackSubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: theme.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: constraints.maxWidth * 0.55,
                              ),
                              child: Text.rich(
                                TextSpan(
                                  children: <InlineSpan>[
                                    TextSpan(
                                      text: '  •  ',
                                      style: TextStyle(
                                        color: theme.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                    TextSpan(
                                      text: lyricsSyncLabel,
                                      style: TextStyle(
                                        color: isLoading
                                            ? theme.textMuted
                                            : theme.focusAccent,
                                        fontSize: 12,
                                        fontWeight: isLoading
                                            ? FontWeight.w500
                                            : FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                ],
              ),
            ),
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
            if (settings.remoteServerEnabled) ...<Widget>[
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
          ],
        ),
      ),
    );
  }

  Widget _buildPlaybackHudBottomDock(
    StageTheme theme,
    AppSettings settings,
    StageState state,
  ) {
    final int seekSec = settings.seekStepSeconds;
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    final KaraokePlaybackState playback = state.playback;
    final QueueItem? track = state.currentTrack;

    final int durationMs = playback.durationMs > 0
        ? playback.durationMs
        : (track?.durationSec ?? 0) * 1000;
    final bool hasTempoShift = (playback.tempo - 1.0).abs() >= 0.005;
    final KaraokePlayerController playerController =
        ref.read(karaokePlayerControllerProvider);

    return _MeasureHeight(
      onHeightChanged: _onHudBottomDockHeightChanged,
      child: Container(
        key: const ValueKey<String>('playback_hud_bottom_dock'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: theme.hudSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.hudBorder, width: 1.2),
        ),
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Progress track listens directly to playerController so 5-10 Hz
          // position ticks only repaint this row instead of StageScreen.
          ValueListenableBuilder<KaraokePlaybackState>(
            valueListenable: playerController,
            builder: (
              BuildContext context,
              KaraokePlaybackState livePlayback,
              Widget? _,
            ) {
              final int liveDurationMs = livePlayback.durationMs > 0
                  ? livePlayback.durationMs
                  : durationMs;
              final double progress = liveDurationMs > 0
                  ? (livePlayback.positionMs / liveDurationMs).clamp(0.0, 1.0)
                  : 0.0;
              return Row(
                children: <Widget>[
                  Text(
                    formatDurationMs(livePlayback.positionMs),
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
                    formatDurationMs(liveDurationMs),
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
              );
            },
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
                if (!_focusNearestInRow(_hudTopRowFocusNode)) {
                  _focusNodeIfAttached(_hudSearchFocusNode);
                }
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
                    label: '-${seekSec}s',
                    icon: Icons.replay_10_rounded,
                    variant: TvButtonVariant.secondary,
                    compact: true,
                    onFocusChange: (_) => _scheduleHudAutoHide(),
                    onPressed: () {
                      controller.seekRelative(-seekSec * 1000);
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
                    label: '+${seekSec}s',
                    icon: Icons.forward_10_rounded,
                    variant: TvButtonVariant.secondary,
                    compact: true,
                    onFocusChange: (_) => _scheduleHudAutoHide(),
                    onPressed: () {
                      controller.seekRelative(seekSec * 1000);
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
        ],
      ),
      ),
    );
  }
}

class _MeasureHeight extends SingleChildRenderObjectWidget {
  const _MeasureHeight({
    required this.onHeightChanged,
    required super.child,
  });

  final ValueChanged<double> onHeightChanged;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderMeasureHeight(onHeightChanged: onHeightChanged);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderMeasureHeight renderObject,
  ) {
    renderObject.onHeightChanged = onHeightChanged;
  }
}

class _RenderMeasureHeight extends RenderProxyBox {
  _RenderMeasureHeight({required this.onHeightChanged});

  ValueChanged<double> onHeightChanged;
  double? _lastHeight;

  @override
  void performLayout() {
    super.performLayout();
    final double reportedHeight = size.height;
    if (reportedHeight > 0 &&
        (_lastHeight == null || (reportedHeight - _lastHeight!).abs() > 0.5)) {
      _lastHeight = reportedHeight;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onHeightChanged(reportedHeight);
      });
    }
  }
}

class _WorkspaceContentScope extends InheritedWidget {
  const _WorkspaceContentScope({
    required this.content,
    required super.child,
  });

  final Widget content;

  static Widget of(BuildContext context) {
    final _WorkspaceContentScope? scope =
        context.dependOnInheritedWidgetOfExactType<_WorkspaceContentScope>();
    assert(scope != null, '_WorkspaceContentScope not found in context');
    return scope!.content;
  }

  @override
  bool updateShouldNotify(covariant _WorkspaceContentScope oldWidget) =>
      oldWidget.content != content;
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
