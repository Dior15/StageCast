import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_dialog.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_focus_card.dart';
import '../../core/tv_keycap_hint.dart';
import '../../core/tv_motion.dart';
import '../../core/tv_stepper_pill.dart';
import '../../core/tv_ui_scale_box.dart';
import '../../data/db/app_database.dart';
import '../../server/local_remote_server.dart';
import '../queue/host_pin_dialog.dart';
import '../queue/queue_controller.dart';
import 'app_settings.dart';
import 'settings_controller.dart';

enum SettingsCategory { appearance, lyrics, audio, playback, remote, data }

/// 10-foot 2-pane D-pad navigable Settings screen for StageCast TV.
/// Uses zero `BackdropFilter`, `Opacity`, or `AnimatedOpacity` layers so it
/// renders cleanly at 60 fps on 2 GB RAM Google TV dongles.
class SettingsModal extends ConsumerStatefulWidget {
  const SettingsModal({
    super.key,
    required this.onClose,
    this.initialCategory = SettingsCategory.appearance,
    this.paintBackdrop = true,
    this.isMinimized = false,
  });

  final VoidCallback onClose;
  final SettingsCategory initialCategory;
  final bool paintBackdrop;
  final bool isMinimized;

  @override
  SettingsModalState createState() => SettingsModalState();
}

class SettingsModalState extends ConsumerState<SettingsModal> {
  late SettingsCategory _activeCategory;
  ({int singers, int songPrefs})? _libraryStats;
  bool _cacheClearedNotice = false;
  Timer? _cacheNoticeTimer;

  final FocusNode _closeFocusNode = FocusNode(debugLabel: 'SettingsCloseBtn');
  final FocusNode _rightPaneFocusNode =
      FocusNode(debugLabel: 'SettingsRightPane');
  final Map<StageThemeId, FocusNode> _themeFocusNodes =
      <StageThemeId, FocusNode>{
    StageThemeId.midnightLounge: FocusNode(debugLabel: 'SettingsThemeMidnight'),
    StageThemeId.goldenStage: FocusNode(debugLabel: 'SettingsThemeGolden'),
    StageThemeId.neonClub: FocusNode(debugLabel: 'SettingsThemeNeon'),
    StageThemeId.daylightStudio: FocusNode(debugLabel: 'SettingsThemeDaylight'),
  };
  late final Map<SettingsCategory, FocusNode> _paneFirstFocusNodes =
      <SettingsCategory, FocusNode>{
    SettingsCategory.appearance:
        _themeFocusNodes[StageThemeId.midnightLounge]!,
    SettingsCategory.lyrics: FocusNode(debugLabel: 'SettingsFirstLyrics'),
    SettingsCategory.audio: FocusNode(debugLabel: 'SettingsFirstAudio'),
    SettingsCategory.playback: FocusNode(debugLabel: 'SettingsFirstPlayback'),
    SettingsCategory.remote: FocusNode(debugLabel: 'SettingsFirstRemote'),
    SettingsCategory.data: FocusNode(debugLabel: 'SettingsFirstData'),
  };
  final Map<SettingsCategory, FocusNode> _categoryFocusNodes =
      <SettingsCategory, FocusNode>{
    SettingsCategory.appearance:
        FocusNode(debugLabel: 'SettingsCatAppearance'),
    SettingsCategory.lyrics: FocusNode(debugLabel: 'SettingsCatLyrics'),
    SettingsCategory.audio: FocusNode(debugLabel: 'SettingsCatAudio'),
    SettingsCategory.playback: FocusNode(debugLabel: 'SettingsCatPlayback'),
    SettingsCategory.remote: FocusNode(debugLabel: 'SettingsCatRemote'),
    SettingsCategory.data: FocusNode(debugLabel: 'SettingsCatData'),
  };

  @override
  void initState() {
    super.initState();
    _activeCategory = widget.initialCategory;
    if (_activeCategory == SettingsCategory.data) {
      unawaited(_refreshLibraryStats());
    }
  }

  @override
  void dispose() {
    _cacheNoticeTimer?.cancel();
    _closeFocusNode.dispose();
    _rightPaneFocusNode.dispose();
    for (final FocusNode node in _themeFocusNodes.values) {
      node.dispose();
    }
    for (final MapEntry<SettingsCategory, FocusNode> entry
        in _paneFirstFocusNodes.entries) {
      if (entry.key != SettingsCategory.appearance) {
        entry.value.dispose();
      }
    }
    for (final FocusNode node in _categoryFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// Handles BACK press within Settings: if focus is inside the right submenu
  /// pane, returns focus to the active category in the left rail and returns
  /// `true`; otherwise returns `false` so the host closes Settings.
  bool handleBack() {
    if (_rightPaneFocusNode.hasFocus) {
      _focusNodeIfAttached(_categoryFocusNodes[_activeCategory]);
      return true;
    }
    return false;
  }

  Future<void> _refreshLibraryStats() async {
    try {
      final ({int singers, int songPrefs}) stats =
          await ref.read(appDatabaseProvider).getLibraryStats();
      if (mounted) {
        setState(() => _libraryStats = stats);
      }
    } catch (_) {
      // Ignored in environments where SQLite is not yet opened.
    }
  }

  void _selectCategory(SettingsCategory category, {bool requestFocus = false}) {
    if (_activeCategory != category) {
      setState(() => _activeCategory = category);
      if (category == SettingsCategory.data) {
        unawaited(_refreshLibraryStats());
      }
    }
    if (requestFocus) {
      _categoryFocusNodes[category]?.requestFocus();
    }
  }

  bool _focusNodeIfAttached(FocusNode? node) {
    if (node != null && node.canRequestFocus && node.context != null) {
      node.requestFocus();
      return true;
    }
    return false;
  }

  bool _moveHorizontalInRightPane(FocusNode primary, {required bool right}) {
    final Rect primaryRect = primary.rect;
    final List<FocusNode> candidates = _rightPaneFocusNode.traversalDescendants
        .where((FocusNode n) {
          if (n == primary ||
              !n.canRequestFocus ||
              n.skipTraversal ||
              n.context == null) {
            return false;
          }
          final Rect r = n.rect;
          final bool verticalOverlap =
              r.bottom > primaryRect.top && r.top < primaryRect.bottom;
          if (!verticalOverlap) return false;
          return right
              ? r.center.dx > primaryRect.right
              : r.center.dx < primaryRect.left;
        })
        .toList();
    if (candidates.isEmpty) return false;
    candidates.sort((FocusNode a, FocusNode b) {
      final double distA = right
          ? (a.rect.left - primaryRect.right).abs()
          : (primaryRect.left - a.rect.right).abs();
      final double distB = right
          ? (b.rect.left - primaryRect.right).abs()
          : (primaryRect.left - b.rect.right).abs();
      final int cmp = distA.compareTo(distB);
      if (cmp != 0) return cmp;
      return (a.rect.center.dy - primaryRect.center.dy)
          .abs()
          .compareTo((b.rect.center.dy - primaryRect.center.dy).abs());
    });
    candidates.first.requestFocus();
    return true;
  }

  bool _moveVerticalInRightPane(FocusNode primary, {required bool down}) {
    final Rect primaryRect = primary.rect;
    final List<FocusNode> candidates = _rightPaneFocusNode.traversalDescendants
        .where((FocusNode n) {
          if (n == primary ||
              !n.canRequestFocus ||
              n.skipTraversal ||
              n.context == null) {
            return false;
          }
          final Rect r = n.rect;
          return down
              ? r.top >= primaryRect.bottom - 1.0
              : r.bottom <= primaryRect.top + 1.0;
        })
        .toList();
    if (candidates.isEmpty) return false;
    candidates.sort((FocusNode a, FocusNode b) {
      final double gapA = down
          ? (a.rect.top - primaryRect.bottom).abs()
          : (primaryRect.top - a.rect.bottom).abs();
      final double gapB = down
          ? (b.rect.top - primaryRect.bottom).abs()
          : (primaryRect.top - b.rect.bottom).abs();
      if ((gapA - gapB).abs() > 1.0) {
        return gapA.compareTo(gapB);
      }
      final double horizA = (a.rect.center.dx - primaryRect.center.dx).abs();
      final double horizB = (b.rect.center.dx - primaryRect.center.dx).abs();
      if ((horizA - horizB).abs() > 1.0) {
        return horizA.compareTo(horizB);
      }
      return a.rect.left.compareTo(b.rect.left);
    });
    candidates.first.requestFocus();
    return true;
  }

  KeyEventResult _handleRightPaneKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    if (primary == null || !_rightPaneFocusNode.hasFocus) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;

    if (_activeCategory == SettingsCategory.appearance) {
      StageThemeId? focusedTheme;
      for (final MapEntry<StageThemeId, FocusNode> entry
          in _themeFocusNodes.entries) {
        if (entry.value == primary) {
          focusedTheme = entry.key;
          break;
        }
      }
      if (focusedTheme != null) {
        if (key == LogicalKeyboardKey.arrowLeft) {
          switch (focusedTheme) {
            case StageThemeId.goldenStage:
              _focusNodeIfAttached(
                _themeFocusNodes[StageThemeId.midnightLounge],
              );
            case StageThemeId.daylightStudio:
              _focusNodeIfAttached(_themeFocusNodes[StageThemeId.neonClub]);
            case StageThemeId.midnightLounge:
            case StageThemeId.neonClub:
              break;
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight) {
          switch (focusedTheme) {
            case StageThemeId.midnightLounge:
              _focusNodeIfAttached(_themeFocusNodes[StageThemeId.goldenStage]);
            case StageThemeId.neonClub:
              _focusNodeIfAttached(
                _themeFocusNodes[StageThemeId.daylightStudio],
              );
            case StageThemeId.goldenStage:
            case StageThemeId.daylightStudio:
              break;
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          switch (focusedTheme) {
            case StageThemeId.midnightLounge:
            case StageThemeId.goldenStage:
              _focusNodeIfAttached(
                _categoryFocusNodes[SettingsCategory.appearance],
              );
            case StageThemeId.neonClub:
              _focusNodeIfAttached(
                _themeFocusNodes[StageThemeId.midnightLounge],
              );
            case StageThemeId.daylightStudio:
              _focusNodeIfAttached(_themeFocusNodes[StageThemeId.goldenStage]);
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown) {
          switch (focusedTheme) {
            case StageThemeId.midnightLounge:
              _focusNodeIfAttached(_themeFocusNodes[StageThemeId.neonClub]);
            case StageThemeId.goldenStage:
              _focusNodeIfAttached(
                _themeFocusNodes[StageThemeId.daylightStudio],
              );
            case StageThemeId.neonClub:
            case StageThemeId.daylightStudio:
              _moveVerticalInRightPane(primary, down: true);
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
    }

    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      _moveHorizontalInRightPane(
        primary,
        right: key == LogicalKeyboardKey.arrowRight,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (primary == _paneFirstFocusNodes[_activeCategory] ||
          !_moveVerticalInRightPane(primary, down: false)) {
        _focusNodeIfAttached(_categoryFocusNodes[_activeCategory]);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveVerticalInRightPane(primary, down: true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _openPinDialog(HostPinEntryMode mode) async {
    final StageTheme theme = StageTheme.of(context);
    await showTvDialog<void>(
      context: context,
      barrierColor: const Color(0xBD000000),
      builder: (BuildContext dialogContext) {
        return Theme(
          data: theme.toThemeData(),
          child: HostPinDialog(
            mode: mode,
            onSubmit: (String pin) {
              final StageController controller =
                  ref.read(stageControllerProvider.notifier);
              if (mode == HostPinEntryMode.setAndLock) {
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

  Future<bool> _confirmAction({
    required String title,
    required String message,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    final StageTheme theme = StageTheme.of(context);
    final bool? confirmed = await showTvDialog<bool>(
      context: context,
      barrierColor: const Color(0xBD000000),
      builder: (BuildContext dialogContext) {
        final bool compactViewport =
            MediaQuery.sizeOf(dialogContext).height < 460;
        return Theme(
          data: theme.toThemeData(),
          child: Dialog(
            backgroundColor: theme.hudSurfaceElevated,
            insetPadding: compactViewport
                ? const EdgeInsets.symmetric(horizontal: 32, vertical: 10)
                : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: theme.hudBorderStrong, width: 1.5),
            ),
            child: SizedBox(
              width: 390,
              child: SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.all(compactViewport ? 16 : 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        title,
                        style: TextStyle(
                          color: theme.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        style: TextStyle(
                          color: theme.textSecondary,
                          fontSize: 13.5,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TvFocusButton(
                              label: 'Cancel',
                              variant: TvButtonVariant.subtle,
                              compact: true,
                              expand: true,
                              autofocus: true,
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(false),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TvFocusButton(
                              label: confirmLabel,
                              variant: destructive
                                  ? TvButtonVariant.danger
                                  : TvButtonVariant.primary,
                              compact: true,
                              expand: true,
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(true),
                            ),
                          ),
                        ],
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
    return confirmed ?? false;
  }

  void _triggerCacheClearedFeedback() {
    _cacheNoticeTimer?.cancel();
    setState(() => _cacheClearedNotice = true);
    _cacheNoticeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _cacheClearedNotice = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final AppSettings settings = ref.watch(appSettingsProvider);
    final RemoteServerInfo serverInfo = ref.watch(remoteServerInfoProvider);

    final EdgeInsets overscan = tvOverscanPadding(settings.uiScale);
    final Widget content = Padding(
      padding: EdgeInsets.fromLTRB(
        overscan.left,
        overscan.top,
        overscan.right,
        widget.isMinimized ? 8.0 : overscan.bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Header bar
          Focus(
            skipTraversal: true,
            canRequestFocus: false,
            onKeyEvent: (FocusNode node, KeyEvent event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                _focusNodeIfAttached(_categoryFocusNodes[_activeCategory]);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowUp ||
                  event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                  event.logicalKey == LogicalKeyboardKey.arrowRight) {
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: theme.focusSurface,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: theme.focusAccent,
                      width: 1.4,
                    ),
                  ),
                  child: Icon(
                    Icons.settings_rounded,
                    color: theme.focusAccent,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Settings',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                _StatusBadge(
                  label: settings.remoteServerEnabled
                      ? 'Remote: ON'
                      : 'Remote: OFF',
                  color: settings.remoteServerEnabled
                      ? (serverInfo.errorMessage != null
                          ? theme.statusRed
                          : theme.statusGreen)
                      : theme.textMuted,
                ),
                const SizedBox(width: 10),
                TvFocusButton(
                  focusNode: _closeFocusNode,
                  label: 'Close',
                  icon: Icons.close_rounded,
                  variant: TvButtonVariant.subtle,
                  compact: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 2-pane body
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Left category rail (210dp wide)
                SizedBox(
                  width: 210,
                  child: _buildCategoryRail(theme),
                ),
                const SizedBox(width: 16),

                // Right scrollable pane
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: BoxDecoration(
                      color: theme.hudSurfaceElevated,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: theme.hudBorderStrong,
                        width: 1.2,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14.5),
                      child: Focus(
                        focusNode: _rightPaneFocusNode,
                        skipTraversal: true,
                        canRequestFocus: false,
                        onKeyEvent: _handleRightPaneKeyEvent,
                        child: TvOneShotSlideScale(
                          triggerKey: _activeCategory,
                          beginOffset: const Offset(0.0, 0.025),
                          duration: kTvMotionTab,
                          child: SingleChildScrollView(
                            key: ValueKey<SettingsCategory>(_activeCategory),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 16,
                            ),
                            child: switch (_activeCategory) {
                              SettingsCategory.appearance =>
                                _buildAppearancePane(theme, settings),
                              SettingsCategory.lyrics =>
                                _buildLyricsPane(theme, settings),
                              SettingsCategory.audio =>
                                _buildAudioPane(theme, settings),
                              SettingsCategory.playback =>
                                _buildPlaybackPane(theme, settings),
                              SettingsCategory.remote =>
                                _buildRemotePane(theme, settings, serverInfo),
                              SettingsCategory.data =>
                                _buildDataPane(theme, settings),
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (settings.showRemoteHints) ...<Widget>[
            const SizedBox(height: 10),
            // Remote shortcut hint footer
            const Center(
              child: TvKeycapHintBar(
                alignment: WrapAlignment.center,
                spacing: 16,
                items: <TvKeycapItem>[
                  TvKeycapItem(keyLabel: '▲/▼', actionLabel: 'Navigate'),
                  TvKeycapItem(
                    keyLabel: '◄/►',
                    actionLabel: 'Enter / Adjust',
                  ),
                  TvKeycapItem(
                    keyLabel: 'OK',
                    actionLabel: 'Select / Reset',
                  ),
                  TvKeycapItem(keyLabel: 'BACK', actionLabel: 'Menu / Close'),
                ],
              ),
            ),
          ],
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

  Widget _buildCategoryRail(StageTheme theme) {
    const List<(SettingsCategory, String, IconData)> categories =
        <(SettingsCategory, String, IconData)>[
      (SettingsCategory.appearance, 'Appearance', Icons.palette_outlined),
      (SettingsCategory.lyrics, 'Lyrics', Icons.subtitles_outlined),
      (SettingsCategory.audio, 'Audio & DSP', Icons.graphic_eq_rounded),
      (SettingsCategory.playback, 'Playback', Icons.tune_rounded),
      (SettingsCategory.remote, 'Phone Remote', Icons.qr_code_2_rounded),
      (SettingsCategory.data, 'Data & About', Icons.storage_rounded),
    ];

    final bool compactRail = MediaQuery.sizeOf(context).height < 480;
    final Widget railColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < categories.length; i++) ...<Widget>[
          if (i > 0) SizedBox(height: compactRail ? 5 : 7),
          TvFocusButton(
            focusNode: _categoryFocusNodes[categories[i].$1],
            label: categories[i].$2,
            icon: categories[i].$3,
            variant: _activeCategory == categories[i].$1
                ? TvButtonVariant.primary
                : TvButtonVariant.subtle,
            selected: _activeCategory == categories[i].$1,
            autofocus: _activeCategory == categories[i].$1,
            compact: true,
            expand: true,
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: compactRail ? 6 : 10,
            ),
            onFocusChange: (bool focused) {
              if (focused && _activeCategory != categories[i].$1) {
                setState(() => _activeCategory = categories[i].$1);
                if (categories[i].$1 == SettingsCategory.data) {
                  unawaited(_refreshLibraryStats());
                }
              }
            },
            onPressed: () =>
                _selectCategory(categories[i].$1, requestFocus: true),
          ),
        ],
      ],
    );

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.hudSurfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.hudBorderStrong, width: 1.2),
      ),
      child: Focus(
        skipTraversal: true,
        canRequestFocus: false,
        onKeyEvent: (FocusNode node, KeyEvent event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          const List<SettingsCategory> order = SettingsCategory.values;
          final int idx = order.indexOf(_activeCategory);
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _focusNodeIfAttached(_paneFirstFocusNodes[_activeCategory]);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            if (idx < order.length - 1) {
              _selectCategory(order[idx + 1], requestFocus: true);
            }
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            if (idx > 0) {
              _selectCategory(order[idx - 1], requestFocus: true);
            } else {
              _focusNodeIfAttached(_closeFocusNode);
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: SingleChildScrollView(child: railColumn),
      ),
    );
  }

  Widget _buildAppearancePane(StageTheme theme, AppSettings settings) {
    final SettingsController controller = ref.read(appSettingsProvider.notifier);
    final int uiScaleIdx = kUiScalePresets
        .indexOf(settings.uiScale)
        .clamp(0, kUiScalePresets.length - 1);
    final int autoHideIdx = kHudAutoHideOptions
        .indexOf(settings.hudAutoHideSeconds)
        .clamp(0, kHudAutoHideOptions.length - 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const _SectionLabel(label: 'THEME'),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: _ThemeSwatchCard(
                themeId: StageThemeId.midnightLounge,
                selected: settings.themeId == StageThemeId.midnightLounge,
                focusNode: _themeFocusNodes[StageThemeId.midnightLounge],
                onPressed: () {
                  unawaited(controller.setTheme(StageThemeId.midnightLounge));
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ThemeSwatchCard(
                themeId: StageThemeId.goldenStage,
                selected: settings.themeId == StageThemeId.goldenStage,
                focusNode: _themeFocusNodes[StageThemeId.goldenStage],
                onPressed: () {
                  unawaited(controller.setTheme(StageThemeId.goldenStage));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _ThemeSwatchCard(
                themeId: StageThemeId.neonClub,
                selected: settings.themeId == StageThemeId.neonClub,
                focusNode: _themeFocusNodes[StageThemeId.neonClub],
                onPressed: () {
                  unawaited(controller.setTheme(StageThemeId.neonClub));
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ThemeSwatchCard(
                themeId: StageThemeId.daylightStudio,
                selected: settings.themeId == StageThemeId.daylightStudio,
                focusNode: _themeFocusNodes[StageThemeId.daylightStudio],
                onPressed: () {
                  unawaited(controller.setTheme(StageThemeId.daylightStudio));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // UI Scale stepper
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'UI Scale',
                subtitle: 'Scales menus & HUD only; video stays native 1:1',
                valueText: formatScalePercent(settings.uiScale),
                highlighted: (settings.uiScale - 1.0).abs() >= 0.005,
              ),
              const SizedBox(height: 8),
              _PresetDots(
                count: kUiScalePresets.length,
                activeIndex: uiScaleIdx,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Scale',
                valueText: formatScalePercent(settings.uiScale),
                icon: Icons.zoom_in_rounded,
                isModified: (settings.uiScale - 1.0).abs() >= 0.005,
                canDecrement: uiScaleIdx > 0,
                canIncrement: uiScaleIdx < kUiScalePresets.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(controller.stepUiScale(-1)),
                onIncrement: () => unawaited(controller.stepUiScale(1)),
                onReset: () {
                  unawaited(controller.setUiScale(1.0));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // HUD Auto-Hide timeout stepper
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'HUD Auto-Hide Timeout',
                subtitle: 'Delay before playback controls hide automatically',
                valueText: formatHudAutoHide(settings.hudAutoHideSeconds),
                highlighted: settings.hudAutoHideSeconds != 3,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Timeout',
                valueText: formatHudAutoHide(settings.hudAutoHideSeconds),
                icon: Icons.timer_outlined,
                isModified: settings.hudAutoHideSeconds != 3,
                canDecrement: autoHideIdx > 0,
                canIncrement: autoHideIdx < kHudAutoHideOptions.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(controller.stepHudAutoHide(-1)),
                onIncrement: () => unawaited(controller.stepHudAutoHide(1)),
                onReset: () {
                  unawaited(controller.setHudAutoHideSeconds(3));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        _ToggleSettingCard(
          icon: Icons.motion_photos_off_outlined,
          title: 'Reduce UI Animations',
          subtitle:
              'Make slide and scale transitions instant for snappier TV response.',
          enabled: settings.reduceAnimations,
          onPressed: () async {
            await controller.setReduceAnimations(!settings.reduceAnimations);
          },
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.keyboard_outlined,
          title: 'Show Remote Keycap Hints',
          subtitle: 'Display D-pad shortcut hints on Home and Settings.',
          enabled: settings.showRemoteHints,
          onPressed: () async {
            await controller.setShowRemoteHints(!settings.showRemoteHints);
          },
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.history_toggle_off_rounded,
          title: 'Show Recent Plays Shelf',
          subtitle: 'Show or hide the Recent Plays row on the Home stage.',
          enabled: settings.showHomeRecentPlays,
          onPressed: () async {
            await controller
                .setShowHomeRecentPlays(!settings.showHomeRecentPlays);
          },
        ),
      ],
    );
  }

  Widget _buildLyricsPane(StageTheme theme, AppSettings settings) {
    final SettingsController controller = ref.read(appSettingsProvider.notifier);
    final int lyricsScaleIdx = kLyricsScalePresets
        .indexOf(settings.lyricsTextScale)
        .clamp(0, kLyricsScalePresets.length - 1);
    final Color previewBg = settings.lyricsBackgroundStyle.backgroundColor;
    final bool captionsEnabled =
        settings.lyricsFallbackMode != LyricsFallbackMode.lrclibOnly;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Lyrics text size stepper + live preview
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Lyrics Text Size',
                subtitle: 'Synced LRCLIB overlay size over live video',
                valueText: formatScalePercent(settings.lyricsTextScale),
                highlighted: (settings.lyricsTextScale - 1.0).abs() >= 0.005,
              ),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: previewBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: previewBg.a > 0.01
                        ? theme.hudBorder
                        : theme.hudBorderStrong,
                    width: 1.0,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (settings.lyricsHighlightMode ==
                        LyricsHighlightMode.line)
                      Text(
                        'Sing out loud tonight',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.lyricsActiveColor,
                          fontSize: 16 * settings.lyricsTextScale,
                          fontWeight: FontWeight.w800,
                        ),
                      )
                    else
                      Text.rich(
                        TextSpan(
                          children: <InlineSpan>[
                            TextSpan(
                              text: 'Sing out ',
                              style: TextStyle(color: theme.lyricsActiveColor),
                            ),
                            TextSpan(
                              text: 'loud tonight',
                              style: TextStyle(color: theme.lyricsUnsungColor),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16 * settings.lyricsTextScale,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    Text(
                      'Next lyric preview line',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.lyricsNextColor,
                        fontSize: 11 * settings.lyricsTextScale,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                focusNode: _paneFirstFocusNodes[SettingsCategory.lyrics],
                label: 'Lyrics',
                valueText: formatScalePercent(settings.lyricsTextScale),
                icon: Icons.subtitles_outlined,
                isModified: (settings.lyricsTextScale - 1.0).abs() >= 0.005,
                canDecrement: lyricsScaleIdx > 0,
                canIncrement: lyricsScaleIdx < kLyricsScalePresets.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(controller.stepLyricsTextScale(-1)),
                onIncrement: () => unawaited(controller.stepLyricsTextScale(1)),
                onReset: () {
                  unawaited(controller.setLyricsTextScale(1.0));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Lyrics highlight mode stepper
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Lyrics Highlight',
                subtitle: 'Choose smooth sweep, word-by-word, or full line',
                valueText: settings.lyricsHighlightMode.label,
                highlighted:
                    settings.lyricsHighlightMode != LyricsHighlightMode.sweep,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Style',
                valueText: settings.lyricsHighlightMode.label,
                icon: Icons.gradient_rounded,
                isModified:
                    settings.lyricsHighlightMode != LyricsHighlightMode.sweep,
                canDecrement: settings.lyricsHighlightMode.index > 0,
                canIncrement: settings.lyricsHighlightMode.index <
                    LyricsHighlightMode.values.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepLyricsHighlightMode(-1)),
                onIncrement: () =>
                    unawaited(controller.stepLyricsHighlightMode(1)),
                onReset: () {
                  unawaited(
                    controller.setLyricsHighlightMode(
                      LyricsHighlightMode.sweep,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Lyrics background contrast stepper
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Lyrics Background Contrast',
                subtitle: 'Adjust the dark band behind synced lyrics',
                valueText: settings.lyricsBackgroundStyle.label,
                highlighted: settings.lyricsBackgroundStyle !=
                    LyricsBackgroundStyle.standard,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Band',
                valueText: settings.lyricsBackgroundStyle.label,
                icon: Icons.contrast_rounded,
                isModified: settings.lyricsBackgroundStyle !=
                    LyricsBackgroundStyle.standard,
                canDecrement: settings.lyricsBackgroundStyle.index > 0,
                canIncrement: settings.lyricsBackgroundStyle.index <
                    LyricsBackgroundStyle.values.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepLyricsBackgroundStyle(-1)),
                onIncrement: () =>
                    unawaited(controller.stepLyricsBackgroundStyle(1)),
                onReset: () {
                  unawaited(
                    controller.setLyricsBackgroundStyle(
                      LyricsBackgroundStyle.standard,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Default lyrics mode
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Default Lyrics Mode',
                subtitle: 'For new songs without saved singer preferences',
                valueText: settings.defaultLyricsBehavior.label,
                highlighted: settings.defaultLyricsBehavior !=
                    DefaultLyricsBehavior.autoSongsOnly,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Default',
                valueText: settings.defaultLyricsBehavior.label,
                icon: Icons.auto_awesome_outlined,
                isModified: settings.defaultLyricsBehavior !=
                    DefaultLyricsBehavior.autoSongsOnly,
                canDecrement: settings.defaultLyricsBehavior.index > 0,
                canIncrement: settings.defaultLyricsBehavior.index <
                    DefaultLyricsBehavior.values.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepDefaultLyricsBehavior(-1)),
                onIncrement: () =>
                    unawaited(controller.stepDefaultLyricsBehavior(1)),
                onReset: () {
                  unawaited(
                    controller.setDefaultLyricsBehavior(
                      DefaultLyricsBehavior.autoSongsOnly,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Lyrics timing offset
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Lyrics Timing Offset',
                subtitle: '+ms advances lyrics earlier; -ms delays lyrics',
                valueText:
                    formatLyricsTimingOffset(settings.lyricsTimingOffsetMs),
                highlighted: settings.lyricsTimingOffsetMs != 0,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Offset',
                valueText:
                    formatLyricsTimingOffset(settings.lyricsTimingOffsetMs),
                decrementLabel: '-100',
                incrementLabel: '+100',
                isModified: settings.lyricsTimingOffsetMs != 0,
                canDecrement:
                    settings.lyricsTimingOffsetMs > kMinLyricsTimingOffsetMs,
                canIncrement:
                    settings.lyricsTimingOffsetMs < kMaxLyricsTimingOffsetMs,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(
                  controller.stepLyricsTimingOffsetMs(
                    -kLyricsTimingOffsetStepMs,
                  ),
                ),
                onIncrement: () => unawaited(
                  controller.stepLyricsTimingOffsetMs(
                    kLyricsTimingOffsetStepMs,
                  ),
                ),
                onReset: () {
                  unawaited(controller.setLyricsTimingOffsetMs(0));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        _ToggleSettingCard(
          icon: Icons.more_horiz_rounded,
          title: '3-2-1 Countdown Dots',
          subtitle: 'Show lead-in countdown dots before verses and breaks.',
          enabled: settings.showLyricsCountdown,
          onPressed: () async {
            await controller
                .setShowLyricsCountdown(!settings.showLyricsCountdown);
          },
        ),
        const SizedBox(height: 10),

        // Lyrics source & fallback
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Lyrics Source & Fallback',
                subtitle: 'Choose whether YouTube captions fill LRCLIB misses',
                valueText: settings.lyricsFallbackMode.label,
                highlighted: settings.lyricsFallbackMode !=
                    LyricsFallbackMode.lrclibAndAllCaptions,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Source',
                valueText: settings.lyricsFallbackMode.label,
                icon: Icons.closed_caption_outlined,
                isModified: settings.lyricsFallbackMode !=
                    LyricsFallbackMode.lrclibAndAllCaptions,
                canDecrement: settings.lyricsFallbackMode.index > 0,
                canIncrement: settings.lyricsFallbackMode.index <
                    LyricsFallbackMode.values.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepLyricsFallbackMode(-1)),
                onIncrement: () =>
                    unawaited(controller.stepLyricsFallbackMode(1)),
                onReset: () {
                  unawaited(
                    controller.setLyricsFallbackMode(
                      LyricsFallbackMode.lrclibAndAllCaptions,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Preferred caption language
        _SettingCard(
          borderColor: captionsEnabled ? theme.hudBorder : theme.hudBorder,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Preferred Caption Language',
                subtitle: captionsEnabled
                    ? 'Language preference for YouTube caption fallback'
                    : 'Unavailable while source is set to LRCLIB Only',
                valueText: settings.preferredCaptionLanguage.label,
                highlighted: captionsEnabled &&
                    settings.preferredCaptionLanguage !=
                        CaptionLanguagePref.english,
                muted: !captionsEnabled,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Lang',
                valueText: settings.preferredCaptionLanguage.label,
                icon: Icons.language_rounded,
                isModified: captionsEnabled &&
                    settings.preferredCaptionLanguage !=
                        CaptionLanguagePref.english,
                canDecrement: captionsEnabled &&
                    settings.preferredCaptionLanguage.index > 0,
                canIncrement: captionsEnabled &&
                    settings.preferredCaptionLanguage.index <
                        CaptionLanguagePref.values.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepPreferredCaptionLanguage(-1)),
                onIncrement: () =>
                    unawaited(controller.stepPreferredCaptionLanguage(1)),
                onReset: () {
                  if (captionsEnabled) {
                    unawaited(
                      controller.setPreferredCaptionLanguage(
                        CaptionLanguagePref.english,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAudioPane(StageTheme theme, AppSettings settings) {
    final SettingsController controller = ref.read(appSettingsProvider.notifier);
    final int bassIdx = kVocalBassKeepHzOptions
        .indexOf(settings.vocalBassKeepHz)
        .clamp(0, kVocalBassKeepHzOptions.length - 1);
    final int sfxIdx = kSoundboardVolumePresets
        .indexOf(settings.soundboardVolume)
        .clamp(0, kSoundboardVolumePresets.length - 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Saved A/V Sync Offset stepper
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Saved A/V Sync Offset',
                subtitle: 'Calibrate HDMI / Bluetooth latency across restarts',
                valueText: formatAvSyncOffset(settings.defaultAvSyncOffsetMs),
                highlighted: settings.defaultAvSyncOffsetMs != 0,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                focusNode: _paneFirstFocusNodes[SettingsCategory.audio],
                label: 'Sync',
                valueText: formatAvSyncOffset(settings.defaultAvSyncOffsetMs),
                decrementLabel: '-25 ms',
                incrementLabel: '+25 ms',
                isModified: settings.defaultAvSyncOffsetMs != 0,
                canDecrement:
                    settings.defaultAvSyncOffsetMs > kMinAvSyncOffsetMs,
                canIncrement:
                    settings.defaultAvSyncOffsetMs < kMaxAvSyncOffsetMs,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(
                  controller.stepDefaultAvSyncOffsetMs(-kAvSyncOffsetStepMs),
                ),
                onIncrement: () => unawaited(
                  controller.stepDefaultAvSyncOffsetMs(kAvSyncOffsetStepMs),
                ),
                onReset: () {
                  unawaited(controller.setDefaultAvSyncOffsetMs(0));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Vocal Cut Selectivity stepper
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Vocal Cut Selectivity',
                subtitle:
                    'Lower cuts dense choruses harder; higher keeps instruments fuller',
                valueText: formatVocalBandGamma(settings.vocalBandGamma),
                highlighted:
                    (settings.vocalBandGamma - kDefaultVocalBandGamma).abs() >=
                        0.01,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Band',
                valueText: formatVocalBandGamma(settings.vocalBandGamma),
                decrementLabel: '-0.1',
                incrementLabel: '+0.1',
                isModified:
                    (settings.vocalBandGamma - kDefaultVocalBandGamma).abs() >=
                        0.01,
                canDecrement:
                    settings.vocalBandGamma > kMinVocalBandGamma + 0.001,
                canIncrement:
                    settings.vocalBandGamma < kMaxVocalBandGamma - 0.001,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(controller.stepVocalBandGamma(-1)),
                onIncrement: () => unawaited(controller.stepVocalBandGamma(1)),
                onReset: () {
                  unawaited(
                    controller.setVocalBandGamma(kDefaultVocalBandGamma),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Default Vocal Cut Guide Level
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Default Vocal Cut Guide Level',
                subtitle: 'Initial lead-vocal level when enabling Vocal Cut',
                valueText: formatVocalVolume(settings.defaultVocalCutVolume),
                highlighted: settings.defaultVocalCutVolume > 0.005,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Guide',
                valueText: formatVocalVolume(settings.defaultVocalCutVolume),
                decrementLabel: '-10%',
                incrementLabel: '+10%',
                isModified: settings.defaultVocalCutVolume > 0.005,
                canDecrement: settings.defaultVocalCutVolume >
                    kMinDefaultVocalCutVolume + 0.005,
                canIncrement: settings.defaultVocalCutVolume <
                    kMaxDefaultVocalCutVolume - 0.005,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(
                  controller.stepDefaultVocalCutVolume(-kVocalVolumeStep),
                ),
                onIncrement: () => unawaited(
                  controller.stepDefaultVocalCutVolume(kVocalVolumeStep),
                ),
                onReset: () {
                  unawaited(
                    controller.setDefaultVocalCutVolume(kDefaultVocalCutVolume),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Vocal Cut Bass Preservation
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Vocal Cut Bass Preservation',
                subtitle: 'Frequencies below this cutoff stay intact in mono/PA',
                valueText: formatBassKeepHz(settings.vocalBassKeepHz),
                highlighted:
                    settings.vocalBassKeepHz != kDefaultVocalBassKeepHz,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Bass',
                valueText: formatBassKeepHz(settings.vocalBassKeepHz),
                icon: Icons.speaker_outlined,
                isModified:
                    settings.vocalBassKeepHz != kDefaultVocalBassKeepHz,
                canDecrement: bassIdx > 0,
                canIncrement: bassIdx < kVocalBassKeepHzOptions.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(controller.stepVocalBassKeepHz(-1)),
                onIncrement: () => unawaited(controller.stepVocalBassKeepHz(1)),
                onReset: () {
                  unawaited(
                    controller.setVocalBassKeepHz(kDefaultVocalBassKeepHz),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Party Soundboard Volume
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Party Soundboard Volume',
                subtitle: 'Output level for applause, airhorn, cheer, and drumroll',
                valueText: formatSoundboardVolume(settings.soundboardVolume),
                highlighted: (settings.soundboardVolume - 1.0).abs() >= 0.005,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'SFX',
                valueText: formatSoundboardVolume(settings.soundboardVolume),
                icon: settings.soundboardVolume <= 0.005
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                isModified: (settings.soundboardVolume - 1.0).abs() >= 0.005,
                canDecrement: sfxIdx > 0,
                canIncrement: sfxIdx < kSoundboardVolumePresets.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepSoundboardVolume(-1)),
                onIncrement: () =>
                    unawaited(controller.stepSoundboardVolume(1)),
                onReset: () {
                  unawaited(controller.setSoundboardVolume(1.0));
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPlaybackPane(StageTheme theme, AppSettings settings) {
    final SettingsController controller = ref.read(appSettingsProvider.notifier);
    final int qualityIdx = kMaxVideoHeightOptions
        .indexOf(settings.maxVideoHeight)
        .clamp(0, kMaxVideoHeightOptions.length - 1);
    final int seekIdx = kSeekStepSecondsOptions
        .indexOf(settings.seekStepSeconds)
        .clamp(0, kSeekStepSecondsOptions.length - 1);
    final int outroCountdownIdx = kOutroCountdownSecondsOptions
        .indexOf(settings.outroCountdownSeconds)
        .clamp(0, kOutroCountdownSecondsOptions.length - 1);
    final bool outroOn = settings.smartOutroSkipEnabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Max Video Quality
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Max Video Quality',
                subtitle: 'Lower caps save bandwidth on slower Wi-Fi (max 1080p30)',
                valueText: '${settings.maxVideoHeight}p',
                highlighted: settings.maxVideoHeight != kMaxVideoHeight,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                focusNode: _paneFirstFocusNodes[SettingsCategory.playback],
                label: 'Cap',
                valueText: '${settings.maxVideoHeight}p',
                icon: Icons.high_quality_outlined,
                isModified: settings.maxVideoHeight != kMaxVideoHeight,
                canDecrement: qualityIdx > 0,
                canIncrement: qualityIdx < kMaxVideoHeightOptions.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () => unawaited(controller.stepMaxVideoHeight(-1)),
                onIncrement: () => unawaited(controller.stepMaxVideoHeight(1)),
                onReset: () {
                  unawaited(controller.setMaxVideoHeight(kMaxVideoHeight));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Video Aspect Mode
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Video Aspect Mode',
                subtitle: 'Fit keeps full frame; Fill zooms to fill widescreen TV',
                valueText: settings.videoResizeMode.label,
                highlighted: settings.videoResizeMode != VideoResizeMode.fit,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Aspect',
                valueText: settings.videoResizeMode.label,
                icon: Icons.aspect_ratio_rounded,
                isModified: settings.videoResizeMode != VideoResizeMode.fit,
                canDecrement: settings.videoResizeMode.index > 0,
                canIncrement: settings.videoResizeMode.index <
                    VideoResizeMode.values.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepVideoResizeMode(-1)),
                onIncrement: () => unawaited(controller.stepVideoResizeMode(1)),
                onReset: () {
                  unawaited(controller.setVideoResizeMode(VideoResizeMode.fit));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Seek Jump Interval
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Seek Jump Interval',
                subtitle: 'Step used by Left/Right, Rewind/FF, and HUD seek buttons',
                valueText: '${settings.seekStepSeconds}s',
                highlighted:
                    settings.seekStepSeconds != kDefaultSeekStepSeconds,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Jump',
                valueText: '${settings.seekStepSeconds}s',
                icon: Icons.fast_forward_rounded,
                isModified:
                    settings.seekStepSeconds != kDefaultSeekStepSeconds,
                canDecrement: seekIdx > 0,
                canIncrement: seekIdx < kSeekStepSecondsOptions.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepSeekStepSeconds(-1)),
                onIncrement: () => unawaited(controller.stepSeekStepSeconds(1)),
                onReset: () {
                  unawaited(
                    controller.setSeekStepSeconds(kDefaultSeekStepSeconds),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        _ToggleSettingCard(
          icon: Icons.swap_vert_rounded,
          title: 'Quick Key Step (D-Pad ▲/▼)',
          subtitle:
              'Step semitones directly when HUD is hidden during playback.',
          enabled: settings.quickKeyStepEnabled,
          onPressed: () async {
            await controller
                .setQuickKeyStepEnabled(!settings.quickKeyStepEnabled);
          },
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.mic_rounded,
          title: 'Default Karaoke Search Filter',
          subtitle:
              'Auto-append "karaoke" by default (OFF uses "official audio").',
          enabled: settings.defaultKaraokeSearch,
          onPressed: () async {
            await controller
                .setDefaultKaraokeSearch(!settings.defaultKaraokeSearch);
          },
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.skip_next_rounded,
          title: 'Smart Outro Auto-Skip',
          subtitle:
              'Start an UP NEXT countdown after sustained end silence.',
          enabled: settings.smartOutroSkipEnabled,
          onPressed: () async {
            await controller
                .setSmartOutroSkipEnabled(!settings.smartOutroSkipEnabled);
          },
        ),
        const SizedBox(height: 10),

        // Outro Countdown Duration
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Outro Countdown Duration',
                subtitle: outroOn
                    ? 'Seconds shown on the UP NEXT banner before advancing'
                    : 'Enable Smart Outro Auto-Skip above to adjust',
                valueText: '${settings.outroCountdownSeconds}s',
                highlighted: outroOn &&
                    settings.outroCountdownSeconds != kOutroCountdownSeconds,
                muted: !outroOn,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Banner',
                valueText: '${settings.outroCountdownSeconds}s',
                icon: Icons.hourglass_bottom_rounded,
                isModified: outroOn &&
                    settings.outroCountdownSeconds != kOutroCountdownSeconds,
                canDecrement: outroOn && outroCountdownIdx > 0,
                canIncrement: outroOn &&
                    outroCountdownIdx <
                        kOutroCountdownSecondsOptions.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepOutroCountdownSeconds(-1)),
                onIncrement: () =>
                    unawaited(controller.stepOutroCountdownSeconds(1)),
                onReset: () {
                  if (outroOn) {
                    unawaited(
                      controller
                          .setOutroCountdownSeconds(kOutroCountdownSeconds),
                    );
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Outro Silence Sensitivity
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Outro Silence Sensitivity',
                subtitle: outroOn
                    ? 'RMS loudness threshold and duration before triggering skip'
                    : 'Enable Smart Outro Auto-Skip above to adjust',
                valueText: settings.outroSilenceSensitivity.label,
                highlighted: outroOn &&
                    settings.outroSilenceSensitivity !=
                        OutroSilenceSensitivity.balanced,
                muted: !outroOn,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Silence',
                valueText: settings.outroSilenceSensitivity.label,
                icon: Icons.graphic_eq_outlined,
                isModified: outroOn &&
                    settings.outroSilenceSensitivity !=
                        OutroSilenceSensitivity.balanced,
                canDecrement: outroOn &&
                    settings.outroSilenceSensitivity.index > 0,
                canIncrement: outroOn &&
                    settings.outroSilenceSensitivity.index <
                        OutroSilenceSensitivity.values.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepOutroSilenceSensitivity(-1)),
                onIncrement: () =>
                    unawaited(controller.stepOutroSilenceSensitivity(1)),
                onReset: () {
                  if (outroOn) {
                    unawaited(
                      controller.setOutroSilenceSensitivity(
                        OutroSilenceSensitivity.balanced,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.download_for_offline_outlined,
          title: 'Preload Next Track',
          subtitle:
              'Resolve queue[0] at 80% progress for instant transitions.',
          enabled: settings.preloadNextTrackEnabled,
          onPressed: () async {
            await controller
                .setPreloadNextTrackEnabled(!settings.preloadNextTrackEnabled);
          },
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.person_search_outlined,
          title: 'Remember Per-Singer Key & Tempo',
          subtitle:
              'Auto-apply each singer\'s saved key, tempo, vocal cut, and lyrics.',
          enabled: settings.rememberSingerPrefs,
          onPressed: () async {
            await controller
                .setRememberSingerPrefs(!settings.rememberSingerPrefs);
          },
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.wb_sunny_outlined,
          title: 'Keep TV Screen Awake',
          subtitle: 'Prevent TV screensaver while StageCast is open.',
          enabled: settings.keepScreenAwake,
          onPressed: () async {
            await controller.setKeepScreenAwake(!settings.keepScreenAwake);
          },
        ),
      ],
    );
  }

  Widget _buildRemotePane(
    StageTheme theme,
    AppSettings settings,
    RemoteServerInfo serverInfo,
  ) {
    final SettingsController controller = ref.read(appSettingsProvider.notifier);
    final StageController stageController =
        ref.read(stageControllerProvider.notifier);
    final StageState stageState = ref.watch(stageControllerProvider);
    final int portIdx = kRemoteServerPortOptions
        .indexOf(settings.remoteServerPort)
        .clamp(0, kRemoteServerPortOptions.length - 1);
    final int maxQueueIdx = kMaxGuestQueueLengthOptions
        .indexOf(settings.maxGuestQueueLength)
        .clamp(0, kMaxGuestQueueLengthOptions.length - 1);
    final bool serverOn = settings.remoteServerEnabled;
    final String? serverUrl = serverInfo.url;
    final bool locked = stageState.hostLocked;
    final Color pinBadgeColor = locked
        ? theme.statusAmber
        : stageState.hasHostPin
            ? theme.statusGreen
            : theme.textMuted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _ToggleSettingCard(
          focusNode: _paneFirstFocusNodes[SettingsCategory.remote],
          icon: serverOn
              ? Icons.wifi_tethering_rounded
              : Icons.phonelink_off_rounded,
          title: 'Phone Remote Web Server',
          subtitle: serverOn
              ? 'Guests can scan the QR code to queue songs over Wi-Fi.'
              : 'Stopped for Solo TV mode. Saves port & background sockets.',
          enabled: serverOn,
          onPressed: () async {
            await controller.setRemoteServerEnabled(!serverOn);
          },
        ),
        const SizedBox(height: 12),

        // Live server status card
        _SettingCard(
          borderColor: serverOn && serverInfo.errorMessage != null
              ? theme.statusRed
              : serverOn && serverInfo.isRunning
                  ? theme.statusGreen
                  : theme.hudBorder,
          child: Row(
            children: <Widget>[
              Icon(
                !serverOn
                    ? Icons.power_settings_new_rounded
                    : serverInfo.errorMessage != null
                        ? Icons.error_outline_rounded
                        : serverInfo.isRunning
                            ? Icons.check_circle_outline_rounded
                            : Icons.wifi_find_rounded,
                color: !serverOn
                    ? theme.textMuted
                    : serverInfo.errorMessage != null
                        ? theme.statusRed
                        : serverInfo.isRunning
                            ? theme.statusGreen
                            : theme.focusAccent,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      !serverOn
                          ? 'Server stopped — Solo TV mode'
                          : serverInfo.errorMessage ??
                              (serverUrl != null
                                  ? 'Running at $serverUrl'
                                  : 'Server ready on port ${serverInfo.port} (no LAN IP)'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      !serverOn
                          ? 'Enable above whenever you want guests to connect.'
                          : '${serverInfo.connectedClients} phone${serverInfo.connectedClients == 1 ? '' : 's'} connected',
                      style: TextStyle(
                        color: theme.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              TvFocusButton(
                label: 'Refresh IP',
                icon: Icons.refresh_rounded,
                variant: TvButtonVariant.secondary,
                compact: true,
                onPressed: serverOn
                    ? () async {
                        await ref
                            .read(localRemoteServerProvider)
                            .refreshLanIp();
                      }
                    : null,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Server port stepper
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Server Port',
                subtitle: 'Change if another app on the TV box uses 8080',
                valueText: '${settings.remoteServerPort}',
                highlighted: settings.remoteServerPort != kRemoteServerPort,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Port',
                valueText: '${settings.remoteServerPort}',
                icon: Icons.lan_outlined,
                isModified: settings.remoteServerPort != kRemoteServerPort,
                canDecrement: portIdx > 0,
                canIncrement: portIdx < kRemoteServerPortOptions.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepRemoteServerPort(-1)),
                onIncrement: () =>
                    unawaited(controller.stepRemoteServerPort(1)),
                onReset: () {
                  unawaited(controller.setRemoteServerPort(kRemoteServerPort));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        _ToggleSettingCard(
          icon: Icons.qr_code_2_rounded,
          title: 'Corner QR Badge',
          subtitle: serverOn
              ? 'Show compact QR code in top-right during playback.'
              : 'Off while Phone Remote Web Server is disabled.',
          enabled: serverOn && settings.showCornerQrBadge,
          onPressed: serverOn
              ? () async {
                  await controller
                      .setShowCornerQrBadge(!settings.showCornerQrBadge);
                }
              : null,
        ),
        const SizedBox(height: 12),

        // Persisted Host PIN Lock card
        _SettingCard(
          borderColor: locked ? theme.statusAmber : theme.hudBorder,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                    color: pinBadgeColor,
                    size: 19,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Host PIN Lock',
                      style: TextStyle(
                        color: theme.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  _StatusBadge(
                    label: locked ? 'LOCKED (PIN)' : 'UNLOCKED',
                    color: pinBadgeColor,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Persisted across restarts. Locks guest Skip & Queue Delete.',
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
                  onPressed: () => _openPinDialog(HostPinEntryMode.unlock),
                )
              else if (!stageState.hasHostPin)
                TvFocusButton(
                  label: 'Set 4-Digit PIN & Lock',
                  icon: Icons.pin_outlined,
                  variant: TvButtonVariant.secondary,
                  compact: true,
                  expand: true,
                  onPressed: () => _openPinDialog(HostPinEntryMode.setAndLock),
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
                          stageController.lockHost();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    TvFocusButton(
                      label: 'Clear PIN',
                      variant: TvButtonVariant.subtle,
                      compact: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      onPressed: () {
                        stageController.clearHostPin();
                      },
                    ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        const _SectionLabel(label: 'GUEST PERMISSIONS'),
        const SizedBox(height: 8),
        _ToggleSettingCard(
          icon: Icons.play_circle_outline_rounded,
          title: 'Allow Guest Playback Controls',
          subtitle: serverOn
              ? 'Let phones Play/Pause, Restart, and Seek the current song.'
              : 'Off while Phone Remote Web Server is disabled.',
          enabled: serverOn && settings.allowGuestPlaybackControls,
          onPressed: serverOn
              ? () async {
                  await controller.setAllowGuestPlaybackControls(
                    !settings.allowGuestPlaybackControls,
                  );
                }
              : null,
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.swap_calls_rounded,
          title: 'Allow Guest Queue Reordering',
          subtitle: serverOn
              ? 'Let guests move songs up or down in Up Next.'
              : 'Off while Phone Remote Web Server is disabled.',
          enabled: serverOn && settings.allowGuestQueueReorder,
          onPressed: serverOn
              ? () async {
                  await controller.setAllowGuestQueueReorder(
                    !settings.allowGuestQueueReorder,
                  );
                }
              : null,
        ),
        const SizedBox(height: 10),
        _ToggleSettingCard(
          icon: Icons.celebration_outlined,
          title: 'Allow Guest Soundboard SFX',
          subtitle: serverOn
              ? 'Let phones trigger applause, airhorn, cheer, and drumroll.'
              : 'Off while Phone Remote Web Server is disabled.',
          enabled: serverOn && settings.allowGuestSfx,
          onPressed: serverOn
              ? () async {
                  await controller.setAllowGuestSfx(!settings.allowGuestSfx);
                }
              : null,
        ),
        const SizedBox(height: 10),

        // Max Guest Queue Length
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SettingHeader(
                title: 'Max Guest Queue Length',
                subtitle: 'Limit phone-queued songs to prevent runaway queues',
                valueText: formatMaxQueueLength(settings.maxGuestQueueLength),
                highlighted: settings.maxGuestQueueLength > 0,
              ),
              const SizedBox(height: 10),
              TvStepperPill(
                label: 'Limit',
                valueText: formatMaxQueueLength(settings.maxGuestQueueLength),
                icon: Icons.queue_music_rounded,
                isModified: settings.maxGuestQueueLength > 0,
                canDecrement: maxQueueIdx > 0,
                canIncrement:
                    maxQueueIdx < kMaxGuestQueueLengthOptions.length - 1,
                directHorizontalStep: true,
                expand: true,
                onDecrement: () =>
                    unawaited(controller.stepMaxGuestQueueLength(-1)),
                onIncrement: () =>
                    unawaited(controller.stepMaxGuestQueueLength(1)),
                onReset: () {
                  unawaited(controller.setMaxGuestQueueLength(0));
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDataPane(StageTheme theme, AppSettings settings) {
    final int queueLength = ref.watch(
      stageControllerProvider.select((StageState s) => s.queue.length),
    );
    final ({int singers, int songPrefs})? stats = _libraryStats;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _ActionSettingCard(
          focusNode: _paneFirstFocusNodes[SettingsCategory.data],
          icon: Icons.delete_sweep_outlined,
          title: 'Clear Up Next Queue',
          subtitle:
              '$queueLength queued song${queueLength == 1 ? '' : 's'} currently saved.',
          actionLabel: 'Clear',
          onPressed: queueLength > 0
              ? () async {
                  final bool ok = await _confirmAction(
                    title: 'Clear Up Next Queue?',
                    message:
                        'All queued songs will be removed. The currently playing track will continue.',
                    confirmLabel: 'Clear Queue',
                    destructive: true,
                  );
                  if (!ok || !mounted) return;
                  ref.read(stageControllerProvider.notifier).clearQueue();
                }
              : null,
        ),
        const SizedBox(height: 10),
        _ActionSettingCard(
          icon: Icons.cleaning_services_outlined,
          title: 'Clear Lyrics & Thumbnail Cache',
          subtitle: _cacheClearedNotice
              ? 'Lyrics, captions, and thumbnail caches cleared.'
              : 'Clears cached LRCLIB lyrics, caption misses, and thumbnails.',
          actionLabel: _cacheClearedNotice ? 'Cleared' : 'Clear',
          onPressed: () {
            ref.read(appSettingsProvider.notifier).clearCaches();
            _triggerCacheClearedFeedback();
          },
        ),
        const SizedBox(height: 10),
        _ActionSettingCard(
          icon: Icons.history_rounded,
          title: 'Clear Singer History & Key Memory',
          subtitle:
              'Removes saved singer profiles and per-song key/tempo recall.',
          actionLabel: 'Clear',
          onPressed: () async {
            final bool ok = await _confirmAction(
              title: 'Clear Singer History?',
              message:
                  'This deletes all saved singers and remembered key/tempo offsets from this TV.',
              confirmLabel: 'Clear History',
              destructive: true,
            );
            if (!ok || !mounted) return;
            await ref
                .read(stageControllerProvider.notifier)
                .clearSingerHistory();
            await _refreshLibraryStats();
          },
        ),
        const SizedBox(height: 10),
        _ActionSettingCard(
          icon: Icons.restart_alt_rounded,
          title: 'Reset All Settings to Defaults',
          subtitle:
              'Restores Midnight Lounge, 100% scale, remote ON (port 8080), and playback defaults.',
          actionLabel: 'Reset',
          destructive: true,
          onPressed: () async {
            final bool ok = await _confirmAction(
              title: 'Reset All Settings?',
              message:
                  'Theme, UI scale, lyrics, DSP, remote server, and playback preferences will revert to factory defaults.',
              confirmLabel: 'Reset',
              destructive: true,
            );
            if (!ok || !mounted) return;
            await ref.read(appSettingsProvider.notifier).resetToDefaults();
          },
        ),
        const SizedBox(height: 12),

        // About / hardware summary card
        _SettingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'ABOUT STAGECAST TV',
                style: TextStyle(
                  color: theme.focusAccent,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.85,
                ),
              ),
              const SizedBox(height: 8),
              const _InfoRow(label: 'Version', value: '1.0.0'),
              _InfoRow(
                label: 'Active Video Cap',
                value: '<= ${settings.maxVideoHeight}p @ ${kMaxVideoFps}fps',
              ),
              const _InfoRow(
                label: 'Image Cache Cap',
                value: '50 MB (80 items)',
              ),
              const _InfoRow(
                label: 'Video Surface',
                value: 'Native Media3 SurfaceView',
              ),
              _InfoRow(
                label: 'Animation Scales',
                value: TvMotionScope.of(context).formatSummary(),
              ),
              _InfoRow(
                label: 'Saved Singers',
                value: stats != null ? '${stats.singers}' : '--',
              ),
              _InfoRow(
                label: 'Saved Song Prefs',
                value: stats != null ? '${stats.songPrefs}' : '--',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Text(
      label,
      style: TextStyle(
        color: theme.textMuted,
        fontSize: 11,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.9,
      ),
    );
  }
}

class _SettingCard extends StatelessWidget {
  const _SettingCard({
    required this.child,
    this.borderColor,
  });

  final Widget child;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.stageBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: borderColor ?? theme.hudBorder,
          width: 1.2,
        ),
      ),
      child: child,
    );
  }
}

class _SettingHeader extends StatelessWidget {
  const _SettingHeader({
    required this.title,
    required this.subtitle,
    required this.valueText,
    required this.highlighted,
    this.muted = false,
  });

  final String title;
  final String subtitle;
  final String valueText;
  final bool highlighted;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: muted ? theme.textMuted : theme.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textMuted,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          valueText,
          style: TextStyle(
            color: muted
                ? theme.textMuted
                : highlighted
                    ? theme.focusAccent
                    : theme.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w800,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _ThemeSwatchCard extends StatelessWidget {
  const _ThemeSwatchCard({
    required this.themeId,
    required this.selected,
    required this.onPressed,
    this.focusNode,
  });

  final StageThemeId themeId;
  final bool selected;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return TvFocusCard(
      focusNode: focusNode,
      selected: selected,
      accentColor: selected ? themeId.swatchAccent : null,
      backgroundColor: theme.stageBackground,
      padding: const EdgeInsets.all(12),
      borderRadius: 13,
      onPressed: onPressed,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: 18,
            child: Row(
              children: <Widget>[
                _SwatchDot(
                  color: themeId.swatchBg,
                  border: theme.hudBorderStrong,
                ),
                const SizedBox(width: 5),
                _SwatchDot(color: themeId.swatchAccent),
                const SizedBox(width: 5),
                _SwatchDot(color: themeId.swatchSecondary),
                const Spacer(),
                if (selected)
                  Icon(
                    Icons.check_circle_rounded,
                    color: theme.focusAccent,
                    size: 18,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            themeId.label,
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
            themeId.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: theme.textMuted,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _SwatchDot extends StatelessWidget {
  const _SwatchDot({required this.color, this.border});

  final Color color;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: border != null ? Border.all(color: border!, width: 1.0) : null,
      ),
    );
  }
}

class _PresetDots extends StatelessWidget {
  const _PresetDots({
    required this.count,
    required this.activeIndex,
  });

  final int count;
  final int activeIndex;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Row(
      children: List<Widget>.generate(count, (int index) {
        final bool active = index == activeIndex;
        return Expanded(
          child: Container(
            height: active ? 9 : 6,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: active ? theme.focusAccent : theme.meterInactiveColor,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        );
      }),
    );
  }
}

class _ToggleSettingCard extends StatelessWidget {
  const _ToggleSettingCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onPressed,
    this.focusNode,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final bool isInteractive = onPressed != null;
    return TvFocusCard(
      focusNode: focusNode,
      selected: enabled,
      backgroundColor: theme.stageBackground,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      borderRadius: 13,
      onPressed: onPressed,
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: enabled ? theme.focusSurface : theme.stageSurfaceElevated,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              icon,
              color: enabled ? theme.focusAccent : theme.textMuted,
              size: 19,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isInteractive ? theme.textPrimary : theme.textMuted,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.textMuted,
                    fontSize: 11,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _StatusBadge(
            label: enabled ? 'ON' : 'OFF',
            color: enabled ? theme.focusAccent : theme.textMuted,
          ),
        ],
      ),
    );
  }
}

class _ActionSettingCard extends StatelessWidget {
  const _ActionSettingCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onPressed,
    this.destructive = false,
    this.focusNode,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback? onPressed;
  final bool destructive;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final bool enabled = onPressed != null;
    final Color accent = destructive ? theme.statusRed : theme.focusAccent;
    return TvFocusCard(
      focusNode: focusNode,
      backgroundColor: theme.stageBackground,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      borderRadius: 13,
      onPressed: onPressed,
      child: Row(
        children: <Widget>[
          Icon(
            icon,
            color: enabled ? accent : theme.textMuted,
            size: 21,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: enabled ? theme.textPrimary : theme.textMuted,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.textMuted,
                    fontSize: 11,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _StatusBadge(
            label: actionLabel,
            color: enabled ? accent : theme.hudBorderStrong,
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: theme.stageSurfaceElevated,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color, width: 1.1),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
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
                fontWeight: FontWeight.w700,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
