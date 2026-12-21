import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/tv_focus_button.dart';
import '../../core/tv_focus_card.dart';
import 'queue_controller.dart';

enum StageDrawerTab { queue, keyTempo, audio }

/// Right-aligned 380dp TV side drawer for queue management, real-time key &
/// tempo DSP controls, and live stream diagnostics.
class StageDrawer extends ConsumerStatefulWidget {
  const StageDrawer({
    super.key,
    required this.onClose,
    required this.onOpenSearch,
    this.initialTab = StageDrawerTab.queue,
    this.onToast,
  });

  final VoidCallback onClose;
  final VoidCallback onOpenSearch;
  final StageDrawerTab initialTab;
  final void Function(String message)? onToast;

  @override
  ConsumerState<StageDrawer> createState() => _StageDrawerState();
}

class _StageDrawerState extends ConsumerState<StageDrawer> {
  late StageDrawerTab _activeTab;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
  }

  Future<void> _stepPitch(int delta) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.stepPitch(delta);
    final int st = ref.read(stageControllerProvider).playback.semitones;
    widget.onToast?.call('Key: ${formatSemitones(st)}');
  }

  Future<void> _setPitch(int semitones) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.setPitch(semitones);
    final int st = ref.read(stageControllerProvider).playback.semitones;
    widget.onToast?.call('Key: ${formatSemitones(st)}');
  }

  Future<void> _stepTempo(double delta) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.stepTempo(delta);
    final double tempo = ref.read(stageControllerProvider).playback.tempo;
    widget.onToast?.call('Tempo: ${tempo.toStringAsFixed(2)}x');
  }

  Future<void> _setTempo(double tempo) async {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);
    await controller.setTempo(tempo);
    final double current = ref.read(stageControllerProvider).playback.tempo;
    widget.onToast?.call('Tempo: ${current.toStringAsFixed(2)}x');
  }

  @override
  Widget build(BuildContext context) {
    final StageState state = ref.watch(stageControllerProvider);

    return FocusScope(
      autofocus: true,
      child: Container(
        width: kDrawerWidth,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: kHudSurfaceElevated,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: kHudBorder, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Header
            Row(
              children: <Widget>[
                const Icon(Icons.tune, color: kFocusCyan, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Stage Controls',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: kTextPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TvFocusButton(
                  label: 'Close',
                  icon: Icons.close,
                  compact: true,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  onPressed: widget.onClose,
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 3-tab strip sized cleanly inside 352dp inner width.
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TvFocusButton(
                    label: 'Queue (${state.queue.length})',
                    compact: true,
                    autofocus: _activeTab == StageDrawerTab.queue,
                    selected: _activeTab == StageDrawerTab.queue,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    onPressed: () =>
                        setState(() => _activeTab = StageDrawerTab.queue),
                  ),
                  const SizedBox(width: 8),
                  TvFocusButton(
                    label: 'Key & Tempo',
                    compact: true,
                    autofocus: _activeTab == StageDrawerTab.keyTempo,
                    selected: _activeTab == StageDrawerTab.keyTempo,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    onPressed: () =>
                        setState(() => _activeTab = StageDrawerTab.keyTempo),
                  ),
                  const SizedBox(width: 8),
                  TvFocusButton(
                    label: 'Audio',
                    compact: true,
                    autofocus: _activeTab == StageDrawerTab.audio,
                    selected: _activeTab == StageDrawerTab.audio,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    onPressed: () =>
                        setState(() => _activeTab = StageDrawerTab.audio),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Divider(color: kHudBorder, height: 1),
            const SizedBox(height: 12),

            // Active tab body
            Expanded(
              child: switch (_activeTab) {
                StageDrawerTab.queue => _buildQueueTab(state),
                StageDrawerTab.keyTempo => _buildKeyTempoTab(state),
                StageDrawerTab.audio => _buildAudioTab(state),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueTab(StageState state) {
    final StageController controller =
        ref.read(stageControllerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: TvFocusButton(
                label: 'Add Song',
                icon: Icons.search,
                compact: true,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                onPressed: widget.onOpenSearch,
              ),
            ),
            const SizedBox(width: 8),
            TvFocusButton(
              label: 'Clear',
              icon: Icons.delete_sweep_outlined,
              compact: true,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              onPressed: state.queue.isNotEmpty
                  ? () {
                      controller.clearQueue();
                      widget.onToast?.call('Queue cleared');
                    }
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 12),

        if (state.currentTrack != null) ...<Widget>[
          const Text(
            'NOW PLAYING',
            style: TextStyle(
              color: kFocusCyan,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 6),
          _QueueItemTile(
            item: state.currentTrack!,
            badgeText: 'LIVE',
            badgeColor: kStatusGreen,
          ),
          const SizedBox(height: 12),
        ],

        const Text(
          'UP NEXT',
          style: TextStyle(
            color: kTextMuted,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 6),

        Expanded(
          child: state.queue.isEmpty
              ? Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: kStageBackground,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: kHudBorder, width: 1.2),
                  ),
                  child: const Center(
                    child: Text(
                      'Queue is empty.\nSelect "Add Song" to search YouTube karaoke.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: kTextMuted,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: state.queue.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (BuildContext context, int index) {
                    final QueueItem item = state.queue[index];
                    return Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: kStageBackground,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: kHudBorder, width: 1.2),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          _QueueItemTile(
                            item: item,
                            badgeText: '#${index + 1}',
                            badgeColor: kFocusCyan,
                            embedded: true,
                          ),
                          const SizedBox(height: 8),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                TvFocusButton(
                                  label: 'Play',
                                  icon: Icons.play_arrow,
                                  compact: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 5,
                                  ),
                                  onPressed: () =>
                                      controller.playQueueItemNow(item.id),
                                ),
                                const SizedBox(width: 6),
                                TvFocusButton(
                                  label: 'Up',
                                  icon: Icons.arrow_upward,
                                  compact: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 5,
                                  ),
                                  onPressed: index > 0
                                      ? () => controller.moveQueueItem(
                                            index,
                                            index - 1,
                                          )
                                      : null,
                                ),
                                const SizedBox(width: 6),
                                TvFocusButton(
                                  label: 'Down',
                                  icon: Icons.arrow_downward,
                                  compact: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 5,
                                  ),
                                  onPressed: index < state.queue.length - 1
                                      ? () => controller.moveQueueItem(
                                            index,
                                            index + 1,
                                          )
                                      : null,
                                ),
                                const SizedBox(width: 6),
                                TvFocusButton(
                                  label: 'Del',
                                  icon: Icons.close,
                                  compact: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 5,
                                  ),
                                  onPressed: () =>
                                      controller.removeFromQueue(item.id),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildKeyTempoTab(StageState state) {
    final int semitones = state.playback.semitones;
    final double pitch = state.playback.pitchMultiplier;
    final double tempo = state.playback.tempo;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Key Transposition card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: kStageBackground,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kHudBorder, width: 1.2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  'KEY TRANSPOSITION',
                  style: TextStyle(
                    color: kTextMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Text(
                      formatSemitones(semitones),
                      style: const TextStyle(
                        color: kFocusCyan,
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${pitch.toStringAsFixed(3)}x ratio',
                      style: const TextStyle(
                        color: kTextMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // 13-segment meter for -6..+6 semitones.
                Row(
                  children: List<Widget>.generate(
                    (kMaxSemitones - kMinSemitones) + 1,
                    (int index) {
                      final int stepValue = kMinSemitones + index;
                      final bool active = stepValue == semitones;
                      final bool inRange = (semitones > 0 &&
                              stepValue > 0 &&
                              stepValue <= semitones) ||
                          (semitones < 0 &&
                              stepValue < 0 &&
                              stepValue >= semitones);
                      return Expanded(
                        child: Container(
                          height: active ? 12 : 7,
                          margin: const EdgeInsets.symmetric(horizontal: 1.5),
                          decoration: BoxDecoration(
                            color: active
                                ? kFocusCyan
                                : inRange
                                    ? kSelectedBorder
                                    : stepValue == 0
                                        ? kTextMuted
                                        : kHudBorder,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),

                Row(
                  children: <Widget>[
                    Expanded(
                      child: TvFocusButton(
                        label: '-1 st',
                        compact: true,
                        onPressed: semitones > kMinSemitones
                            ? () => _stepPitch(-1)
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TvFocusButton(
                        label: '0 st',
                        compact: true,
                        selected: semitones == 0,
                        onPressed: () => _setPitch(0),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TvFocusButton(
                        label: '+1 st',
                        compact: true,
                        onPressed: semitones < kMaxSemitones
                            ? () => _stepPitch(1)
                            : null,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Tempo card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: kStageBackground,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kHudBorder, width: 1.2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  'TEMPO SPEED',
                  style: TextStyle(
                    color: kTextMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${tempo.toStringAsFixed(2)}x',
                  style: const TextStyle(
                    color: kTextPrimary,
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      TvFocusButton(
                        label: '-0.05x',
                        compact: true,
                        onPressed: tempo > kMinTempo
                            ? () => _stepTempo(-kTempoStep)
                            : null,
                      ),
                      const SizedBox(width: 8),
                      TvFocusButton(
                        label: '1.00x',
                        compact: true,
                        selected: (tempo - 1.0).abs() < 0.005,
                        onPressed: () => _setTempo(1.0),
                      ),
                      const SizedBox(width: 8),
                      TvFocusButton(
                        label: '+0.05x',
                        compact: true,
                        onPressed: tempo < kMaxTempo
                            ? () => _stepTempo(kTempoStep)
                            : null,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          TvFocusButton(
            label: 'Reset Key & Tempo',
            icon: Icons.restart_alt,
            compact: true,
            onPressed: () async {
              await ref
                  .read(stageControllerProvider.notifier)
                  .resetKeyAndTempo();
              widget.onToast?.call('DSP reset (0 st • 1.00x)');
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAudioTab(StageState state) {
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

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: kStageBackground,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kHudBorder, width: 1.2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  'STREAM TELEMETRY',
                  style: TextStyle(
                    color: kFocusCyan,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 10),
                _TelemetryRow(label: 'Source Mode', value: mode),
                _TelemetryRow(label: 'Video Cap', value: '<= 1080p30'),
                _TelemetryRow(label: 'Active Video', value: resolution),
                _TelemetryRow(
                  label: 'Video Codec',
                  value: resolved?.videoCodec ?? '--',
                ),
                _TelemetryRow(
                  label: 'Audio Codec',
                  value: resolved?.audioCodec ?? '--',
                ),
                _TelemetryRow(label: 'Audio Bitrate', value: audioBitrate),
              ],
            ),
          ),
          const SizedBox(height: 12),

          TvFocusCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            selected: state.showQrBadge,
            onPressed: () {
              ref.read(stageControllerProvider.notifier).toggleQrBadge();
              final bool next =
                  ref.read(stageControllerProvider).showQrBadge;
              widget.onToast?.call(
                next ? 'Corner QR badge: ON' : 'Corner QR badge: OFF',
              );
            },
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.qr_code_2,
                  color: state.showQrBadge ? kFocusCyan : kTextMuted,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Corner QR Badge: ${state.showQrBadge ? 'ON' : 'OFF'}',
                    style: const TextStyle(
                      color: kTextPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          _RoadmapCard(
            milestone: 'MILESTONE 4',
            title: 'Vocal Cut ("Any Song" Mode)',
            description:
                'Center-channel L - R vocal removal & synced LRCLIB lyrics.',
          ),
          const SizedBox(height: 8),
          _RoadmapCard(
            milestone: 'MILESTONE 5',
            title: 'A/V Sync Offset & Soundboard',
            description:
                'Manual -250..+250ms sync slider & low-latency SoundPool SFX.',
          ),
        ],
      ),
    );
  }
}

class _QueueItemTile extends StatelessWidget {
  const _QueueItemTile({
    required this.item,
    required this.badgeText,
    required this.badgeColor,
    this.embedded = false,
  });

  final QueueItem item;
  final String badgeText;
  final Color badgeColor;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final Widget content = Row(
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 64,
            height: 36,
            child: Image.network(
              item.thumbnailUrl,
              cacheWidth: kThumbnailCacheWidth,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const ColoredBox(
                color: Color(0xFF21262D),
                child: Icon(Icons.music_note, color: kTextMuted, size: 18),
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
                style: const TextStyle(
                  color: kTextPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${item.singerName}  •  ${formatDurationSec(item.durationSec)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kTextMuted, fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: kHudSurfaceElevated,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: badgeColor, width: 1.0),
          ),
          child: Text(
            badgeText,
            style: TextStyle(
              color: badgeColor,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );

    if (embedded) return content;

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: kStageBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kSelectedBorder, width: 1.2),
      ),
      child: content,
    );
  }
}

class _TelemetryRow extends StatelessWidget {
  const _TelemetryRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(color: kTextMuted, fontSize: 12),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: kTextPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoadmapCard extends StatelessWidget {
  const _RoadmapCard({
    required this.milestone,
    required this.title,
    required this.description,
  });

  final String milestone;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: kStageBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kHudBorder, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            milestone,
            style: const TextStyle(
              color: kTextMuted,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            title,
            style: const TextStyle(
              color: kTextPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            description,
            style: const TextStyle(
              color: kTextMuted,
              fontSize: 11,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}
