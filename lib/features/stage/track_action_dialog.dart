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

  return showInstantTvDialog<TrackPickAction>(
    context: context,
    barrierColor: const Color(0xBD000000),
    builder: (BuildContext dialogContext) {
      return Theme(
        data: theme.toThemeData(),
        child: Dialog(
          backgroundColor: theme.hudSurfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: theme.hudBorderStrong, width: 1.5),
          ),
          child: SizedBox(
            width: 420,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 108,
                          height: 61,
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
                  const SizedBox(height: 18),
                  TvFocusButton(
                    label: 'Play Now',
                    subtitle: 'Start immediately on the TV stage',
                    icon: Icons.play_arrow_rounded,
                    variant: isIdle
                        ? TvButtonVariant.primary
                        : TvButtonVariant.secondary,
                    autofocus: isIdle,
                    selected: isIdle,
                    expand: true,
                    onPressed: () => Navigator.of(dialogContext)
                        .pop(TrackPickAction.playNow),
                  ),
                  const SizedBox(height: 8),
                  TvFocusButton(
                    label: 'Add to Queue',
                    subtitle: 'Place at the end of Up Next',
                    icon: Icons.queue_music_rounded,
                    variant: !isIdle
                        ? TvButtonVariant.primary
                        : TvButtonVariant.secondary,
                    autofocus: !isIdle,
                    selected: !isIdle,
                    expand: true,
                    onPressed: () => Navigator.of(dialogContext)
                        .pop(TrackPickAction.addToQueue),
                  ),
                  const SizedBox(height: 8),
                  TvFocusButton(
                    label: 'Play Next',
                    subtitle: 'Sing right after the current track',
                    icon: Icons.playlist_play_rounded,
                    variant: TvButtonVariant.secondary,
                    expand: true,
                    onPressed: () => Navigator.of(dialogContext)
                        .pop(TrackPickAction.playNext),
                  ),
                  const SizedBox(height: 8),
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
      );
    },
  );
}
