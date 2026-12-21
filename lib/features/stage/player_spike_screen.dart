import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/constants.dart';
import '../../core/tv_focus_button.dart';
import '../../player/karaoke_player_controller.dart';
import '../../player/karaoke_video_surface.dart';

class _TestStreamPreset {
  const _TestStreamPreset({
    required this.id,
    required this.label,
    required this.title,
    required this.videoUrl,
    this.audioUrl,
  });

  final String id;
  final String label;
  final String title;
  final String videoUrl;
  final String? audioUrl;
}

const _TestStreamPreset _kMuxedSamplePreset = _TestStreamPreset(
  id: 'muxed',
  label: 'Sample MP4 (Muxed)',
  title: 'Big Buck Bunny (Single Muxed MP4)',
  videoUrl:
      'https://storage.googleapis.com/exoplayer-test-media-0/BigBuckBunny_320x180.mp4',
);

const _TestStreamPreset _kMergedSamplePreset = _TestStreamPreset(
  id: 'merged',
  label: 'Merged V+A Test',
  title: 'Frame Counter Video + Audio MP3 (MergingMediaSource)',
  videoUrl:
      'https://storage.googleapis.com/exoplayer-test-media-1/mp4/frame-counter-one-hour.mp4',
  audioUrl: 'https://storage.googleapis.com/exoplayer-test-media-0/play.mp3',
);

/// Milestone 1 verification screen: validates native SurfaceView playback,
/// MergingMediaSource dual-stream sync, and real-time SonicAudioProcessor
/// pitch/tempo shifting with full D-pad traversal and 48x27dp overscan safety.
class PlayerSpikeScreen extends StatefulWidget {
  const PlayerSpikeScreen({super.key, this.controller});

  final KaraokePlayerController? controller;

  @override
  State<PlayerSpikeScreen> createState() => _PlayerSpikeScreenState();
}

class _PlayerSpikeScreenState extends State<PlayerSpikeScreen> {
  late final KaraokePlayerController _controller;
  late final bool _ownsController;
  final FocusNode _rootFocusNode = FocusNode(debugLabel: 'StageSpikeRoot');
  final FocusNode _playPauseFocusNode = FocusNode(debugLabel: 'PlayPauseBtn');

  bool _hudVisible = true;
  String _activePresetId = '';
  String _activeTitle = 'No stream loaded — choose a preset below';
  String? _toastMessage;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? KaraokePlayerController();
    _controller.initialize();
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    _rootFocusNode.dispose();
    _playPauseFocusNode.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toastMessage = message);
    _toastTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() => _toastMessage = null);
      }
    });
  }

  Future<void> _loadPreset(_TestStreamPreset preset) async {
    setState(() {
      _activePresetId = preset.id;
      _activeTitle = preset.title;
    });
    try {
      await _controller.load(
        videoUrl: preset.videoUrl,
        audioUrl: preset.audioUrl,
        autoPlay: true,
      );
      _showToast(
        preset.audioUrl != null
            ? 'Loaded MergingMediaSource (V+A)'
            : 'Loaded single stream',
      );
    } catch (e) {
      _showToast('Load failed: $e');
    }
  }

  Future<void> _stepPitch(int delta) async {
    await _controller.stepPitch(delta);
    final int st = _controller.value.semitones;
    _showToast('Key: ${_formatSemitones(st)}');
  }

  Future<void> _setPitch(int semitones) async {
    await _controller.setPitch(semitones);
    _showToast('Key: ${_formatSemitones(_controller.value.semitones)}');
  }

  Future<void> _stepTempo(double delta) async {
    await _controller.stepTempo(delta);
    _showToast('Tempo: ${_controller.value.tempo.toStringAsFixed(2)}x');
  }

  Future<void> _setTempo(double tempo) async {
    await _controller.setTempo(tempo);
    _showToast('Tempo: ${_controller.value.tempo.toStringAsFixed(2)}x');
  }

  void _setHudVisible(bool visible) {
    setState(() => _hudVisible = visible);
    if (visible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _playPauseFocusNode.requestFocus();
        }
      });
    } else {
      _rootFocusNode.requestFocus();
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }

    final LogicalKeyboardKey key = event.logicalKey;

    if (key == LogicalKeyboardKey.mediaPlayPause) {
      _controller.togglePlayPause();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      if (_hudVisible) {
        _setHudVisible(false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (!_hudVisible) {
      if (key == LogicalKeyboardKey.arrowUp) {
        _stepPitch(1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _stepPitch(-1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        _controller.seekRelative(-10000);
        _showToast('Seek -10s');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _controller.seekRelative(10000);
        _showToast('Seek +10s');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.space) {
        _setHudVisible(true);
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  Future<void> _openCustomUrlDialog() async {
    final TextEditingController videoController = TextEditingController();
    final TextEditingController audioController = TextEditingController();

    final _TestStreamPreset? result = await showDialog<_TestStreamPreset>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: kHudSurfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: kHudBorder, width: 1.5),
          ),
          title: const Text(
            'Load Custom Stream URLs',
            style: TextStyle(color: kTextPrimary, fontSize: 20),
          ),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  'Video URL (required)',
                  style: TextStyle(color: kTextMuted, fontSize: 13),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: videoController,
                  style: const TextStyle(color: kTextPrimary, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'https://example.com/video.mp4',
                    hintStyle: const TextStyle(color: kTextMuted),
                    filled: true,
                    fillColor: kStageBackground,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Audio URL (optional — enables MergingMediaSource)',
                  style: TextStyle(color: kTextMuted, fontSize: 13),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: audioController,
                  style: const TextStyle(color: kTextPrimary, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'https://example.com/audio.mp3',
                    hintStyle: const TextStyle(color: kTextMuted),
                    filled: true,
                    fillColor: kStageBackground,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TvFocusButton(
              label: 'Cancel',
              compact: true,
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
            TvFocusButton(
              label: 'Load Stream',
              compact: true,
              selected: true,
              onPressed: () {
                final String videoUrl = videoController.text.trim();
                if (videoUrl.isEmpty) return;
                final String audioUrl = audioController.text.trim();
                Navigator.of(dialogContext).pop(
                  _TestStreamPreset(
                    id: 'custom',
                    label: 'Custom URL',
                    title: audioUrl.isNotEmpty
                        ? 'Custom Merged V+A Stream'
                        : 'Custom Single Stream',
                    videoUrl: videoUrl,
                    audioUrl: audioUrl.isNotEmpty ? audioUrl : null,
                  ),
                );
              },
            ),
          ],
        );
      },
    );

    videoController.dispose();
    audioController.dispose();

    if (result != null && mounted) {
      await _loadPreset(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _rootFocusNode,
        onKeyEvent: _handleKeyEvent,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // Full-screen hardware SurfaceView layer (never TextureView).
            const KaraokeVideoSurface(),

            // Instant center toast for D-pad key/tempo shortcuts.
            if (_toastMessage != null)
              Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                  decoration: BoxDecoration(
                    color: kHudSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: kFocusCyan, width: 2.5),
                  ),
                  child: Text(
                    _toastMessage!,
                    style: const TextStyle(
                      color: kFocusCyan,
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ),

            // 10-foot overscan-safe HUD (conditional rendering — no Opacity / Blur).
            if (_hudVisible)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: kOverscanHorizontal,
                  vertical: kOverscanVertical,
                ),
                child: ValueListenableBuilder<KaraokePlaybackState>(
                  valueListenable: _controller,
                  builder: (BuildContext context, KaraokePlaybackState state, _) {
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _buildTopStatusBar(state),
                        _buildBottomDock(state),
                      ],
                    );
                  },
                ),
              )
            else
              // Minimal corner badge when HUD is hidden.
              Positioned(
                top: kOverscanVertical,
                right: kOverscanHorizontal,
                child: ValueListenableBuilder<KaraokePlaybackState>(
                  valueListenable: _controller,
                  builder: (BuildContext context, KaraokePlaybackState state, _) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: kHudSurface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: kHudBorder, width: 1.5),
                      ),
                      child: Text(
                        'Key ${_formatSemitones(state.semitones)}  •  ${state.tempo.toStringAsFixed(2)}x  •  OK: HUD',
                        style: const TextStyle(
                          color: kTextPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopStatusBar(KaraokePlaybackState state) {
    final Color statusColor = switch (state.status) {
      KaraokePlaybackStatus.playing => kStatusGreen,
      KaraokePlaybackStatus.buffering => kStatusAmber,
      KaraokePlaybackStatus.error => kStatusRed,
      _ => kTextMuted,
    };

    final String resolution = state.videoWidth > 0 && state.videoHeight > 0
        ? '${state.videoWidth}x${state.videoHeight}'
        : '--';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: kHudSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kHudBorder, width: 1.5),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.mic_external_on, color: kFocusCyan, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text(
                  'StageCast TV  •  Milestone 1 Media3 Spike',
                  style: TextStyle(
                    color: kTextMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _activeTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: kTextPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          _StatusPill(
            label: state.status.name.toUpperCase(),
            color: statusColor,
          ),
          const SizedBox(width: 10),
          _StatusPill(
            label: state.isMergedStream ? 'MERGED V+A' : 'SINGLE',
            color: state.isMergedStream ? kFocusCyan : kTextMuted,
          ),
          const SizedBox(width: 10),
          _StatusPill(
            label: resolution,
            color: kTextPrimary,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomDock(KaraokePlaybackState state) {
    final double progress = state.durationMs > 0
        ? (state.positionMs / state.durationMs).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: kHudSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kHudBorder, width: 1.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (state.errorMessage != null) ...<Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF3A1618),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: kStatusRed, width: 1.2),
              ),
              child: Text(
                state.errorMessage!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kTextPrimary, fontSize: 13),
              ),
            ),
          ],

          // Progress bar + numeric readout.
          Row(
            children: <Widget>[
              Text(
                _formatDurationMs(state.positionMs),
                style: const TextStyle(
                  color: kTextPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    backgroundColor: const Color(0xFF21262D),
                    valueColor: const AlwaysStoppedAnimation<Color>(kFocusCyan),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _formatDurationMs(state.durationMs),
                style: const TextStyle(
                  color: kTextMuted,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Row 1: Stream presets + playback transport.
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              TvFocusButton(
                label: _kMuxedSamplePreset.label,
                icon: Icons.play_circle_outline,
                autofocus: true,
                selected: _activePresetId == _kMuxedSamplePreset.id,
                onPressed: () => _loadPreset(_kMuxedSamplePreset),
              ),
              TvFocusButton(
                label: _kMergedSamplePreset.label,
                icon: Icons.merge_type,
                selected: _activePresetId == _kMergedSamplePreset.id,
                onPressed: () => _loadPreset(_kMergedSamplePreset),
              ),
              TvFocusButton(
                label: 'Custom URL',
                icon: Icons.link,
                selected: _activePresetId == 'custom',
                onPressed: _openCustomUrlDialog,
              ),
              const SizedBox(width: 8),
              TvFocusButton(
                focusNode: _playPauseFocusNode,
                label: state.isPlaying ? 'Pause' : 'Play',
                icon: state.isPlaying ? Icons.pause : Icons.play_arrow,
                onPressed: _controller.togglePlayPause,
              ),
              TvFocusButton(
                label: '-10s',
                icon: Icons.replay_10,
                compact: true,
                onPressed: () => _controller.seekRelative(-10000),
              ),
              TvFocusButton(
                label: '+10s',
                icon: Icons.forward_10,
                compact: true,
                onPressed: () => _controller.seekRelative(10000),
              ),
              TvFocusButton(
                label: 'Stop',
                icon: Icons.stop,
                compact: true,
                onPressed: _controller.stop,
              ),
              TvFocusButton(
                label: 'Hide HUD',
                icon: Icons.visibility_off_outlined,
                compact: true,
                onPressed: () => _setHudVisible(false),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 2: Real-time pitch & tempo DSP controls.
          // Kept in a single non-wrapping horizontal Row so D-pad Left/Right
          // always traverses reliably from Key controls directly to Tempo controls
          // on 960x540 (1080p @ 2.0x) TV viewports.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: kStageBackground,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: kHudBorder, width: 1.2),
                  ),
                  child: Text(
                    'Key: ${_formatSemitones(state.semitones)} (${state.pitchMultiplier.toStringAsFixed(3)}x)',
                    style: const TextStyle(
                      color: kFocusCyan,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TvFocusButton(
                  label: '-1',
                  compact: true,
                  onPressed: state.semitones > kMinSemitones
                      ? () => _stepPitch(-1)
                      : null,
                ),
                const SizedBox(width: 8),
                TvFocusButton(
                  label: '0',
                  compact: true,
                  selected: state.semitones == 0,
                  onPressed: () => _setPitch(0),
                ),
                const SizedBox(width: 8),
                TvFocusButton(
                  label: '+1',
                  compact: true,
                  onPressed: state.semitones < kMaxSemitones
                      ? () => _stepPitch(1)
                      : null,
                ),
                const SizedBox(width: 18),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: kStageBackground,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: kHudBorder, width: 1.2),
                  ),
                  child: Text(
                    'Tempo: ${state.tempo.toStringAsFixed(2)}x',
                    style: const TextStyle(
                      color: kTextPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TvFocusButton(
                  label: '-0.05x',
                  compact: true,
                  onPressed: state.tempo > kMinTempo
                      ? () => _stepTempo(-kTempoStep)
                      : null,
                ),
                const SizedBox(width: 8),
                TvFocusButton(
                  label: '1.00x',
                  compact: true,
                  selected: (state.tempo - 1.0).abs() < 0.005,
                  onPressed: () => _setTempo(1.0),
                ),
                const SizedBox(width: 8),
                TvFocusButton(
                  label: '+0.05x',
                  compact: true,
                  onPressed: state.tempo < kMaxTempo
                      ? () => _stepTempo(kTempoStep)
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _formatSemitones(int semitones) {
    if (semitones > 0) return '+$semitones st';
    return '$semitones st';
  }

  static String _formatDurationMs(int ms) {
    if (ms <= 0) return '00:00';
    final int totalSeconds = ms ~/ 1000;
    final int minutes = totalSeconds ~/ 60;
    final int seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: kStageBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color, width: 1.4),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}
