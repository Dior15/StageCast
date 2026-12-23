import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_motion.dart';
import '../../core/tv_ui_scale_box.dart';
import '../../data/lyrics/lrclib_client.dart';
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
    this.avSyncOffsetMs = 0,
    this.textScale = 1.0,
    this.highlightMode = LyricsHighlightMode.sweep,
    this.docked = false,
    this.uiScale = 1.0,
  });

  final SyncedLyrics? lyrics;
  final bool isLoading;
  final int positionMs;
  final bool isPlaying;
  final double tempo;
  final bool hudVisible;
  final int avSyncOffsetMs;
  final double textScale;
  final LyricsHighlightMode highlightMode;
  final bool docked;
  final double uiScale;

  @override
  State<LyricsOverlay> createState() => _LyricsOverlayState();
}

class _LyricsOverlayState extends State<LyricsOverlay> {
  static const int _kMaxJitterSnapMs = 60;
  static const int _kCountdownWindowMs = 3000;

  final Stopwatch _clock = Stopwatch();
  final ValueNotifier<int> _positionNotifier = ValueNotifier<int>(0);
  Timer? _syncTimer;

  int _basePositionMs = 0;
  int _lastActiveLineIndex = -2;
  int _lastCountdownDots = -1;
  int _lastActiveWordIndex = -2;

  @override
  void initState() {
    super.initState();
    _syncAnchorFromWidget(forceSnap: true);
    _captureDiscreteState(_effectivePositionMs(_positionNotifier.value));
    _updateTimer();
  }

  @override
  void didUpdateWidget(covariant LyricsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool structuralChange = oldWidget.isPlaying != widget.isPlaying ||
        oldWidget.tempo != widget.tempo ||
        oldWidget.lyrics != widget.lyrics ||
        oldWidget.avSyncOffsetMs != widget.avSyncOffsetMs ||
        oldWidget.highlightMode != widget.highlightMode;

    if (structuralChange || oldWidget.positionMs != widget.positionMs) {
      _syncAnchorFromWidget(forceSnap: structuralChange);
      _captureDiscreteState(_effectivePositionMs(_positionNotifier.value));
      _updateTimer();
    }
  }

  int _effectivePositionMs(int rawPositionMs) {
    final int shifted = rawPositionMs - widget.avSyncOffsetMs;
    return shifted < 0 ? 0 : shifted;
  }

  void _syncAnchorFromWidget({required bool forceSnap}) {
    final int reportedMs = widget.positionMs < 0 ? 0 : widget.positionMs;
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
      final List<LyricWord> words = lyrics.resolvedWordsForLine(activeIdx);
      _lastActiveWordIndex = _wordProgressIndex(words, effectiveMs);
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
                lyrics.resolvedWordsForLine(activeIdx),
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
    _syncTimer?.cancel();
    _syncTimer = null;
    _clock.stop();
    _positionNotifier.dispose();
    super.dispose();
  }

  Widget _buildActiveLineWidget({
    required BuildContext context,
    required StageTheme theme,
    required SyncedLyrics lyrics,
    required int activeIndex,
    required LyricLine activeLine,
    required int effectiveMs,
    required double fontSize,
  }) {
    final TextStyle activeStyle = DefaultTextStyle.of(context).style.merge(
          TextStyle(
            color: theme.lyricsActiveColor,
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            height: 1.15,
            letterSpacing: 0.2,
          ),
        );

    final List<LyricWord> words = lyrics.resolvedWordsForLine(activeIndex);
    if (widget.highlightMode == LyricsHighlightMode.line || words.isEmpty) {
      return Text(
        activeLine.text,
        textAlign: TextAlign.center,
        maxLines: 2,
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
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: activeStyle,
      );
    }

    // Smooth left-to-right karaoke sweep using cached TextPainters + clipRect.
    final String joinedWords = words.map((LyricWord w) => w.text).join();
    final String displayText =
        joinedWords.trim().isNotEmpty ? joinedWords : activeLine.text;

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
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: activeStyle.copyWith(color: const Color(0x00000000)),
            ),
          ),
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _KaraokeSweepPainter(
                  text: displayText,
                  words: words,
                  baseStyle: activeStyle,
                  activeColor: theme.lyricsActiveColor,
                  unsungColor: theme.lyricsUnsungColor,
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  avSyncOffsetMs: widget.avSyncOffsetMs,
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
    final double bottomOffset =
        widget.hudVisible ? 210.0 : kOverscanVertical;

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
      final int countdownDots =
          _computeCountdownDots(lyrics, activeLine, effectivePositionMs);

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
          if (nextLine != null && nextLine.text.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: lineGap),
            Text(
              nextLine.text.trim(),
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

    if (docked) {
      final EdgeInsets overscan = tvOverscanPadding(widget.uiScale);
      final double dockedMinHeight = (110.0 * scale).clamp(84.0, 150.0);
      return IgnorePointer(
        child: ExcludeFocus(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.stageBackground,
              border: Border(
                top: BorderSide(color: theme.hudBorderStrong, width: 1.2),
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                overscan.left,
                8,
                overscan.right,
                overscan.bottom,
              ),
              child: Container(
                constraints: BoxConstraints(minHeight: dockedMinHeight),
                alignment: Alignment.center,
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                decoration: BoxDecoration(
                  color: theme.lyricsOverlayBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: theme.hudBorder, width: 1.2),
                ),
                child: content,
              ),
            ),
          ),
        ),
      );
    }

    return AnimatedPositioned(
      duration: tvMotionDuration(context, kTvMotionStandard),
      curve: kTvCurveEnter,
      left: kOverscanHorizontal,
      right: kOverscanHorizontal,
      bottom: bottomOffset,
      child: IgnorePointer(
        child: ExcludeFocus(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            decoration: BoxDecoration(
              color: theme.lyricsOverlayBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.hudBorder, width: 1.2),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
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

class _KaraokeSweepPainter extends CustomPainter {
  _KaraokeSweepPainter({
    required this.text,
    required this.words,
    required this.baseStyle,
    required this.activeColor,
    required this.unsungColor,
    required this.textDirection,
    required this.textScaler,
    required this.avSyncOffsetMs,
    required this.positionNotifier,
  }) : super(repaint: positionNotifier);

  final String text;
  final List<LyricWord> words;
  final TextStyle baseStyle;
  final Color activeColor;
  final Color unsungColor;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final int avSyncOffsetMs;
  final ValueNotifier<int> positionNotifier;

  TextPainter? _unsungPainter;
  TextPainter? _activePainter;
  List<_LineBand> _lineBands = const <_LineBand>[];
  List<_WordLayoutBounds> _wordBounds = const <_WordLayoutBounds>[];
  double? _cachedWidth;
  double? _cachedHeight;

  void _ensureLayout(Size size) {
    if (_unsungPainter != null &&
        _activePainter != null &&
        _cachedWidth == size.width &&
        _cachedHeight == size.height) {
      return;
    }

    _cachedWidth = size.width;
    _cachedHeight = size.height;

    final TextPainter unsung = TextPainter(
      text: TextSpan(
        text: text,
        style: baseStyle.copyWith(color: unsungColor),
      ),
      textAlign: TextAlign.center,
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 2,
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
      maxLines: 2,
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

    _unsungPainter = unsung;
    _activePainter = active;
    _lineBands = bands;
    _wordBounds = bounds;
  }

  int _lineIndexForBox(TextBox box) {
    final double centerY = (box.top + box.bottom) * 0.5;
    for (int i = 0; i < _lineBands.length; i++) {
      if (centerY <= _lineBands[i].bottom) {
        return i;
      }
    }
    return math.max(0, _lineBands.length - 1);
  }

  ({int lineIndex, double sweepX}) _computeSweepCursor(
    int effectiveMs,
    Size size,
  ) {
    if (words.isEmpty || _lineBands.isEmpty) {
      return (lineIndex: 0, sweepX: 0.0);
    }

    if (effectiveMs < words.first.startMs) {
      return (lineIndex: 0, sweepX: 0.0);
    }

    if (effectiveMs >= words.last.endMs) {
      return (lineIndex: _lineBands.length - 1, sweepX: size.width);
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
      final _WordLayoutBounds wb = _wordBounds[i];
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
    _ensureLayout(size);

    final TextPainter unsung = _unsungPainter!;
    final TextPainter active = _activePainter!;
    if (_lineBands.isEmpty) {
      unsung.paint(canvas, Offset.zero);
      return;
    }

    final int shiftedMs = positionNotifier.value - avSyncOffsetMs;
    final int effectiveMs = shiftedMs < 0 ? 0 : shiftedMs;
    final ({int lineIndex, double sweepX}) cursor =
        _computeSweepCursor(effectiveMs, size);

    final double verticalOffset =
        math.max(0.0, (size.height - active.height) * 0.5);

    canvas.save();
    if (verticalOffset > 0.0) {
      canvas.translate(0.0, verticalOffset);
    }

    for (int i = 0; i < _lineBands.length; i++) {
      final _LineBand band = _lineBands[i];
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
    return oldDelegate.text != text ||
        oldDelegate.words != words ||
        oldDelegate.baseStyle != baseStyle ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.unsungColor != unsungColor ||
        oldDelegate.textDirection != textDirection ||
        oldDelegate.textScaler != textScaler ||
        oldDelegate.avSyncOffsetMs != avSyncOffsetMs ||
        oldDelegate.positionNotifier != positionNotifier;
  }
}
