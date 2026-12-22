import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Hard payload size limit for lyrics YAML/text parsing to protect 2 GB dongles.
const int kMaxLyricsFileBytes = 512 * 1024; // 512 KB

/// Timing precision available on a parsed [SyncedLyrics] payload.
enum LyricsTimingGranularity {
  /// Contains real per-word or per-syllable timestamps from the source.
  wordSynced,

  /// Contains line start timestamps only; words are estimated across the line.
  lineEstimated,
}

@immutable
class LyricWord {
  const LyricWord({
    required this.text,
    required this.startMs,
    required this.endMs,
  });

  /// Exact substring (preserving spaces/punctuation) so joining words matches
  /// the parent [LyricLine.text].
  final String text;
  final int startMs;
  final int endMs;
}

@immutable
class LyricLine {
  const LyricLine({
    required this.timestampMs,
    required this.text,
    this.endTimestampMs,
    this.words = const <LyricWord>[],
  });

  final int timestampMs;
  final String text;
  final int? endTimestampMs;
  final List<LyricWord> words;

  bool get hasWordTimings => words.isNotEmpty;
}

@immutable
class SyncedLyrics {
  const SyncedLyrics({
    required this.trackName,
    required this.artistName,
    required this.lines,
    LyricsTimingGranularity? granularity,
  }) : _granularity = granularity;

  final String trackName;
  final String artistName;
  final List<LyricLine> lines;
  final LyricsTimingGranularity? _granularity;

  LyricsTimingGranularity get granularity =>
      _granularity ??
      (lines.any((LyricLine l) => l.hasWordTimings)
          ? LyricsTimingGranularity.wordSynced
          : LyricsTimingGranularity.lineEstimated);

  /// Binary search returning the index of the last line at or before [positionMs],
  /// or `-1` before the first timestamped line.
  int activeIndexAt(int positionMs) {
    if (lines.isEmpty) return -1;
    int low = 0;
    int high = lines.length - 1;
    int result = -1;
    while (low <= high) {
      final int mid = low + ((high - low) >> 1);
      if (lines[mid].timestampMs <= positionMs) {
        result = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return result;
  }

  /// Active [LyricLine] at [positionMs], or `null` during intros/breaks.
  LyricLine? activeLyricLineAt(int positionMs) {
    final int idx = activeIndexAt(positionMs);
    if (idx < 0 || idx >= lines.length) return null;
    final LyricLine line = lines[idx];
    return line.text.trim().isEmpty ? null : line;
  }

  /// Next non-empty [LyricLine] after the active line at [positionMs].
  LyricLine? nextLyricLineAt(int positionMs) {
    final int idx = activeIndexAt(positionMs);
    for (int i = idx + 1; i < lines.length; i++) {
      final LyricLine line = lines[i];
      if (line.text.trim().isNotEmpty) {
        return line;
      }
    }
    return null;
  }

  /// Active lyric line text at [positionMs], or `null` during intros/breaks.
  String? activeLineAt(int positionMs) {
    final String? text = activeLyricLineAt(positionMs)?.text.trim();
    return (text == null || text.isEmpty) ? null : text;
  }

  /// Next non-empty lyric line after the active line at [positionMs].
  String? nextLineAt(int positionMs) {
    final String? text = nextLyricLineAt(positionMs)?.text.trim();
    return (text == null || text.isEmpty) ? null : text;
  }

  /// Returns genuine [LyricWord] timings for [index] when present, otherwise
  /// deterministically estimates syllable-weighted word spans across the line.
  List<LyricWord> resolvedWordsForLine(int index) {
    if (index < 0 || index >= lines.length) return const <LyricWord>[];
    final LyricLine line = lines[index];
    if (line.text.trim().isEmpty) return const <LyricWord>[];
    if (line.words.isNotEmpty) return line.words;
    return estimateWordsForLine(lines, index);
  }
}

abstract class LyricsRepository {
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  });
}

final RegExp _kTimestampPattern =
    RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
final RegExp _kInlineWordTimestampPattern =
    RegExp(r'<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>');
final RegExp _kOffsetPattern =
    RegExp(r'^\[offset:\s*([+-]?\d+)\s*\]$', caseSensitive: false);
final RegExp _kMetadataPattern = RegExp(r'^\[[a-zA-Z]+:[^\]]*\]$');
final RegExp _kBracketNoisePattern = RegExp(
  r'[\(\[]([^)\]]*(?:official|music\s*video|lyric|lyrics|karaoke|instrumental|audio|visualizer|remaster|hd|4k|hq|live|version|explicit|clean|mv|full\s*song|with\s*lyrics)[^)\]]*)[\)\]]',
  caseSensitive: false,
);
final RegExp _kChannelNoisePattern = RegExp(
  r'\s*(?:-\s*topic|vevo|official\s*channel|official)\s*$',
  caseSensitive: false,
);
final RegExp _kWhitespacePattern = RegExp(r'\s+');
final RegExp _kArtistTrackSplitPattern = RegExp(r'\s+[-–—]\s+');
final RegExp _kWordTokenPattern = RegExp(r'\S+\s*');
final RegExp _kVowelClusterPattern = RegExp(r'[aeiouyAEIOUY]+');
final RegExp _kAsciiLetterPattern = RegExp(r'[a-zA-Z]');
final RegExp _kLyricsFileTextPattern = RegExp(r'^text:\s*(.*)$');
final RegExp _kLyricsFileStartMsPattern = RegExp(r'^start_ms:\s*(\d+)\s*$');
final RegExp _kLyricsFileEndMsPattern = RegExp(r'^end_ms:\s*(\d+)\s*$');

int _parseMinSecFracToMs(
  String? minutesRaw,
  String? secondsRaw,
  String? fracRaw,
  int offsetMs,
) {
  final int minutes = int.tryParse(minutesRaw ?? '') ?? 0;
  final int seconds = int.tryParse(secondsRaw ?? '') ?? 0;
  int millis = 0;
  if (fracRaw != null && fracRaw.isNotEmpty) {
    if (fracRaw.length == 1) {
      millis = (int.tryParse(fracRaw) ?? 0) * 100;
    } else if (fracRaw.length == 2) {
      millis = (int.tryParse(fracRaw) ?? 0) * 10;
    } else {
      millis = int.tryParse(fracRaw.substring(0, 3)) ?? 0;
    }
  }
  final int totalMs = ((minutes * 60) + seconds) * 1000 + millis + offsetMs;
  return totalMs < 0 ? 0 : totalMs;
}

double _estimateWordWeight(String token) {
  final String trimmed = token.trim();
  if (trimmed.isEmpty) return 1.0;

  double weight;
  if (_kAsciiLetterPattern.hasMatch(trimmed)) {
    final int clusters = _kVowelClusterPattern.allMatches(trimmed).length;
    weight = math.max(1.0, clusters.toDouble());
  } else {
    weight = (trimmed.length * 0.6).clamp(1.0, 8.0);
  }

  final String lastChar = trimmed[trimmed.length - 1];
  if (lastChar == ',' || lastChar == ';' || lastChar == ':') {
    weight += 0.5;
  } else if (lastChar == '.' ||
      lastChar == '!' ||
      lastChar == '?' ||
      lastChar == '—') {
    weight += 0.9;
  }
  return weight;
}

/// Deterministically estimates syllable-weighted [LyricWord] timing spans for a
/// line-synced [LyricLine] at [index]. Clamps overly long spans before breaks.
List<LyricWord> estimateWordsForLine(List<LyricLine> lines, int index) {
  if (index < 0 || index >= lines.length) return const <LyricWord>[];
  final LyricLine line = lines[index];
  final String text = line.text;
  if (text.trim().isEmpty) return const <LyricWord>[];

  final List<String> tokens = _kWordTokenPattern
      .allMatches(text)
      .map((RegExpMatch m) => m.group(0)!)
      .toList(growable: false);
  if (tokens.isEmpty) return const <LyricWord>[];

  final int startMs = line.timestampMs < 0 ? 0 : line.timestampMs;
  final int? lineEnd = line.endTimestampMs;
  int rawEndMs;
  if (lineEnd != null && lineEnd > startMs) {
    rawEndMs = lineEnd;
  } else if (index + 1 < lines.length && lines[index + 1].timestampMs > startMs) {
    rawEndMs = lines[index + 1].timestampMs;
  } else {
    rawEndMs = startMs + 3500;
  }

  final int rawDurationMs = math.max(1, rawEndMs - startMs);
  final int maxDurationMs = math.max(1800, tokens.length * 750);
  final int minDurationMs = math.min(
    rawDurationMs,
    math.max(400, tokens.length * 120),
  );
  final int durationMs =
      rawDurationMs.clamp(minDurationMs, maxDurationMs).toInt();
  final int effectiveEndMs = startMs + durationMs;

  final List<double> weights =
      tokens.map(_estimateWordWeight).toList(growable: false);
  double totalWeight = 0.0;
  for (final double w in weights) {
    totalWeight += w;
  }
  if (totalWeight <= 0.0) {
    totalWeight = tokens.length.toDouble();
  }

  final List<LyricWord> result = <LyricWord>[];
  double cumulativeWeight = 0.0;
  int prevEndMs = startMs;

  for (int i = 0; i < tokens.length; i++) {
    final int wordStart = prevEndMs;
    final int wordEnd;
    if (i == tokens.length - 1) {
      wordEnd = math.max(wordStart + 1, effectiveEndMs);
    } else {
      cumulativeWeight += weights[i];
      final int candidate =
          startMs + (durationMs * (cumulativeWeight / totalWeight)).round();
      wordEnd = candidate.clamp(wordStart, effectiveEndMs).toInt();
    }
    result.add(
      LyricWord(
        text: tokens[i],
        startMs: wordStart,
        endMs: wordEnd,
      ),
    );
    prevEndMs = wordEnd;
  }

  return List<LyricWord>.unmodifiable(result);
}

class _RawWordSegment {
  const _RawWordSegment({
    required this.text,
    required this.startMs,
  });

  final String text;
  final int startMs;
}

/// Parses `.lrc` and Enhanced LRC (`.elrc` with inline `<mm:ss.xx>` word tags)
/// content into chronologically sorted [LyricLine] entries.
///
/// Supports `[mm:ss.xx]`, `[mm:ss.xxx]`, `[mm:ss.x]`, `[mm:ss]`, and
/// `[mm:ss:xx]` timestamps, multiple timestamps per line, inline `<mm:ss.xx>`
/// word/syllable tags, `[offset:+/-ms]`, metadata tag skipping, and blank
/// instrumental pause markers.
List<LyricLine> parseLrc(String raw) {
  if (raw.trim().isEmpty) return const <LyricLine>[];

  final List<String> rawLines = raw.split(RegExp(r'\r?\n'));
  int offsetMs = 0;

  for (final String line in rawLines) {
    final RegExpMatch? offsetMatch = _kOffsetPattern.firstMatch(line.trim());
    if (offsetMatch != null) {
      offsetMs = int.tryParse(offsetMatch.group(1) ?? '') ?? 0;
    }
  }

  final List<LyricLine> parsed = <LyricLine>[];
  final List<bool> hasExplicitEndTag = <bool>[];

  for (final String rawLine in rawLines) {
    final String trimmed = rawLine.trim();
    if (trimmed.isEmpty) continue;

    final List<RegExpMatch> matches =
        _kTimestampPattern.allMatches(trimmed).toList(growable: false);
    if (matches.isEmpty) {
      // Ignore metadata tags ([ar:], [ti:], [offset:], etc.) and plain text.
      if (_kMetadataPattern.hasMatch(trimmed)) continue;
      continue;
    }

    // Collect timestamps only from the leading timestamp prefix of the line.
    int cursor = 0;
    final List<int> timestamps = <int>[];
    for (final RegExpMatch match in matches) {
      if (match.start != cursor &&
          trimmed.substring(cursor, match.start).trim().isNotEmpty) {
        break;
      }
      timestamps.add(
        _parseMinSecFracToMs(
          match.group(1),
          match.group(2),
          match.group(3),
          offsetMs,
        ),
      );
      cursor = match.end;
    }

    final String body = trimmed.substring(cursor).trim();
    final List<RegExpMatch> inlineMatches =
        _kInlineWordTimestampPattern.allMatches(body).toList(growable: false);

    if (inlineMatches.isEmpty) {
      for (final int ts in timestamps) {
        parsed.add(LyricLine(timestampMs: ts, text: body));
        hasExplicitEndTag.add(false);
      }
      continue;
    }

    // Parse Enhanced LRC inline word/syllable segments.
    final List<_RawWordSegment> rawSegments = <_RawWordSegment>[];
    int? trailingEndMs;
    final int baseLineTs = timestamps.first;

    final String leadingText = body.substring(0, inlineMatches.first.start);
    if (leadingText.isNotEmpty) {
      rawSegments.add(_RawWordSegment(text: leadingText, startMs: baseLineTs));
    }

    for (int i = 0; i < inlineMatches.length; i++) {
      final RegExpMatch m = inlineMatches[i];
      final int tagMs = _parseMinSecFracToMs(
        m.group(1),
        m.group(2),
        m.group(3),
        offsetMs,
      );
      final int nextStart =
          i + 1 < inlineMatches.length ? inlineMatches[i + 1].start : body.length;
      final String segText = body.substring(m.end, nextStart);
      if (segText.isEmpty) {
        if (i == inlineMatches.length - 1) {
          trailingEndMs = tagMs;
        }
        continue;
      }
      rawSegments.add(_RawWordSegment(text: segText, startMs: tagMs));
    }

    // Trim leading whitespace on the first segment and trailing whitespace on
    // the last segment without collapsing interior word/syllable spacing.
    final List<_RawWordSegment> trimmedSegments = <_RawWordSegment>[];
    for (int i = 0; i < rawSegments.length; i++) {
      String segText = rawSegments[i].text;
      if (trimmedSegments.isEmpty) {
        segText = segText.trimLeft();
      }
      if (segText.isEmpty) continue;
      trimmedSegments.add(
        _RawWordSegment(text: segText, startMs: rawSegments[i].startMs),
      );
    }
    while (trimmedSegments.isNotEmpty) {
      final _RawWordSegment last = trimmedSegments.last;
      final String nextText = last.text.trimRight();
      if (nextText.isEmpty) {
        trimmedSegments.removeLast();
      } else {
        trimmedSegments[trimmedSegments.length - 1] =
            _RawWordSegment(text: nextText, startMs: last.startMs);
        break;
      }
    }

    if (trimmedSegments.isEmpty) {
      for (final int ts in timestamps) {
        parsed.add(
          LyricLine(
            timestampMs: ts,
            text: '',
            endTimestampMs: trailingEndMs,
          ),
        );
        hasExplicitEndTag.add(trailingEndMs != null);
      }
      continue;
    }

    final String cleanLineText =
        trimmedSegments.map((_RawWordSegment s) => s.text).join();

    for (final int ts in timestamps) {
      final int delta = ts - baseLineTs;
      final List<LyricWord> words = <LyricWord>[];
      int? lineEndMs;

      for (int i = 0; i < trimmedSegments.length; i++) {
        final int shiftedStart =
            math.max(0, trimmedSegments[i].startMs + delta);
        final int wordEnd;
        if (i + 1 < trimmedSegments.length) {
          final int nextShifted =
              math.max(shiftedStart, trimmedSegments[i + 1].startMs + delta);
          wordEnd = nextShifted;
        } else if (trailingEndMs != null) {
          final int shiftedEnd = math.max(shiftedStart, trailingEndMs + delta);
          wordEnd = shiftedEnd;
          lineEndMs = shiftedEnd;
        } else {
          wordEnd = shiftedStart + 350;
        }
        words.add(
          LyricWord(
            text: trimmedSegments[i].text,
            startMs: shiftedStart,
            endMs: wordEnd,
          ),
        );
      }

      parsed.add(
        LyricLine(
          timestampMs: ts,
          text: cleanLineText,
          endTimestampMs: lineEndMs,
          words: List<LyricWord>.unmodifiable(words),
        ),
      );
      hasExplicitEndTag.add(trailingEndMs != null);
    }
  }

  // Sort chronologically while preserving explicit-end metadata.
  final List<int> order = List<int>.generate(parsed.length, (int i) => i)
    ..sort((int a, int b) {
      final int cmp = parsed[a].timestampMs.compareTo(parsed[b].timestampMs);
      return cmp != 0 ? cmp : a.compareTo(b);
    });

  final List<LyricLine> sorted = <LyricLine>[];
  for (int idx = 0; idx < order.length; idx++) {
    final int origIndex = order[idx];
    final LyricLine line = parsed[origIndex];
    final bool explicitEnd = hasExplicitEndTag[origIndex];
    if (line.words.isEmpty || explicitEnd) {
      sorted.add(line);
      continue;
    }

    // Refine final word's endMs using the next line's timestamp (capped at +1500 ms).
    final LyricWord lastWord = line.words.last;
    int refinedEndMs = lastWord.endMs;
    if (idx + 1 < order.length) {
      final int nextLineTs = parsed[order[idx + 1]].timestampMs;
      if (nextLineTs > lastWord.startMs) {
        final int cappedNext = math.min(nextLineTs, lastWord.startMs + 1500);
        refinedEndMs = nextLineTs < refinedEndMs ? nextLineTs : cappedNext;
      }
    }
    if (refinedEndMs <= lastWord.startMs) {
      refinedEndMs = lastWord.startMs + 1;
    }
    if (refinedEndMs == lastWord.endMs) {
      sorted.add(line);
      continue;
    }

    final List<LyricWord> updatedWords = List<LyricWord>.from(line.words);
    updatedWords[updatedWords.length - 1] = LyricWord(
      text: lastWord.text,
      startMs: lastWord.startMs,
      endMs: refinedEndMs,
    );
    sorted.add(
      LyricLine(
        timestampMs: line.timestampMs,
        text: line.text,
        endTimestampMs: line.endTimestampMs ?? refinedEndMs,
        words: List<LyricWord>.unmodifiable(updatedWords),
      ),
    );
  }

  return List<LyricLine>.unmodifiable(sorted);
}

String _unquoteYamlScalar(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.length >= 2) {
    final String first = trimmed[0];
    final String last = trimmed[trimmed.length - 1];
    if (first == '"' && last == '"') {
      final String inner = trimmed.substring(1, trimmed.length - 1);
      final StringBuffer buf = StringBuffer();
      for (int i = 0; i < inner.length; i++) {
        final String ch = inner[i];
        if (ch == '\\' && i + 1 < inner.length) {
          final String next = inner[i + 1];
          switch (next) {
            case '"':
              buf.write('"');
            case '\\':
              buf.write('\\');
            case 'n':
              buf.write('\n');
            case 'r':
              buf.write('\r');
            case 't':
              buf.write('\t');
            default:
              buf.write(next);
          }
          i++;
        } else {
          buf.write(ch);
        }
      }
      return buf.toString();
    }
    if (first == "'" && last == "'") {
      return trimmed.substring(1, trimmed.length - 1).replaceAll("''", "'");
    }
  }
  return trimmed;
}

class _MutableLyricsFileWord {
  String text = '';
  int? startMs;
  int? endMs;
}

class _MutableLyricsFileLine {
  String text = '';
  int? startMs;
  int? endMs;
  final List<_MutableLyricsFileWord> words = <_MutableLyricsFileWord>[];
}

/// Zero-dependency parser for the LRCLIB `lyricsfile` YAML subset containing
/// `lines[].words[]` word-level millisecond timings.
List<LyricLine> parseLyricsFile(String raw) {
  if (raw.length > kMaxLyricsFileBytes || raw.trim().isEmpty) {
    return const <LyricLine>[];
  }

  final List<String> rows = raw.split(RegExp(r'\r?\n'));
  final List<_MutableLyricsFileLine> draftLines = <_MutableLyricsFileLine>[];
  _MutableLyricsFileLine? currentLine;
  _MutableLyricsFileWord? currentWord;

  bool inLinesSection = false;
  int linesIndent = -1;
  int lineItemIndent = -1;
  bool inWordsSection = false;
  int wordsIndent = -1;
  int wordItemIndent = -1;

  for (final String rawRow in rows) {
    final String strippedRight = rawRow.trimRight();
    final String trimmed = strippedRight.trimLeft();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

    final int indent = strippedRight.length - trimmed.length;

    if (!inLinesSection) {
      if (trimmed == 'lines:') {
        inLinesSection = true;
        linesIndent = indent;
      }
      continue;
    }

    // Exiting lines: section when indentation returns to or above linesIndent.
    if (indent <= linesIndent && !trimmed.startsWith('-')) {
      break;
    }

    if (trimmed.startsWith('- ') || trimmed == '-') {
      final String afterDash = trimmed.length > 1 ? trimmed.substring(2).trimLeft() : '';
      if (inWordsSection &&
          (wordItemIndent == -1 || indent >= wordItemIndent) &&
          indent > wordsIndent) {
        wordItemIndent = indent;
        final _MutableLyricsFileWord word = _MutableLyricsFileWord();
        currentLine?.words.add(word);
        currentWord = word;
        _applyLyricsFileWordField(word, afterDash);
        continue;
      }

      if (lineItemIndent == -1 || indent <= lineItemIndent) {
        lineItemIndent = indent;
        inWordsSection = false;
        wordsIndent = -1;
        wordItemIndent = -1;
        currentWord = null;
        final _MutableLyricsFileLine line = _MutableLyricsFileLine();
        draftLines.add(line);
        currentLine = line;
        _applyLyricsFileLineField(line, afterDash);
        continue;
      }
    }

    if (currentLine == null) continue;

    if (trimmed == 'words:') {
      inWordsSection = true;
      wordsIndent = indent;
      wordItemIndent = -1;
      currentWord = null;
      continue;
    }

    if (inWordsSection && currentWord != null && indent > wordsIndent) {
      _applyLyricsFileWordField(currentWord, trimmed);
    } else if (indent <= wordsIndent || !inWordsSection) {
      inWordsSection = false;
      currentWord = null;
      _applyLyricsFileLineField(currentLine, trimmed);
    }
  }

  final List<LyricLine> parsed = <LyricLine>[];
  for (final _MutableLyricsFileLine draft in draftLines) {
    final List<_MutableLyricsFileWord> validWords = draft.words
        .where(
          (_MutableLyricsFileWord w) => w.startMs != null && w.text.isNotEmpty,
        )
        .toList(growable: false);

    if (validWords.isNotEmpty) {
      final List<LyricWord> words = <LyricWord>[];
      for (int i = 0; i < validWords.length; i++) {
        final _MutableLyricsFileWord w = validWords[i];
        final int startMs = w.startMs!;
        int endMs;
        if (w.endMs != null && w.endMs! > startMs) {
          endMs = w.endMs!;
        } else if (i + 1 < validWords.length &&
            validWords[i + 1].startMs! > startMs) {
          endMs = validWords[i + 1].startMs!;
        } else {
          endMs = startMs + 350;
        }
        words.add(
          LyricWord(
            text: w.text,
            startMs: startMs,
            endMs: endMs,
          ),
        );
      }

      // Trim outer whitespace from first/last words while preserving inner spaces.
      final List<LyricWord> normalized = _trimOuterWordWhitespace(words);
      final String lineText = draft.text.trim().isNotEmpty
          ? draft.text.trim()
          : normalized.map((LyricWord w) => w.text).join().trim();
      final int lineStartMs = draft.startMs ?? normalized.first.startMs;
      final int lineEndMs = draft.endMs ?? normalized.last.endMs;
      parsed.add(
        LyricLine(
          timestampMs: lineStartMs < 0 ? 0 : lineStartMs,
          text: lineText,
          endTimestampMs: lineEndMs,
          words: List<LyricWord>.unmodifiable(normalized),
        ),
      );
    } else if (draft.startMs != null) {
      parsed.add(
        LyricLine(
          timestampMs: draft.startMs! < 0 ? 0 : draft.startMs!,
          text: draft.text.trim(),
          endTimestampMs: draft.endMs,
        ),
      );
    }
  }

  parsed.sort((LyricLine a, LyricLine b) => a.timestampMs.compareTo(b.timestampMs));
  return List<LyricLine>.unmodifiable(parsed);
}

List<LyricWord> _trimOuterWordWhitespace(List<LyricWord> words) {
  final List<LyricWord> out = List<LyricWord>.from(words);
  while (out.isNotEmpty) {
    final LyricWord first = out.first;
    final String trimmed = first.text.trimLeft();
    if (trimmed.isEmpty) {
      out.removeAt(0);
    } else {
      out[0] = LyricWord(
        text: trimmed,
        startMs: first.startMs,
        endMs: first.endMs,
      );
      break;
    }
  }
  while (out.isNotEmpty) {
    final LyricWord last = out.last;
    final String trimmed = last.text.trimRight();
    if (trimmed.isEmpty) {
      out.removeLast();
    } else {
      out[out.length - 1] = LyricWord(
        text: trimmed,
        startMs: last.startMs,
        endMs: last.endMs,
      );
      break;
    }
  }
  return out;
}

void _applyLyricsFileLineField(_MutableLyricsFileLine line, String content) {
  if (content.isEmpty) return;
  final RegExpMatch? textMatch = _kLyricsFileTextPattern.firstMatch(content);
  if (textMatch != null) {
    line.text = _unquoteYamlScalar(textMatch.group(1) ?? '');
    return;
  }
  final RegExpMatch? startMatch =
      _kLyricsFileStartMsPattern.firstMatch(content);
  if (startMatch != null) {
    line.startMs = int.tryParse(startMatch.group(1) ?? '');
    return;
  }
  final RegExpMatch? endMatch = _kLyricsFileEndMsPattern.firstMatch(content);
  if (endMatch != null) {
    line.endMs = int.tryParse(endMatch.group(1) ?? '');
  }
}

void _applyLyricsFileWordField(_MutableLyricsFileWord word, String content) {
  if (content.isEmpty) return;
  final RegExpMatch? textMatch = _kLyricsFileTextPattern.firstMatch(content);
  if (textMatch != null) {
    word.text = _unquoteYamlScalar(textMatch.group(1) ?? '');
    return;
  }
  final RegExpMatch? startMatch =
      _kLyricsFileStartMsPattern.firstMatch(content);
  if (startMatch != null) {
    word.startMs = int.tryParse(startMatch.group(1) ?? '');
    return;
  }
  final RegExpMatch? endMatch = _kLyricsFileEndMsPattern.firstMatch(content);
  if (endMatch != null) {
    word.endMs = int.tryParse(endMatch.group(1) ?? '');
  }
}

/// Cleans YouTube video titles and channel names into LRCLIB lookup terms.
({String trackName, String artistName, String query}) parseTrackQuery(
  String title,
  String channelName,
) {
  String cleanedTitle = title
      .replaceAll(_kBracketNoisePattern, ' ')
      .replaceAll(RegExp(r'\s*\|\s*.*$'), '')
      .replaceAll(_kWhitespacePattern, ' ')
      .trim();

  if (cleanedTitle.isEmpty) {
    cleanedTitle = title.trim();
  }

  final String cleanedChannel = channelName
      .replaceAll(_kChannelNoisePattern, '')
      .replaceAll(_kWhitespacePattern, ' ')
      .trim();

  String artistName = '';
  String trackName = cleanedTitle;

  final RegExpMatch? splitMatch =
      _kArtistTrackSplitPattern.firstMatch(cleanedTitle);
  if (splitMatch != null) {
    final String left = cleanedTitle.substring(0, splitMatch.start).trim();
    final String right = cleanedTitle.substring(splitMatch.end).trim();
    if (left.isNotEmpty && right.isNotEmpty) {
      artistName = left;
      trackName = right;
    }
  } else if (cleanedChannel.isNotEmpty) {
    artistName = cleanedChannel;
  }

  final String query = artistName.isNotEmpty &&
          !cleanedTitle.toLowerCase().contains(artistName.toLowerCase())
      ? '$artistName $trackName'.trim()
      : trackName;

  return (
    trackName: trackName,
    artistName: artistName,
    query: query.isEmpty ? cleanedTitle : query,
  );
}
