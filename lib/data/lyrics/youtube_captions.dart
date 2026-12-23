import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../features/settings/app_settings.dart';
import '../../features/settings/settings_controller.dart';
import '../youtube/stream_extractor.dart';
import 'lrclib_client.dart';

/// Hard limits to protect 2 GB RAM Google TV dongles from oversized payloads.
const int kMaxCaptionBytes = 512 * 1024; // 512 KB
const int kMaxCaptionLines = 2000;
const int kMaxCaptionRedirects = 2;

const List<String> _kAllowedCaptionHostSuffixes = <String>[
  'youtube.com',
  'googlevideo.com',
  'googleusercontent.com',
  'ytimg.com',
];

final RegExp _kCueTimePattern = RegExp(
  r'(?:(\d{1,2}):)?(\d{2}):(\d{2})[.,](\d{1,3})\s*-->\s*(?:(\d{1,2}):)?(\d{2}):(\d{2})[.,](\d{1,3})',
);
final RegExp _kVttInlineTimestampPattern = RegExp(
  r'<(?:(\d{1,2}):)?(\d{2}):(\d{2})[.,](\d{1,3})>',
);
final RegExp _kTimedTextXmlPattern = RegExp(
  r'<text\b([^>]*)>([\s\S]*?)</text>',
  caseSensitive: false,
);
final RegExp _kSrv3ParagraphPattern = RegExp(
  r'<p\b([^>]*\bt="\d+"[^>]*)>([\s\S]*?)</p>',
  caseSensitive: false,
);
final RegExp _kSrv3SpanPattern = RegExp(
  r'<(s|span)\b([^>]*)>([\s\S]*?)</\1>',
  caseSensitive: false,
);
final RegExp _kTtmlParagraphPattern = RegExp(
  r'<p\b([^>]*)>([\s\S]*?)</p>',
  caseSensitive: false,
);
final RegExp _kStartAttrPattern = RegExp(
  r'\bstart="([0-9.]+)"',
  caseSensitive: false,
);
final RegExp _kDurAttrPattern = RegExp(
  r'\bdur="([0-9.]+)"',
  caseSensitive: false,
);
final RegExp _kBeginAttrPattern = RegExp(
  r'\bbegin="([^"]+)"',
  caseSensitive: false,
);
final RegExp _kEndAttrPattern = RegExp(
  r'\bend="([^"]+)"',
  caseSensitive: false,
);
final RegExp _kTAttrPattern = RegExp(
  r'\bt="(\d+)"',
  caseSensitive: false,
);
final RegExp _kDAttrPattern = RegExp(
  r'\bd="(\d+)"',
  caseSensitive: false,
);
/// Minimum silent break duration (ms) before emitting an empty pause marker
/// so mid-song breaks show ♪ ♪ ♪ + full 3-2-1 countdown without flickering
/// on short adlib gaps.
const int _kInstrumentalBreakMinMs = 3500;

final RegExp _kHtmlTagPattern = RegExp(r'<[^>]+>');
final RegExp _kBrTagPattern = RegExp(r'<br\s*/?>', caseSensitive: false);
final RegExp _kWhitespacePattern = RegExp(r'\s+');
final RegExp _kNumericEntityPattern = RegExp(r'&#(x?[0-9a-fA-F]+);');
final RegExp _kWordCharPattern = RegExp(r'[\p{L}\p{N}]', unicode: true);
final RegExp _kMusicalSymbolPattern = RegExp(
  r'[\u2669-\u266C\u{1F3B5}\u{1F3B6}\u{1F3BC}]',
  unicode: true,
);
final RegExp _kChevronMarkerPattern = RegExp(r'>{2,}');
final RegExp _kLeadingDashPattern = RegExp(r'^[-–—]+\s+');
final RegExp _kSpeakerPrefixPattern = RegExp(
  r'^(?:verse|chorus|pre-?chorus|post-?chorus|bridge|intro|outro|hook|refrain|interlude|solo|instrumental|break|rap|ad-?lib|singer|speaker|vocalist|vocals?|lead(?:\s+vocals?)?|back(?:ing|ground)(?:\s+vocals?)?|male(?:\s+(?:singer|vocal|vocals|voice))?|female(?:\s+(?:singer|vocal|vocals|voice))?|man|woman|men|women|crowd|audience|announcer|narrator|voice|both|all|duet|choir)(?:\s+#?\d+)?\s*:\s*',
  caseSensitive: false,
);
final RegExp _kLeadingOrphanPunctPattern = RegExp(r'^[,;:]+\s*');
final RegExp _kSpaceBeforeAttachPunctPattern = RegExp(r' +([,.!?;:])');

const Set<String> _kAttachPunctuation = <String>{',', '.', '!', '?', ';', ':'};

class _TimedSegment {
  const _TimedSegment({
    required this.text,
    required this.startMs,
    required this.endMs,
  });

  final String text;
  final int startMs;
  final int endMs;
}

class _CleanedWordResult {
  const _CleanedWordResult({
    required this.words,
    required this.text,
  });

  static const _CleanedWordResult empty = _CleanedWordResult(
    words: <LyricWord>[],
    text: '',
  );

  final List<LyricWord> words;
  final String text;

  bool get isEmpty => words.isEmpty;
}

typedef _StrippedCue = ({int startMs, int? endMs});

class _ParsedCaptionResult {
  const _ParsedCaptionResult({
    required this.lines,
    required this.strippedCues,
  });

  final List<LyricLine> lines;
  final List<_StrippedCue> strippedCues;
}

/// Returns true only for HTTPS URLs without userinfo targeting an allowlisted
/// YouTube/Google caption host (blocks plain HTTP, LAN IPs, and arbitrary hosts).
@visibleForTesting
bool isAllowedCaptionUrl(String rawUrl) {
  final String trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return false;
  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  return _isAllowedCaptionUri(uri);
}

bool _isAllowedCaptionUri(Uri uri) {
  if (uri.scheme.toLowerCase() != 'https') return false;
  if (uri.userInfo.isNotEmpty) return false;
  final String host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  for (final String suffix in _kAllowedCaptionHostSuffixes) {
    if (host == suffix || host.endsWith('.$suffix')) {
      return true;
    }
  }
  return false;
}

/// Picks the best YouTube caption track:
/// 1. Only considers HTTPS URLs on allowlisted YouTube/Google hosts.
/// 2. Optionally excludes auto-generated captions when [allowAutoGenerated] is false.
/// 3. Prefer manual (non-auto-generated) captions over auto-generated ones.
/// 4. Prefer [preferredLanguage] (`en` default; `'any'` skips language bias;
///    `'fil'` matches both `fil` and `tl`).
/// 5. Prefer supported formats (`vtt`, `srt`, `srv3`, `ttml`, `json3`, `xml`, `srv1`).
SubtitleCandidate? selectBestSubtitleTrack(
  List<SubtitleCandidate> subtitles, {
  bool allowAutoGenerated = true,
  String preferredLanguage = 'en',
}) {
  final List<SubtitleCandidate> valid = subtitles
      .where(
        (SubtitleCandidate s) =>
            isAllowedCaptionUrl(s.url) &&
            (allowAutoGenerated || !s.isAutoGenerated),
      )
      .toList(growable: false);
  if (valid.isEmpty) return null;

  final String pref = preferredLanguage.trim().toLowerCase();

  int languageScore(String rawTag) {
    if (pref.isEmpty || pref == 'any') return 0;
    final String lang = rawTag.trim().toLowerCase();
    if (lang.isEmpty) return 0;
    if (pref == 'fil') {
      if (lang == 'fil' || lang == 'tl') return 50;
      if (lang.startsWith('fil-') ||
          lang.startsWith('fil_') ||
          lang.startsWith('tl-') ||
          lang.startsWith('tl_')) {
        return 45;
      }
      return 0;
    }
    if (lang == pref) return 50;
    if (lang.startsWith('$pref-') || lang.startsWith('${pref}_')) return 45;
    return 0;
  }

  int score(SubtitleCandidate s) {
    int points = 0;
    if (!s.isAutoGenerated) points += 100;
    points += languageScore(s.languageTag);
    switch (s.extension.trim().toLowerCase()) {
      case 'vtt':
        points += 20;
      case 'srt':
        points += 18;
      case 'srv3':
        points += 16;
      case 'ttml':
        points += 15;
      case 'json3':
        points += 14;
      case 'xml':
      case 'srv1':
        points += 12;
      default:
        break;
    }
    return points;
  }

  SubtitleCandidate best = valid.first;
  int bestScore = score(best);
  for (int i = 1; i < valid.length; i++) {
    final int candidateScore = score(valid[i]);
    if (candidateScore > bestScore) {
      best = valid[i];
      bestScore = candidateScore;
    }
  }
  return best;
}

/// Parses YouTube caption payloads (WebVTT, SRT, `srv3`, `json3`, TTML, or
/// timedtext XML) into chronologically sorted [LyricLine] entries preserving
/// cue end times and per-word timestamps when present.
///
/// Rejects payloads larger than [kMaxCaptionBytes] and caps output at
/// [kMaxCaptionLines].
List<LyricLine> parseYouTubeCaptions(
  String raw, {
  String extension = '',
}) {
  if (raw.length > kMaxCaptionBytes) return const <LyricLine>[];

  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return const <LyricLine>[];

  final String ext = extension.trim().toLowerCase();
  _ParsedCaptionResult parsed;

  if (ext == 'json3' ||
      (trimmed.startsWith('{') && trimmed.contains('"events"'))) {
    parsed = _parseJson3(trimmed);
  } else if (ext == 'vtt' ||
      ext == 'srt' ||
      trimmed.startsWith('WEBVTT') ||
      _kCueTimePattern.hasMatch(trimmed)) {
    parsed = _parseVttOrSrt(trimmed);
  } else if (ext == 'srv3' || _kSrv3ParagraphPattern.hasMatch(trimmed)) {
    parsed = _parseSrv3(trimmed);
  } else if (trimmed.contains('<text')) {
    parsed = _parseTimedTextXml(trimmed);
  } else if (trimmed.contains('<p')) {
    parsed = _parseTtml(trimmed);
  } else {
    parsed = const _ParsedCaptionResult(
      lines: <LyricLine>[],
      strippedCues: <_StrippedCue>[],
    );
  }

  if (parsed.lines.isEmpty && parsed.strippedCues.isEmpty) {
    if (_kSrv3ParagraphPattern.hasMatch(trimmed)) {
      parsed = _parseSrv3(trimmed);
    } else if (trimmed.contains('<text')) {
      parsed = _parseTimedTextXml(trimmed);
    } else if (trimmed.contains('<p')) {
      parsed = _parseTtml(trimmed);
    }
  }

  final List<LyricLine> lines = parsed.lines;
  if (lines.isEmpty) return const <LyricLine>[];

  lines.sort((LyricLine a, LyricLine b) => a.timestampMs.compareTo(b.timestampMs));

  // Deduplicate consecutive identical lines (common in rolling auto-captions),
  // preferring a word-timed entry over a plain cue when text matches.
  final List<LyricLine> deduped = <LyricLine>[];
  for (final LyricLine line in lines) {
    if (deduped.isNotEmpty && deduped.last.text == line.text) {
      if (deduped.last.words.isEmpty && line.words.isNotEmpty) {
        deduped[deduped.length - 1] = line;
      }
      continue;
    }
    deduped.add(line);
    if (deduped.length >= kMaxCaptionLines) {
      break;
    }
  }

  final List<_StrippedCue> strippedCues = parsed.strippedCues;
  if (strippedCues.isEmpty || deduped.isEmpty) {
    return List<LyricLine>.unmodifiable(deduped);
  }

  strippedCues.sort(
    (_StrippedCue a, _StrippedCue b) => a.startMs.compareTo(b.startMs),
  );

  final List<LyricLine> finalLines = <LyricLine>[];
  int scCursor = 0;
  for (int i = 0; i < deduped.length; i++) {
    final LyricLine current = deduped[i];
    finalLines.add(current);
    if (finalLines.length >= kMaxCaptionLines) {
      break;
    }

    while (scCursor < strippedCues.length &&
        strippedCues[scCursor].startMs <= current.timestampMs) {
      scCursor++;
    }
    if (scCursor >= strippedCues.length) continue;

    final _StrippedCue sc = strippedCues[scCursor];
    if (i + 1 < deduped.length) {
      final LyricLine next = deduped[i + 1];
      if (sc.startMs < next.timestampMs) {
        final int breakStartMs =
            math.max(sc.startMs, current.endTimestampMs ?? sc.startMs);
        if (next.timestampMs - breakStartMs >= _kInstrumentalBreakMinMs &&
            finalLines.length < kMaxCaptionLines) {
          finalLines.add(LyricLine(timestampMs: breakStartMs, text: ''));
        }
      }
    } else {
      final int breakStartMs =
          math.max(sc.startMs, current.endTimestampMs ?? sc.startMs);
      if ((sc.endMs == null || sc.endMs! > breakStartMs) &&
          finalLines.length < kMaxCaptionLines) {
        finalLines.add(LyricLine(timestampMs: breakStartMs, text: ''));
      }
    }
  }

  return List<LyricLine>.unmodifiable(finalLines);
}

_ParsedCaptionResult _parseVttOrSrt(String raw) {
  final List<String> rows = raw.split(RegExp(r'\r?\n'));
  final List<LyricLine> result = <LyricLine>[];
  final List<_StrippedCue> strippedCues = <_StrippedCue>[];

  int i = 0;
  while (i < rows.length && result.length < kMaxCaptionLines) {
    final RegExpMatch? match = _kCueTimePattern.firstMatch(rows[i]);
    if (match == null) {
      i++;
      continue;
    }
    final int startMs = _timestampToMs(
      hours: match.group(1),
      minutes: match.group(2),
      seconds: match.group(3),
      millis: match.group(4),
    );
    final int endMs = _timestampToMs(
      hours: match.group(5),
      minutes: match.group(6),
      seconds: match.group(7),
      millis: match.group(8),
    );
    final int? cueEndMs = endMs > startMs ? endMs : null;
    i++;

    final StringBuffer buffer = StringBuffer();
    while (i < rows.length && rows[i].trim().isNotEmpty) {
      if (buffer.isNotEmpty) buffer.write(' ');
      buffer.write(rows[i].trim());
      i++;
    }

    final String rawCueBody = buffer.toString();
    final List<RegExpMatch> inlineMatches =
        _kVttInlineTimestampPattern.allMatches(rawCueBody).toList(growable: false);

    if (inlineMatches.isNotEmpty) {
      final LyricLine? wordLine = _buildVttWordTimedLine(
        rawCueBody: rawCueBody,
        inlineMatches: inlineMatches,
        cueStartMs: startMs,
        cueEndMs: cueEndMs,
        strippedCues: strippedCues,
      );
      if (wordLine != null) {
        result.add(wordLine);
      }
      continue;
    }

    final String decoded = _cleanCaptionSegment(rawCueBody).trim();
    if (decoded.isEmpty) continue;
    final String cleaned = _cleanDecodedCaptionText(decoded);
    if (cleaned.isNotEmpty) {
      result.add(
        LyricLine(
          timestampMs: startMs,
          endTimestampMs: cueEndMs,
          text: cleaned,
        ),
      );
    } else {
      strippedCues.add((startMs: startMs, endMs: cueEndMs));
    }
  }
  return _ParsedCaptionResult(lines: result, strippedCues: strippedCues);
}

LyricLine? _buildVttWordTimedLine({
  required String rawCueBody,
  required List<RegExpMatch> inlineMatches,
  required int cueStartMs,
  required int? cueEndMs,
  required List<_StrippedCue> strippedCues,
}) {
  final List<({String text, int startMs})> segments =
      <({String text, int startMs})>[];

  final String head =
      _cleanCaptionSegment(rawCueBody.substring(0, inlineMatches.first.start));
  if (head.trim().isNotEmpty) {
    segments.add((text: head, startMs: cueStartMs));
  }

  for (int i = 0; i < inlineMatches.length; i++) {
    final RegExpMatch m = inlineMatches[i];
    final int tagMs = _timestampToMs(
      hours: m.group(1),
      minutes: m.group(2),
      seconds: m.group(3),
      millis: m.group(4),
    );
    final int nextStart = i + 1 < inlineMatches.length
        ? inlineMatches[i + 1].start
        : rawCueBody.length;
    final String segText =
        _cleanCaptionSegment(rawCueBody.substring(m.end, nextStart));
    if (segText.trim().isEmpty) continue;
    segments.add((text: segText, startMs: tagMs));
  }

  if (segments.isEmpty) return null;

  return _buildWordTimedLine(
    segments,
    cueStartMs: cueStartMs,
    cueEndMs: cueEndMs,
    strippedCues: strippedCues,
  );
}

_ParsedCaptionResult _parseSrv3(String raw) {
  final List<LyricLine> result = <LyricLine>[];
  final List<_StrippedCue> strippedCues = <_StrippedCue>[];
  for (final RegExpMatch match in _kSrv3ParagraphPattern.allMatches(raw)) {
    if (result.length >= kMaxCaptionLines) break;
    final String attrs = match.group(1) ?? '';
    final String inner = match.group(2) ?? '';
    final int? lineStartMs =
        int.tryParse(_kTAttrPattern.firstMatch(attrs)?.group(1) ?? '');
    if (lineStartMs == null || lineStartMs < 0) continue;
    final int? durMs =
        int.tryParse(_kDAttrPattern.firstMatch(attrs)?.group(1) ?? '');
    final int? lineEndMs =
        (durMs != null && durMs > 0) ? lineStartMs + durMs : null;

    final List<RegExpMatch> spanMatches =
        _kSrv3SpanPattern.allMatches(inner).toList(growable: false);
    if (spanMatches.isNotEmpty) {
      final List<({String text, int startMs})> segments =
          <({String text, int startMs})>[];
      for (final RegExpMatch sm in spanMatches) {
        final String spanAttrs = sm.group(2) ?? '';
        final int offsetMs =
            int.tryParse(_kTAttrPattern.firstMatch(spanAttrs)?.group(1) ?? '') ??
                0;
        final String segText = _cleanCaptionSegment(sm.group(3) ?? '');
        if (segText.trim().isEmpty) continue;
        segments.add((
          text: segText,
          startMs: math.max(0, lineStartMs + offsetMs),
        ));
      }

      if (segments.isNotEmpty) {
        final LyricLine? line = _buildWordTimedLine(
          segments,
          cueStartMs: lineStartMs,
          cueEndMs: lineEndMs,
          strippedCues: strippedCues,
        );
        if (line != null) {
          result.add(line);
        }
        continue;
      }
    }

    final String decoded = _cleanCaptionSegment(inner).trim();
    if (decoded.isEmpty) continue;
    final String cleaned = _cleanDecodedCaptionText(decoded);
    if (cleaned.isNotEmpty) {
      result.add(
        LyricLine(
          timestampMs: lineStartMs,
          endTimestampMs: lineEndMs,
          text: cleaned,
        ),
      );
    } else {
      strippedCues.add((startMs: lineStartMs, endMs: lineEndMs));
    }
  }
  return _ParsedCaptionResult(lines: result, strippedCues: strippedCues);
}

_ParsedCaptionResult _parseJson3(String raw) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const _ParsedCaptionResult(
      lines: <LyricLine>[],
      strippedCues: <_StrippedCue>[],
    );
  }
  if (decoded is! Map<String, dynamic>) {
    return const _ParsedCaptionResult(
      lines: <LyricLine>[],
      strippedCues: <_StrippedCue>[],
    );
  }
  final Object? eventsObj = decoded['events'];
  if (eventsObj is! List<dynamic>) {
    return const _ParsedCaptionResult(
      lines: <LyricLine>[],
      strippedCues: <_StrippedCue>[],
    );
  }

  final List<LyricLine> result = <LyricLine>[];
  final List<_StrippedCue> strippedCues = <_StrippedCue>[];
  for (final dynamic event in eventsObj) {
    if (result.length >= kMaxCaptionLines) break;
    if (event is! Map<String, dynamic>) continue;
    final num? startNum = event['tStartMs'] as num?;
    if (startNum == null || !startNum.isFinite || startNum < 0) continue;
    final int lineStartMs = startNum.round();

    final num? durNum = event['dDurationMs'] as num?;
    final int? lineEndMs = (durNum != null && durNum.isFinite && durNum > 0)
        ? lineStartMs + durNum.round()
        : null;

    final Object? segsObj = event['segs'];
    if (segsObj is! List<dynamic> || segsObj.isEmpty) continue;

    final List<({String text, int startMs})> segments =
        <({String text, int startMs})>[];
    bool hasAnyOffset = false;

    for (final dynamic seg in segsObj) {
      if (seg is! Map<String, dynamic>) continue;
      final String? utf8Raw = seg['utf8'] as String?;
      if (utf8Raw == null) continue;
      final String cleaned = utf8Raw
          .replaceAll('\r', ' ')
          .replaceAll('\n', ' ')
          .replaceAll(_kWhitespacePattern, ' ');
      if (cleaned.trim().isEmpty) continue;

      final num? offsetNum = seg['tOffsetMs'] as num?;
      final int offsetMs =
          (offsetNum != null && offsetNum.isFinite && offsetNum >= 0)
              ? offsetNum.round()
              : 0;
      if (offsetNum != null) hasAnyOffset = true;
      segments.add((text: cleaned, startMs: lineStartMs + offsetMs));
    }

    if (segments.isEmpty) continue;

    if (hasAnyOffset || segments.length > 1) {
      final LyricLine? line = _buildWordTimedLine(
        segments,
        cueStartMs: lineStartMs,
        cueEndMs: lineEndMs,
        strippedCues: strippedCues,
      );
      if (line != null) {
        result.add(line);
      }
    } else {
      final String cleaned = _cleanDecodedCaptionText(segments.first.text);
      if (cleaned.isNotEmpty) {
        result.add(
          LyricLine(
            timestampMs: lineStartMs,
            endTimestampMs: lineEndMs,
            text: cleaned,
          ),
        );
      } else {
        strippedCues.add((startMs: lineStartMs, endMs: lineEndMs));
      }
    }
  }
  return _ParsedCaptionResult(lines: result, strippedCues: strippedCues);
}

LyricLine? _buildWordTimedLine(
  List<({String text, int startMs})> rawSegments, {
  required int cueStartMs,
  required int? cueEndMs,
  required List<_StrippedCue> strippedCues,
}) {
  if (rawSegments.isEmpty) return null;

  // Compute each raw segment's [startMs, endMs) BEFORE stripping annotations
  // so removing trailing adlibs/[Music] never stretches the preceding sung word.
  final List<_TimedSegment> timedSegments = <_TimedSegment>[];
  for (int i = 0; i < rawSegments.length; i++) {
    final int wordStart = rawSegments[i].startMs;
    final int wordEnd;
    if (i + 1 < rawSegments.length) {
      wordEnd = math.max(wordStart, rawSegments[i + 1].startMs);
    } else if (cueEndMs != null && cueEndMs > wordStart) {
      wordEnd = cueEndMs;
    } else {
      wordEnd = wordStart + 350;
    }
    timedSegments.add(
      _TimedSegment(
        text: rawSegments[i].text,
        startMs: wordStart,
        endMs: wordEnd,
      ),
    );
  }

  final _CleanedWordResult cleaned = _cleanTimedSegments(timedSegments);
  if (cleaned.isEmpty) {
    strippedCues.add((startMs: cueStartMs, endMs: cueEndMs));
    return null;
  }

  final int effectiveStartMs = cleaned.words.first.startMs;
  final int effectiveEndMs = cleaned.words.last.endMs;
  if (effectiveStartMs - cueStartMs >= _kInstrumentalBreakMinMs) {
    strippedCues.add((startMs: cueStartMs, endMs: effectiveStartMs));
  }

  return LyricLine(
    timestampMs: effectiveStartMs,
    endTimestampMs: effectiveEndMs,
    text: cleaned.text,
    words: cleaned.words,
  );
}

_ParsedCaptionResult _parseTimedTextXml(String raw) {
  final List<LyricLine> result = <LyricLine>[];
  final List<_StrippedCue> strippedCues = <_StrippedCue>[];
  for (final RegExpMatch match in _kTimedTextXmlPattern.allMatches(raw)) {
    if (result.length >= kMaxCaptionLines) break;
    final String attrs = match.group(1) ?? '';
    final double? startSec =
        double.tryParse(_kStartAttrPattern.firstMatch(attrs)?.group(1) ?? '');
    if (startSec == null || !startSec.isFinite || startSec < 0) continue;
    final int startMs = (startSec * 1000).clamp(0.0, 1073741824.0).round();

    int? endMs;
    final double? durSec =
        double.tryParse(_kDurAttrPattern.firstMatch(attrs)?.group(1) ?? '');
    if (durSec != null && durSec.isFinite && durSec > 0) {
      endMs = ((startSec + durSec) * 1000).clamp(0.0, 1073741824.0).round();
    }
    final int? cueEndMs = endMs != null && endMs > startMs ? endMs : null;

    final String decoded = _cleanCaptionSegment(match.group(2) ?? '').trim();
    if (decoded.isEmpty) continue;
    final String cleaned = _cleanDecodedCaptionText(decoded);
    if (cleaned.isNotEmpty) {
      result.add(
        LyricLine(
          timestampMs: startMs,
          endTimestampMs: cueEndMs,
          text: cleaned,
        ),
      );
    } else {
      strippedCues.add((startMs: startMs, endMs: cueEndMs));
    }
  }
  return _ParsedCaptionResult(lines: result, strippedCues: strippedCues);
}

_ParsedCaptionResult _parseTtml(String raw) {
  final List<LyricLine> result = <LyricLine>[];
  final List<_StrippedCue> strippedCues = <_StrippedCue>[];
  for (final RegExpMatch match in _kTtmlParagraphPattern.allMatches(raw)) {
    if (result.length >= kMaxCaptionLines) break;
    final String attrs = match.group(1) ?? '';
    final int? startMs =
        _parseTtmlTime(_kBeginAttrPattern.firstMatch(attrs)?.group(1) ?? '');
    if (startMs == null) continue;

    int? endMs;
    final String? endAttr = _kEndAttrPattern.firstMatch(attrs)?.group(1);
    if (endAttr != null) {
      endMs = _parseTtmlTime(endAttr);
    } else {
      final String? durAttr = _kDurAttrPattern.firstMatch(attrs)?.group(1);
      final int? durMs = durAttr == null ? null : _parseTtmlTime(durAttr);
      if (durMs != null && durMs > 0) {
        endMs = startMs + durMs;
      }
    }
    final int? cueEndMs = endMs != null && endMs > startMs ? endMs : null;

    final String decoded = _cleanCaptionSegment(match.group(2) ?? '').trim();
    if (decoded.isEmpty) continue;
    final String cleaned = _cleanDecodedCaptionText(decoded);
    if (cleaned.isNotEmpty) {
      result.add(
        LyricLine(
          timestampMs: startMs,
          endTimestampMs: cueEndMs,
          text: cleaned,
        ),
      );
    } else {
      strippedCues.add((startMs: startMs, endMs: cueEndMs));
    }
  }
  return _ParsedCaptionResult(lines: result, strippedCues: strippedCues);
}

int? _parseTtmlTime(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.endsWith('s')) {
    final double? secs =
        double.tryParse(trimmed.substring(0, trimmed.length - 1));
    if (secs != null && secs.isFinite && secs >= 0) {
      return (secs * 1000).clamp(0.0, 1073741824.0).round();
    }
    return null;
  }
  final RegExpMatch? m =
      RegExp(r'^(?:(\d{1,2}):)?(\d{2}):(\d{2})(?:[.,](\d{1,3}))?$')
          .firstMatch(trimmed);
  if (m == null) return null;
  return _timestampToMs(
    hours: m.group(1),
    minutes: m.group(2),
    seconds: m.group(3),
    millis: m.group(4),
  );
}

int _timestampToMs({
  String? hours,
  String? minutes,
  String? seconds,
  String? millis,
}) {
  final int h = int.tryParse(hours ?? '') ?? 0;
  final int m = int.tryParse(minutes ?? '') ?? 0;
  final int s = int.tryParse(seconds ?? '') ?? 0;
  int ms = 0;
  if (millis != null && millis.isNotEmpty) {
    if (millis.length == 1) {
      ms = (int.tryParse(millis) ?? 0) * 100;
    } else if (millis.length == 2) {
      ms = (int.tryParse(millis) ?? 0) * 10;
    } else {
      ms = int.tryParse(millis.substring(0, 3)) ?? 0;
    }
  }
  return (((h * 60) + m) * 60 + s) * 1000 + ms;
}

int _matchingBracketCloser(int codeUnit) {
  switch (codeUnit) {
    case 0x28: // (
      return 0x29; // )
    case 0x5B: // [
      return 0x5D; // ]
    case 0x7B: // {
      return 0x7D; // }
    case 0xFF08: // （
      return 0xFF09; // ）
    case 0xFF3B: // ［
      return 0xFF3D; // ］
    case 0x3010: // 【
      return 0x3011; // 】
    case 0x3014: // 〔
      return 0x3015; // 〕
    default:
      return 0;
  }
}

bool _isWordOrAsterisk(String text, int index) {
  if (text.codeUnitAt(index) == 0x2A) return true;
  return _kWordCharPattern.hasMatch(text[index]);
}

({List<bool> removed, bool anyRemoved}) _buildCaptionRemovalMask(String text) {
  final int len = text.length;
  final List<bool> removed = List<bool>.filled(len, false);
  bool anyRemoved = false;

  // Pass 1A: Matched brackets via O(n) stack scanner (handles nested annotations
  // and leaves unmatched brackets intact so real lyrics aren't truncated).
  final List<({int index, int closer})> stack = <({int index, int closer})>[];
  for (int i = 0; i < len; i++) {
    final int cu = text.codeUnitAt(i);
    final int closer = _matchingBracketCloser(cu);
    if (closer != 0) {
      stack.add((index: i, closer: closer));
      continue;
    }
    if (stack.isEmpty) continue;
    for (int s = stack.length - 1; s >= 0; s--) {
      if (stack[s].closer == cu) {
        final int startIdx = stack[s].index;
        for (int k = startIdx; k <= i; k++) {
          removed[k] = true;
        }
        anyRemoved = true;
        stack.removeRange(s, stack.length);
        break;
      }
    }
  }

  // Pass 1B: Boundary-safe *action* / *sound* cues (preserves censored words
  // like f*ck, s**t, *** and expressions like 2 * 3 = 6).
  for (int i = 0; i < len; i++) {
    if (removed[i] || text.codeUnitAt(i) != 0x2A) continue;
    final bool validLeft = i == 0 || !_isWordOrAsterisk(text, i - 1);
    final bool validAfterOpen = i + 1 < len &&
        !removed[i + 1] &&
        text[i + 1].trim().isNotEmpty &&
        text.codeUnitAt(i + 1) != 0x2A;
    if (!validLeft || !validAfterOpen) continue;

    for (int j = i + 2; j < len; j++) {
      if (removed[j] || text.codeUnitAt(j) != 0x2A) continue;
      final bool validBeforeClose = !removed[j - 1] &&
          text[j - 1].trim().isNotEmpty &&
          text.codeUnitAt(j - 1) != 0x2A;
      final bool validRight = j + 1 == len || !_isWordOrAsterisk(text, j + 1);
      if (validBeforeClose && validRight) {
        for (int k = i; k <= j; k++) {
          removed[k] = true;
        }
        anyRemoved = true;
        i = j;
      }
      break;
    }
  }

  // Pass 1C: Musical note symbols.
  for (final RegExpMatch m in _kMusicalSymbolPattern.allMatches(text)) {
    for (int k = m.start; k < m.end; k++) {
      removed[k] = true;
    }
    anyRemoved = true;
  }

  // Pass 1D: Token-bounded broadcast chevrons (>>, >>>).
  for (final RegExpMatch m in _kChevronMarkerPattern.allMatches(text)) {
    final bool leftBound = m.start == 0 ||
        removed[m.start - 1] ||
        text[m.start - 1].trim().isEmpty;
    final bool rightBound =
        m.end == len || removed[m.end] || text[m.end].trim().isEmpty;
    if (leftBound && rightBound) {
      for (int k = m.start; k < m.end; k++) {
        removed[k] = true;
      }
      anyRemoved = true;
    }
  }

  // Pass 2: Iteratively strip leading dashes, speaker/section labels, and
  // orphaned punctuation exposed after a removed leading annotation.
  while (true) {
    int firstIdx = -1;
    bool hadRemovalBeforeFirst = false;
    for (int i = 0; i < len; i++) {
      if (removed[i]) {
        hadRemovalBeforeFirst = true;
        continue;
      }
      if (text[i].trim().isNotEmpty) {
        firstIdx = i;
        break;
      }
    }
    if (firstIdx < 0) break;

    final StringBuffer remBuf = StringBuffer();
    final List<int> origIndices = <int>[];
    for (int i = firstIdx; i < len; i++) {
      if (removed[i]) continue;
      remBuf.writeCharCode(text.codeUnitAt(i));
      origIndices.add(i);
    }
    final String remaining = remBuf.toString();

    final RegExpMatch? match = _kLeadingDashPattern.firstMatch(remaining) ??
        _kSpeakerPrefixPattern.firstMatch(remaining) ??
        (hadRemovalBeforeFirst
            ? _kLeadingOrphanPunctPattern.firstMatch(remaining)
            : null);
    if (match == null || match.end == 0) break;

    for (int k = 0; k < match.end; k++) {
      removed[origIndices[k]] = true;
    }
    anyRemoved = true;
  }

  return (removed: removed, anyRemoved: anyRemoved);
}

_CleanedWordResult _cleanTimedSegments(List<_TimedSegment> rawSegments) {
  if (rawSegments.isEmpty) return _CleanedWordResult.empty;

  final StringBuffer fullBuf = StringBuffer();
  final List<int> segStarts = <int>[];
  final List<int> segEnds = <int>[];
  for (final _TimedSegment seg in rawSegments) {
    segStarts.add(fullBuf.length);
    fullBuf.write(seg.text);
    segEnds.add(fullBuf.length);
  }
  final String fullText = fullBuf.toString();
  if (fullText.isEmpty) return _CleanedWordResult.empty;

  final ({List<bool> removed, bool anyRemoved}) mask =
      _buildCaptionRemovalMask(fullText);
  final List<bool> removed = mask.removed;
  final bool anyRemoved = mask.anyRemoved;

  // Insert a single space when a removed run sat directly between two word chars
  // (e.g. "Hello(yeah)world" -> "Hello world").
  final Set<int> needsSpaceBefore = <int>{};
  if (anyRemoved) {
    int i = 0;
    while (i < fullText.length) {
      if (!removed[i]) {
        i++;
        continue;
      }
      final int runStart = i;
      while (i < fullText.length && removed[i]) {
        i++;
      }
      final int runEnd = i;
      if (runStart > 0 &&
          runEnd < fullText.length &&
          _kWordCharPattern.hasMatch(fullText[runStart - 1]) &&
          _kWordCharPattern.hasMatch(fullText[runEnd])) {
        needsSpaceBefore.add(runEnd);
      }
    }
  }

  final List<_TimedSegment> kept = <_TimedSegment>[];
  bool pendingSpace = false;

  for (int s = 0; s < rawSegments.length; s++) {
    final int start = segStarts[s];
    final int end = segEnds[s];
    final StringBuffer buf = StringBuffer();
    for (int i = start; i < end; i++) {
      if (removed[i]) continue;
      if (needsSpaceBefore.contains(i)) {
        buf.write(' ');
      }
      buf.writeCharCode(fullText.codeUnitAt(i));
    }

    String segText = buf.toString().replaceAll(_kWhitespacePattern, ' ');
    if (anyRemoved && segText.isNotEmpty) {
      segText = segText.replaceAllMapped(
        _kSpaceBeforeAttachPunctPattern,
        (Match m) => m.group(1)!,
      );
    }
    if (segText.isEmpty) continue;
    if (segText.trim().isEmpty) {
      pendingSpace = true;
      continue;
    }

    String out;
    if (kept.isEmpty) {
      out = segText.trimLeft();
    } else {
      out = segText;
      final bool prevEndsWithSpace = kept.last.text.endsWith(' ');
      final bool startsWithSpace = out.startsWith(' ');
      final String trimmedLeft = out.trimLeft();
      final bool startsWithAttachPunct = trimmedLeft.isNotEmpty &&
          _kAttachPunctuation.contains(trimmedLeft[0]);

      if (anyRemoved && startsWithAttachPunct) {
        out = trimmedLeft;
        while (kept.isNotEmpty) {
          final _TimedSegment last = kept.last;
          final String trimmedRight = last.text.trimRight();
          if (trimmedRight.isEmpty) {
            kept.removeLast();
          } else {
            kept[kept.length - 1] = _TimedSegment(
              text: trimmedRight,
              startMs: last.startMs,
              endMs: last.endMs,
            );
            break;
          }
        }
      } else if (prevEndsWithSpace && startsWithSpace) {
        out = trimmedLeft;
      } else if (!prevEndsWithSpace && !startsWithSpace && pendingSpace) {
        out = ' $out';
      }
    }

    pendingSpace = false;
    if (out.isNotEmpty) {
      final _TimedSegment orig = rawSegments[s];
      kept.add(
        _TimedSegment(
          text: out,
          startMs: orig.startMs,
          endMs: orig.endMs,
        ),
      );
    }
  }

  while (kept.isNotEmpty) {
    final _TimedSegment last = kept.last;
    final String trimmedRight = last.text.trimRight();
    if (trimmedRight.isEmpty) {
      kept.removeLast();
    } else {
      kept[kept.length - 1] = _TimedSegment(
        text: trimmedRight,
        startMs: last.startMs,
        endMs: last.endMs,
      );
      break;
    }
  }

  if (kept.isEmpty) return _CleanedWordResult.empty;

  final String joined = kept.map((_TimedSegment seg) => seg.text).join();
  if (!_kWordCharPattern.hasMatch(joined)) {
    return _CleanedWordResult.empty;
  }

  final List<LyricWord> words = kept
      .map(
        (_TimedSegment seg) => LyricWord(
          text: seg.text,
          startMs: seg.startMs,
          endMs: seg.endMs,
        ),
      )
      .toList(growable: false);

  return _CleanedWordResult(
    words: List<LyricWord>.unmodifiable(words),
    text: joined,
  );
}

String _cleanDecodedCaptionText(String decoded) {
  final String normalized = decoded.replaceAll(_kWhitespacePattern, ' ');
  if (normalized.trim().isEmpty) return '';
  return _cleanTimedSegments(
    <_TimedSegment>[
      _TimedSegment(text: normalized, startMs: 0, endMs: 0),
    ],
  ).text;
}

/// Strips non-lyric YouTube caption annotations (bracketed cues like `[Music]`,
/// parenthetical adlibs like `(yeah)`, `{...}`, CJK brackets, boundary-safe
/// `*action*` cues, musical note symbols, `>>` chevrons, leading dashes, and
/// speaker/section labels) while preserving real lyrics and punctuation.
@visibleForTesting
String cleanYouTubeCaptionText(String raw) {
  return _cleanDecodedCaptionText(_cleanCaptionSegment(raw));
}

String _cleanCaptionSegment(String raw) {
  String text = raw
      .replaceAll(_kBrTagPattern, ' ')
      .replaceAll(_kHtmlTagPattern, '')
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ');

  text = _decodeHtmlEntities(text);
  // Decode once more for double-escaped YouTube timedtext entities (e.g. &amp;#39;).
  if (text.contains('&')) {
    text = _decodeHtmlEntities(text);
  }

  return text.replaceAll(_kWhitespacePattern, ' ');
}

String _decodeHtmlEntities(String input) {
  return input
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAllMapped(_kNumericEntityPattern, (Match m) {
    final String code = m.group(1) ?? '';
    final int? value = code.startsWith('x') || code.startsWith('X')
        ? int.tryParse(code.substring(1), radix: 16)
        : int.tryParse(code);
    // Reject ASCII control characters, UTF-16 surrogates, and out-of-range values.
    if (value == null ||
        value < 0x20 ||
        (value >= 0xD800 && value <= 0xDFFF) ||
        value > 0x10FFFF) {
      return '';
    }
    return String.fromCharCode(value);
  });
}

/// Abstract fallback fetcher so tests can fake YouTube caption downloads.
abstract class YouTubeCaptionsRepository {
  Future<SyncedLyrics?> fetchCaptions({
    required List<SubtitleCandidate> subtitles,
    required String trackName,
    String artistName = '',
  });
}

class HttpYouTubeCaptionsRepository implements YouTubeCaptionsRepository {
  HttpYouTubeCaptionsRepository({
    http.Client? client,
    this.timeout = const Duration(seconds: 6),
    this.maxBytes = kMaxCaptionBytes,
    this.maxCacheEntries = 30,
    bool Function()? readAllowAutoGenerated,
    String Function()? readPreferredLanguage,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _readAllowAutoGenerated = readAllowAutoGenerated,
        _readPreferredLanguage = readPreferredLanguage;

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final int maxBytes;
  final int maxCacheEntries;
  final bool Function()? _readAllowAutoGenerated;
  final String Function()? _readPreferredLanguage;

  // Bounded LRU cache keyed by subtitle URL (stores null misses as well).
  final LinkedHashMap<String, SyncedLyrics?> _cache =
      LinkedHashMap<String, SyncedLyrics?>();

  void clearCache() => _cache.clear();

  SyncedLyrics? _readCache(String key) {
    final SyncedLyrics? value = _cache.remove(key);
    _cache[key] = value;
    return value;
  }

  void _writeCache(String key, SyncedLyrics? value) {
    if (_cache.containsKey(key)) {
      _cache.remove(key);
    } else if (_cache.length >= maxCacheEntries && _cache.isNotEmpty) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }

  @override
  Future<SyncedLyrics?> fetchCaptions({
    required List<SubtitleCandidate> subtitles,
    required String trackName,
    String artistName = '',
  }) async {
    final bool allowAuto = _readAllowAutoGenerated?.call() ?? true;
    final String preferredLang = _readPreferredLanguage?.call() ?? 'en';
    final SubtitleCandidate? chosen = selectBestSubtitleTrack(
      subtitles,
      allowAutoGenerated: allowAuto,
      preferredLanguage: preferredLang,
    );
    if (chosen == null) return null;

    final String cacheKey = chosen.url.trim();
    if (_cache.containsKey(cacheKey)) {
      return _readCache(cacheKey);
    }

    Uri? uri = Uri.tryParse(cacheKey);
    if (uri == null || !_isAllowedCaptionUri(uri)) {
      return null;
    }

    try {
      final Uint8List? bytes = await _downloadWithSafetyGuards(uri);
      if (bytes == null) {
        _writeCache(cacheKey, null);
        return null;
      }

      final String body = utf8.decode(bytes, allowMalformed: true);
      final List<LyricLine> lines = parseYouTubeCaptions(
        body,
        extension: chosen.extension,
      );
      if (lines.isEmpty) {
        _writeCache(cacheKey, null);
        return null;
      }

      final SyncedLyrics result = SyncedLyrics(
        trackName: trackName,
        artistName: artistName,
        lines: lines,
        source: LyricsSource.youtubeCaptions,
      );
      _writeCache(cacheKey, result);
      return result;
    } catch (e, st) {
      debugPrint('YouTube caption fallback failed: $e\n$st');
      return null;
    }
  }

  Future<Uint8List?> _downloadWithSafetyGuards(Uri initialUri) async {
    Uri currentUri = initialUri;
    for (int hop = 0; hop <= kMaxCaptionRedirects; hop++) {
      if (!_isAllowedCaptionUri(currentUri)) {
        return null;
      }

      final http.Request request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..headers['Accept'] =
            'text/vtt, application/xml, text/xml, application/json, text/plain';

      final http.StreamedResponse response =
          await _client.send(request).timeout(timeout);

      if (_isRedirectStatus(response.statusCode)) {
        // Drain/cancel redirect body promptly.
        await response.stream.drain<void>().catchError((_) {});
        final String? location = response.headers['location'];
        if (location == null || location.trim().isEmpty) {
          return null;
        }
        final Uri nextUri = currentUri.resolve(location.trim());
        if (!_isAllowedCaptionUri(nextUri)) {
          return null;
        }
        currentUri = nextUri;
        continue;
      }

      if (response.statusCode != 200) {
        await response.stream.drain<void>().catchError((_) {});
        return null;
      }

      final int? contentLength = response.contentLength;
      if (contentLength != null && contentLength > maxBytes) {
        await response.stream.drain<void>().catchError((_) {});
        return null;
      }

      final BytesBuilder builder = BytesBuilder(copy: false);
      int totalBytes = 0;
      await for (final List<int> chunk in response.stream.timeout(timeout)) {
        totalBytes += chunk.length;
        if (totalBytes > maxBytes) {
          return null;
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
    }

    return null;
  }

  static bool _isRedirectStatus(int statusCode) {
    return statusCode == 301 ||
        statusCode == 302 ||
        statusCode == 303 ||
        statusCode == 307 ||
        statusCode == 308;
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}

final youtubeCaptionsRepositoryProvider =
    Provider<YouTubeCaptionsRepository>((Ref ref) {
  final HttpYouTubeCaptionsRepository repo = HttpYouTubeCaptionsRepository(
    readAllowAutoGenerated: () =>
        ref.read(appSettingsProvider).lyricsFallbackMode ==
        LyricsFallbackMode.lrclibAndAllCaptions,
    readPreferredLanguage: () =>
        ref.read(appSettingsProvider).preferredCaptionLanguage.languageCode,
  );
  ref.onDispose(repo.dispose);
  return repo;
});
