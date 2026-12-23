import 'package:flutter/foundation.dart';

/// Confidence/origin classification for the extracted [ParsedTrackQuery.artistName].
enum TrackArtistSource {
  title,
  inTheStyleOf,
  topicChannel,
  vevoChannel,
  genericChannel,
  none,
}

/// Structured result of parsing a YouTube video title and channel name into
/// lyrics-lookup terms for LRCLIB.
@immutable
class ParsedTrackQuery {
  const ParsedTrackQuery({
    required this.trackName,
    required this.artistName,
    required this.query,
    required this.cleanTrackName,
    required this.bareTrackName,
    required this.primaryArtist,
    this.featuredArtists = const <String>[],
    this.artistSource = TrackArtistSource.none,
    this.isOrderAmbiguous = false,
    this.isAggregatorChannel = false,
    this.altTrackName = '',
    this.altArtistName = '',
    this.searchQueries = const <String>[],
    this.rawTitle = '',
  });

  /// Cleaned display track name.
  final String trackName;

  /// Resolved artist name (empty when no reliable artist could be determined).
  final String artistName;

  /// Primary search query string (includes artist + clean track unless track
  /// already contains the artist name).
  final String query;

  /// Track name with `feat.` / soundtrack / noise suffixes stripped.
  final String cleanTrackName;

  /// [cleanTrackName] with any remaining trailing parenthetical stripped,
  /// intended solely as a secondary fallback query.
  final String bareTrackName;

  /// Artist name with `feat.` / `ft.` / `featuring` / `with` / `x` stripped.
  final String primaryArtist;

  /// Featured artists extracted from `(feat. ...)`, `[ft. ...]`, or trailing
  /// `feat.` clauses.
  final List<String> featuredArtists;

  /// Origin of [artistName].
  final TrackArtistSource artistSource;

  /// Whether a `Left - Right` split could legitimately be either
  /// `Artist - Track` or `Track - Artist`.
  final bool isOrderAmbiguous;

  /// True when the uploader channel looks like a karaoke/lyric/label aggregator
  /// and must not be treated as the performing artist.
  final bool isAggregatorChannel;

  /// Swapped hypothesis track name when [isOrderAmbiguous] is true.
  final String altTrackName;

  /// Swapped hypothesis artist name when [isOrderAmbiguous] is true.
  final String altArtistName;

  /// Ordered, deduplicated fallback queries for `/api/search` (max 3).
  final List<String> searchQueries;

  /// Original YouTube title, used by [scoreLyricsCandidate] to detect whether
  /// variant keywords (remix/live/acoustic/etc.) were explicitly requested.
  final String rawTitle;
}

final RegExp _kWhitespacePattern = RegExp(r'\s+');
final RegExp _kZeroWidthPattern = RegExp(r'[\u200B-\u200D\uFEFF]');
final RegExp _kTrademarkPattern = RegExp(r'[®™©]');
final RegExp _kDecorativeSymbolPattern = RegExp(
  r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]',
  unicode: true,
);
final RegExp _kCurlySingleQuotePattern = RegExp(r'[’‘ʼ]');
final RegExp _kCurlyDoubleQuotePattern = RegExp(r'[“”]');

final RegExp _kTopicChannelPattern =
    RegExp(r'\s*-\s*topic\s*$', caseSensitive: false);
final RegExp _kVevoChannelPattern = RegExp(r'vevo\s*$', caseSensitive: false);
final RegExp _kKaraFunPattern = RegExp(r'\bkarafun\b', caseSensitive: false);
final RegExp _kChannelNoiseSuffixPattern = RegExp(
  r'\s*(?:-\s*topic|vevo|official\s+artist\s+channel|official\s+youtube\s+channel|official\s+music\s+channel|official\s+channel|official)\s*$',
  caseSensitive: false,
);
final RegExp _kCamelSplitLowerUpper = RegExp(r'(?<=[a-z0-9])(?=[A-Z])');
final RegExp _kCamelSplitAcronymWord = RegExp(r'(?<=[A-Z])(?=[A-Z][a-z])');

final RegExp _kAggregatorChannelPattern = RegExp(
  r'(?:\bkaraoke\b|\bkarafun\b|\bsing\s*king\b|\bstingray\b|\bparty\s*tyme\b|\bzoom\s*karaoke\b|\bsing2piano\b|\bcc\s*karaoke\b|\blyrics?\b|\b7clouds\b|\bunique\s*vibes\b|\bdopelyrics\b|\bsyrebralvibes\b|cakes\s*&\s*eclairs|\bshadow\s*music\b|\bvibe\s*music\b|\btaj\s*tracks\b|\blatinhype\b|\broyal\s*vibes\b|\btrap\s*nation\b|\bmrsuicidesheep\b|\bbacking\s*tracks?\b|\binstrumentals?\b|\bnightcore\b|\bslowed\b|\bcolor\s*coded\b|sub\s*español|\bcon\s*letra\b|\bparoles\b|\batlantic\s*records\b|\brepublic\s*records\b|\binterscope\s*records\b|\bcolumbia\s*records\b|\bsony\s*music\b|\buniversal\s*music\b|\bwarner\s*records\b|\bwarner\s*music\b)',
  caseSensitive: false,
);

final RegExp _kInTheStyleOfBracketPattern = RegExp(
  r'[\(\[【]\s*(?:in\s+the\s+style\s+of|originally\s+performed\s+by|as\s+made\s+famous\s+by|made\s+famous\s+by|originally\s+by|tribute\s+to)\s+([^()\[\]【】|–—-]+?)\s*[\)\]】]',
  caseSensitive: false,
);
final RegExp _kInTheStyleOfPlainPattern = RegExp(
  r'\b(?:in\s+the\s+style\s+of|originally\s+performed\s+by|as\s+made\s+famous\s+by|made\s+famous\s+by|originally\s+by|tribute\s+to)\s+([^()\[\]【】|–—-]+)',
  caseSensitive: false,
);

final RegExp _kPipeSplitPattern = RegExp(r'\s*(?:\||//|•|·)\s*');
final RegExp _kSpacedDashSplitPattern = RegExp(r'\s+[-–—―]\s+');
final RegExp _kUnspacedEnEmDashPattern = RegExp(r'[–—]');
final RegExp _kCjkQuotedTitlePattern = RegExp(r'^(.+?)\s*[「『]([^」』]+)[」』]');
final RegExp _kCjkQuoteUnwrapPattern = RegExp(r'[「『]([^」』]+)[」』]');

final RegExp _kBracketFeatPattern = RegExp(
  r'[\(\[【]\s*(?:feat\.?|ft\.?|featuring|with)\s+([^()\[\]【】]+?)\s*[\)\]】]',
  caseSensitive: false,
);
final RegExp _kAnyBracketPattern = RegExp(r'[\(\[【]([^()\[\]【】]+)[\)\]】]');
final RegExp _kTrailingFeatPattern = RegExp(
  r'\s+(?:feat\.?|ft\.?|featuring)\s+(.+)$',
  caseSensitive: false,
);
final RegExp _kArtistTrailingFeatPattern = RegExp(
  r'\s+(?:feat\.?|ft\.?|featuring|with|x)\s+(.+)$',
  caseSensitive: false,
);
final RegExp _kTrailingParentheticalPattern = RegExp(r'\s*\([^)]+\)\s*$');

final RegExp _kYearOnlyPattern = RegExp(r'^\s*(?:19|20)\d{2}\s*$');
final RegExp _kFromSoundtrackPattern = RegExp(r'^\s*from\s+.+$', caseSensitive: false);
final RegExp _kBracketNoiseKeywordsPattern = RegExp(
  r'(?:\bofficial\b|\bmusic\s*video\b|\blyric(?:s)?(?:\s*video)?\b|\bwith\s*lyrics\b|\bw/\s*lyrics\b|\blyrics?\s*on\s*screen\b|\bkaraoke\b|\binstrumental\b|\bbacking\s*track\b|\bno\s*vocals?\b|\bno\s*guide\b|\bguide\s*melody\b|\bvocal\s*version\b|\bwith\s*backing\b|\baudio\b|\bvisualizer\b|\bvisualiser\b|\bvideo\b|\bclip(?:\s*officiel)?\b|\bvideo\s*oficial\b|\bm/?v\b|\bp/?v\b|\bhd\b|\b4k\b|\buhd\b|\bhq\b|\b1080p\b|\b720p\b|\b60fps\b|\bremaster(?:ed)?\b|\blive\b|\bacoustic\b|\bunplugged\b|\bpiano\b|\bguitar\b|\bcover\b|\bversion\b|\bedit\b|\bradio\s*edit\b|\balbum\s*version\b|\bsingle\s*version\b|\bextended\b|\bexplicit\b|\bclean\b|\bfull\s*(?:song|audio|version|hd)\b|\boriginal\s*key\b|\b(?:male|female|lower|higher|high|low)\s*key\b|\bkey\s*of\s*[a-g]\b|\bslowed\b|\breverb\b|\bsped\s*up\b|\bnightcore\b|\b8d\b|\btiktok\b|\bshorts\b|\bdolby\b|\batmos\b|\bprod\.?\s*by\b|\bproduced\s*by\b|\bsoundtrack\b|\bost\b|\btheme\s*song\b|\bsing\s*king\b|\bkarafun\b|\bstingray\b|\bzoom\b|\bparty\s*tyme\b|\bcc\s*karaoke\b|sub\s*español|\beng\s*sub\b|\bromaji\b|\bcolor\s*coded\b|\bletra\b|\bparoles\b|\b432\s*hz\b)',
  caseSensitive: false,
);

final RegExp _kPureNoiseSegmentPattern = RegExp(
  r'^(?:karaoke(?:\s+version)?(?:\s+with\s+lyrics)?|karafun(?:\s+karaoke)?|sing\s*king(?:\s+karaoke)?|stingray(?:\s+karaoke)?|cc\s*karaoke|party\s*tyme(?:\s+karaoke)?|zoom\s*karaoke|official\s*(?:music\s*)?video|official\s*lyric(?:s)?\s*video|official\s*audio|official\s*visualizer|official\s*visualiser|official\s*mv|official|music\s*video|lyric(?:s)?\s*video|with\s*lyrics|w/\s*lyrics|lyrics?\s*on\s*screen|lyrics?|instrumental(?:\s+version)?(?:\s+with\s+lyrics)?|backing\s*track|no\s*vocals?|guide\s*melody|piano\s*(?:version|karaoke)|guitar\s*(?:version|karaoke)|acoustic\s*(?:version|karaoke)|full\s*(?:song|audio|version|hd)|(?:male|female|lower|higher|high|low|original)\s*key|hd|4k|uhd|hq|1080p|720p|mv|m/v|remaster(?:ed)?|(?:19|20)\d{2})$',
  caseSensitive: false,
);

final RegExp _kTitleKeywordHintPattern = RegExp(
  r'\b(?:karaoke|lyrics?|cover|style\s+of|instrumental|backing\s+track|sing\s*king|karafun|stingray)\b',
  caseSensitive: false,
);

final RegExp _kTrailingNoisePattern = RegExp(
  r'\s+(?:official\s+music\s+video|official\s+lyric(?:s)?\s+video|official\s+video|official\s+audio|official\s+visualizer|official\s+visualiser|music\s+video|lyric(?:s)?\s+video|karaoke\s+version|karaoke\s+with\s+lyrics|instrumental\s+with\s+lyrics|with\s+lyrics|w/\s*lyrics|lyrics?\s+on\s+screen|backing\s+track|piano\s+karaoke|guitar\s+karaoke|acoustic\s+karaoke|karaoke|instrumental|lyrics?|official|visualizer|visualiser|full\s+song|full\s+audio|1080p|4k|hd|hq|m/v|mv|male\s+key|female\s+key|lower\s+key|higher\s+key|original\s+key|remastered|remaster|sing\s*king|karafun|stingray)\s*$',
  caseSensitive: false,
);

final RegExp _kLeadingPrefixPattern = RegExp(
  r'^(?:karaoke\s*:\s*|lyrics?\s*:\s*|official\s*:\s*|m/?v\s+|\[mv\]\s*)',
  caseSensitive: false,
);

final RegExp _kBySplitPattern = RegExp(
  r'^(.+?)\s+by\s+(.+)$',
  caseSensitive: false,
);
final RegExp _kByLyricGuardPattern = RegExp(
  r'^(?:me|you|myself|yourself|us|them|the\s+way|your\s+side|my\s+side|now|night|day|heart|chance|design|far|fire|all\s+means)$',
  caseSensitive: false,
);
final RegExp _kArtistDoubleQuotedTrackPattern = RegExp(r'^([^"]+)"([^"]+)"$');
final RegExp _kDoubleQuotedArtistTrackPattern = RegExp(r'^"([^"]+)"\s+(.+)$');

final RegExp _kNonWordUnicodePattern =
    RegExp(r'[^\p{L}\p{N}\s]+', unicode: true);
final RegExp _kAsciiAlphaNumPattern = RegExp(r'^[a-z0-9\s]+$');
final RegExp _kArtistSplitPattern = RegExp(
  r'\s*(?:,|&|\band\b|\bfeat\.?\b|\bft\.?\b|\bfeaturing\b|\bx\b)\s*',
  caseSensitive: false,
);

final RegExp _kCandidateVariantPattern = RegExp(
  r'\b(remix|live|acoustic|slowed|sped\s+up|nightcore|demo|instrumental|karaoke)\b',
  caseSensitive: false,
);

const Map<String, String> _kDiacriticFoldMap = <String, String>{
  'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', 'ā': 'a',
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ė': 'e', 'ę': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i', 'į': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', 'ø': 'o', 'ō': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u',
  'ñ': 'n', 'ń': 'n',
  'ç': 'c', 'ć': 'c', 'č': 'c',
  'ý': 'y', 'ÿ': 'y',
  'ß': 'ss', 'æ': 'ae', 'œ': 'oe',
  'š': 's', 'ś': 's', 'ž': 'z', 'ź': 'z', 'ż': 'z', 'ł': 'l',
};

String _normalizeInputChars(String raw) {
  return raw
      .replaceAll(_kZeroWidthPattern, '')
      .replaceAll(_kTrademarkPattern, '')
      .replaceAll('\u00A0', ' ')
      .replaceAll('\u3000', ' ')
      .replaceAll(_kCurlySingleQuotePattern, "'")
      .replaceAll(_kCurlyDoubleQuotePattern, '"')
      .replaceAll(_kDecorativeSymbolPattern, ' ')
      .replaceAll(_kWhitespacePattern, ' ')
      .trim();
}

String _splitCamelCaseIfSingleToken(String value) {
  if (value.contains(' ')) return value;
  return value
      .replaceAllMapped(_kCamelSplitAcronymWord, (_) => ' ')
      .replaceAllMapped(_kCamelSplitLowerUpper, (_) => ' ')
      .replaceAll(_kWhitespacePattern, ' ')
      .trim();
}

String _stripBracketNoise(String input) {
  String out = input.replaceAllMapped(_kAnyBracketPattern, (Match m) {
    final String inner = (m.group(1) ?? '').trim();
    if (inner.isEmpty) return ' ';
    if (_kYearOnlyPattern.hasMatch(inner) ||
        _kFromSoundtrackPattern.hasMatch(inner) ||
        _kBracketNoiseKeywordsPattern.hasMatch(inner)) {
      return ' ';
    }
    return m.group(0)!;
  });
  return out.replaceAll(_kWhitespacePattern, ' ').trim();
}

bool _isPureNoiseSegment(String segment) {
  final String cleaned = segment
      .replaceAll(_kAnyBracketPattern, ' ')
      .replaceAll(_kWhitespacePattern, ' ')
      .trim();
  if (cleaned.isEmpty) return true;
  return _kPureNoiseSegmentPattern.hasMatch(cleaned);
}

String _stripLeadingAndTrailingNoise(String input) {
  String current = input.trim();
  if (current.isEmpty) return '';

  // Strip leading prefixes only if something remains.
  final String withoutPrefix = current.replaceFirst(_kLeadingPrefixPattern, '').trim();
  if (withoutPrefix.isNotEmpty) {
    current = withoutPrefix;
  }

  // Repeatedly strip trailing unbracketed noise suffixes without emptying the value.
  for (int i = 0; i < 6; i++) {
    final String next = current.replaceFirst(_kTrailingNoisePattern, '').trim();
    if (next == current || next.isEmpty) break;
    current = next;
  }

  // Also trim stray outer dashes or pipes left behind by stripping.
  final String trimmedPunct =
      current.replaceAll(RegExp(r'^[-–—―|:,\s]+|[-–—―|:,\s]+$'), '').trim();
  return trimmedPunct.isEmpty ? current : trimmedPunct;
}

({String value, bool wasDoubleQuoted}) _unwrapQuotes(String raw) {
  String trimmed = raw.trim();
  if (trimmed.length >= 2) {
    final String first = trimmed[0];
    final String last = trimmed[trimmed.length - 1];
    if (first == '"' && last == '"') {
      return (
        value: trimmed.substring(1, trimmed.length - 1).trim(),
        wasDoubleQuoted: true,
      );
    }
    if (first == "'" && last == "'") {
      return (
        value: trimmed.substring(1, trimmed.length - 1).trim(),
        wasDoubleQuoted: false,
      );
    }
  }
  return (value: trimmed, wasDoubleQuoted: false);
}

void _addFeaturedArtist(List<String> target, String raw) {
  final String cleaned = raw.replaceAll(_kWhitespacePattern, ' ').trim();
  if (cleaned.isEmpty) return;
  final String norm = normalizeLyricsText(cleaned);
  if (norm.isEmpty) return;
  for (final String existing in target) {
    if (normalizeLyricsText(existing) == norm) return;
  }
  target.add(cleaned);
}

bool _channelMatchesName(String cleanedChannel, String candidate) {
  final String normChan = normalizeLyricsText(cleanedChannel);
  final String normCand = normalizeLyricsText(candidate);
  if (normChan.isEmpty || normCand.isEmpty) return false;
  if (normChan == normCand) return true;

  // Compact space-insensitive check handles handles like "blink182VEVO" vs "Blink-182".
  final String compactChan = normChan.replaceAll(' ', '');
  final String compactCand = normCand.replaceAll(' ', '');
  if (compactChan.length >= 4 &&
      compactCand.length >= 4 &&
      compactChan == compactCand) {
    return true;
  }

  final String paddedChan = ' $normChan ';
  final String paddedCand = ' $normCand ';
  if (normCand.length >= 3 && paddedChan.contains(paddedCand)) return true;
  if (normChan.length >= 3 && paddedCand.contains(paddedChan)) return true;
  return false;
}

/// Cleans YouTube video titles and channel names into structured lookup terms
/// for LRCLIB.
ParsedTrackQuery parseTrackQuery(
  String title,
  String channelName,
) {
  final String normalizedRawTitle = _normalizeInputChars(title);
  final String normalizedChannel = _normalizeInputChars(channelName);
  final bool titleHadNoiseHint = _kTitleKeywordHintPattern.hasMatch(normalizedRawTitle);

  // 1. Analyze channel name.
  final bool isTopicChannel = _kTopicChannelPattern.hasMatch(normalizedChannel);
  final bool isVevoChannel =
      !isTopicChannel &&
      _kVevoChannelPattern.hasMatch(normalizedChannel) &&
      normalizedChannel.replaceFirst(_kVevoChannelPattern, '').trim().isNotEmpty;
  final bool isKaraFunChannel = _kKaraFunPattern.hasMatch(normalizedChannel);
  final bool isAggregatorChannel = !isTopicChannel &&
      !isVevoChannel &&
      _kAggregatorChannelPattern.hasMatch(normalizedChannel);

  String cleanedChannel = '';
  if (isTopicChannel) {
    cleanedChannel = normalizedChannel
        .replaceFirst(_kTopicChannelPattern, '')
        .replaceAll(_kWhitespacePattern, ' ')
        .trim();
  } else if (isVevoChannel) {
    final String withoutVevo = normalizedChannel
        .replaceFirst(_kVevoChannelPattern, '')
        .replaceAll(_kWhitespacePattern, ' ')
        .trim();
    cleanedChannel = _splitCamelCaseIfSingleToken(withoutVevo);
  } else if (!isAggregatorChannel) {
    cleanedChannel = normalizedChannel
        .replaceFirst(_kChannelNoiseSuffixPattern, '')
        .replaceAll(_kWhitespacePattern, ' ')
        .trim();
  }

  // 2. Extract "In the Style of" / "Originally Performed by" artist before stripping.
  String workingTitle = normalizedRawTitle;
  String inTheStyleOfArtist = '';

  final RegExpMatch? styleBracketMatch =
      _kInTheStyleOfBracketPattern.firstMatch(workingTitle);
  if (styleBracketMatch != null) {
    inTheStyleOfArtist = (styleBracketMatch.group(1) ?? '').trim();
    workingTitle = workingTitle
        .replaceRange(styleBracketMatch.start, styleBracketMatch.end, ' ')
        .replaceAll(_kWhitespacePattern, ' ')
        .trim();
  } else {
    final RegExpMatch? stylePlainMatch =
        _kInTheStyleOfPlainPattern.firstMatch(workingTitle);
    if (stylePlainMatch != null) {
      inTheStyleOfArtist = (stylePlainMatch.group(1) ?? '').trim();
      workingTitle = workingTitle
          .replaceRange(stylePlainMatch.start, stylePlainMatch.end, ' ')
          .replaceAll(_kWhitespacePattern, ' ')
          .trim();
    }
  }
  if (inTheStyleOfArtist.isNotEmpty) {
    inTheStyleOfArtist = _stripLeadingAndTrailingNoise(inTheStyleOfArtist);
  }

  // 3. Smart pipe / double-slash / bullet segmentation.
  String? pipeLeft;
  String? pipeRight;
  if (_kPipeSplitPattern.hasMatch(workingTitle)) {
    final List<String> rawParts = workingTitle
        .split(_kPipeSplitPattern)
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList(growable: false);
    final List<String> cleanParts = rawParts
        .where((String s) => !_isPureNoiseSegment(s))
        .toList(growable: false);

    if (cleanParts.isNotEmpty) {
      String? dashPart;
      for (final String part in cleanParts) {
        if (_kSpacedDashSplitPattern.hasMatch(part)) {
          dashPart = part;
          break;
        }
      }
      if (dashPart != null) {
        workingTitle = dashPart;
      } else if (cleanParts.length == 2 &&
          !_kYearOnlyPattern.hasMatch(cleanParts[0]) &&
          !_kYearOnlyPattern.hasMatch(cleanParts[1])) {
        pipeLeft = cleanParts[0];
        pipeRight = cleanParts[1];
        workingTitle = '${cleanParts[0]} - ${cleanParts[1]}';
      } else {
        workingTitle = cleanParts.first;
      }
    }
  }

  // 4. Extract bracketed feat. clauses and strip bracket noise.
  final List<String> featuredArtists = <String>[];
  String extractBracketFeats(String input) {
    return input
        .replaceAllMapped(_kBracketFeatPattern, (Match m) {
          _addFeaturedArtist(featuredArtists, m.group(1) ?? '');
          return ' ';
        })
        .replaceAll(_kWhitespacePattern, ' ')
        .trim();
  }

  // Handle CJK title quotes like `YOASOBI「アイドル」 Official Music Video`.
  String? cjkArtist;
  String? cjkTrack;
  final RegExpMatch? cjkMatch = _kCjkQuotedTitlePattern.firstMatch(workingTitle);
  if (cjkMatch != null) {
    final String maybeArtist =
        _stripLeadingAndTrailingNoise(_stripBracketNoise(extractBracketFeats(cjkMatch.group(1) ?? '')));
    final String maybeTrack =
        _stripBracketNoise(extractBracketFeats(cjkMatch.group(2) ?? ''));
    if (maybeArtist.isNotEmpty && maybeTrack.isNotEmpty) {
      cjkArtist = maybeArtist;
      cjkTrack = maybeTrack;
    }
  }

  workingTitle = extractBracketFeats(workingTitle);
  workingTitle = _stripBracketNoise(workingTitle);
  if (workingTitle.isEmpty) {
    workingTitle = normalizedRawTitle;
  }

  // Unwrap standalone CJK quotes if not already split above.
  if (cjkArtist == null && _kCjkQuoteUnwrapPattern.hasMatch(workingTitle)) {
    workingTitle = workingTitle
        .replaceAllMapped(_kCjkQuoteUnwrapPattern, (Match m) => m.group(1) ?? '')
        .replaceAll(_kWhitespacePattern, ' ')
        .trim();
  }

  // 5. Split Artist / Track across delimiters.
  String? splitLeft;
  String? splitRight;
  bool fromCjkQuote = false;
  bool fromBySplit = false;

  if (cjkArtist != null && cjkTrack != null) {
    splitLeft = cjkArtist;
    splitRight = cjkTrack;
    fromCjkQuote = true;
  } else if (pipeLeft != null && pipeRight != null) {
    splitLeft = _stripBracketNoise(extractBracketFeats(pipeLeft));
    splitRight = _stripBracketNoise(extractBracketFeats(pipeRight));
  } else if (_kSpacedDashSplitPattern.hasMatch(workingTitle)) {
    final List<String> segments = workingTitle
        .split(_kSpacedDashSplitPattern)
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList();

    // Trim leading/trailing pure-noise dash segments (e.g. "Artist - Track - Karaoke").
    while (segments.length > 2 && _isPureNoiseSegment(segments.last)) {
      segments.removeLast();
    }
    while (segments.length > 2 && _isPureNoiseSegment(segments.first)) {
      segments.removeAt(0);
    }

    if (segments.length == 2) {
      splitLeft = segments[0];
      splitRight = segments[1];
    } else if (segments.length > 2) {
      if (!isAggregatorChannel &&
          cleanedChannel.isNotEmpty &&
          _channelMatchesName(cleanedChannel, segments.last)) {
        splitLeft = segments.sublist(0, segments.length - 1).join(' - ');
        splitRight = segments.last;
      } else {
        splitLeft = segments.first;
        splitRight = segments.sublist(1).join(' - ');
      }
    }
  } else if (_kUnspacedEnEmDashPattern.hasMatch(workingTitle)) {
    final int idx = workingTitle.indexOf(_kUnspacedEnEmDashPattern);
    final String left = workingTitle.substring(0, idx).trim();
    final String right = workingTitle.substring(idx + 1).trim();
    if (left.isNotEmpty && right.isNotEmpty) {
      splitLeft = left;
      splitRight = right;
    }
  } else {
    final RegExpMatch? quoteAfter =
        _kArtistDoubleQuotedTrackPattern.firstMatch(workingTitle);
    final RegExpMatch? quoteBefore =
        _kDoubleQuotedArtistTrackPattern.firstMatch(workingTitle);
    if (quoteAfter != null) {
      final String left = quoteAfter.group(1)!.trim();
      final String right = quoteAfter.group(2)!.trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        splitLeft = left;
        splitRight = '"$right"';
      }
    } else if (quoteBefore != null) {
      final String left = quoteBefore.group(1)!.trim();
      final String right = quoteBefore.group(2)!.trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        splitLeft = '"$left"';
        splitRight = right;
      }
    } else {
      final RegExpMatch? byMatch = _kBySplitPattern.firstMatch(workingTitle);
      if (byMatch != null) {
        final String left = _stripLeadingAndTrailingNoise(byMatch.group(1) ?? '');
        final String right = _stripLeadingAndTrailingNoise(byMatch.group(2) ?? '');
        final bool guardedPhrase = _kByLyricGuardPattern.hasMatch(right);
        final bool allowedContext = isAggregatorChannel ||
            titleHadNoiseHint ||
            (!isAggregatorChannel &&
                cleanedChannel.isNotEmpty &&
                _channelMatchesName(cleanedChannel, right));
        if (left.isNotEmpty && right.isNotEmpty && !guardedPhrase && allowedContext) {
          splitLeft = left;
          splitRight = right;
          fromBySplit = true;
        }
      }
    }
  }

  // 6. Clean unbracketed noise, unwrap quotes, and disambiguate Artist vs Track.
  String artistName = '';
  String trackName = '';
  TrackArtistSource artistSource = TrackArtistSource.none;
  bool isOrderAmbiguous = false;
  String altTrackName = '';
  String altArtistName = '';

  if (splitLeft != null && splitRight != null) {
    final ({String value, bool wasDoubleQuoted}) leftUnwrapped =
        _unwrapQuotes(_stripLeadingAndTrailingNoise(splitLeft));
    final ({String value, bool wasDoubleQuoted}) rightUnwrapped =
        _unwrapQuotes(_stripLeadingAndTrailingNoise(splitRight));
    final String left = leftUnwrapped.value;
    final String right = rightUnwrapped.value;

    if (left.isEmpty || right.isEmpty) {
      trackName = left.isNotEmpty ? left : right;
    } else if (fromCjkQuote) {
      artistName = left;
      trackName = right;
      artistSource = TrackArtistSource.title;
    } else if (fromBySplit) {
      trackName = left;
      artistName = right;
      artistSource = TrackArtistSource.title;
    } else if (!isAggregatorChannel &&
        cleanedChannel.isNotEmpty &&
        _channelMatchesName(cleanedChannel, left)) {
      artistName = left;
      trackName = right;
      artistSource = TrackArtistSource.title;
    } else if (!isAggregatorChannel &&
        cleanedChannel.isNotEmpty &&
        _channelMatchesName(cleanedChannel, right)) {
      artistName = right;
      trackName = left;
      artistSource = TrackArtistSource.title;
    } else if (inTheStyleOfArtist.isNotEmpty &&
        _channelMatchesName(inTheStyleOfArtist, right)) {
      artistName = right;
      trackName = left;
      artistSource = TrackArtistSource.inTheStyleOf;
    } else if (inTheStyleOfArtist.isNotEmpty &&
        _channelMatchesName(inTheStyleOfArtist, left)) {
      artistName = left;
      trackName = right;
      artistSource = TrackArtistSource.inTheStyleOf;
    } else if (isKaraFunChannel) {
      trackName = left;
      artistName = right;
      artistSource = TrackArtistSource.title;
      isOrderAmbiguous = true;
      altTrackName = right;
      altArtistName = left;
    } else if (leftUnwrapped.wasDoubleQuoted && !rightUnwrapped.wasDoubleQuoted) {
      trackName = left;
      artistName = right;
      artistSource = TrackArtistSource.title;
    } else if (!leftUnwrapped.wasDoubleQuoted && rightUnwrapped.wasDoubleQuoted) {
      artistName = left;
      trackName = right;
      artistSource = TrackArtistSource.title;
    } else {
      artistName = left;
      trackName = right;
      artistSource = TrackArtistSource.title;
      isOrderAmbiguous = true;
      altTrackName = left;
      altArtistName = right;
    }
  } else {
    final ({String value, bool wasDoubleQuoted}) unwrapped =
        _unwrapQuotes(_stripLeadingAndTrailingNoise(workingTitle));
    trackName = unwrapped.value.isEmpty ? normalizedRawTitle : unwrapped.value;

    if (inTheStyleOfArtist.isNotEmpty) {
      artistName = inTheStyleOfArtist;
      artistSource = TrackArtistSource.inTheStyleOf;
    } else if (!isAggregatorChannel && cleanedChannel.isNotEmpty) {
      artistName = cleanedChannel;
      artistSource = isTopicChannel
          ? TrackArtistSource.topicChannel
          : (isVevoChannel
              ? TrackArtistSource.vevoChannel
              : TrackArtistSource.genericChannel);
    } else {
      artistName = '';
      artistSource = TrackArtistSource.none;
    }
  }

  // 7. Strip unbracketed trailing feat./ft./featuring from track and artist.
  String cleanTrackName = trackName;
  final RegExpMatch? trackFeatMatch =
      _kTrailingFeatPattern.firstMatch(cleanTrackName);
  if (trackFeatMatch != null) {
    final String stripped =
        cleanTrackName.substring(0, trackFeatMatch.start).trim();
    if (stripped.isNotEmpty) {
      _addFeaturedArtist(featuredArtists, trackFeatMatch.group(1) ?? '');
      cleanTrackName = _stripLeadingAndTrailingNoise(stripped);
    }
  }

  String bareTrackName = cleanTrackName;
  final RegExpMatch? trailingParen =
      _kTrailingParentheticalPattern.firstMatch(cleanTrackName);
  if (trailingParen != null) {
    final String stripped =
        cleanTrackName.substring(0, trailingParen.start).trim();
    if (stripped.isNotEmpty) {
      bareTrackName = stripped;
    }
  }

  String primaryArtist = artistName;
  final RegExpMatch? artistFeatMatch =
      _kArtistTrailingFeatPattern.firstMatch(primaryArtist);
  if (artistFeatMatch != null) {
    final String stripped =
        primaryArtist.substring(0, artistFeatMatch.start).trim();
    if (stripped.isNotEmpty) {
      _addFeaturedArtist(featuredArtists, artistFeatMatch.group(1) ?? '');
      primaryArtist = stripped;
    }
  }

  if (isOrderAmbiguous) {
    final RegExpMatch? altFeatMatch =
        _kTrailingFeatPattern.firstMatch(altTrackName);
    if (altFeatMatch != null) {
      final String stripped =
          altTrackName.substring(0, altFeatMatch.start).trim();
      if (stripped.isNotEmpty) {
        altTrackName = _stripLeadingAndTrailingNoise(stripped);
      }
    }
    final RegExpMatch? altArtistFeatMatch =
        _kArtistTrailingFeatPattern.firstMatch(altArtistName);
    if (altArtistFeatMatch != null) {
      final String stripped =
          altArtistName.substring(0, altArtistFeatMatch.start).trim();
      if (stripped.isNotEmpty) {
        altArtistName = stripped;
      }
    }
  }

  // 8. Build primary query (always include artist unless clean track contains it).
  final String normCleanTrack = normalizeLyricsText(cleanTrackName);
  final String normPrimaryArtist = normalizeLyricsText(primaryArtist);
  final String query;
  if (primaryArtist.isNotEmpty &&
      normPrimaryArtist.isNotEmpty &&
      !normCleanTrack.contains(normPrimaryArtist)) {
    query = '$primaryArtist $cleanTrackName'.trim();
  } else {
    query = cleanTrackName.isEmpty ? normalizedRawTitle : cleanTrackName;
  }

  // 9. Build ordered, deduplicated fallback queries (max 3).
  final List<String> searchQueries = <String>[];
  final Set<String> seen = <String>{};
  void addQuery(String candidate) {
    if (searchQueries.length >= 3) return;
    final String trimmed = candidate.replaceAll(_kWhitespacePattern, ' ').trim();
    if (trimmed.isEmpty) return;
    final String key = trimmed.toLowerCase();
    if (seen.add(key)) {
      searchQueries.add(trimmed);
    }
  }

  addQuery(query);
  if (bareTrackName.isNotEmpty && bareTrackName != cleanTrackName) {
    addQuery('$primaryArtist $bareTrackName');
  }
  if (artistName.contains(',')) {
    final String firstArtist = artistName.split(',').first.trim();
    if (firstArtist.isNotEmpty) {
      addQuery('$firstArtist $cleanTrackName');
    }
  }
  if (artistSource == TrackArtistSource.genericChannel &&
      cleanTrackName.isNotEmpty) {
    addQuery(cleanTrackName);
  }

  return ParsedTrackQuery(
    trackName: trackName,
    artistName: artistName,
    query: query,
    cleanTrackName: cleanTrackName,
    bareTrackName: bareTrackName,
    primaryArtist: primaryArtist,
    featuredArtists: List<String>.unmodifiable(featuredArtists),
    artistSource: artistSource,
    isOrderAmbiguous: isOrderAmbiguous,
    isAggregatorChannel: isAggregatorChannel,
    altTrackName: altTrackName,
    altArtistName: altArtistName,
    searchQueries: List<String>.unmodifiable(searchQueries),
    rawTitle: title,
  );
}

/// Normalizes text for fuzzy title/artist comparison: lowercases, folds Latin
/// diacritics, replaces `&` with `and`, removes punctuation while keeping
/// Unicode letters/digits (Latin, CJK, Hangul, Cyrillic, Greek), and collapses
/// whitespace.
String normalizeLyricsText(String input) {
  if (input.isEmpty) return '';
  final String lower = input
      .toLowerCase()
      .replaceAll(_kTrademarkPattern, '')
      .replaceAll(_kCurlySingleQuotePattern, "'")
      .replaceAll('&', ' and ');

  final StringBuffer folded = StringBuffer();
  for (int i = 0; i < lower.length; i++) {
    final String ch = lower[i];
    folded.write(_kDiacriticFoldMap[ch] ?? ch);
  }

  return folded
      .toString()
      .replaceAll(_kNonWordUnicodePattern, ' ')
      .replaceAll(_kWhitespacePattern, ' ')
      .trim();
}

/// Computes token Dice similarity (with exact/whole-word containment bonuses
/// and character bigram fallback for non-ASCII single-token scripts like CJK).
double tokenSimilarity(String normA, String normB) {
  if (normA.isEmpty || normB.isEmpty) return 0.0;
  if (normA == normB) return 1.0;

  final String shorter = normA.length <= normB.length ? normA : normB;
  final String longer = normA.length <= normB.length ? normB : normA;
  final String paddedLonger = ' $longer ';
  final String paddedShorter = ' $shorter ';
  if (paddedLonger.contains(paddedShorter)) {
    return 0.85 + 0.15 * (shorter.length / longer.length);
  }

  final Set<String> tokensA = normA.split(' ').where((String t) => t.isNotEmpty).toSet();
  final Set<String> tokensB = normB.split(' ').where((String t) => t.isNotEmpty).toSet();
  if (tokensA.isNotEmpty && tokensB.isNotEmpty) {
    final bool singleNonAscii = (tokensA.length == 1 && !_kAsciiAlphaNumPattern.hasMatch(normA)) ||
        (tokensB.length == 1 && !_kAsciiAlphaNumPattern.hasMatch(normB));
    if (!singleNonAscii) {
      int intersection = 0;
      for (final String token in tokensA) {
        if (tokensB.contains(token)) intersection++;
      }
      if (intersection > 0) {
        return (2.0 * intersection) / (tokensA.length + tokensB.length);
      }
    }
  }

  // Character bigram Dice fallback (essential for CJK or concatenated names).
  final String compactA = normA.replaceAll(' ', '');
  final String compactB = normB.replaceAll(' ', '');
  if (compactA.length < 2 || compactB.length < 2) {
    return compactA == compactB ? 1.0 : 0.0;
  }
  final Set<String> bigramsA = <String>{
    for (int i = 0; i < compactA.length - 1; i++) compactA.substring(i, i + 2),
  };
  final Set<String> bigramsB = <String>{
    for (int i = 0; i < compactB.length - 1; i++) compactB.substring(i, i + 2),
  };
  int overlap = 0;
  for (final String bg in bigramsA) {
    if (bigramsB.contains(bg)) overlap++;
  }
  if (overlap == 0) return 0.0;
  return (2.0 * overlap) / (bigramsA.length + bigramsB.length);
}

String _stripCandidateTrackNoise(String raw) {
  String out = _stripBracketNoise(raw);
  final RegExpMatch? feat = _kTrailingFeatPattern.firstMatch(out);
  if (feat != null) {
    final String stripped = out.substring(0, feat.start).trim();
    if (stripped.isNotEmpty) out = stripped;
  }
  return _stripLeadingAndTrailingNoise(out);
}

double _artistSimilarity(String expectedArtist, String candidateArtist) {
  final String normExpected = normalizeLyricsText(expectedArtist);
  final String normCandidate = normalizeLyricsText(candidateArtist);
  if (normExpected.isEmpty || normCandidate.isEmpty) return 0.0;

  double best = tokenSimilarity(normExpected, normCandidate);
  if (best >= 1.0) return best;

  final List<String> candParts = candidateArtist
      .split(_kArtistSplitPattern)
      .map(normalizeLyricsText)
      .where((String p) => p.isNotEmpty)
      .toList(growable: false);
  for (final String part in candParts) {
    final double sim = tokenSimilarity(normExpected, part);
    if (sim > best) best = sim;
  }
  final List<String> expParts = expectedArtist
      .split(_kArtistSplitPattern)
      .map(normalizeLyricsText)
      .where((String p) => p.isNotEmpty)
      .toList(growable: false);
  for (final String expPart in expParts) {
    final double sim = tokenSimilarity(expPart, normCandidate);
    if (sim > best) best = sim;
    for (final String candPart in candParts) {
      final double pairSim = tokenSimilarity(expPart, candPart);
      if (pairSim > best) best = pairSim;
    }
  }
  return best;
}

double _durationScore(double deltaSec) {
  if (deltaSec <= 2.0) return 20.0;
  if (deltaSec <= 5.0) return 17.0;
  if (deltaSec <= 10.0) return 13.0;
  if (deltaSec <= 20.0) return 8.0;
  if (deltaSec <= 35.0) return 2.0;
  if (deltaSec <= 60.0) return -8.0;
  return -25.0;
}

double _variantPenalty(String rawTitle, String candidateTrackName) {
  final Set<String> candidateVariants = _kCandidateVariantPattern
      .allMatches(candidateTrackName.toLowerCase())
      .map((RegExpMatch m) => m.group(1)!.replaceAll(_kWhitespacePattern, ' '))
      .toSet();
  if (candidateVariants.isEmpty) return 0.0;

  final Set<String> requestedVariants = _kCandidateVariantPattern
      .allMatches(rawTitle.toLowerCase())
      .map((RegExpMatch m) => m.group(1)!.replaceAll(_kWhitespacePattern, ' '))
      .where((String v) => v != 'karaoke' && v != 'instrumental')
      .toSet();

  for (final String variant in candidateVariants) {
    if (!requestedVariants.contains(variant)) {
      return 10.0;
    }
  }
  return 0.0;
}

/// Scores a candidate record from LRCLIB against [parsed].
///
/// Returns `null` when the candidate fails relevance gates (instrumental-only,
/// wrong track, wrong artist, or extreme duration mismatch).
double? scoreLyricsCandidate({
  required ParsedTrackQuery parsed,
  required String candidateTrackName,
  required String candidateArtistName,
  required int targetDurationSec,
  required double? candidateDurationSec,
  required bool isWordSynced,
  bool isInstrumental = false,
}) {
  if (isInstrumental) return null;

  final double? delta = (targetDurationSec > 0 && candidateDurationSec != null)
      ? (candidateDurationSec - targetDurationSec).abs()
      : null;
  if (delta != null && delta > 90.0) return null;

  final String normCandFull = normalizeLyricsText(candidateTrackName);
  final String normCandStripped =
      normalizeLyricsText(_stripCandidateTrackNoise(candidateTrackName));

  double? evaluateHypothesis({
    required String expectedTrack,
    required String expectedTrackAlt,
    required String expectedArtist,
    required String expectedArtistAlt,
  }) {
    final String normTrack = normalizeLyricsText(expectedTrack);
    final String normTrackAlt = normalizeLyricsText(expectedTrackAlt);

    double trackSim = tokenSimilarity(normTrack, normCandFull);
    final double simStripped = tokenSimilarity(normTrack, normCandStripped);
    if (simStripped > trackSim) trackSim = simStripped;

    if (normTrackAlt.isNotEmpty && normTrackAlt != normTrack) {
      final double s1 = tokenSimilarity(normTrackAlt, normCandFull);
      final double s2 = tokenSimilarity(normTrackAlt, normCandStripped);
      if (s1 > trackSim) trackSim = s1;
      if (s2 > trackSim) trackSim = s2;
    }

    if (trackSim < 0.45) return null;

    double artistSim = 0.0;
    if (expectedArtist.isNotEmpty) {
      artistSim = _artistSimilarity(expectedArtist, candidateArtistName);
    }
    if (expectedArtistAlt.isNotEmpty && expectedArtistAlt != expectedArtist) {
      final double altSim =
          _artistSimilarity(expectedArtistAlt, candidateArtistName);
      if (altSim > artistSim) artistSim = altSim;
    }

    if (expectedArtist.isNotEmpty && artistSim < 0.35) {
      final bool genericEscapeHatch =
          parsed.artistSource == TrackArtistSource.genericChannel &&
              trackSim >= 0.90 &&
              (delta == null || delta <= 10.0);
      if (!genericEscapeHatch) return null;
    }

    final double titleScore = trackSim * 50.0;
    final double artistScore =
        expectedArtist.isEmpty ? 15.0 : artistSim * 35.0;
    final double durScore = delta == null ? 0.0 : _durationScore(delta);
    final double wordBonus = isWordSynced ? 18.0 : 0.0;
    final double penalty = _variantPenalty(parsed.rawTitle, candidateTrackName);

    return titleScore + artistScore + durScore + wordBonus - penalty;
  }

  double? bestScore = evaluateHypothesis(
    expectedTrack: parsed.cleanTrackName,
    expectedTrackAlt: parsed.trackName,
    expectedArtist: parsed.primaryArtist,
    expectedArtistAlt: parsed.artistName,
  );

  if (parsed.isOrderAmbiguous && parsed.altTrackName.isNotEmpty) {
    final double? swappedScore = evaluateHypothesis(
      expectedTrack: parsed.altTrackName,
      expectedTrackAlt: parsed.altTrackName,
      expectedArtist: parsed.altArtistName,
      expectedArtistAlt: parsed.altArtistName,
    );
    if (swappedScore != null &&
        (bestScore == null || swappedScore > bestScore)) {
      bestScore = swappedScore;
    }
  }

  return bestScore;
}
