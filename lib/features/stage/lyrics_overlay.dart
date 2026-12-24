import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_motion.dart';
import '../../core/tv_ui_scale_box.dart';
import '../../data/lyrics/lrclib_client.dart';
import '../../player/karaoke_player_controller.dart';
import '../settings/app_settings.dart';

/// Bottom-third `#B3000000` synced karaoke lyrics bar shown when Lyrics Display
/// is enabled (independent of Vocal Cut). Uses cached `TextPainter`s + hardware
/// scissor `canvas.clipRect` inside a `RepaintBoundary` — zero blur, `Opacity`,
/// or `ShaderMask` `saveLayer` overhead for Mali-G31 performance.
class LyricsOverlay extends StatefulWidget {
  const LyricsOverlay({
    super.key,
    required this.lyrics,
    required this.isLoading,
    required this.positionMs,
    required this.isPlaying,
    required this.tempo,
    required this.hudVisible,
    this.playbackListenable,
    this.avSyncOffsetMs = 0,
    this.lyricsTimingOffsetMs = 0,
    this.backgroundColor,
    this.showCountdownDots = true,
    this.textScale = 1.0,
    this.highlightMode = LyricsHighlightMode.sweep,
    this.docked = false,
    this.uiScale = 1.0,
    this.hudDockHeight = defaultHudDockHeight,
    this.hudGap = defaultHudGap,
  });

  static const double defaultHudDockHeight = 152.0;
  static const double defaultHudGap = 12.0;

  final SyncedLyrics? lyrics;
  final bool isLoading;
  final int positionMs;
  final bool isPlaying;
  final double tempo;
  final bool hudVisible;

  /// Optional live player listenable so high-frequency position ticks update
  /// lyrics directly without rebuilding parent screens.
  final ValueListenable<KaraokePlaybackState>? playbackListenable;
  final int avSyncOffsetMs;
  final int lyricsTimingOffsetMs;
  final Color? backgroundColor;
  final bool showCountdownDots;
  final double textScale;
  final LyricsHighlightMode highlightMode;
  final bool docked;
  final double uiScale;
  final double hudDockHeight;
  final double hudGap;

  @override
  State<LyricsOverlay> createState() => _LyricsOverlayState();
}

class _LyricsOverlayState extends State<LyricsOverlay> {
  static const int _kMaxJitterSnapMs = 60;
  static const int _kCountdownWindowMs = 3000;

  final Stopwatch _clock = Stopwatch();
  final ValueNotifier<int> _positionNotifier = ValueNotifier<int>(0);
  final _KaraokeSweepLayoutCache _sweepLayoutCache = _KaraokeSweepLayoutCache();
  Timer? _syncTimer;

  int _basePositionMs = 0;
  int _lastReportedPositionMs = 0;
  int _lastActiveLineIndex = -2;
  int _lastCountdownDots = -1;
  int _lastActiveWordIndex = -2;

  SyncedLyrics? _cachedWordsLyrics;
  int _cachedWordsLineIndex = -2;
  List<LyricWord> _cachedWords = const <LyricWord>[];
  String _cachedDisplayText = '';

  String? _cachedProbeText;
  TextStyle? _cachedProbeStyle;
  TextDirection? _cachedProbeDirection;
  TextScaler? _cachedProbeScaler;
  double _cachedSingleLineWidth = 0.0;

  int get _currentReportedPositionMs =>
      widget.playbackListenable?.value.positionMs ?? widget.positionMs;

  @override
  void initState() {
    super.initState();
    widget.playbackListenable?.addListener(_onPlaybackListenableChanged);
    _lastReportedPositionMs = _currentReportedPositionMs;
    _syncAnchorFromReported(_lastReportedPositionMs, forceSnap: true);
    _captureDiscreteState(_effectivePositionMs(_positionNotifier.value));
    _updateTimer();
  }

  @override
  void didUpdateWidget(covariant LyricsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playbackListenable != widget.playbackListenable) {
      oldWidget.playbackListenable?.removeListener(_onPlaybackListenableChanged);
      widget.playbackListenable?.addListener(_onPlaybackListenableChanged);
    }

    if (oldWidget.lyrics != widget.lyrics) {
      _cachedWordsLyrics = null;
      _cachedWordsLineIndex = -2;
      _cachedWords = const <LyricWord>[];
      _cachedDisplayText = '';
    }

    final bool structuralChange = oldWidget.isPlaying != widget.isPlaying ||
        oldWidget.tempo != widget.tempo ||
        oldWidget.lyrics != widget.lyrics ||
        oldWidget.avSyncOffsetMs != widget.avSyncOffsetMs ||
        oldWidget.lyricsTimingOffsetMs != widget.lyricsTimingOffsetMs ||
        oldWidget.showCountdownDots != widget.showCountdownDots ||
        oldWidget.highlightMode != widget.highlightMode ||
        oldWidget.playbackListenable != widget.playbackListenable;

    final int reportedMs = _currentReportedPositionMs;
    if (structuralChange || reportedMs != _lastReportedPositionMs) {
      _lastReportedPositionMs = reportedMs;
      _syncAnchorFromReported(reportedMs, forceSnap: structuralChange);
      _captureDiscreteState(_effectivePositionMs(_positionNotifier.value));
      _updateTimer();
    }
  }

  void _onPlaybackListenableChanged() {
    if (!mounted) return;
    final int reportedMs = _currentReportedPositionMs;
    if (reportedMs == _lastReportedPositionMs) return;
    _lastReportedPositionMs = reportedMs;

    final int prevLineIdx = _lastActiveLineIndex;
    final int prevCountdownDots = _lastCountdownDots;
    final int prevWordIdx = _lastActiveWordIndex;

    _syncAnchorFromReported(reportedMs, forceSnap: false);
    _captureDiscreteState(_effectivePositionMs(_positionNotifier.value));

    if (_lastActiveLineIndex != prevLineIdx ||
        _lastCountdownDots != prevCountdownDots ||
        _lastActiveWordIndex != prevWordIdx) {
      setState(() {});
    }
  }

  ({List<LyricWord> words, String displayText}) _resolvedWordsAndText(
    SyncedLyrics lyrics,
    int activeIndex,
    LyricLine activeLine,
  ) {
    if (identical(_cachedWordsLyrics, lyrics) &&
        _cachedWordsLineIndex == activeIndex) {
      return (words: _cachedWords, displayText: _cachedDisplayText);
    }
    final List<LyricWord> words = lyrics.resolvedWordsForLine(activeIndex);
    final String joinedWords = words.map((LyricWord w) => w.text).join();
    final String displayText =
        joinedWords.trim().isNotEmpty ? joinedWords : activeLine.text;
    _cachedWordsLyrics = lyrics;
    _cachedWordsLineIndex = activeIndex;
    _cachedWords = words;
    _cachedDisplayText = displayText;
    return (words: words, displayText: displayText);
  }

  int _effectivePositionMs(int rawPositionMs) {
    final int shifted =
        rawPositionMs - widget.avSyncOffsetMs + widget.lyricsTimingOffsetMs;
    return shifted < 0 ? 0 : shifted;
  }

  void _syncAnchorFromReported(int rawReportedMs, {required bool forceSnap}) {
    final int reportedMs = rawReportedMs < 0 ? 0 : rawReportedMs;
    final int interpolatedMs = widget.isPlaying
        ? _basePositionMs + (_clock.elapsedMilliseconds * widget.tempo).round()
        : _positionNotifier.value;

    final int driftMs = (interpolatedMs - reportedMs).abs();
    if (forceSnap || !widget.isPlaying || driftMs > _kMaxJitterSnapMs) {
      _basePositionMs = reportedMs;
      _clock
        ..reset()
        ..stop();
      if (widget.isPlaying && widget.lyrics != null) {
        _clock.start();
      }
      _positionNotifier.value = reportedMs;
      return;
    }

    // Soft drift correction: avoid stepping backward on small EventChannel jitter.
    final int smoothedMs =
        reportedMs >= interpolatedMs ? reportedMs : interpolatedMs;
    _basePositionMs = smoothedMs;
    _clock
      ..reset()
      ..start();
    _positionNotifier.value = smoothedMs;
  }

  void _captureDiscreteState(int effectiveMs) {
    final SyncedLyrics? lyrics = widget.lyrics;
    if (lyrics == null || lyrics.lines.isEmpty) {
      _lastActiveLineIndex = -2;
      _lastCountdownDots = 0;
      _lastActiveWordIndex = -2;
      return;
    }
    final int activeIdx = lyrics.activeIndexAt(effectiveMs);
    final LyricLine? activeLine =
        (activeIdx >= 0 && lyrics.lines[activeIdx].text.trim().isNotEmpty)
            ? lyrics.lines[activeIdx]
            : null;
    _lastActiveLineIndex = activeLine == null ? -1 : activeIdx;
    _lastCountdownDots = _computeCountdownDots(lyrics, activeLine, effectiveMs);

    if (activeLine != null &&
        widget.highlightMode == LyricsHighlightMode.word) {
      final ({List<LyricWord> words, String displayText}) cached =
          _resolvedWordsAndText(lyrics, activeIdx, activeLine);
      _lastActiveWordIndex = _wordProgressIndex(cached.words, effectiveMs);
    } else {
      _lastActiveWordIndex = -2;
    }
  }

  static int _computeCountdownDots(
    SyncedLyrics lyrics,
    LyricLine? activeLine,
    int effectiveMs,
  ) {
    if (activeLine != null) return 0;
    final LyricLine? nextLine = lyrics.nextLyricLineAt(effectiveMs);
    if (nextLine == null) return 0;
    final int msUntilNext = nextLine.timestampMs - effectiveMs;
    if (msUntilNext <= 0 || msUntilNext > _kCountdownWindowMs) return 0;
    return ((msUntilNext - 1) ~/ 1000) + 1;
  }

  /// Returns the index of the last word started at or before [effectiveMs],
  /// or `-1` before the first word starts.
  static int _wordProgressIndex(List<LyricWord> words, int effectiveMs) {
    if (words.isEmpty) return -1;
    int result = -1;
    for (int i = 0; i < words.length; i++) {
      if (words[i].startMs <= effectiveMs) {
        result = i;
      } else {
        break;
      }
    }
    return result;
  }

  void _updateTimer() {
    final bool shouldTick = widget.isPlaying && widget.lyrics != null;
    if (shouldTick && _syncTimer == null) {
      if (!_clock.isRunning) {
        _clock.start();
      }
      _syncTimer = Timer.periodic(kLyricsSweepTickInterval, (_) {
        if (!mounted) return;
        final SyncedLyrics? lyrics = widget.lyrics;
        if (lyrics == null || !widget.isPlaying) return;

        final int nextMs =
            _basePositionMs + (_clock.elapsedMilliseconds * widget.tempo).round();
        if (nextMs != _positionNotifier.value) {
          _positionNotifier.value = nextMs;
        }

        final int effectiveMs = _effectivePositionMs(nextMs);
        final int activeIdx = lyrics.activeIndexAt(effectiveMs);
        final LyricLine? activeLine =
            (activeIdx >= 0 && lyrics.lines[activeIdx].text.trim().isNotEmpty)
                ? lyrics.lines[activeIdx]
                : null;
        final int normalizedLineIdx = activeLine == null ? -1 : activeIdx;
        final int countdownDots =
            _computeCountdownDots(lyrics, activeLine, effectiveMs);
        final int activeWordIdx = (activeLine != null &&
                widget.highlightMode == LyricsHighlightMode.word)
            ? _wordProgressIndex(
                _resolvedWordsAndText(lyrics, activeIdx, activeLine).words,
                effectiveMs,
              )
            : -2;

        if (normalizedLineIdx != _lastActiveLineIndex ||
            countdownDots != _lastCountdownDots ||
            activeWordIdx != _lastActiveWordIndex) {
          setState(() {
            _lastActiveLineIndex = normalizedLineIdx;
            _lastCountdownDots = countdownDots;
            _lastActiveWordIndex = activeWordIdx;
          });
        }
      });
    } else if (!shouldTick && _syncTimer != null) {
      _syncTimer?.cancel();
      _syncTimer = null;
      _clock.stop();
    }
  }

  @override
  void dispose() {
    widget.playbackListenable?.removeListener(_onPlaybackListenableChanged);
    _syncTimer?.cancel();
    _syncTimer = null;
    _clock.stop();
    _cachedProbeText = null;
    _cachedProbeStyle = null;
    _cachedProbeDirection = null;
    _cachedProbeScaler = null;
    _sweepLayoutCache.dispose();
    _positionNotifier.dispose();
    super.dispose();
  }

  double _measureSingleLineWidth({
    required String text,
    required TextStyle baseStyle,
    required TextDirection textDirection,
    required TextScaler textScaler,
  }) {
    if (_cachedProbeText == text &&
        _cachedProbeStyle == baseStyle &&
        _cachedProbeDirection == textDirection &&
        _cachedProbeScaler == textScaler) {
      return _cachedSingleLineWidth;
    }

    final TextPainter probe = TextPainter(
      text: TextSpan(text: text, style: baseStyle),
      textAlign: TextAlign.center,
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout(minWidth: 0, maxWidth: double.infinity);

    final double width = probe.width;
    probe.dispose();

    _cachedProbeText = text;
    _cachedProbeStyle = baseStyle;
    _cachedProbeDirection = textDirection;
    _cachedProbeScaler = textScaler;
    _cachedSingleLineWidth = width;
    return width;
  }

  _DockedLyricFit _resolveDockedFit({
    required double availableWidth,
    required String displayText,
    required TextStyle baseActiveStyle,
    required double activeFontSize,
    required double nextFontSize,
    required bool hasNextLine,
    required TextDirection textDirection,
    required TextScaler textScaler,
  }) {
    const double defaultActiveLineHeight = 1.15;
    const double defaultNextLineHeight = 1.2;
    const double defaultLineGap = 8.0;

    if (availableWidth <= 0 || displayText.isEmpty) {
      return _DockedLyricFit(
        activeFontSize: activeFontSize,
        activeLineHeight: defaultActiveLineHeight,
        activeMaxLines: 1,
        nextFontSize: nextFontSize,
        nextLineHeight: defaultNextLineHeight,
        lineGap: defaultLineGap,
      );
    }

    final double naturalWidth = _measureSingleLineWidth(
      text: displayText,
      baseStyle: baseActiveStyle,
      textDirection: textDirection,
      textScaler: textScaler,
    );

    // Tier 1: fits on a single line at full size.
    if (naturalWidth <= availableWidth - 1.0) {
      return _DockedLyricFit(
        activeFontSize: activeFontSize,
        activeLineHeight: defaultActiveLineHeight,
        activeMaxLines: 1,
        nextFontSize: nextFontSize,
        nextLineHeight: defaultNextLineHeight,
        lineGap: defaultLineGap,
      );
    }

    // Tier 2: moderately wide — scale down proportionally on a single line.
    final double safeRatio = ((availableWidth - 2.0) / naturalWidth) * 0.985;
    if (safeRatio >= 0.72) {
      return _DockedLyricFit(
        activeFontSize: activeFontSize * safeRatio,
        activeLineHeight: defaultActiveLineHeight,
        activeMaxLines: 1,
        nextFontSize: nextFontSize,
        nextLineHeight: defaultNextLineHeight,
        lineGap: defaultLineGap,
      );
    }

    // Tier 3: very long — compact 2-line fallback inside the fixed docked box.
    if (hasNextLine) {
      return _DockedLyricFit(
        activeFontSize: activeFontSize * 0.66,
        activeLineHeight: 1.06,
        activeMaxLines: 2,
        nextFontSize: nextFontSize * 0.82,
        nextLineHeight: 1.12,
        lineGap: 4.0,
      );
    }

    return _DockedLyricFit(
      activeFontSize: activeFontSize * 0.76,
      activeLineHeight: 1.10,
      activeMaxLines: 2,
      nextFontSize: nextFontSize,
      nextLineHeight: defaultNextLineHeight,
      lineGap: defaultLineGap,
    );
  }

  Widget _buildActiveLineWidget({
    required BuildContext context,
    required StageTheme theme,
    required SyncedLyrics lyrics,
    required int activeIndex,
    required LyricLine activeLine,
    required int effectiveMs,
    required double fontSize,
    int maxLines = 2,
    double lineHeight = 1.15,
  }) {
    final TextStyle activeStyle = DefaultTextStyle.of(context).style.merge(
          TextStyle(
            color: theme.lyricsActiveColor,
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            height: lineHeight,
            letterSpacing: 0.2,
          ),
        );

    final ({List<LyricWord> words, String displayText}) cached =
        _resolvedWordsAndText(lyrics, activeIndex, activeLine);
    final List<LyricWord> words = cached.words;
    if (widget.highlightMode == LyricsHighlightMode.line || words.isEmpty) {
      return Text(
        activeLine.text,
        textAlign: TextAlign.center,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: activeStyle,
      );
    }

    if (widget.highlightMode == LyricsHighlightMode.word) {
      return Text.rich(
        TextSpan(
          children: <InlineSpan>[
            for (final LyricWord word in words)
              TextSpan(
                text: word.text,
                style: TextStyle(
                  color: effectiveMs >= word.startMs
                      ? theme.lyricsActiveColor
                      : theme.lyricsUnsungColor,
                ),
              ),
          ],
        ),
        textAlign: TextAlign.center,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: activeStyle,
      );
    }

    // Smooth left-to-right karaoke sweep using cached TextPainters + clipRect.
    final String displayText = cached.displayText;

    return SizedBox(
      width: double.infinity,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          SizedBox(
            width: double.infinity,
            child: Text(
              displayText,
              textAlign: TextAlign.center,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: activeStyle.copyWith(color: const Color(0x00000000)),
            ),
          ),
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _KaraokeSweepPainter(
                  layoutCache: _sweepLayoutCache,
                  text: displayText,
                  words: words,
                  baseStyle: activeStyle,
                  activeColor: theme.lyricsActiveColor,
                  unsungColor: theme.lyricsUnsungColor,
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: maxLines,
                  avSyncOffsetMs: widget.avSyncOffsetMs,
                  lyricsTimingOffsetMs: widget.lyricsTimingOffsetMs,
                  positionNotifier: _positionNotifier,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCountdownDots(
    StageTheme theme,
    int litDots,
    double scale,
  ) {
    final double dotSize = 14 * scale;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 12 * scale),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          for (int i = 0; i < 3; i++)
            Container(
              width: dotSize,
              height: dotSize,
              margin: EdgeInsets.symmetric(horizontal: 6 * scale),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < litDots
                    ? theme.lyricsActiveColor
                    : theme.meterInactiveColor,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final SyncedLyrics? lyrics = widget.lyrics;
    final bool docked = widget.docked;
    final double scale = widget.textScale.clamp(0.75, 1.5);
    final double activeFontSize = 36 * scale;
    final double nextFontSize = 24 * scale;
    final double statusFontSize = 22 * scale;
    final double unavailableFontSize = 21 * scale;
    const double lineGap = 8.0;
    final EdgeInsets overscan = tvOverscanPadding(widget.uiScale);
    final double bottomOffset = widget.hudVisible
        ? overscan.bottom + widget.hudDockHeight + widget.hudGap
        : overscan.bottom;

    final Widget content;
    if (widget.isLoading) {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(
            Icons.music_note_rounded,
            color: theme.lyricsActiveColor,
            size: 24,
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              'Loading synced lyrics...',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.lyricsNextColor,
                fontSize: statusFontSize,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      );
    } else if (lyrics == null || lyrics.lines.isEmpty) {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(
            Icons.subtitles_off_rounded,
            color: theme.focusAccent,
            size: 22,
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              'Lyrics ON  •  Synced lyrics unavailable',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.lyricsNextColor,
                fontSize: unavailableFontSize,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      );
    } else {
      final int effectivePositionMs =
          _effectivePositionMs(_positionNotifier.value);
      final int activeIdx = lyrics.activeIndexAt(effectivePositionMs);
      final LyricLine? activeLine =
          (activeIdx >= 0 && lyrics.lines[activeIdx].text.trim().isNotEmpty)
              ? lyrics.lines[activeIdx]
              : null;
      final LyricLine? nextLine = lyrics.nextLyricLineAt(effectivePositionMs);
      final int countdownDots = widget.showCountdownDots
          ? _computeCountdownDots(lyrics, activeLine, effectivePositionMs)
          : 0;

      final String? nextLineText =
          (nextLine != null && nextLine.text.trim().isNotEmpty)
              ? nextLine.text.trim()
              : null;

      if (docked && activeLine != null) {
        final TextDirection textDirection = Directionality.of(context);
        final TextScaler textScaler = MediaQuery.textScalerOf(context);
        final TextStyle baseActiveStyle =
            DefaultTextStyle.of(context).style.merge(
                  TextStyle(
                    color: theme.lyricsActiveColor,
                    fontSize: activeFontSize,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                    letterSpacing: 0.2,
                  ),
                );
        final ({List<LyricWord> words, String displayText}) cached =
            _resolvedWordsAndText(lyrics, activeIdx, activeLine);
        final String measureText =
            (widget.highlightMode == LyricsHighlightMode.line ||
                    cached.words.isEmpty)
                ? activeLine.text
                : cached.displayText;

        content = LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final _DockedLyricFit fit = _resolveDockedFit(
              availableWidth: constraints.maxWidth,
              displayText: measureText,
              baseActiveStyle: baseActiveStyle,
              activeFontSize: activeFontSize,
              nextFontSize: nextFontSize,
              hasNextLine: nextLineText != null,
              textDirection: textDirection,
              textScaler: textScaler,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                _buildActiveLineWidget(
                  context: context,
                  theme: theme,
                  lyrics: lyrics,
                  activeIndex: activeIdx,
                  activeLine: activeLine,
                  effectiveMs: effectivePositionMs,
                  fontSize: fit.activeFontSize,
                  maxLines: fit.activeMaxLines,
                  lineHeight: fit.activeLineHeight,
                ),
                if (nextLineText != null) ...<Widget>[
                  SizedBox(height: fit.lineGap),
                  Text(
                    nextLineText,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.lyricsNextColor,
                      fontSize: fit.nextFontSize,
                      fontWeight: FontWeight.w600,
                      height: fit.nextLineHeight,
                    ),
                  ),
                ],
              ],
            );
          },
        );
      } else {
        final Widget primaryWidget;
        if (activeLine != null) {
          primaryWidget = _buildActiveLineWidget(
            context: context,
            theme: theme,
            lyrics: lyrics,
            activeIndex: activeIdx,
            activeLine: activeLine,
            effectiveMs: effectivePositionMs,
            fontSize: activeFontSize,
          );
        } else if (countdownDots > 0) {
          primaryWidget = _buildCountdownDots(
            theme,
            countdownDots,
            scale,
          );
        } else {
          primaryWidget = Text(
            '♪  ♪  ♪',
            textAlign: TextAlign.center,
            maxLines: 1,
            style: TextStyle(
              color: theme.lyricsActiveColor,
              fontSize: activeFontSize,
              fontWeight: FontWeight.w800,
              height: 1.15,
              letterSpacing: 0.2,
            ),
          );
        }

        content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            primaryWidget,
            if (nextLineText != null) ...<Widget>[
              const SizedBox(height: lineGap),
              Text(
                nextLineText,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.lyricsNextColor,
                  fontSize: nextFontSize,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
            ],
          ],
        );
      }
    }

    final Color resolvedBgColor = widget.backgroundColor ?? theme.lyricsOverlayBg;

    if (docked) {
      const double dockedVerticalPadding = 14.0;
      final TextScaler textScaler = MediaQuery.textScalerOf(context);
      final double scaledActiveFont = textScaler.scale(activeFontSize);
      final double scaledNextFont = textScaler.scale(nextFontSize);
      final double normalInnerHeight =
          (scaledActiveFont * 1.15) + lineGap + (scaledNextFont * 1.2);
      final double compactInnerHeight =
          (textScaler.scale(activeFontSize * 0.66) * 1.06 * 2) +
              4.0 +
              (textScaler.scale(nextFontSize * 0.82) * 1.12);
      final double dockedHeight =
          (math.max(normalInnerHeight, compactInnerHeight) +
                  dockedVerticalPadding * 2 +
                  4.0)
              .ceilToDouble();

      return IgnorePointer(
        child: ExcludeFocus(
          child: ColoredBox(
            color: theme.stageBackground,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                overscan.left,
                8,
                overscan.right,
                overscan.bottom,
              ),
              child: Container(
                height: dockedHeight,
                clipBehavior: Clip.hardEdge,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: dockedVerticalPadding,
                ),
                decoration: BoxDecoration(
                  color: resolvedBgColor,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: content,
              ),
            ),
          ),
        ),
      );
    }

    return AnimatedPositioned(
      duration: tvMotionDuration(
        context,
        kTvMotionStandard,
        type: TvMotionScaleType.transition,
      ),
      curve: kTvCurveEnter,
      left: overscan.left,
      right: overscan.right,
      bottom: bottomOffset,
      child: IgnorePointer(
        child: ExcludeFocus(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            decoration: BoxDecoration(
              color: resolvedBgColor,
              borderRadius: BorderRadius.circular(16),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

@immutable
class _DockedLyricFit {
  const _DockedLyricFit({
    required this.activeFontSize,
    required this.activeLineHeight,
    required this.activeMaxLines,
    required this.nextFontSize,
    required this.nextLineHeight,
    required this.lineGap,
  });

  final double activeFontSize;
  final double activeLineHeight;
  final int activeMaxLines;
  final double nextFontSize;
  final double nextLineHeight;
  final double lineGap;
}

class _WordLayoutBounds {
  const _WordLayoutBounds({
    required this.boxes,
    required this.totalWidth,
  });

  final List<TextBox> boxes;
  final double totalWidth;
}

class _LineBand {
  const _LineBand({
    required this.top,
    required this.bottom,
  });

  final double top;
  final double bottom;
}

/// Persistent layout cache owned by [_LyricsOverlayState] so creating a new
/// [_KaraokeSweepPainter] on HUD/state rebuilds never forces `TextPainter.layout`
/// or leaks undisposed native paragraph objects.
class _KaraokeSweepLayoutCache {
  TextPainter? unsungPainter;
  TextPainter? activePainter;
  List<_LineBand> lineBands = const <_LineBand>[];
  List<_WordLayoutBounds> wordBounds = const <_WordLayoutBounds>[];

  String? _text;
  List<LyricWord>? _words;
  TextStyle? _baseStyle;
  Color? _activeColor;
  Color? _unsungColor;
  TextDirection? _textDirection;
  TextScaler? _textScaler;
  double? _width;
  int? _maxLines;

  void ensureLayout({
    required Size size,
    required String text,
    required List<LyricWord> words,
    required TextStyle baseStyle,
    required Color activeColor,
    required Color unsungColor,
    required TextDirection textDirection,
    required TextScaler textScaler,
    int maxLines = 2,
  }) {
    if (unsungPainter != null &&
        activePainter != null &&
        _width == size.width &&
        _text == text &&
        identical(_words, words) &&
        _baseStyle == baseStyle &&
        _activeColor == activeColor &&
        _unsungColor == unsungColor &&
        _textDirection == textDirection &&
        _textScaler == textScaler &&
        _maxLines == maxLines) {
      return;
    }

    disposePainters();

    _width = size.width;
    _text = text;
    _words = words;
    _baseStyle = baseStyle;
    _activeColor = activeColor;
    _unsungColor = unsungColor;
    _textDirection = textDirection;
    _textScaler = textScaler;
    _maxLines = maxLines;

    final TextPainter unsung = TextPainter(
      text: TextSpan(
        text: text,
        style: baseStyle.copyWith(color: unsungColor),
      ),
      textAlign: TextAlign.center,
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: maxLines,
      ellipsis: '\u2026',
    )..layout(minWidth: size.width, maxWidth: size.width);

    final TextPainter active = TextPainter(
      text: TextSpan(
        text: text,
        style: baseStyle.copyWith(color: activeColor),
      ),
      textAlign: TextAlign.center,
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: maxLines,
      ellipsis: '\u2026',
    )..layout(minWidth: size.width, maxWidth: size.width);

    final List<ui.LineMetrics> metrics = active.computeLineMetrics();
    final List<_LineBand> bands = <_LineBand>[];
    for (int i = 0; i < metrics.length; i++) {
      final double top =
          i == 0 ? 0.0 : metrics[i - 1].baseline + metrics[i - 1].descent;
      final double bottom = i == metrics.length - 1
          ? active.height
          : metrics[i].baseline + metrics[i].descent;
      bands.add(_LineBand(top: top, bottom: bottom));
    }

    final List<_WordLayoutBounds> bounds = <_WordLayoutBounds>[];
    int charCursor = 0;
    for (final LyricWord word in words) {
      final int start = charCursor.clamp(0, text.length);
      final int end = (charCursor + word.text.length).clamp(start, text.length);
      charCursor = end;
      if (start == end) {
        bounds.add(const _WordLayoutBounds(boxes: <TextBox>[], totalWidth: 0));
        continue;
      }
      final List<TextBox> boxes = active.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      double totalWidth = 0.0;
      for (final TextBox box in boxes) {
        totalWidth += (box.right - box.left).abs();
      }
      bounds.add(_WordLayoutBounds(boxes: boxes, totalWidth: totalWidth));
    }

    unsungPainter = unsung;
    activePainter = active;
    lineBands = bands;
    wordBounds = bounds;
  }

  void disposePainters() {
    unsungPainter?.dispose();
    activePainter?.dispose();
    unsungPainter = null;
    activePainter = null;
    lineBands = const <_LineBand>[];
    wordBounds = const <_WordLayoutBounds>[];
  }

  void dispose() {
    disposePainters();
    _text = null;
    _words = null;
    _baseStyle = null;
    _activeColor = null;
    _unsungColor = null;
    _textDirection = null;
    _textScaler = null;
    _width = null;
    _maxLines = null;
  }
}

class _KaraokeSweepPainter extends CustomPainter {
  _KaraokeSweepPainter({
    required this.layoutCache,
    required this.text,
    required this.words,
    required this.baseStyle,
    required this.activeColor,
    required this.unsungColor,
    required this.textDirection,
    required this.textScaler,
    this.maxLines = 2,
    required this.avSyncOffsetMs,
    this.lyricsTimingOffsetMs = 0,
    required this.positionNotifier,
  }) : super(repaint: positionNotifier);

  final _KaraokeSweepLayoutCache layoutCache;
  final String text;
  final List<LyricWord> words;
  final TextStyle baseStyle;
  final Color activeColor;
  final Color unsungColor;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final int maxLines;
  final int avSyncOffsetMs;
  final int lyricsTimingOffsetMs;
  final ValueNotifier<int> positionNotifier;

  int _lineIndexForBox(TextBox box) {
    final List<_LineBand> lineBands = layoutCache.lineBands;
    final double centerY = (box.top + box.bottom) * 0.5;
    for (int i = 0; i < lineBands.length; i++) {
      if (centerY <= lineBands[i].bottom) {
        return i;
      }
    }
    return math.max(0, lineBands.length - 1);
  }

  ({int lineIndex, double sweepX}) _computeSweepCursor(
    int effectiveMs,
    Size size,
  ) {
    final List<_LineBand> lineBands = layoutCache.lineBands;
    final List<_WordLayoutBounds> wordBounds = layoutCache.wordBounds;
    if (words.isEmpty || lineBands.isEmpty) {
      return (lineIndex: 0, sweepX: 0.0);
    }

    if (effectiveMs < words.first.startMs) {
      return (lineIndex: 0, sweepX: 0.0);
    }

    if (effectiveMs >= words.last.endMs) {
      return (lineIndex: lineBands.length - 1, sweepX: size.width);
    }

    int targetIdx = -1;
    double wordProgress = 1.0;

    for (int i = 0; i < words.length; i++) {
      final LyricWord w = words[i];
      if (effectiveMs < w.startMs) {
        break;
      }
      targetIdx = i;
      if (effectiveMs < w.endMs) {
        final int span = math.max(1, w.endMs - w.startMs);
        wordProgress = ((effectiveMs - w.startMs) / span).clamp(0.0, 1.0);
        break;
      }
      wordProgress = 1.0;
    }

    if (targetIdx < 0) {
      return (lineIndex: 0, sweepX: 0.0);
    }

    // Walk backward if the targeted word has no visible layout boxes (e.g. ellipsis).
    for (int i = targetIdx; i >= 0; i--) {
      final _WordLayoutBounds wb = wordBounds[i];
      if (wb.boxes.isEmpty) continue;

      final double fraction = i == targetIdx ? wordProgress : 1.0;
      if (wb.boxes.length == 1 || wb.totalWidth <= 0.0) {
        final TextBox box = wb.boxes.last;
        final double x = box.left + (box.right - box.left) * fraction;
        return (lineIndex: _lineIndexForBox(box), sweepX: x);
      }

      double targetDist = wb.totalWidth * fraction;
      for (final TextBox box in wb.boxes) {
        final double width = (box.right - box.left).abs();
        if (targetDist <= width || identical(box, wb.boxes.last)) {
          final double localRatio =
              width <= 0.0 ? 1.0 : (targetDist / width).clamp(0.0, 1.0);
          final double x = box.left + (box.right - box.left) * localRatio;
          return (lineIndex: _lineIndexForBox(box), sweepX: x);
        }
        targetDist -= width;
      }
    }

    return (lineIndex: 0, sweepX: 0.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || text.isEmpty) return;
    layoutCache.ensureLayout(
      size: size,
      text: text,
      words: words,
      baseStyle: baseStyle,
      activeColor: activeColor,
      unsungColor: unsungColor,
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: maxLines,
    );

    final TextPainter unsung = layoutCache.unsungPainter!;
    final TextPainter active = layoutCache.activePainter!;
    final List<_LineBand> lineBands = layoutCache.lineBands;
    if (lineBands.isEmpty) {
      unsung.paint(canvas, Offset.zero);
      return;
    }

    final int shiftedMs =
        positionNotifier.value - avSyncOffsetMs + lyricsTimingOffsetMs;
    final int effectiveMs = shiftedMs < 0 ? 0 : shiftedMs;
    final ({int lineIndex, double sweepX}) cursor =
        _computeSweepCursor(effectiveMs, size);

    final double verticalOffset =
        math.max(0.0, (size.height - active.height) * 0.5);

    canvas.save();
    if (verticalOffset > 0.0) {
      canvas.translate(0.0, verticalOffset);
    }

    for (int i = 0; i < lineBands.length; i++) {
      final _LineBand band = lineBands[i];
      if (i < cursor.lineIndex) {
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(0.0, band.top, size.width, band.bottom));
        active.paint(canvas, Offset.zero);
        canvas.restore();
      } else if (i > cursor.lineIndex) {
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(0.0, band.top, size.width, band.bottom));
        unsung.paint(canvas, Offset.zero);
        canvas.restore();
      } else {
        final double splitX = cursor.sweepX.clamp(0.0, size.width);
        if (splitX > 0.0) {
          canvas.save();
          canvas.clipRect(Rect.fromLTRB(0.0, band.top, splitX, band.bottom));
          active.paint(canvas, Offset.zero);
          canvas.restore();
        }
        if (splitX < size.width) {
          canvas.save();
          canvas.clipRect(
            Rect.fromLTRB(splitX, band.top, size.width, band.bottom),
          );
          unsung.paint(canvas, Offset.zero);
          canvas.restore();
        }
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KaraokeSweepPainter oldDelegate) {
    return !identical(oldDelegate.layoutCache, layoutCache) ||
        oldDelegate.text != text ||
        !identical(oldDelegate.words, words) ||
        oldDelegate.baseStyle != baseStyle ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.unsungColor != unsungColor ||
        oldDelegate.textDirection != textDirection ||
        oldDelegate.textScaler != textScaler ||
        oldDelegate.maxLines != maxLines ||
        oldDelegate.avSyncOffsetMs != avSyncOffsetMs ||
        oldDelegate.lyricsTimingOffsetMs != lyricsTimingOffsetMs ||
        oldDelegate.positionNotifier != positionNotifier;
  }
}
