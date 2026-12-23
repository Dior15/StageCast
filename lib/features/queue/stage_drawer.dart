import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_dialog.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_focus_card.dart';
import '../../core/tv_motion.dart';
import '../../core/tv_stepper_pill.dart';
import '../../data/lyrics/lrclib_client.dart';
import '../settings/app_settings.dart';
import '../settings/settings_controller.dart';
import 'queue_controller.dart';

enum StageDrawerTab { queue, keyTempo, audio }

enum _PinEntryMode { setAndLock, unlock }

enum _QueueCardAction { playNow, moveUp, moveDown, remove }

class _SfxButtonDef {
  const _SfxButtonDef(this.id, this.label, this.icon, this.accentColor);

  final String id;
  final String label;
  final IconData icon;
  final Color accentColor;
}

const List<_SfxButtonDef> _kSfxButtons = <_SfxButtonDef>[
  _SfxButtonDef(
    'applause',
    'Applause',
    Icons.pan_tool_outlined,
    kFocusCyan,
  ),
  _SfxButtonDef(
    'airhorn',
    'Airhorn',
    Icons.campaign_outlined,
    kStageMagenta,
  ),
  _SfxButtonDef(
    'cheer',
    'Cheer',
    Icons.celebration_outlined,
    kStatusAmber,
  ),
  _SfxButtonDef(
    'drumroll',
    'Drumroll',
    Icons.music_note_outlined,
    kStageViolet,
  ),
];

/// Right-aligned 380dp TV side drawer for 1-stop queue management, direct
/// D-pad key/tempo steppers, user-first audio controls, 3x4 PIN dialog, and
/// collapsible stream diagnostics.
class StageDrawer extends ConsumerStatefulWidget {
  const StageDrawer({
    super.key,
    required this.onClose,
    required this.onOpenSearch,
    this.onOpenSettings,
    this.onSfxTriggered,
    this.onPlayNowFromQueue,
    this.isMinimized = false,
    this.initialTab = StageDrawerTab.queue,
  });

  final VoidCallback onClose;
  final VoidCallback onOpenSearch;
  final VoidCallback? onOpenSettings;
  final ValueChanged<String>? onSfxTriggered;
  final VoidCallback? onPlayNowFromQueue;
  final bool isMinimized;
  final StageDrawerTab initialTab;

  @override
  ConsumerState<StageDrawer> createState() => _StageDrawerState();
}

class _StageDrawerState extends ConsumerState<StageDrawer> {
  late StageDrawerTab _activeTab;
  int _tabSlideDirection = 1;
  bool _diagnosticsExpanded = false;

  final FocusNode _closeFocusNode = FocusNode(debugLabel: 'DrawerClose');
  final FocusNode _queueTabFocusNode = FocusNode(debugLabel: 'DrawerTabQueue');
  final FocusNode _keyTabFocusNode = FocusNode(debugLabel: 'DrawerTabKey');
  final FocusNode _audioTabFocusNode = FocusNode(debugLabel: 'DrawerTabAudio');
  final ScrollController _audioScrollController = ScrollController();
  final FocusNode _diagnosticsFocusNode =
      FocusNode(debugLabel: 'DrawerStreamDiagnostics');
  final GlobalKey _diagnosticsCardKey = GlobalKey();
  bool _revealExpandedDiagnostics = false;
  bool _diagnosticsScrollScheduled = false;
  bool _clearRevealAfterScroll = false;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
  }

  @override
  void dispose() {
    _closeFocusNode.dispose();
    _queueTabFocusNode.dispose();
    _keyTabFocusNode.dispose();
    _audioTabFocusNode.dispose();
    _audioScrollController.dispose();
    _diagnosticsFocusNode.dispose();
    super.dispose();
  }

  FocusNode _tabFocusNode(StageDrawerTab tab) {
    return switch (tab) {
      StageDrawerTab.queue => _queueTabFocusNode,
      StageDrawerTab.keyTempo => _keyTabFocusNode,
      StageDrawerTab.audio => _audioTabFocusNode,
    };
  }

  void _selectTab(StageDrawerTab tab, {bool requestFocus = false}) {
    if (_activeTab != tab) {
      final int oldIdx = StageDrawerTab.values.indexOf(_activeTab);
      final int newIdx = StageDrawerTab.values.indexOf(tab);
      setState(() {
        _tabSlideDirection = newIdx >= oldIdx ? 1 : -1;
        _activeTab = tab;
        if (tab != StageDrawerTab.audio) {
          _revealExpandedDiagnostics = false;
          _clearRevealAfterScroll = false;
        }
      });
    }
    if (requestFocus) {
      _tabFocusNode(tab).requestFocus();
    }
  }

  void _moveAudioScrollTo(double target, {required bool animate}) {
    if (!_audioScrollController.hasClients) return;
    final ScrollPosition position = _audioScrollController.position;
    final double clamped =
        target.clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((position.pixels - clamped).abs() <= 0.5) return;
    final Duration duration =
        animate ? tvMotionDuration(context, kTvMotionFast) : Duration.zero;
    if (duration == Duration.zero) {
      _audioScrollController.jumpTo(clamped);
    } else {
      _audioScrollController.animateTo(
        clamped,
        duration: duration,
        curve: kTvCurveEnter,
      );
    }
  }

  double? _diagnosticsCardTopTarget(ScrollPosition position) {
    final RenderObject? renderObject =
        _diagnosticsCardKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    final RenderAbstractViewport? viewport =
        RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) return null;
    final double revealTop = viewport.getOffsetToReveal(renderObject, 0.0).offset;
    return (revealTop - 8.0)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  void _scrollDiagnosticsIntoView({required bool animate}) {
    if (!_audioScrollController.hasClients) return;
    final ScrollPosition position = _audioScrollController.position;
    final RenderObject? renderObject =
        _diagnosticsCardKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      _moveAudioScrollTo(position.maxScrollExtent, animate: animate);
      return;
    }
    final RenderAbstractViewport? viewport =
        RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) {
      _moveAudioScrollTo(position.maxScrollExtent, animate: animate);
      return;
    }
    const double scaleSafetyPadding = 8.0;
    final double cardHeight = renderObject.size.height;
    final double viewportHeight = position.viewportDimension;
    final double target;
    if (cardHeight + scaleSafetyPadding * 2 <= viewportHeight) {
      target = position.maxScrollExtent;
    } else {
      final double revealTop =
          viewport.getOffsetToReveal(renderObject, 0.0).offset;
      target = (revealTop - scaleSafetyPadding)
          .clamp(position.minScrollExtent, position.maxScrollExtent);
    }
    _moveAudioScrollTo(target, animate: animate);
  }

  void _scheduleDiagnosticsReveal({
    bool animate = false,
    bool clearAfter = false,
  }) {
    if (clearAfter) {
      _clearRevealAfterScroll = true;
    }
    if (_diagnosticsScrollScheduled) return;
    _diagnosticsScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _diagnosticsScrollScheduled = false;
      final bool shouldClear = _clearRevealAfterScroll;
      _clearRevealAfterScroll = false;
      if (!mounted || !_diagnosticsExpanded) {
        _revealExpandedDiagnostics = false;
        return;
      }
      _scrollDiagnosticsIntoView(animate: animate);
      if (shouldClear) {
        _revealExpandedDiagnostics = false;
      }
    });
  }

  void _toggleDiagnostics() {
    final bool nextExpanded = !_diagnosticsExpanded;
    setState(() {
      _diagnosticsExpanded = nextExpanded;
      _revealExpandedDiagnostics = nextExpanded;
      if (!nextExpanded) {
        _clearRevealAfterScroll = false;
      }
    });
    if (nextExpanded) {
      final Duration expandDuration = tvMotionDuration(
        context,
        const Duration(milliseconds: 160),
      );
      _scheduleDiagnosticsReveal(
        animate: false,
        clearAfter: expandDuration == Duration.zero,
      );
    }
  }

  KeyEventResult _handleDiagnosticsKeyEvent(FocusNode node, KeyEvent event) {
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        !_diagnosticsExpanded ||
        !_audioScrollController.hasClients) {
      return KeyEventResult.ignored;
    }
    final ScrollPosition position = _audioScrollController.position;
    const double scrollStep = 64.0;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (position.pixels < position.maxScrollExtent - 1.0) {
        _revealExpandedDiagnostics = false;
        _clearRevealAfterScroll = false;
        _moveAudioScrollTo(position.pixels + scrollStep, animate: true);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final double? cardTopTarget = _diagnosticsCardTopTarget(position);
      if (cardTopTarget != null && position.pixels > cardTopTarget + 1.0) {
        _revealExpandedDiagnostics = false;
        _clearRevealAfterScroll = false;
        _moveAudioScrollTo(
          (position.pixels - scrollStep)
              .clamp(cardTopTarget, position.maxScrollExtent),
          animate: true,
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _stepAvSync(int deltaMs) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.stepAvSyncOffset(deltaMs);
  }

  Future<void> _setAvSync(int offsetMs) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.setAvSyncOffset(offsetMs);
  }

  Future<void> _stepPitch(int delta) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.stepPitch(delta);
  }

  Future<void> _setPitch(int semitones) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.setPitch(semitones);
  }

  Future<void> _stepTempo(double delta) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.stepTempo(delta);
  }

  Future<void> _setTempo(double tempo) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.setTempo(tempo);
  }

  Future<void> _openQueueItemMenu(
    QueueItem item,
    int index,
    int totalCount,
  ) async {
    final StageTheme theme = StageTheme.of(context);
    final _QueueCardAction? action = await showTvDialog<_QueueCardAction>(
      context: context,
      barrierColor: const Color(0xB8000000),
      builder: (BuildContext dialogContext) {
        final bool compactViewport = MediaQuery.sizeOf(dialogContext).height < 460;
        return Theme(
          data: theme.toThemeData(),
          child: Dialog(
            backgroundColor: theme.hudSurfaceElevated,
            insetPadding: compactViewport
                ? const EdgeInsets.symmetric(horizontal: 32, vertical: 10)
                : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.hudBorderStrong, width: 1.5),
            ),
            child: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.all(compactViewport ? 14 : 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _QueueItemTile(
                        item: item,
                        badgeText: '#${index + 1}',
                        badgeColor: theme.focusAccent,
                        embedded: true,
                      ),
                      SizedBox(height: compactViewport ? 12 : 16),
                      TvFocusButton(
                        label: 'Play Now',
                        icon: Icons.play_arrow_rounded,
                        variant: TvButtonVariant.primary,
                        compact: compactViewport,
                        expand: true,
                        autofocus: true,
                        selected: true,
                        onPressed: () => Navigator.of(dialogContext)
                            .pop(_QueueCardAction.playNow),
                      ),
                      SizedBox(height: compactViewport ? 6 : 8),
                      TvFocusButton(
                        label: 'Move Up',
                        icon: Icons.arrow_upward_rounded,
                        variant: TvButtonVariant.secondary,
                        compact: compactViewport,
                        expand: true,
                        onPressed: index > 0
                            ? () => Navigator.of(dialogContext)
                                .pop(_QueueCardAction.moveUp)
                            : null,
                      ),
                      SizedBox(height: compactViewport ? 6 : 8),
                      TvFocusButton(
                        label: 'Move Down',
                        icon: Icons.arrow_downward_rounded,
                        variant: TvButtonVariant.secondary,
                        compact: compactViewport,
                        expand: true,
                        onPressed: index < totalCount - 1
                            ? () => Navigator.of(dialogContext)
                                .pop(_QueueCardAction.moveDown)
                            : null,
                      ),
                      SizedBox(height: compactViewport ? 6 : 8),
                      TvFocusButton(
                        label: 'Remove from Queue',
                        icon: Icons.delete_outline_rounded,
                        variant: TvButtonVariant.danger,
                        compact: compactViewport,
                        expand: true,
                        onPressed: () => Navigator.of(dialogContext)
                            .pop(_QueueCardAction.remove),
                      ),
                      SizedBox(height: compactViewport ? 6 : 8),
                      TvFocusButton(
                        label: 'Cancel',
                        variant: TvButtonVariant.subtle,
                        compact: compactViewport,
                        expand: true,
                        onPressed: () => Navigator.of(dialogContext).pop(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;
    final StageController controller =
        ref.read(stageControllerProvider.notifier);

    switch (action) {
      case _QueueCardAction.playNow:
        widget.onPlayNowFromQueue?.call();
        await controller.playQueueItemNow(item.id);
      case _QueueCardAction.moveUp:
        controller.moveQueueItem(index, index - 1);
      case _QueueCardAction.moveDown:
        controller.moveQueueItem(index, index + 1);
      case _QueueCardAction.remove:
        controller.removeFromQueue(item.id);
    }
  }

  Future<void> _openPinDialog(_PinEntryMode mode) async {
    final StageTheme theme = StageTheme.of(context);
    await showTvDialog<void>(
      context: context,
      barrierColor: const Color(0xBD000000),
      builder: (BuildContext dialogContext) {
        return Theme(
          data: theme.toThemeData(),
          child: _HostPinDialog(
            mode: mode,
            onSubmit: (String pin) {
              final StageController controller =
                  ref.read(stageControllerProvider.notifier);
              if (mode == _PinEntryMode.setAndLock) {
                if (controller.enableHostLockWithPin(pin)) {
                  Navigator.of(dialogContext).pop();
                  return null;
                }
                return 'Enter 4 digits';
              }
              if (controller.unlockHostWithPin(pin)) {
                Navigator.of(dialogContext).pop();
                return null;
              }
              return 'Incorrect PIN';
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final StageState state = ref.watch(stageControllerProvider);

    return FocusScope(
      autofocus: true,
      child: Container(
        width: kDrawerWidth,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
        decoration: BoxDecoration(
          color: theme.hudSurfaceElevated,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.hudBorderStrong, width: 1.2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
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
                      Icons.tune_rounded,
                      color: theme.focusAccent,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Stage Controls',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (widget.onOpenSettings != null) ...<Widget>[
                    TvFocusButton(
                      label: '',
                      semanticLabel: 'Settings',
                      icon: Icons.settings_rounded,
                      variant: TvButtonVariant.subtle,
                      compact: true,
                      padding: const EdgeInsets.all(7),
                      onPressed: widget.onOpenSettings,
                    ),
                    const SizedBox(width: 6),
                  ],
                  TvFocusButton(
                    focusNode: _closeFocusNode,
                    label: 'Close',
                    icon: Icons.close_rounded,
                    variant: TvButtonVariant.subtle,
                    compact: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    onPressed: widget.onClose,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Segmented 3-tab strip with D-pad left/right auto-switching
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Focus(
                skipTraversal: true,
                canRequestFocus: false,
                onKeyEvent: (FocusNode node, KeyEvent event) {
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  const List<StageDrawerTab> tabs = StageDrawerTab.values;
                  final int idx = tabs.indexOf(_activeTab);
                  if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                    final int next = (idx + 1).clamp(0, tabs.length - 1);
                    _selectTab(tabs[next], requestFocus: true);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                    final int prev = (idx - 1).clamp(0, tabs.length - 1);
                    _selectTab(tabs[prev], requestFocus: true);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    _closeFocusNode.requestFocus();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: theme.stageBackground,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.hudBorder, width: 1.0),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: TvFocusButton(
                          focusNode: _queueTabFocusNode,
                          label: 'Queue (${state.queue.length})',
                          variant: _activeTab == StageDrawerTab.queue
                              ? TvButtonVariant.primary
                              : TvButtonVariant.subtle,
                          compact: true,
                          autofocus: _activeTab == StageDrawerTab.queue,
                          selected: _activeTab == StageDrawerTab.queue,
                          expand: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 7,
                          ),
                          onPressed: () => _selectTab(StageDrawerTab.queue),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: TvFocusButton(
                          focusNode: _keyTabFocusNode,
                          label: 'Key & Tempo',
                          variant: _activeTab == StageDrawerTab.keyTempo
                              ? TvButtonVariant.primary
                              : TvButtonVariant.subtle,
                          compact: true,
                          autofocus: _activeTab == StageDrawerTab.keyTempo,
                          selected: _activeTab == StageDrawerTab.keyTempo,
                          expand: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 7,
                          ),
                          onPressed: () => _selectTab(StageDrawerTab.keyTempo),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: TvFocusButton(
                          focusNode: _audioTabFocusNode,
                          label: 'Audio & Sync',
                          variant: _activeTab == StageDrawerTab.audio
                              ? TvButtonVariant.primary
                              : TvButtonVariant.subtle,
                          compact: true,
                          autofocus: _activeTab == StageDrawerTab.audio,
                          selected: _activeTab == StageDrawerTab.audio,
                          expand: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 7,
                          ),
                          onPressed: () => _selectTab(StageDrawerTab.audio),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Active tab body
            Expanded(
              child: ClipRect(
                child: TvOneShotSlideScale(
                  triggerKey: _activeTab,
                  beginOffset: Offset(0.05 * _tabSlideDirection, 0.0),
                  duration: kTvMotionTab,
                  child: switch (_activeTab) {
                    StageDrawerTab.queue => _buildQueueTab(theme, state),
                    StageDrawerTab.keyTempo => _buildKeyTempoTab(theme, state),
                    StageDrawerTab.audio => _buildAudioTab(theme, state),
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueTab(StageTheme theme, StageState state) {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    final double sectionGap = widget.isMinimized ? 8 : 12;

    return CustomScrollView(
      slivers: <Widget>[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TvFocusButton(
                        label: 'Add Song',
                        icon: Icons.search_rounded,
                        variant: TvButtonVariant.primary,
                        compact: true,
                        expand: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        onPressed: widget.onOpenSearch,
                      ),
                    ),
                    const SizedBox(width: 8),
                    TvFocusButton(
                      label: 'Clear',
                      icon: Icons.delete_sweep_outlined,
                      variant: TvButtonVariant.subtle,
                      compact: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      onPressed: state.queue.isNotEmpty
                          ? () {
                              controller.clearQueue();
                            }
                          : null,
                    ),
                  ],
                ),
                SizedBox(height: sectionGap),
                if (state.currentTrack != null) ...<Widget>[
                  Text(
                    'NOW PLAYING',
                    style: TextStyle(
                      color: theme.focusAccent,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.85,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _QueueItemTile(
                    item: state.currentTrack!,
                    badgeText: 'LIVE',
                    badgeColor: theme.statusGreen,
                  ),
                  SizedBox(height: sectionGap),
                ],
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'UP NEXT',
                      style: TextStyle(
                        color: theme.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.85,
                      ),
                    ),
                    if (state.queue.isNotEmpty)
                      Text(
                        'OK for options',
                        style: TextStyle(
                          color: theme.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (state.queue.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Container(
                padding: EdgeInsets.all(widget.isMinimized ? 12 : 18),
                decoration: BoxDecoration(
                  color: theme.stageBackground,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: theme.hudBorder, width: 1.2),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.queue_music_rounded,
                        color: theme.textMuted,
                        size: widget.isMinimized ? 24 : 32,
                      ),
                      SizedBox(height: widget.isMinimized ? 4 : 8),
                      Text(
                        'Queue is empty.\nSelect "Add Song" to search YouTube karaoke.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: theme.textMuted,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            sliver: SliverList.separated(
              itemCount: state.queue.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (BuildContext context, int index) {
                final QueueItem item = state.queue[index];
                return TvFocusCard(
                  padding: const EdgeInsets.all(10),
                  borderRadius: 12,
                  backgroundColor: theme.stageBackground,
                  onPressed: () =>
                      _openQueueItemMenu(item, index, state.queue.length),
                  child: _QueueItemTile(
                    item: item,
                    badgeText: '#${index + 1}',
                    badgeColor: theme.focusAccent,
                    embedded: true,
                    showTrailingMenuIcon: true,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildKeyTempoTab(StageTheme theme, StageState state) {
    final int semitones = state.playback.semitones;
    final double pitch = state.playback.pitchMultiplier;
    final double tempo = state.playback.tempo;
    final int tempoSteps = ((kMaxTempo - kMinTempo) / kTempoStep).round() + 1;
    final int activeTempoIdx =
        ((tempo - kMinTempo) / kTempoStep).round().clamp(0, tempoSteps - 1);
    final int centerTempoIdx = ((1.0 - kMinTempo) / kTempoStep).round();

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Key Transposition card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.stageBackground,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.hudBorder, width: 1.2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'KEY TRANSPOSITION',
                  style: TextStyle(
                    color: theme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.85,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Text(
                      formatSemitones(semitones),
                      style: TextStyle(
                        color: theme.focusAccent,
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    Text(
                      '${pitch.toStringAsFixed(3)}x ratio',
                      style: TextStyle(
                        color: theme.textMuted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _SegmentedMeter(
                  count: (kMaxSemitones - kMinSemitones) + 1,
                  activeIndex: semitones - kMinSemitones,
                  centerIndex: -kMinSemitones,
                ),
                const SizedBox(height: 12),
                TvStepperPill(
                  label: 'Key',
                  valueText: formatSemitones(semitones),
                  decrementLabel: '-1',
                  incrementLabel: '+1',
                  isModified: semitones != 0,
                  canDecrement: semitones > kMinSemitones,
                  canIncrement: semitones < kMaxSemitones,
                  directHorizontalStep: true,
                  expand: true,
                  onDecrement: () => _stepPitch(-1),
                  onIncrement: () => _stepPitch(1),
                  onReset: () => _setPitch(0),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Tempo card with matching 11-segment meter
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.stageBackground,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.hudBorder, width: 1.2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'TEMPO SPEED',
                  style: TextStyle(
                    color: theme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.85,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Text(
                      '${tempo.toStringAsFixed(2)}x',
                      style: TextStyle(
                        color: (tempo - 1.0).abs() >= 0.005
                            ? theme.focusAccent
                            : theme.textPrimary,
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    Text(
                      '0.75x – 1.25x',
                      style: TextStyle(
                        color: theme.textMuted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _SegmentedMeter(
                  count: tempoSteps,
                  activeIndex: activeTempoIdx,
                  centerIndex: centerTempoIdx,
                ),
                const SizedBox(height: 12),
                TvStepperPill(
                  label: 'Tempo',
                  valueText: '${tempo.toStringAsFixed(2)}x',
                  decrementLabel: '-0.05',
                  incrementLabel: '+0.05',
                  isModified: (tempo - 1.0).abs() >= 0.005,
                  canDecrement: tempo > kMinTempo,
                  canIncrement: tempo < kMaxTempo,
                  directHorizontalStep: true,
                  expand: true,
                  onDecrement: () => _stepTempo(-kTempoStep),
                  onIncrement: () => _stepTempo(kTempoStep),
                  onReset: () => _setTempo(1.0),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          TvFocusButton(
            label: 'Reset Key & Tempo',
            icon: Icons.restart_alt_rounded,
            variant: TvButtonVariant.secondary,
            compact: true,
            expand: true,
            onPressed: () async {
              await ref
                  .read(stageControllerProvider.notifier)
                  .resetKeyAndTempo();
            },
          ),
          const SizedBox(height: 8),
          Text(
            'Tip: Press ◄ / ► on a stepper to adjust • OK resets to default.',
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildAudioTab(StageTheme theme, StageState state) {
    final resolved = state.resolvedStream;
    final String mode = resolved == null
        ? (state.playback.isMergedStream ? 'MERGED V+A' : 'IDLE')
        : (resolved.isMerged ? 'MERGED V+A' : 'MUXED FALLBACK');
    final String resolution = resolved != null
        ? '${resolved.videoWidth}x${resolved.videoHeight} @ ${resolved.fps}fps'
        : (state.playback.videoWidth > 0
            ? '${state.playback.videoWidth}x${state.playback.videoHeight}'
            : '--');
    final String audioBitrate = resolved != null && resolved.audioBitrateBps > 0
        ? '${(resolved.audioBitrateBps / 1000).round()} kbps'
        : '--';
    final QueueItem? track = state.currentTrack;
    final bool vocalCutOn = track?.vocalCut ?? false;
    final double effectiveVocalVol =
        track?.effectiveVocalVolume ?? kMaxVocalVolume;
    final bool lyricsOn =
        widget.isMinimized || (track?.lyricsEnabled ?? false);
    final bool remoteServerEnabled = ref.watch(
      appSettingsProvider.select((AppSettings s) => s.remoteServerEnabled),
    );
    final StageController controller =
        ref.read(stageControllerProvider.notifier);

    return NotificationListener<ScrollMetricsNotification>(
      key: const ValueKey<StageDrawerTab>(StageDrawerTab.audio),
      onNotification: (ScrollMetricsNotification notification) {
        if (_revealExpandedDiagnostics && _diagnosticsExpanded) {
          _scheduleDiagnosticsReveal(animate: false);
        }
        return false;
      },
      child: SingleChildScrollView(
        controller: _audioScrollController,
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 1. Vocal Cut & Lead Vocal Volume card — top priority
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.stageBackground,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: vocalCutOn ? theme.statusAmber : theme.hudBorder,
                width: 1.2,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'VOCAL CUT',
                        style: TextStyle(
                          color: theme.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.85,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: theme.stageSurfaceElevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color:
                              vocalCutOn ? theme.statusAmber : theme.hudBorder,
                          width: 1.0,
                        ),
                      ),
                      child: Text(
                        !vocalCutOn
                            ? 'OFF'
                            : track!.vocalVolume <= 0.005
                                ? '0% CUT'
                                : 'VOCALS ${formatVocalVolume(track.vocalVolume)}',
                        style: TextStyle(
                          color: vocalCutOn
                              ? theme.statusAmber
                              : theme.textMuted,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TvFocusButton(
                  label: vocalCutOn ? 'Vocal Cut: ON' : 'Vocal Cut: OFF',
                  icon: vocalCutOn ? Icons.mic_off_rounded : Icons.mic_rounded,
                  variant: TvButtonVariant.secondary,
                  accentColor: theme.statusAmber,
                  selected: vocalCutOn,
                  compact: true,
                  expand: true,
                  onPressed: () async {
                    await controller.setVocalCut(!vocalCutOn);
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  '0% cancels lead vocals • Raise % for slight guide vocals (150 Hz bass kept)',
                  style: TextStyle(color: theme.textMuted, fontSize: 10.5),
                ),
                const SizedBox(height: 10),
                _SegmentedMeter(
                  count: 11,
                  activeIndex: (effectiveVocalVol / kVocalVolumeStep)
                      .round()
                      .clamp(0, 10),
                  centerIndex: 10,
                ),
                const SizedBox(height: 10),
                TvStepperPill(
                  label: 'Vocals',
                  valueText: vocalCutOn
                      ? formatVocalVolume(track!.vocalVolume)
                      : '100% (OFF)',
                  decrementLabel: '-10%',
                  incrementLabel: '+10%',
                  isModified: vocalCutOn,
                  canDecrement: effectiveVocalVol > kMinVocalVolume + 0.005,
                  canIncrement: effectiveVocalVol < kMaxVocalVolume - 0.005,
                  directHorizontalStep: true,
                  expand: true,
                  onDecrement: () async {
                    await controller.stepVocalVolume(-kVocalVolumeStep);
                  },
                  onIncrement: () async {
                    await controller.stepVocalVolume(kVocalVolumeStep);
                  },
                  onReset: () async {
                    if (vocalCutOn && track!.vocalVolume > 0.005) {
                      await controller.setVocalVolume(kDefaultVocalCutVolume);
                    } else {
                      await controller.setVocalCut(false);
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 2. Independent Lyrics Display toggle
          TvFocusCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            backgroundColor: theme.stageBackground,
            accentColor: lyricsOn ? theme.focusAccent : null,
            selected: lyricsOn,
            onPressed: widget.isMinimized
                ? () {}
                : () async {
                    await controller.setLyricsEnabled(!lyricsOn);
                  },
            child: Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: lyricsOn
                        ? theme.focusAccent.withAlpha(40)
                        : theme.stageSurfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    lyricsOn
                        ? Icons.subtitles_rounded
                        : Icons.subtitles_off_rounded,
                    color: lyricsOn ? theme.focusAccent : theme.textSecondary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        'Lyrics Display: ${lyricsOn ? 'ON' : 'OFF'}',
                        style: TextStyle(
                          color: theme.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.isMinimized
                            ? 'Kept on while player is minimized'
                            : !lyricsOn
                                ? 'Show synced LRCLIB & YouTube captions.'
                                : state.isLoadingLyrics
                                    ? 'Searching lyrics...'
                                    : state.lyricsAvailable
                                        ? (state.activeLyrics?.granularity ==
                                                LyricsTimingGranularity
                                                    .wordSynced
                                            ? 'Word-synced lyrics loaded'
                                            : 'Synced lyrics loaded')
                                        : 'No synced lyrics',
                        style: TextStyle(
                          color: theme.textMuted,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 2. Party Soundboard
          _buildSoundboardCard(theme),
          const SizedBox(height: 12),

          // 3. A/V Sync Offset
          _buildAvSyncCard(theme, state),
          const SizedBox(height: 12),

          // 4. Corner QR Badge toggle
          if (remoteServerEnabled) ...<Widget>[
            TvFocusCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              backgroundColor: theme.stageBackground,
              selected: state.showQrBadge,
              onPressed: () {
                ref.read(stageControllerProvider.notifier).toggleQrBadge();
              },
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.qr_code_2_rounded,
                    color: state.showQrBadge
                        ? theme.focusAccent
                        : theme.textMuted,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Corner QR Badge: ${state.showQrBadge ? 'ON' : 'OFF'}',
                      style: TextStyle(
                        color: theme.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // 5. Host PIN Lock
          _buildHostPinCard(theme, state),
          const SizedBox(height: 12),

          // 6. Collapsible Stream Diagnostics (moved to bottom)
          Focus(
            skipTraversal: true,
            canRequestFocus: false,
            onKeyEvent: _handleDiagnosticsKeyEvent,
            child: TvFocusCard(
              key: _diagnosticsCardKey,
              focusNode: _diagnosticsFocusNode,
              padding: EdgeInsets.all(widget.isMinimized ? 11 : 14),
              backgroundColor: theme.stageBackground,
              onFocusChange: (bool focused) {
                if (focused && _diagnosticsExpanded) {
                  _scrollDiagnosticsIntoView(animate: true);
                } else if (!focused) {
                  _revealExpandedDiagnostics = false;
                  _clearRevealAfterScroll = false;
                }
              },
              onPressed: _toggleDiagnostics,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.monitor_heart_outlined,
                        color: theme.textMuted,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Stream Diagnostics',
                          style: TextStyle(
                            color: theme.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        mode,
                        style: TextStyle(
                          color: theme.textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _diagnosticsExpanded
                            ? Icons.expand_less_rounded
                            : Icons.chevron_right_rounded,
                        color: theme.textMuted,
                        size: 20,
                      ),
                    ],
                  ),
                  AnimatedSize(
                    duration: tvMotionDuration(
                      context,
                      const Duration(milliseconds: 160),
                    ),
                    curve: kTvCurveEnter,
                    alignment: Alignment.topCenter,
                    onEnd: () {
                      if (_diagnosticsExpanded) {
                        _scheduleDiagnosticsReveal(
                          animate: false,
                          clearAfter: true,
                        );
                      }
                    },
                    child: _diagnosticsExpanded
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              SizedBox(height: widget.isMinimized ? 7 : 10),
                              Divider(color: theme.hudBorder, height: 1),
                              SizedBox(height: widget.isMinimized ? 7 : 10),
                              Text(
                                'STREAM TELEMETRY',
                                style: TextStyle(
                                  color: theme.focusAccent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.8,
                                ),
                              ),
                              SizedBox(height: widget.isMinimized ? 5 : 8),
                              _TelemetryRow(
                                label: 'Source Mode',
                                value: mode,
                                verticalPadding:
                                    widget.isMinimized ? 2.0 : 3.0,
                              ),
                              _TelemetryRow(
                                label: 'Video Cap',
                                value: '<= 1080p30',
                                verticalPadding:
                                    widget.isMinimized ? 2.0 : 3.0,
                              ),
                              _TelemetryRow(
                                label: 'Active Video',
                                value: resolution,
                                verticalPadding:
                                    widget.isMinimized ? 2.0 : 3.0,
                              ),
                              _TelemetryRow(
                                label: 'Video Codec',
                                value: resolved?.videoCodec ?? '--',
                                verticalPadding:
                                    widget.isMinimized ? 2.0 : 3.0,
                              ),
                              _TelemetryRow(
                                label: 'Audio Codec',
                                value: resolved?.audioCodec ?? '--',
                                verticalPadding:
                                    widget.isMinimized ? 2.0 : 3.0,
                              ),
                              _TelemetryRow(
                                label: 'Audio Bitrate',
                                value: audioBitrate,
                                verticalPadding:
                                    widget.isMinimized ? 2.0 : 3.0,
                              ),
                              _TelemetryRow(
                                label: 'Next Track',
                                value: state.isNextTrackPreloaded
                                    ? 'PRELOADED'
                                    : (state.hasNext ? 'QUEUED' : '--'),
                                verticalPadding:
                                    widget.isMinimized ? 2.0 : 3.0,
                              ),
                            ],
                          )
                        : const SizedBox.shrink(),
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

  Widget _buildAvSyncCard(StageTheme theme, StageState state) {
    final int offsetMs = state.playback.avSyncOffsetMs;
    const int totalHalfSteps = kMaxAvSyncOffsetMs ~/ kAvSyncOffsetStepMs;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.stageBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.hudBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'A/V SYNC OFFSET',
                style: TextStyle(
                  color: theme.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.85,
                ),
              ),
              Text(
                formatAvSyncOffset(offsetMs),
                style: TextStyle(
                  color: offsetMs != 0 ? theme.focusAccent : theme.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '+ms delays video for BT/HDMI lag • -ms advances video',
            style: TextStyle(color: theme.textMuted, fontSize: 10.5),
          ),
          const SizedBox(height: 10),
          _SegmentedMeter(
            count: totalHalfSteps * 2 + 1,
            activeIndex: (offsetMs ~/ kAvSyncOffsetStepMs) + totalHalfSteps,
            centerIndex: totalHalfSteps,
          ),
          const SizedBox(height: 10),
          TvStepperPill(
            label: 'Sync',
            valueText: formatAvSyncOffset(offsetMs),
            decrementLabel: '-25 ms',
            incrementLabel: '+25 ms',
            isModified: offsetMs != 0,
            canDecrement: offsetMs > kMinAvSyncOffsetMs,
            canIncrement: offsetMs < kMaxAvSyncOffsetMs,
            directHorizontalStep: true,
            expand: true,
            onDecrement: () => _stepAvSync(-kAvSyncOffsetStepMs),
            onIncrement: () => _stepAvSync(kAvSyncOffsetStepMs),
            onReset: () => _setAvSync(0),
          ),
        ],
      ),
    );
  }

  Widget _buildHostPinCard(StageTheme theme, StageState state) {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    final bool locked = state.hostLocked;
    final Color badgeColor = locked
        ? theme.statusAmber
        : state.hasHostPin
            ? theme.statusGreen
            : theme.textMuted;
    final String badgeText = locked ? 'LOCKED (PIN)' : 'UNLOCKED';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.stageBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: locked ? theme.statusAmber : theme.hudBorder,
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                color: badgeColor,
                size: 17,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'HOST PIN LOCK',
                  style: TextStyle(
                    color: theme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.85,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.stageSurfaceElevated,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: badgeColor, width: 1.0),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    color: badgeColor,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            'Locks guest phone Skip & Queue Delete.',
            style: TextStyle(color: theme.textMuted, fontSize: 11.5),
          ),
          const SizedBox(height: 10),
          if (locked)
            TvFocusButton(
              label: 'Unlock (Enter PIN)',
              icon: Icons.dialpad_rounded,
              variant: TvButtonVariant.primary,
              compact: true,
              expand: true,
              onPressed: () => _openPinDialog(_PinEntryMode.unlock),
            )
          else if (!state.hasHostPin)
            TvFocusButton(
              label: 'Set 4-Digit PIN & Lock',
              icon: Icons.pin_outlined,
              variant: TvButtonVariant.secondary,
              compact: true,
              expand: true,
              onPressed: () => _openPinDialog(_PinEntryMode.setAndLock),
            )
          else
            Row(
              children: <Widget>[
                Expanded(
                  child: TvFocusButton(
                    label: 'Lock Stage',
                    icon: Icons.lock_outline_rounded,
                    variant: TvButtonVariant.primary,
                    compact: true,
                    expand: true,
                    onPressed: () {
                      controller.lockHost();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                TvFocusButton(
                  label: 'Clear PIN',
                  variant: TvButtonVariant.subtle,
                  compact: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  onPressed: () {
                    controller.clearHostPin();
                  },
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildSoundboardCard(StageTheme theme) {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.stageBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.hudBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'PARTY SOUNDBOARD',
            style: TextStyle(
              color: theme.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.85,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              for (int i = 0; i < 2; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: TvFocusButton(
                    label: _kSfxButtons[i].label,
                    icon: _kSfxButtons[i].icon,
                    accentColor: _kSfxButtons[i].accentColor,
                    compact: true,
                    expand: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 9,
                    ),
                    onPressed: () {
                      controller.triggerSfx(_kSfxButtons[i].id);
                      widget.onSfxTriggered?.call(_kSfxButtons[i].label);
                    },
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              for (int i = 2; i < 4; i++) ...<Widget>[
                if (i > 2) const SizedBox(width: 8),
                Expanded(
                  child: TvFocusButton(
                    label: _kSfxButtons[i].label,
                    icon: _kSfxButtons[i].icon,
                    accentColor: _kSfxButtons[i].accentColor,
                    compact: true,
                    expand: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 9,
                    ),
                    onPressed: () {
                      controller.triggerSfx(_kSfxButtons[i].id);
                      widget.onSfxTriggered?.call(_kSfxButtons[i].label);
                    },
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _HostPinDialog extends StatefulWidget {
  const _HostPinDialog({
    required this.mode,
    required this.onSubmit,
  });

  final _PinEntryMode mode;
  final String? Function(String pin) onSubmit;

  @override
  State<_HostPinDialog> createState() => _HostPinDialogState();
}

class _HostPinDialogState extends State<_HostPinDialog> {
  String _pinBuffer = '';
  String? _pinError;

  void _append(String digit) {
    if (_pinBuffer.length >= 4) return;
    setState(() {
      _pinBuffer += digit;
      _pinError = null;
    });
  }

  void _backspace() {
    if (_pinBuffer.isEmpty) return;
    setState(() {
      _pinBuffer = _pinBuffer.substring(0, _pinBuffer.length - 1);
      _pinError = null;
    });
  }

  void _submit() {
    if (_pinBuffer.length != 4) return;
    final String? error = widget.onSubmit(_pinBuffer);
    if (error != null && mounted) {
      setState(() {
        _pinBuffer = '';
        _pinError = error;
      });
    }
  }

  Widget _digitButton(String digit, {bool autofocus = false}) {
    return Expanded(
      child: TvFocusButton(
        label: digit,
        autofocus: autofocus,
        expand: true,
        padding: const EdgeInsets.symmetric(vertical: 11),
        onPressed: () => _append(digit),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final bool isSet = widget.mode == _PinEntryMode.setAndLock;
    final bool compactViewport = MediaQuery.sizeOf(context).height < 460;
    return Dialog(
      backgroundColor: theme.hudSurfaceElevated,
      insetPadding: compactViewport
          ? const EdgeInsets.symmetric(horizontal: 32, vertical: 10)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.hudBorderStrong, width: 1.5),
      ),
      child: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.all(compactViewport ? 14 : 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
              Text(
                isSet ? 'Set 4-Digit Host PIN' : 'Enter Host PIN',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: theme.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List<Widget>.generate(4, (int i) {
                  final bool filled = i < _pinBuffer.length;
                  return Container(
                    width: 44,
                    height: 44,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: theme.stageBackground,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: filled
                            ? theme.focusAccent
                            : theme.hudBorderStrong,
                        width: 1.5,
                      ),
                    ),
                    child: Text(
                      filled ? '●' : '',
                      style: TextStyle(
                        color: theme.focusAccent,
                        fontSize: 18,
                      ),
                    ),
                  );
                }),
              ),
              if (_pinError != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _pinError!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: theme.statusRed,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  _digitButton('1', autofocus: true),
                  const SizedBox(width: 8),
                  _digitButton('2'),
                  const SizedBox(width: 8),
                  _digitButton('3'),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  _digitButton('4'),
                  const SizedBox(width: 8),
                  _digitButton('5'),
                  const SizedBox(width: 8),
                  _digitButton('6'),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  _digitButton('7'),
                  const SizedBox(width: 8),
                  _digitButton('8'),
                  const SizedBox(width: 8),
                  _digitButton('9'),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TvFocusButton(
                      label: 'Del',
                      variant: TvButtonVariant.subtle,
                      expand: true,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      onPressed: _pinBuffer.isNotEmpty ? _backspace : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _digitButton('0'),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TvFocusButton(
                      label: isSet ? 'Lock' : 'Unlock',
                      variant: TvButtonVariant.primary,
                      selected: _pinBuffer.length == 4,
                      expand: true,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      onPressed: _pinBuffer.length == 4 ? _submit : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TvFocusButton(
                label: 'Cancel',
                variant: TvButtonVariant.subtle,
                compact: true,
                expand: true,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}

class _SegmentedMeter extends StatelessWidget {
  const _SegmentedMeter({
    required this.count,
    required this.activeIndex,
    required this.centerIndex,
  });

  final int count;
  final int activeIndex;
  final int centerIndex;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Row(
      children: List<Widget>.generate(count, (int index) {
        final bool active = index == activeIndex;
        final bool inRange = (activeIndex > centerIndex &&
                index > centerIndex &&
                index <= activeIndex) ||
            (activeIndex < centerIndex &&
                index < centerIndex &&
                index >= activeIndex);
        return Expanded(
          child: AnimatedContainer(
            duration: tvMotionDuration(context, kTvMotionFast),
            curve: kTvCurveEnter,
            height: active ? 12 : 7,
            margin: const EdgeInsets.symmetric(horizontal: 1.2),
            decoration: BoxDecoration(
              color: active
                  ? theme.focusAccent
                  : inRange
                      ? theme.selectedBorder
                      : index == centerIndex
                          ? theme.textSecondary
                          : theme.meterInactiveColor,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        );
      }),
    );
  }
}

class _QueueItemTile extends StatelessWidget {
  const _QueueItemTile({
    required this.item,
    required this.badgeText,
    required this.badgeColor,
    this.embedded = false,
    this.showTrailingMenuIcon = false,
  });

  final QueueItem item;
  final String badgeText;
  final Color badgeColor;
  final bool embedded;
  final bool showTrailingMenuIcon;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final Widget content = Row(
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: SizedBox(
            width: 68,
            height: 38,
            child: Image.network(
              item.thumbnailUrl,
              cacheWidth: kThumbnailCacheWidth,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => ColoredBox(
                color: theme.thumbnailFallbackColor,
                child: Icon(
                  Icons.music_note_rounded,
                  color: theme.textMuted,
                  size: 18,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                item.semitoneOffset != 0
                    ? '${item.singerName}  •  Key ${formatKeyShort(item.semitoneOffset)}  •  ${formatDurationSec(item.durationSec)}'
                    : '${item.singerName}  •  ${formatDurationSec(item.durationSec)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textMuted,
                  fontSize: 11.5,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: theme.stageSurfaceElevated,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: badgeColor, width: 1.0),
          ),
          child: Text(
            badgeText,
            style: TextStyle(
              color: badgeColor,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (showTrailingMenuIcon) ...<Widget>[
          const SizedBox(width: 2),
          Icon(
            Icons.more_vert_rounded,
            color: theme.textMuted,
            size: 18,
          ),
        ],
      ],
    );

    if (embedded) return content;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.stageBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.selectedBorder, width: 1.2),
      ),
      child: content,
    );
  }
}

class _TelemetryRow extends StatelessWidget {
  const _TelemetryRow({
    required this.label,
    required this.value,
    this.verticalPadding = 3.0,
  });

  final String label;
  final String value;
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: verticalPadding),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(color: theme.textMuted, fontSize: 12),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
