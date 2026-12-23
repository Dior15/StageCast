import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../core/tv_motion.dart';
import '../../core/tv_ui_scale_box.dart';
import '../queue/queue_models.dart';

/// Full-width smart outro countdown banner rendered inside 48x27dp overscan
/// bounds without blur or Opacity layers.
class TransitionBanner extends StatelessWidget {
  const TransitionBanner({
    super.key,
    required this.transition,
    required this.hudVisible,
    this.uiScale = 1.0,
  });

  final OutroTransition transition;
  final bool hudVisible;
  final double uiScale;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final EdgeInsets overscan = tvOverscanPadding(uiScale);
    final QueueItem next = transition.nextTrack;
    final String bannerText =
        'UP NEXT: ${next.singerName} — ${next.title} | Key: ${formatKeyShort(next.semitoneOffset)}';

    return AnimatedPositioned(
      duration: tvMotionDuration(
        context,
        kTvMotionStandard,
        type: TvMotionScaleType.transition,
      ),
      curve: kTvCurveEnter,
      top: hudVisible ? overscan.top + 69.0 : overscan.top,
      left: overscan.left,
      right: overscan.right,
      child: IgnorePointer(
        child: ExcludeFocus(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              decoration: BoxDecoration(
                color: theme.stageSurfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: theme.focusAccent, width: 2.0),
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(width: 5, color: theme.focusAccent),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 13,
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.skip_next_rounded,
                              color: theme.focusAccent,
                              size: 28,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                bannerText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: theme.textPrimary,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.15,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 13,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: theme.focusSurface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: theme.focusAccent,
                                  width: 1.5,
                                ),
                              ),
                              child: Text(
                                '${transition.remainingSeconds}s',
                                style: TextStyle(
                                  color: theme.focusAccent,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
