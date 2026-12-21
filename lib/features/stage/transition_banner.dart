import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../queue/queue_models.dart';

/// Full-width smart outro countdown banner rendered inside 48x27dp overscan
/// bounds without blur or Opacity layers.
class TransitionBanner extends StatelessWidget {
  const TransitionBanner({
    super.key,
    required this.transition,
    required this.hudVisible,
  });

  final OutroTransition transition;
  final bool hudVisible;

  @override
  Widget build(BuildContext context) {
    final QueueItem next = transition.nextTrack;
    final String bannerText =
        'UP NEXT: ${next.singerName} — ${next.title} | Key: ${formatKeyShort(next.semitoneOffset)}';

    return Positioned(
      top: hudVisible ? 96.0 : kOverscanVertical,
      left: kOverscanHorizontal,
      right: kOverscanHorizontal,
      child: IgnorePointer(
        child: ExcludeFocus(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              decoration: BoxDecoration(
                color: kStageSurfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: kFocusCyan, width: 2.0),
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(width: 5, color: kFocusCyan),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 13,
                        ),
                        child: Row(
                          children: <Widget>[
                            const Icon(
                              Icons.skip_next_rounded,
                              color: kFocusCyan,
                              size: 28,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                bannerText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: kTextPrimary,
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
                                color: kFocusSurface,
                                borderRadius: BorderRadius.circular(10),
                                border:
                                    Border.all(color: kFocusCyan, width: 1.5),
                              ),
                              child: Text(
                                '${transition.remainingSeconds}s',
                                style: const TextStyle(
                                  color: kFocusCyan,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: <FontFeature>[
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
