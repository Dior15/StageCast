import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'karalyr_client.dart';
import 'lyrics_models.dart';

export 'karalyr_client.dart' show KaralyrClient, CompositeLyricsRepository;
export 'lyrics_models.dart';

/// Lightweight HTTP client for LRCLIB (`https://lrclib.net/api/*`) with a
/// bounded 30-entry in-memory LRU cache keyed by YouTube `videoId`.
///
/// Supports standard LRC, Enhanced LRC (`<mm:ss.xx>`), and LRCLIB `lyricsfile`
/// YAML word-synced payloads.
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

  bool _recordHasWordSyncHint(Map<String, dynamic> record) {
    if (record['hasWordSync'] == true) return true;
    final String? lyricsFile = record['lyricsfile'] as String?;
    if (lyricsFile != null && lyricsFile.contains('words:')) return true;
    final String? rawSynced = record['syncedLyrics'] as String?;
    if (rawSynced != null && rawSynced.contains('<')) return true;
    return false;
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
    bool bestIsWordSynced = false;

    for (final dynamic item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final String? rawSynced = item['syncedLyrics'] as String?;
      final String? rawLyricsFile = item['lyricsfile'] as String?;
      final bool hasSynced = rawSynced != null && rawSynced.trim().isNotEmpty;
      final bool hasLyricsFile =
          rawLyricsFile != null && rawLyricsFile.trim().isNotEmpty;
      if (!hasSynced && !hasLyricsFile) continue;

      final bool isWordSynced = _recordHasWordSyncHint(item);

      if (durationSec <= 0) {
        if (isWordSynced) {
          bestRecord = item;
          bestIsWordSynced = true;
          break;
        }
        bestRecord ??= item;
        continue;
      }

      final num? candidateDuration = item['duration'] as num?;
      final double delta = candidateDuration == null
          ? double.maxFinite
          : (candidateDuration.toDouble() - durationSec).abs();

      final bool betterMatch;
      if (bestRecord == null) {
        betterMatch = true;
      } else if (isWordSynced && !bestIsWordSynced && delta <= 2.0) {
        betterMatch = true;
      } else if (isWordSynced &&
          !bestIsWordSynced &&
          delta < bestDurationDelta) {
        betterMatch = true;
      } else if (!isWordSynced &&
          bestIsWordSynced &&
          bestDurationDelta <= 2.0) {
        betterMatch = false;
      } else if (delta < bestDurationDelta) {
        // When switching to a word-synced candidate earlier, only replace it
        // with a line-synced candidate if the word-synced one was > 2s off.
        betterMatch = isWordSynced || !bestIsWordSynced || bestDurationDelta > 2.0;
      } else {
        betterMatch = false;
      }

      if (betterMatch) {
        bestRecord = item;
        bestDurationDelta = delta;
        bestIsWordSynced = isWordSynced;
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

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}

final lyricsRepositoryProvider = Provider<LyricsRepository>((Ref ref) {
  final KaralyrClient karalyr = KaralyrClient();
  final LrcLibClient lrclib = LrcLibClient();
  final CompositeLyricsRepository composite = CompositeLyricsRepository(
    primaryWordSync: karalyr,
    fallback: lrclib,
    onDispose: () {
      karalyr.dispose();
      lrclib.dispose();
    },
  );
  ref.onDispose(composite.dispose);
  return composite;
});
