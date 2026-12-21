import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/constants.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_focus_card.dart';
import '../../player/karaoke_player_controller.dart';
import '../../player/karaoke_video_surface.dart';
import '../../server/local_remote_server.dart';
import '../queue/queue_controller.dart';
import '../queue/stage_drawer.dart';
import '../search/tv_search_modal.dart';

class _QuickPick {
  const _QuickPick({
    required this.title,
    required this.artist,
    required this.query,
    required this.accentColor,
  });

  final String title;
  final String artist;
  final String query;
  final Color accentColor;
}

const List<_QuickPick> _kQuickPicks = <_QuickPick>[
  _QuickPick(
    title: 'Bohemian Rhapsody',
    artist: 'Queen',
    query: 'Bohemian Rhapsody Queen',
    accentColor: Color(0xFF00E5FF),
  ),
  _QuickPick(
    title: "Don't Stop Believin'",
    artist: 'Journey',
    query: 'Dont Stop Believin Journey',
    accentColor: Color(0xFF3FB950),
  ),
  _QuickPick(
    title: 'Mr. Brightside',
    artist: 'The Killers',
    query: 'Mr Brightside The Killers',
    accentColor: Color(0xFFD29922),
  ),
  _QuickPick(
    title: 'Sweet Caroline',
    artist: 'Neil Diamond',
    query: 'Sweet Caroline Neil Diamond',
    accentColor: Color(0xFFF778BA),
  ),
  _QuickPick(
    title: 'Shallow',
    artist: 'Lady Gaga & Bradley Cooper',
    query: 'Shallow Lady Gaga Bradley Cooper',
    accentColor: Color(0xFFA371F7),
  ),
  _QuickPick(
    title: 'I Want It That Way',
    artist: 'Backstreet Boys',
    query: 'I Want It That Way Backstreet Boys',
    accentColor: Color(0xFF58A6FF),
  ),
];

/// Primary 10-foot StageCast TV screen implementing the Idle stage, full-screen
/// native SurfaceView playback, 5-second auto-hide HUD, 380dp side drawer,
/// TV search modal, and Google TV remote keymap.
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
  final FocusNode _hudKeyTempoRowFocusNode =
      FocusNode(debugLabel: 'HudKeyTempoRow');
  final FocusNode _playPauseFocusNode = FocusNode(debugLabel: 'HudPlayPause');
  final FocusNode _hudSearchFocusNode = FocusNode(debugLabel: 'HudSearchBtn');
  final FocusNode _hudKeyRowFirstFocusNode =
      FocusNode(debugLabel: 'HudKeyDownBtn');
  final FocusNode _errorRetryFocusNode = FocusNode(debugLabel: 'ErrorRetryBtn');
  final FocusNode _idleSearchFocusNode = FocusNode(debugLabel: 'IdleSearchBtn');
  final FocusNode _firstQuickPickFocusNode =
      FocusNode(debugLabel: 'IdleQuickPick0');

  bool _hudVisible = true;
  bool _drawerOpen = false;
  StageDrawerTab _drawerTab = StageDrawerTab.queue;
  bool _searchOpen = false;
  String? _searchInitialQuery;
  String? _toastMessage;

  Timer? _hudHideTimer;
  Timer? _toastTimer;
  Timer? _rightLongPressTimer;
  bool _rightLongPressActive = false;
  bool _rightLongPressTriggered = false;
  DateTime? _lastBackPressedAt;

  @override
  void dispose() {
    _hudHideTimer?.cancel();
    _toastTimer?.cancel();
    _rightLongPressTimer?.cancel();
    _rootFocusNode.dispose();
    _idleTopRowFocusNode.dispose();
    _hudTopRowFocusNode.dispose();
    _errorRowFocusNode.dispose();
    _hudTransportRowFocusNode.dispose();
    _hudKeyTempoRowFocusNode.dispose();
    _playPauseFocusNode.dispose();
    _hudSearchFocusNode.dispose();
    _hudKeyRowFirstFocusNode.dispose();
    _errorRetryFocusNode.dispose();
    _idleSearchFocusNode.dispose();
    _firstQuickPickFocusNode.dispose();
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
      state.extractionError != null || state.playback.errorMessage != null;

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

  void _scheduleHudAutoHide([StageState? overrideState]) {
    _hudHideTimer?.cancel();
    final StageState state = overrideState ?? ref.read(stageControllerProvider);
    final bool hasError = state.extractionError != null ||
        state.playback.errorMessage != null;
    if (!state.isIdle &&
        _hudVisible &&
        !_drawerOpen &&
        !_searchOpen &&
        state.playback.isPlaying &&
        !hasError) {
      _hudHideTimer = Timer(kHudAutoHideDuration, () {
        if (mounted && _hudVisible && !_drawerOpen && !_searchOpen) {
          _setHudVisible(false);
        }
      });
    }
  }

  void _setHudVisible(bool visible, {bool focusPlayPause = true}) {
    if (_hudVisible != visible) {
      setState(() => _hudVisible = visible);
    }
    if (visible) {
      _scheduleHudAutoHide();
      if (focusPlayPause) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _hudVisible && !_drawerOpen && !_searchOpen) {
            _playPauseFocusNode.requestFocus();
          }
        });
      }
    } else {
      _hudHideTimer?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_drawerOpen && !_searchOpen) {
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
    });
  }

  void _closeDrawer() {
    setState(() => _drawerOpen = false);
    _restoreFocusAfterOverlayClosed();
  }

  void _restoreFocusAfterOverlayClosed() {
    final StageState state = ref.read(stageControllerProvider);
    if (state.isIdle) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_drawerOpen && !_searchOpen) {
          _idleSearchFocusNode.requestFocus();
        }
      });
    } else if (_hudVisible) {
      _scheduleHudAutoHide(state);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hudVisible && !_drawerOpen && !_searchOpen) {
          _playPauseFocusNode.requestFocus();
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_drawerOpen && !_searchOpen) {
          _rootFocusNode.requestFocus();
        }
      });
    }
  }

  void _handleBackNavigation() {
    final StageState state = ref.read(stageControllerProvider);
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
        if (shouldSeek && !_searchOpen && !_drawerOpen) {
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

    if (_searchOpen || _drawerOpen) {
      return KeyEventResult.ignored;
    }

    final StageState state = ref.read(stageControllerProvider);
    final StageController controller =
        ref.read(stageControllerProvider.notifier);

    if (_hudVisible && !state.isIdle) {
      _scheduleHudAutoHide(state);
    }

    // Consume key repeats for action shortcuts and hidden-HUD keys so rapid or
    // held presses never leak stray directional focus events.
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
        _showToast('Seek -10s');
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.mediaFastForward) {
      if (!state.isIdle) {
        controller.seekRelative(10000);
        _showToast('Seek +10s');
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.mediaTrackNext) {
      if (!state.isIdle) {
        final bool hasNext = state.hasNext;
        controller.skipToNext();
        _showToast(hasNext ? 'Skipping to next song' : 'Returning to stage');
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

  @override
  Widget build(BuildContext context) {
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
        if (!_hudVisible) {
          setState(() => _hudVisible = true);
        }
      } else if (prevTrackId != next.currentTrack?.id && !next.isIdle) {
        _setHudVisible(true, focusPlayPause: true);
      } else if (!hadError && hasError && !next.isIdle) {
        _hudHideTimer?.cancel();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_drawerOpen && !_searchOpen) {
            _focusNodeIfAttached(_errorRetryFocusNode);
          }
        });
      } else if (!wasPlaying && next.playback.isPlaying) {
        _scheduleHudAutoHide(next);
      } else if (wasPlaying && !next.playback.isPlaying) {
        _hudHideTimer?.cancel();
      }
    });

    final StageState state = ref.watch(stageControllerProvider);
    final RemoteServerInfo serverInfo = ref.watch(remoteServerInfoProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) {
          _handleBackNavigation();
        }
      },
      child: Scaffold(
        backgroundColor: kStageBackground,
        body: Focus(
          focusNode: _rootFocusNode,
          skipTraversal: true,
          onKeyEvent: _handleKeyEvent,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // Base stage layer: Idle ambient stage OR hardware SurfaceView.
              // Exclude from focus traversal while drawer/search overlay is open.
              ExcludeFocus(
                excluding: _drawerOpen || _searchOpen,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    if (state.isIdle)
                      _buildIdleStage(state, serverInfo)
                    else ...<Widget>[
                      const KaraokeVideoSurface(),
                      if (state.isResolvingStream ||
                          (state.playback.status ==
                                  KaraokePlaybackStatus.buffering &&
                              state.extractionError == null &&
                              state.playback.errorMessage == null))
                        _buildLoadingPill(state),
                      if (state.extractionError != null ||
                          state.playback.errorMessage != null)
                        _buildErrorOverlay(state),
                      if (_hudVisible && !_drawerOpen && !_searchOpen)
                        _buildPlaybackHud(state),
                      if (!_hudVisible &&
                          !_drawerOpen &&
                          !_searchOpen &&
                          state.showQrBadge)
                        _buildCornerBadge(state, serverInfo),
                    ],
                  ],
                ),
              ),

              // Right-aligned 380dp Side Drawer inside 48x27dp overscan bounds.
              if (_drawerOpen && !_searchOpen)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: kOverscanHorizontal,
                    vertical: kOverscanVertical,
                  ),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: StageDrawer(
                      initialTab: _drawerTab,
                      onClose: _closeDrawer,
                      onOpenSearch: () => _openSearch(),
                      onToast: _showToast,
                    ),
                  ),
                ),

              // Full-screen TV Search modal.
              if (_searchOpen)
                TvSearchModal(
                  initialQuery: _searchInitialQuery,
                  onClose: _closeSearch,
                  onToast: _showToast,
                ),

              // Instant center-screen toast for D-pad key/seek/queue actions.
              if (_toastMessage != null)
                IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 26,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: kHudSurface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: kFocusCyan, width: 2.5),
                      ),
                      child: Text(
                        _toastMessage!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: kFocusCyan,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIdleStage(StageState state, RemoteServerInfo serverInfo) {
    final String? serverUrl = serverInfo.url;
    final int guestCount = serverInfo.connectedClients;
    final String guestLabel =
        '$guestCount phone${guestCount == 1 ? '' : 's'} connected';

    return ColoredBox(
      color: kStageBackground,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: kOverscanHorizontal,
          vertical: kOverscanVertical,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Top bar
            Focus(
              focusNode: _idleTopRowFocusNode,
              skipTraversal: true,
              canRequestFocus: false,
              onKeyEvent: (FocusNode node, KeyEvent event) {
                if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                  return KeyEventResult.ignored;
                }
                if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                  _moveHorizontalInRow(_idleTopRowFocusNode, forward: false);
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                  _moveHorizontalInRow(_idleTopRowFocusNode, forward: true);
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                  _focusNodeIfAttached(_firstQuickPickFocusNode);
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
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: kFocusSurface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: kFocusCyan, width: 1.5),
                    ),
                    child: const Icon(
                      Icons.mic_external_on,
                      color: kFocusCyan,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          'StageCast TV',
                          style: TextStyle(
                            color: kTextPrimary,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                          ),
                        ),
                        Text(
                          '10-Foot Karaoke Stage',
                          style: TextStyle(
                            color: kTextPrimary,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TvFocusButton(
                    focusNode: _idleSearchFocusNode,
                    label: 'Search YouTube',
                    icon: Icons.search,
                    autofocus: true,
                    selected: true,
                    onPressed: () => _openSearch(),
                  ),
                  const SizedBox(width: 10),
                  TvFocusButton(
                    label: 'Controls (${state.queue.length})',
                    icon: Icons.tune,
                    onPressed: () => _openDrawer(StageDrawerTab.queue),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Center QR Code Hero Card
            Expanded(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: kHudSurfaceElevated,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: kHudBorder, width: 1.5),
                  ),
                  child: Row(
                    children: <Widget>[
                      if (serverUrl != null)
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: QrImageView(
                            data: serverUrl,
                            version: QrVersions.auto,
                            size: 118,
                            backgroundColor: Colors.white,
                          ),
                        )
                      else
                        Container(
                          width: 130,
                          height: 130,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: kStageBackground,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: kHudBorder, width: 1.5),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(
                                serverInfo.errorMessage != null
                                    ? Icons.wifi_off
                                    : Icons.wifi_find,
                                color: serverInfo.errorMessage != null
                                    ? kStatusRed
                                    : kFocusCyan,
                                size: 28,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                serverInfo.errorMessage ??
                                    'Waiting for Wi-Fi / LAN IP...',
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: kTextMuted,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  height: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Scan with your phone to queue a song',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: kTextPrimary,
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                height: 1.15,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              serverUrl != null
                                  ? 'Connect to the same Wi-Fi, scan the QR code, or open the link below on any phone.'
                                  : 'Connect this TV to Wi-Fi so guests can scan and control the stage from their phones.',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: kTextMuted,
                                fontSize: 12,
                                height: 1.25,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: kStageBackground,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: serverUrl != null
                                          ? kSelectedBorder
                                          : kHudBorder,
                                      width: 1.2,
                                    ),
                                  ),
                                  child: Text(
                                    serverUrl ??
                                        'Server starting on port ${serverInfo.port}...',
                                    style: TextStyle(
                                      color: serverUrl != null
                                          ? kFocusCyan
                                          : kTextMuted,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (serverUrl != null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: kStageBackground,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: guestCount > 0
                                            ? kStatusGreen
                                            : kHudBorder,
                                        width: 1.2,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Container(
                                          width: 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                            color: guestCount > 0
                                                ? kStatusGreen
                                                : kTextMuted,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          guestLabel,
                                          style: TextStyle(
                                            color: guestCount > 0
                                                ? kStatusGreen
                                                : kTextMuted,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'OK: HUD   •   ▲/▼: Key ±1   •   ◄/►: Seek ±10s   •   Hold ► / Menu: Drawer',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: kTextMuted,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Bottom Quick Pick Karaoke row
            const Text(
              'QUICK PICK KARAOKE',
              style: TextStyle(
                color: kTextMuted,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
              ),
            ),
            const SizedBox(height: 10),
            Focus(
              skipTraversal: true,
              canRequestFocus: false,
              onKeyEvent: (FocusNode node, KeyEvent event) {
                if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                  return KeyEventResult.ignored;
                }
                if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                  _focusNodeIfAttached(_idleSearchFocusNode);
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: SizedBox(
                height: 108,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  cacheExtent: 1500,
                  padding:
                      const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                  itemCount: _kQuickPicks.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (BuildContext context, int index) {
                    final _QuickPick pick = _kQuickPicks[index];
                    return SizedBox(
                      width: 205,
                      child: TvFocusCard(
                        focusNode: index == 0 ? _firstQuickPickFocusNode : null,
                        padding: const EdgeInsets.all(12),
                        onPressed: () => _openSearch(pick.query),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: pick.accentColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                'KARAOKE',
                                style: TextStyle(
                                  color: kTextMuted,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                pick.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: kTextPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                pick.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: kTextMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingPill(StageState state) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        decoration: BoxDecoration(
          color: kHudSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: kHudBorder, width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                color: kFocusCyan,
                strokeWidth: 2.8,
              ),
            ),
            const SizedBox(width: 14),
            Text(
              state.isResolvingStream
                  ? 'Resolving YouTube stream...'
                  : 'Buffering...',
              style: const TextStyle(
                color: kTextPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorOverlay(StageState state) {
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
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: kHudSurfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: kStatusRed, width: 1.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.error_outline, color: kStatusRed, size: 32),
              const SizedBox(height: 10),
              Text(
                errorText,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kTextPrimary, fontSize: 14),
              ),
              const SizedBox(height: 16),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    TvFocusButton(
                      focusNode: _errorRetryFocusNode,
                      label: 'Retry',
                      icon: Icons.refresh,
                      compact: true,
                      autofocus: true,
                      onPressed: () => controller.retryCurrentTrack(),
                    ),
                    const SizedBox(width: 10),
                    TvFocusButton(
                      label: state.hasNext ? 'Skip Next' : 'Back to Stage',
                      icon: state.hasNext ? Icons.skip_next : Icons.home,
                      compact: true,
                      onPressed: () => controller.skipToNext(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCornerBadge(StageState state, RemoteServerInfo serverInfo) {
    final String? serverUrl = serverInfo.url;
    final String statusLine =
        'Key ${formatSemitones(state.playback.semitones)}  •  ${state.playback.tempo.toStringAsFixed(2)}x  •  Queue: ${state.queue.length}  •  OK: HUD';

    return Positioned(
      top: kOverscanVertical,
      right: kOverscanHorizontal,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: kCornerBadgeSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: kHudBorder, width: 1.2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  statusLine,
                  style: const TextStyle(
                    color: kTextPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (serverUrl != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    serverUrl,
                    style: const TextStyle(
                      color: kFocusCyan,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
            if (serverUrl != null) ...<Widget>[
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: const Color(0xD9FFFFFF),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: QrImageView(
                  data: serverUrl,
                  version: QrVersions.auto,
                  size: 56,
                  padding: EdgeInsets.zero,
                  backgroundColor: Colors.transparent,
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: Color(0xE60D1117),
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Color(0xE60D1117),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPlaybackHud(StageState state) {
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

    final String resolutionLabel = state.resolvedStream != null
        ? '${state.resolvedStream!.videoHeight}p${state.resolvedStream!.fps}'
        : (playback.videoHeight > 0 ? '${playback.videoHeight}p' : '--');

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: kOverscanHorizontal,
        vertical: kOverscanVertical,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Top "Now Playing / Key / Tempo" pill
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
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: BoxDecoration(
                color: kHudSurface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: kHudBorder, width: 1.5),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.music_note, color: kFocusCyan, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          track?.title ?? 'StageCast TV',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: kTextPrimary,
                            fontSize: 16,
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
                          style: const TextStyle(
                            color: kTextMuted,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  _HudPill(
                    label: 'KEY ${formatSemitones(playback.semitones)}',
                    color: kFocusCyan,
                  ),
                  const SizedBox(width: 6),
                  _HudPill(
                    label: '${playback.tempo.toStringAsFixed(2)}x',
                    color: kTextPrimary,
                  ),
                  const SizedBox(width: 6),
                  _HudPill(
                    label: playback.isMergedStream
                        ? 'MERGED $resolutionLabel'
                        : resolutionLabel,
                    color: playback.isMergedStream ? kStatusGreen : kTextMuted,
                  ),
                  const SizedBox(width: 8),
                  TvFocusButton(
                    focusNode: _hudSearchFocusNode,
                    label: 'Search',
                    icon: Icons.search,
                    compact: true,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    onFocusChange: (_) => _scheduleHudAutoHide(),
                    onPressed: () => _openSearch(),
                  ),
                  const SizedBox(width: 6),
                  TvFocusButton(
                    label: state.showQrBadge ? 'QR: ON' : 'QR: OFF',
                    icon: Icons.qr_code_2,
                    selected: state.showQrBadge,
                    compact: true,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    onFocusChange: (_) => _scheduleHudAutoHide(),
                    onPressed: () {
                      controller.toggleQrBadge();
                      final bool next =
                          ref.read(stageControllerProvider).showQrBadge;
                      _showToast(
                        next ? 'Corner QR badge: ON' : 'Corner QR badge: OFF',
                      );
                      _scheduleHudAutoHide();
                    },
                  ),
                ],
              ),
            ),
          ),

          // Bottom Control Bar
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: kHudSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: kHudBorder, width: 1.5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Progress row
                Row(
                  children: <Widget>[
                    Text(
                      formatDurationMs(playback.positionMs),
                      style: const TextStyle(
                        color: kTextPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 7,
                          backgroundColor: const Color(0xFF21262D),
                          valueColor:
                              const AlwaysStoppedAnimation<Color>(kFocusCyan),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      formatDurationMs(durationMs),
                      style: const TextStyle(
                        color: kTextMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Transport row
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
                      if (!_focusNearestInRow(_hudKeyTempoRowFocusNode)) {
                        _focusNodeIfAttached(_hudKeyRowFirstFocusNode);
                      }
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        TvFocusButton(
                          focusNode: _playPauseFocusNode,
                          label: playback.isPlaying ? 'Pause' : 'Play',
                          icon: playback.isPlaying
                              ? Icons.pause
                              : Icons.play_arrow,
                          autofocus: true,
                          selected: true,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.togglePlayPause();
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: '-10s',
                          icon: Icons.replay_10,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.seekRelative(-10000);
                            _showToast('Seek -10s');
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: '+10s',
                          icon: Icons.forward_10,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.seekRelative(10000);
                            _showToast('Seek +10s');
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: 'Restart',
                          icon: Icons.replay,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            controller.restartCurrent();
                            _scheduleHudAutoHide();
                          },
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: state.hasNext ? 'Next' : 'Stage',
                          icon: state.hasNext ? Icons.skip_next : Icons.stop,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () {
                            final bool hasNext = state.hasNext;
                            controller.skipToNext();
                            _showToast(
                              hasNext
                                  ? 'Skipping to next song'
                                  : 'Returned to stage',
                            );
                          },
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: 'Queue (${state.queue.length})',
                          icon: Icons.queue_music,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () => _openDrawer(StageDrawerTab.queue),
                        ),
                        const SizedBox(width: 8),
                        TvFocusButton(
                          label: 'Hide HUD',
                          icon: Icons.visibility_off_outlined,
                          compact: true,
                          onFocusChange: (_) => _scheduleHudAutoHide(),
                          onPressed: () => _setHudVisible(false),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Inline Key & Tempo quick steppers
                Focus(
                  focusNode: _hudKeyTempoRowFocusNode,
                  skipTraversal: true,
                  canRequestFocus: false,
                  onKeyEvent: (FocusNode node, KeyEvent event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      _moveHorizontalInRow(
                        _hudKeyTempoRowFocusNode,
                        forward: false,
                      );
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      _moveHorizontalInRow(
                        _hudKeyTempoRowFocusNode,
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
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: kStageBackground,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: kHudBorder, width: 1.2),
                          ),
                          child: Text(
                            'Key: ${formatSemitones(playback.semitones)} (${playback.pitchMultiplier.toStringAsFixed(3)}x)',
                            style: const TextStyle(
                              color: kFocusCyan,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        TvFocusButton(
                          focusNode: _hudKeyRowFirstFocusNode,
                          label: '-1',
                        compact: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        onFocusChange: (_) => _scheduleHudAutoHide(),
                        onPressed: playback.semitones > kMinSemitones
                            ? () async {
                                await controller.stepPitch(-1);
                                _showToast(
                                  'Key: ${formatSemitones(ref.read(stageControllerProvider).playback.semitones)}',
                                );
                                _scheduleHudAutoHide();
                              }
                            : null,
                      ),
                      const SizedBox(width: 6),
                      TvFocusButton(
                        label: '0',
                        compact: true,
                        selected: playback.semitones == 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        onFocusChange: (_) => _scheduleHudAutoHide(),
                        onPressed: () async {
                          await controller.setPitch(0);
                          _showToast('Key: 0 st');
                          _scheduleHudAutoHide();
                        },
                      ),
                      const SizedBox(width: 6),
                      TvFocusButton(
                        label: '+1',
                        compact: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        onFocusChange: (_) => _scheduleHudAutoHide(),
                        onPressed: playback.semitones < kMaxSemitones
                            ? () async {
                                await controller.stepPitch(1);
                                _showToast(
                                  'Key: ${formatSemitones(ref.read(stageControllerProvider).playback.semitones)}',
                                );
                                _scheduleHudAutoHide();
                              }
                            : null,
                      ),
                      const SizedBox(width: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: kStageBackground,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: kHudBorder, width: 1.2),
                        ),
                        child: Text(
                          'Tempo: ${playback.tempo.toStringAsFixed(2)}x',
                          style: const TextStyle(
                            color: kTextPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      TvFocusButton(
                        label: '-0.05x',
                        compact: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        onFocusChange: (_) => _scheduleHudAutoHide(),
                        onPressed: playback.tempo > kMinTempo
                            ? () async {
                                await controller.stepTempo(-kTempoStep);
                                _showToast(
                                  'Tempo: ${ref.read(stageControllerProvider).playback.tempo.toStringAsFixed(2)}x',
                                );
                                _scheduleHudAutoHide();
                              }
                            : null,
                      ),
                      const SizedBox(width: 6),
                      TvFocusButton(
                        label: '1.00x',
                        compact: true,
                        selected: (playback.tempo - 1.0).abs() < 0.005,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        onFocusChange: (_) => _scheduleHudAutoHide(),
                        onPressed: () async {
                          await controller.setTempo(1.0);
                          _showToast('Tempo: 1.00x');
                          _scheduleHudAutoHide();
                        },
                      ),
                      const SizedBox(width: 6),
                      TvFocusButton(
                        label: '+0.05x',
                        compact: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        onFocusChange: (_) => _scheduleHudAutoHide(),
                        onPressed: playback.tempo < kMaxTempo
                            ? () async {
                                await controller.stepTempo(kTempoStep);
                                _showToast(
                                  'Tempo: ${ref.read(stageControllerProvider).playback.tempo.toStringAsFixed(2)}x',
                                );
                                _scheduleHudAutoHide();
                              }
                            : null,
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: kStageBackground,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color, width: 1.2),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}
