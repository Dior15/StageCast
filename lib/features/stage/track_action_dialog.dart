import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_dialog.dart';
import '../../core/tv_focus_button.dart';
import '../../data/youtube/stream_extractor.dart';

/// Action chosen by the user from the 10-foot track picker dialog.
enum TrackPickAction { playNow, addToQueue, playNext }

/// Displays the shared 420dp 10-foot TV action dialog (`Play Now`,
/// `Add to Queue`, `Play Next`, `Cancel`) using zero `BackdropFilter` or
/// `Opacity` layers and capping thumbnail decoding to [kThumbnailCacheWidth].
Future<TrackPickAction?> showTrackActionDialog(
  BuildContext context, {
  required YoutubeTrack track,
  required bool isIdle,
}) {
  final StageTheme theme = StageTheme.of(context);

  return showTvDialog<TrackPickAction>(
    context: context,
    barrierColor: const Color(0xBD000000),
    builder: (BuildContext dialogContext) {
      final bool compactViewport = MediaQuery.sizeOf(dialogContext).height < 460;
      final double dialogGap = compactViewport ? 6 : 8;
      final double sectionGap = compactViewport ? 12 : 18;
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
            width: 420,
            child: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.all(compactViewport ? 14 : 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: compactViewport ? 90 : 108,
                            height: compactViewport ? 50 : 61,
                            child: Image.network(
                              track.thumbnailUrl,
                              cacheWidth: kThumbnailCacheWidth,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => ColoredBox(
                                color: theme.thumbnailFallbackColor,
                                child: Icon(
                                  Icons.music_note_rounded,
                                  color: theme.textMuted,
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                track.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: theme.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${track.channelName}  •  ${formatDurationSec(track.durationSec)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: theme.textSecondary,
                                  fontSize: 12.5,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: sectionGap),
                    TvFocusButton(
                      label: 'Play Now',
                      subtitle: 'Start immediately on the TV stage',
                      icon: Icons.play_arrow_rounded,
                      variant: isIdle
                          ? TvButtonVariant.primary
                          : TvButtonVariant.secondary,
                      autofocus: isIdle,
                      selected: isIdle,
                      compact: compactViewport,
                      expand: true,
                      onPressed: () => popTvDialogInstant<TrackPickAction>(
                        dialogContext,
                        TrackPickAction.playNow,
                      ),
                    ),
                    SizedBox(height: dialogGap),
                    TvFocusButton(
                      label: 'Add to Queue',
                      subtitle: 'Place at the end of Up Next',
                      icon: Icons.queue_music_rounded,
                      variant: !isIdle
                          ? TvButtonVariant.primary
                          : TvButtonVariant.secondary,
                      autofocus: !isIdle,
                      selected: !isIdle,
                      compact: compactViewport,
                      expand: true,
                      onPressed: () => Navigator.of(dialogContext)
                          .pop(TrackPickAction.addToQueue),
                    ),
                    SizedBox(height: dialogGap),
                    TvFocusButton(
                      label: 'Play Next',
                      subtitle: 'Sing right after the current track',
                      icon: Icons.playlist_play_rounded,
                      variant: TvButtonVariant.secondary,
                      compact: compactViewport,
                      expand: true,
                      onPressed: () => Navigator.of(dialogContext)
                          .pop(TrackPickAction.playNext),
                    ),
                    SizedBox(height: dialogGap),
                    TvFocusButton(
                      label: 'Cancel',
                      variant: TvButtonVariant.subtle,
                      compact: true,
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
}
