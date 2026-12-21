import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../data/lyrics/lrclib_client.dart';

/// Bottom-third `#B3000000` synced lyrics bar shown when Vocal Cut / "Any Song"
/// mode is active. Uses zero blur or Opacity layers for Mali-G31 performance.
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
  });

  final SyncedLyrics? lyrics;
  final bool isLoading;
  final int positionMs;
  final bool isPlaying;
  final double tempo;
  final bool hudVisible;
  final int avSyncOffsetMs;
  final double textScale;

  @override
  State<LyricsOverlay> createState() => _LyricsOverlayState();
}

class _LyricsOverlayState extends State<LyricsOverlay> {
  Timer? _syncTimer;
  int _basePositionMs = 0;
  DateTime _baseTimestamp = DateTime.now();
  int _displayPositionMs = 0;

  @override
  void initState() {
    super.initState();
    _syncAnchorFromWidget();
    _updateTimer();
  }

  @override
  void didUpdateWidget(covariant LyricsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionMs != widget.positionMs ||
        oldWidget.isPlaying != widget.isPlaying ||
        oldWidget.tempo != widget.tempo ||
        oldWidget.lyrics != widget.lyrics) {
      _syncAnchorFromWidget();
      _updateTimer();
    }
  }

  void _syncAnchorFromWidget() {
    _basePositionMs = widget.positionMs < 0 ? 0 : widget.positionMs;
    _baseTimestamp = DateTime.now();
    _displayPositionMs = _basePositionMs;
  }

  void _updateTimer() {
    final bool shouldTick = widget.isPlaying && widget.lyrics != null;
    if (shouldTick && _syncTimer == null) {
      _syncTimer = Timer.periodic(kLyricsSyncInterval, (_) {
        if (!mounted) return;
        final int elapsedMs =
            DateTime.now().difference(_baseTimestamp).inMilliseconds;
        final int nextMs =
            _basePositionMs + (elapsedMs * widget.tempo).round();
        if (nextMs != _displayPositionMs) {
          setState(() => _displayPositionMs = nextMs);
        }
      });
    } else if (!shouldTick && _syncTimer != null) {
      _syncTimer?.cancel();
      _syncTimer = null;
    }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _syncTimer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final SyncedLyrics? lyrics = widget.lyrics;
    final double scale = widget.textScale.clamp(0.75, 1.5);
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
                fontSize: 22 * scale,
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
          Icon(Icons.mic_off_rounded, color: theme.statusAmber, size: 22),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              'Vocal Cut ON  •  Synced lyrics unavailable',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.lyricsNextColor,
                fontSize: 21 * scale,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      );
    } else {
      final int shiftedPositionMs = _displayPositionMs - widget.avSyncOffsetMs;
      final int effectivePositionMs =
          shiftedPositionMs < 0 ? 0 : shiftedPositionMs;
      final String? activeLine = lyrics.activeLineAt(effectivePositionMs);
      final String? nextLine = lyrics.nextLineAt(effectivePositionMs);
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Text(
            activeLine ?? '♪  ♪  ♪',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: theme.lyricsActiveColor,
              fontSize: 36 * scale,
              fontWeight: FontWeight.w800,
              height: 1.15,
              letterSpacing: 0.2,
            ),
          ),
          if (nextLine != null && nextLine.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              nextLine,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.lyricsNextColor,
                fontSize: 24 * scale,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ],
        ],
      );
    }

    return Positioned(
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
