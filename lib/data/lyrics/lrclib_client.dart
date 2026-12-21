import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

@immutable
class LyricLine {
  const LyricLine({
    required this.timestampMs,
    required this.text,
  });

  final int timestampMs;
  final String text;
}

@immutable
class SyncedLyrics {
  const SyncedLyrics({
    required this.trackName,
    required this.artistName,
    required this.lines,
  });

  final String trackName;
  final String artistName;
  final List<LyricLine> lines;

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

  /// Active lyric line text at [positionMs], or `null` during intros/breaks.
  String? activeLineAt(int positionMs) {
    final int idx = activeIndexAt(positionMs);
    if (idx < 0 || idx >= lines.length) return null;
    final String text = lines[idx].text.trim();
    return text.isEmpty ? null : text;
  }

  /// Next non-empty lyric line after the active line at [positionMs].
  String? nextLineAt(int positionMs) {
    final int idx = activeIndexAt(positionMs);
    for (int i = idx + 1; i < lines.length; i++) {
      final String text = lines[i].text.trim();
      if (text.isNotEmpty) {
        return text;
      }
    }
    return null;
  }
}

final RegExp _kTimestampPattern = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
final RegExp _kOffsetPattern = RegExp(r'^\[offset:\s*([+-]?\d+)\s*\]$', caseSensitive: false);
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

/// Parses `.lrc` content into chronologically sorted [LyricLine] entries.
///
/// Supports `[mm:ss.xx]`, `[mm:ss.xxx]`, `[mm:ss.x]`, `[mm:ss]`, and
/// `[mm:ss:xx]` timestamps, multiple timestamps per line, `[offset:+/-ms]`,
/// metadata tag skipping, and blank instrumental pause markers.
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
      final int minutes = int.tryParse(match.group(1) ?? '') ?? 0;
      final int seconds = int.tryParse(match.group(2) ?? '') ?? 0;
      final String? fracRaw = match.group(3);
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
      timestamps.add(totalMs < 0 ? 0 : totalMs);
      cursor = match.end;
    }

    final String text = trimmed.substring(cursor).trim();
    for (final int ts in timestamps) {
      parsed.add(LyricLine(timestampMs: ts, text: text));
    }
  }

  parsed.sort((LyricLine a, LyricLine b) => a.timestampMs.compareTo(b.timestampMs));
  return List<LyricLine>.unmodifiable(parsed);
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

  final RegExpMatch? splitMatch = _kArtistTrackSplitPattern.firstMatch(cleanedTitle);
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

abstract class LyricsRepository {
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  });
}

/// Lightweight HTTP client for LRCLIB (`https://lrclib.net/api/*`) with a
/// bounded 30-entry in-memory LRU cache keyed by YouTube `videoId`.
class LrcLibClient implements LyricsRepository {
  LrcLibClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 6),
    this.maxCacheEntries = 30,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  static const String _kHost = 'lrclib.net';
  static const Map<String, String> _kHeaders = <String, String>{
    'User-Agent': 'StageCastTV/1.0',
    'Accept': 'application/json',
  };

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final int maxCacheEntries;

  // LinkedHashMap maintains insertion order for LRU eviction.
  final LinkedHashMap<String, SyncedLyrics?> _cache =
      LinkedHashMap<String, SyncedLyrics?>();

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
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  }) async {
    final String cacheKey = videoId.trim();
    if (cacheKey.isNotEmpty && _cache.containsKey(cacheKey)) {
      return _readCache(cacheKey);
    }

    final ({String trackName, String artistName, String query}) parsed =
        parseTrackQuery(title, channelName);
    if (parsed.trackName.isEmpty && parsed.query.isEmpty) {
      if (cacheKey.isNotEmpty) _writeCache(cacheKey, null);
      return null;
    }

    try {
      SyncedLyrics? result;
      if (parsed.artistName.isNotEmpty && parsed.trackName.isNotEmpty) {
        result = await _tryGet(
          trackName: parsed.trackName,
          artistName: parsed.artistName,
          durationSec: durationSec,
        );
      }

      result ??= await _trySearch(
        query: parsed.query,
        fallbackTrackName: parsed.trackName,
        fallbackArtistName: parsed.artistName,
        durationSec: durationSec,
      );

      if (cacheKey.isNotEmpty) _writeCache(cacheKey, result);
      return result;
    } catch (e, st) {
      debugPrint('LRCLIB lookup failed for "$videoId": $e\n$st');
      return null;
    }
  }

  Future<SyncedLyrics?> _tryGet({
    required String trackName,
    required String artistName,
    required int durationSec,
  }) async {
    final Map<String, String> params = <String, String>{
      'track_name': trackName,
      'artist_name': artistName,
      if (durationSec > 0) 'duration': durationSec.toString(),
    };
    final Uri uri = Uri.https(_kHost, '/api/get', params);
    final http.Response response =
        await _client.get(uri, headers: _kHeaders).timeout(timeout);
    if (response.statusCode != 200) {
      return null;
    }

    final Object? decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) return null;
    return _fromRecord(
      decoded,
      fallbackTrackName: trackName,
      fallbackArtistName: artistName,
    );
  }

  Future<SyncedLyrics?> _trySearch({
    required String query,
    required String fallbackTrackName,
    required String fallbackArtistName,
    required int durationSec,
  }) async {
    final Uri uri = Uri.https(
      _kHost,
      '/api/search',
      <String, String>{'q': query},
    );
    final http.Response response =
        await _client.get(uri, headers: _kHeaders).timeout(timeout);
    if (response.statusCode != 200) {
      return null;
    }

    final Object? decoded = jsonDecode(response.body);
    if (decoded is! List<dynamic>) return null;

    Map<String, dynamic>? bestRecord;
    double bestDurationDelta = double.infinity;

    for (final dynamic item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final String? rawSynced = item['syncedLyrics'] as String?;
      if (rawSynced == null || rawSynced.trim().isEmpty) continue;

      if (durationSec <= 0) {
        bestRecord = item;
        break;
      }

      final num? candidateDuration = item['duration'] as num?;
      final double delta = candidateDuration == null
          ? double.maxFinite
          : (candidateDuration.toDouble() - durationSec).abs();
      if (bestRecord == null || delta < bestDurationDelta) {
        bestRecord = item;
        bestDurationDelta = delta;
      }
    }

    if (bestRecord == null) return null;
    return _fromRecord(
      bestRecord,
      fallbackTrackName: fallbackTrackName,
      fallbackArtistName: fallbackArtistName,
    );
  }

  SyncedLyrics? _fromRecord(
    Map<String, dynamic> record, {
    required String fallbackTrackName,
    required String fallbackArtistName,
  }) {
    final String? rawSynced = record['syncedLyrics'] as String?;
    if (rawSynced == null || rawSynced.trim().isEmpty) return null;

    final List<LyricLine> lines = parseLrc(rawSynced);
    if (lines.isEmpty) return null;

    final String trackName =
        (record['trackName'] as String?)?.trim() ?? fallbackTrackName;
    final String artistName =
        (record['artistName'] as String?)?.trim() ?? fallbackArtistName;

    return SyncedLyrics(
      trackName: trackName.isEmpty ? fallbackTrackName : trackName,
      artistName: artistName.isEmpty ? fallbackArtistName : artistName,
      lines: lines,
    );
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}

final lyricsRepositoryProvider = Provider<LyricsRepository>((Ref ref) {
  final LrcLibClient client = LrcLibClient();
  ref.onDispose(client.dispose);
  return client;
});
