import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'lyrics_models.dart';

export 'lyrics_models.dart';

/// Lightweight HTTP client for LRCLIB (`https://lrclib.net/api/*`) with a
/// bounded 30-entry in-memory LRU cache keyed by YouTube `videoId`.
///
/// Uses `/api/get` for exact matches, lightweight `/api/v2/search` metadata
/// discovery hydrated via `/api/get/{id}`, and supports standard LRC,
/// Enhanced LRC (`<mm:ss.xx>`), and LRCLIB `lyricsfile` YAML word-sync.
class LrcLibClient implements LyricsRepository {
  LrcLibClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 6),
    this.maxCacheEntries = 30,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  static const String _kHost = 'lrclib.net';
  static const int _kMaxHydrationAttempts = 2;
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

    final ParsedTrackQuery parsed = parseTrackQuery(title, channelName);
    if (parsed.cleanTrackName.isEmpty && parsed.query.isEmpty) {
      if (cacheKey.isNotEmpty) _writeCache(cacheKey, null);
      return null;
    }

    try {
      SyncedLyrics? lineSyncedFallback;
      if (parsed.artistName.isNotEmpty && parsed.cleanTrackName.isNotEmpty) {
        final SyncedLyrics? exact = await _tryGet(
          trackName: parsed.cleanTrackName,
          artistName: parsed.artistName,
          durationSec: durationSec,
        );
        if (exact != null &&
            exact.granularity == LyricsTimingGranularity.wordSynced) {
          if (cacheKey.isNotEmpty) _writeCache(cacheKey, exact);
          return exact;
        }
        lineSyncedFallback = exact;
      }

      SyncedLyrics? wordSyncedMatch;
      SyncedLyrics? searchFallback;
      try {
        for (final String q in parsed.searchQueries) {
          final SyncedLyrics? candidate = await _trySearch(
            query: q,
            parsed: parsed,
            durationSec: durationSec,
            wordSyncOnly: lineSyncedFallback != null,
          );
          if (candidate == null) continue;
          if (candidate.granularity == LyricsTimingGranularity.wordSynced) {
            wordSyncedMatch = candidate;
            break;
          }
          searchFallback ??= candidate;
          break;
        }
      } catch (e) {
        if (lineSyncedFallback == null) {
          rethrow;
        }
        debugPrint(
          'LRCLIB search upgrade failed for "$videoId", keeping /api/get result: $e',
        );
      }

      final SyncedLyrics? result =
          wordSyncedMatch ?? lineSyncedFallback ?? searchFallback;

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

    final Object? decoded =
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    if (decoded is! Map<String, dynamic>) return null;
    return _fromRecord(
      decoded,
      fallbackTrackName: trackName,
      fallbackArtistName: artistName,
    );
  }

  Future<SyncedLyrics?> _tryGetById(
    int id, {
    required String fallbackTrackName,
    required String fallbackArtistName,
  }) async {
    try {
      final Uri uri = Uri.https(_kHost, '/api/get/$id');
      final http.Response response =
          await _client.get(uri, headers: _kHeaders).timeout(timeout);
      if (response.statusCode != 200) {
        return null;
      }

      final Object? decoded =
          jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (decoded is! Map<String, dynamic>) return null;
      return _fromRecord(
        decoded,
        fallbackTrackName: fallbackTrackName,
        fallbackArtistName: fallbackArtistName,
      );
    } catch (e) {
      debugPrint('LRCLIB /api/get/$id hydration failed: $e');
      return null;
    }
  }

  Future<SyncedLyrics?> _trySearch({
    required String query,
    required ParsedTrackQuery parsed,
    required int durationSec,
    bool wordSyncOnly = false,
  }) async {
    final Uri uri = Uri.https(
      _kHost,
      '/api/v2/search',
      <String, String>{'q': query},
    );
    final http.Response response =
        await _client.get(uri, headers: _kHeaders).timeout(timeout);
    if (response.statusCode != 200) {
      return null;
    }

    final Object? decoded =
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    if (decoded is! List<dynamic>) return null;

    final List<({int id, double score})> candidates =
        <({int id, double score})>[];

    for (final dynamic item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final Object? rawId = item['id'];
      if (rawId is! int) continue;

      final bool isWordSynced = item['hasWordSync'] == true;
      final bool hasSynced = item['hasSyncedLyrics'] == true;
      if (wordSyncOnly ? !isWordSynced : (!isWordSynced && !hasSynced)) {
        continue;
      }

      final num? candidateDuration = item['duration'] as num?;
      final double? score = scoreLyricsCandidate(
        parsed: parsed,
        candidateTrackName: (item['trackName'] as String?) ?? '',
        candidateArtistName: (item['artistName'] as String?) ?? '',
        targetDurationSec: durationSec,
        candidateDurationSec: candidateDuration?.toDouble(),
        isWordSynced: isWordSynced,
        isInstrumental: item['instrumental'] == true,
      );
      if (score == null) continue;

      candidates.add((id: rawId, score: score));
    }

    if (candidates.isEmpty) return null;

    candidates.sort(
      (({int id, double score}) a, ({int id, double score}) b) =>
          b.score.compareTo(a.score),
    );

    final String fallbackTrack = parsed.cleanTrackName;
    final String fallbackArtist = parsed.artistName;
    final int limit = candidates.length < _kMaxHydrationAttempts
        ? candidates.length
        : _kMaxHydrationAttempts;

    for (int i = 0; i < limit; i++) {
      final SyncedLyrics? hydrated = await _tryGetById(
        candidates[i].id,
        fallbackTrackName: fallbackTrack,
        fallbackArtistName: fallbackArtist,
      );
      if (hydrated == null) continue;
      if (wordSyncOnly &&
          hydrated.granularity != LyricsTimingGranularity.wordSynced) {
        continue;
      }
      return hydrated;
    }

    return null;
  }

  SyncedLyrics? _fromRecord(
    Map<String, dynamic> record, {
    required String fallbackTrackName,
    required String fallbackArtistName,
  }) {
    final String trackName =
        (record['trackName'] as String?)?.trim() ?? fallbackTrackName;
    final String artistName =
        (record['artistName'] as String?)?.trim() ?? fallbackArtistName;

    // Prefer LRCLIB lyricsfile YAML when it provides true word-level timing.
    final String? rawLyricsFile = record['lyricsfile'] as String?;
    if (rawLyricsFile != null && rawLyricsFile.trim().isNotEmpty) {
      final List<LyricLine> yamlLines = parseLyricsFile(rawLyricsFile);
      if (yamlLines.any((LyricLine l) => l.hasWordTimings)) {
        return SyncedLyrics(
          trackName: trackName.isEmpty ? fallbackTrackName : trackName,
          artistName: artistName.isEmpty ? fallbackArtistName : artistName,
          lines: yamlLines,
          granularity: LyricsTimingGranularity.wordSynced,
        );
      }
    }

    final String? rawSynced = record['syncedLyrics'] as String?;
    if (rawSynced == null || rawSynced.trim().isEmpty) return null;

    final List<LyricLine> lines = parseLrc(rawSynced);
    if (lines.isEmpty) return null;

    return SyncedLyrics(
      trackName: trackName.isEmpty ? fallbackTrackName : trackName,
      artistName: artistName.isEmpty ? fallbackArtistName : artistName,
      lines: lines,
    );
  }

  void clearCache() => _cache.clear();

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}

final lyricsRepositoryProvider = Provider<LyricsRepository>((Ref ref) {
  final LrcLibClient lrclib = LrcLibClient();
  ref.onDispose(lrclib.dispose);
  return lrclib;
});
