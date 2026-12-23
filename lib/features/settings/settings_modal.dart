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
import '../../server/local_remote_server.dart';
import '../queue/queue_controller.dart';
import 'app_settings.dart';
import 'settings_controller.dart';

enum SettingsCategory { appearance, remote, playback, data }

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
  ConsumerState<SettingsModal> createState() => _SettingsModalState();
}

class _SettingsModalState extends ConsumerState<SettingsModal> {
  late SettingsCategory _activeCategory;

  final FocusNode _closeFocusNode = FocusNode(debugLabel: 'SettingsCloseBtn');
  final FocusNode _rightPaneFirstFocusNode =
      FocusNode(debugLabel: 'SettingsRightFirst');
  final Map<SettingsCategory, FocusNode> _categoryFocusNodes =
      <SettingsCategory, FocusNode>{
    SettingsCategory.appearance:
        FocusNode(debugLabel: 'SettingsCatAppearance'),
    SettingsCategory.remote: FocusNode(debugLabel: 'SettingsCatRemote'),
    SettingsCategory.playback: FocusNode(debugLabel: 'SettingsCatPlayback'),
    SettingsCategory.data: FocusNode(debugLabel: 'SettingsCatData'),
  };

  @override
  void initState() {
    super.initState();
    _activeCategory = widget.initialCategory;
  }

  @override
  void dispose() {
    _closeFocusNode.dispose();
    _rightPaneFirstFocusNode.dispose();
    for (final FocusNode node in _categoryFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _selectCategory(SettingsCategory category, {bool requestFocus = false}) {
    if (_activeCategory != category) {
      setState(() => _activeCategory = category);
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
        final bool compactViewport = MediaQuery.sizeOf(dialogContext).height < 460;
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
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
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
                            skipTraversal: true,
                            canRequestFocus: false,
                            onKeyEvent: (FocusNode node, KeyEvent event) {
                              if (event is! KeyDownEvent &&
                                  event is! KeyRepeatEvent) {
                                return KeyEventResult.ignored;
                              }
                              if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowLeft) {
                                final bool moved = FocusManager
                                        .instance.primaryFocus
                                        ?.focusInDirection(
                                          TraversalDirection.left,
                                        ) ??
                                    false;
                                if (!moved) {
                                  _focusNodeIfAttached(
                                    _categoryFocusNodes[_activeCategory],
                                  );
                                }
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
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
                                  SettingsCategory.remote =>
                                    _buildRemotePane(
                                      theme,
                                      settings,
                                      serverInfo,
                                    ),
                                  SettingsCategory.playback =>
                                    _buildPlaybackPane(theme, settings),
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
                      actionLabel: 'Pane / Adjust',
                    ),
                    TvKeycapItem(
                      keyLabel: 'OK',
                      actionLabel: 'Select / Reset',
                    ),
                    TvKeycapItem(keyLabel: 'BACK', actionLabel: 'Close'),
                  ],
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

  Widget _buildCategoryRail(StageTheme theme) {
    const List<(SettingsCategory, String, IconData)> categories =
        <(SettingsCategory, String, IconData)>[
      (SettingsCategory.appearance, 'Appearance', Icons.palette_outlined),
      (SettingsCategory.remote, 'Phone Remote', Icons.qr_code_2_rounded),
      (SettingsCategory.playback, 'Playback', Icons.tune_rounded),
      (SettingsCategory.data, 'Data & About', Icons.storage_rounded),
    ];

    final bool compactViewport = MediaQuery.sizeOf(context).height < 460;
    final Widget railColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < categories.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 8),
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
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 11,
            ),
            onFocusChange: (bool focused) {
              if (focused && _activeCategory != categories[i].$1) {
                setState(() => _activeCategory = categories[i].$1);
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
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _focusNodeIfAttached(_rightPaneFirstFocusNode);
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
        child: compactViewport
            ? SingleChildScrollView(child: railColumn)
            : railColumn,
      ),
    );
  }

  Widget _buildAppearancePane(StageTheme theme, AppSettings settings) {
    final SettingsController controller = ref.read(appSettingsProvider.notifier);
    final int uiScaleIdx = kUiScalePresets
        .indexOf(settings.uiScale)
        .clamp(0, kUiScalePresets.length - 1);
    final int lyricsScaleIdx = kLyricsScalePresets
        .indexOf(settings.lyricsTextScale)
        .clamp(0, kLyricsScalePresets.length - 1);
    final int autoHideIdx = kHudAutoHideOptions
        .indexOf(settings.hudAutoHideSeconds)
        .clamp(0, kHudAutoHideOptions.length - 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionLabel(label: 'THEME'),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: _ThemeSwatchCard(
                themeId: StageThemeId.midnightLounge,
                selected: settings.themeId == StageThemeId.midnightLounge,
                focusNode: _rightPaneFirstFocusNode,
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
                  color: theme.lyricsOverlayBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.hudBorder, width: 1.0),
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
        const SizedBox(height: 12),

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
      ],
    );
  }

  Widget _buildRemotePane(
    StageTheme theme,
    AppSettings settings,
    RemoteServerInfo serverInfo,
  ) {
    final SettingsController controller = ref.read(appSettingsProvider.notifier);
    final int portIdx = kRemoteServerPortOptions
        .indexOf(settings.remoteServerPort)
        .clamp(0, kRemoteServerPortOptions.length - 1);
    final bool serverOn = settings.remoteServerEnabled;
    final String? serverUrl = serverInfo.url;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _ToggleSettingCard(
          focusNode: _rightPaneFirstFocusNode,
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
      ],
    );
  }

  Widget _buildPlaybackPane(StageTheme theme, AppSettings settings) {
    final SettingsController controller = ref.read(appSettingsProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _ToggleSettingCard(
          focusNode: _rightPaneFirstFocusNode,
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
              'Start a 5s UP NEXT countdown after sustained end silence.',
          enabled: settings.smartOutroSkipEnabled,
          onPressed: () async {
            await controller
                .setSmartOutroSkipEnabled(!settings.smartOutroSkipEnabled);
          },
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
                onDecrement: () =>
                    unawaited(controller.stepVocalBandGamma(-1)),
                onIncrement: () =>
                    unawaited(controller.stepVocalBandGamma(1)),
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

  Widget _buildDataPane(StageTheme theme, AppSettings settings) {
    final int queueLength = ref.watch(
      stageControllerProvider.select((StageState s) => s.queue.length),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _ActionSettingCard(
          focusNode: _rightPaneFirstFocusNode,
          icon: Icons.delete_sweep_outlined,
          title: 'Clear Up Next Queue',
          subtitle: '$queueLength queued song${queueLength == 1 ? '' : 's'} currently saved.',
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
                  'Theme, UI scale, remote server, and playback preferences will revert to factory defaults.',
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
              _InfoRow(label: 'Version', value: '1.0.0'),
              _InfoRow(
                label: 'Video Cap',
                value: '<= ${kMaxVideoHeight}p @ ${kMaxVideoFps}fps',
              ),
              const _InfoRow(label: 'Image Cache Cap', value: '50 MB (80 items)'),
              const _InfoRow(
                label: 'Video Surface',
                value: 'Native Media3 SurfaceView',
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
  });

  final String title;
  final String subtitle;
  final String valueText;
  final bool highlighted;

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
                  color: theme.textPrimary,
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
            color: highlighted ? theme.focusAccent : theme.textPrimary,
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
          Row(
            children: <Widget>[
              _SwatchDot(color: themeId.swatchBg, border: theme.hudBorderStrong),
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
              color: enabled
                  ? theme.focusSurface
                  : theme.stageSurfaceElevated,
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
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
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
