import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'lyrics_models.dart';

/// Lightweight HTTP client for Karalyr (`https://karalyr.com/api/*`), a free
/// LRCLIB-compatible API serving Enhanced LRC word-synced karaoke lyrics.
class KaralyrClient implements LyricsRepository {
  KaralyrClient({
    http.Client? client,
    this.timeout = const Duration(milliseconds: 3500),
    this.maxCacheEntries = 30,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  static const String _kHost = 'karalyr.com';
  static const Map<String, String> _kHeaders = <String, String>{
    'User-Agent': 'StageCastTV/1.0',
    'Accept': 'application/json',
  };

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final int maxCacheEntries;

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
      debugPrint('Karalyr lookup failed for "$videoId": $e\n$st');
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

    SyncedLyrics? bestLyrics;
    double bestDurationDelta = double.infinity;
    bool bestIsWordSynced = false;

    for (final dynamic item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final String? rawSynced = item['syncedLyrics'] as String?;
      if (rawSynced == null || rawSynced.trim().isEmpty) continue;

      final SyncedLyrics? candidate = _fromRecord(
        item,
        fallbackTrackName: fallbackTrackName,
        fallbackArtistName: fallbackArtistName,
      );
      if (candidate == null) continue;

      final Object? karalyrMeta = item['karalyr'];
      final bool metaWordTiming = karalyrMeta is Map<String, dynamic> &&
          karalyrMeta['has_word_timing'] == true;
      final bool isWordSynced = metaWordTiming ||
          candidate.granularity == LyricsTimingGranularity.wordSynced;

      if (durationSec <= 0) {
        if (isWordSynced) {
          return candidate;
        }
        bestLyrics ??= candidate;
        continue;
      }

      final num? candidateDuration = item['duration'] as num?;
      final double delta = candidateDuration == null
          ? double.maxFinite
          : (candidateDuration.toDouble() - durationSec).abs();

      final bool betterMatch;
      if (bestLyrics == null) {
        betterMatch = true;
      } else if (isWordSynced && !bestIsWordSynced && delta <= 2.0) {
        betterMatch = true;
      } else if (isWordSynced == bestIsWordSynced &&
          delta < bestDurationDelta) {
        betterMatch = true;
      } else if (!isWordSynced &&
          bestIsWordSynced &&
          bestDurationDelta > 2.0 &&
          delta < bestDurationDelta) {
        betterMatch = true;
      } else {
        betterMatch = false;
      }

      if (betterMatch) {
        bestLyrics = candidate;
        bestDurationDelta = delta;
        bestIsWordSynced = isWordSynced;
      }
    }

    return bestLyrics;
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

/// Queries a word-synced primary source (e.g. [KaralyrClient]) and a fallback
/// source (e.g. `LrcLibClient`) in parallel, preferring true word-synced
/// results while guaranteeing zero extra latency on misses or outages.
class CompositeLyricsRepository implements LyricsRepository {
  CompositeLyricsRepository({
    required this.primaryWordSync,
    required this.fallback,
    this.maxCacheEntries = 30,
    VoidCallback? onDispose,
  }) : _onDispose = onDispose;

  final LyricsRepository primaryWordSync;
  final LyricsRepository fallback;
  final int maxCacheEntries;
  final VoidCallback? _onDispose;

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

    final List<SyncedLyrics?> results =
        await Future.wait<SyncedLyrics?>(<Future<SyncedLyrics?>>[
      _safeFetch(
        primaryWordSync,
        label: 'Primary word-sync',
        videoId: videoId,
        title: title,
        channelName: channelName,
        durationSec: durationSec,
      ),
      _safeFetch(
        fallback,
        label: 'Fallback',
        videoId: videoId,
        title: title,
        channelName: channelName,
        durationSec: durationSec,
      ),
    ]);

    final SyncedLyrics? primary = results[0];
    final SyncedLyrics? secondary = results[1];

    final SyncedLyrics? chosen;
    if (primary != null &&
        primary.granularity == LyricsTimingGranularity.wordSynced) {
      chosen = primary;
    } else if (secondary != null &&
        secondary.granularity == LyricsTimingGranularity.wordSynced) {
      chosen = secondary;
    } else if (secondary != null) {
      chosen = secondary;
    } else {
      chosen = primary;
    }

    if (cacheKey.isNotEmpty) {
      _writeCache(cacheKey, chosen);
    }
    return chosen;
  }

  Future<SyncedLyrics?> _safeFetch(
    LyricsRepository repo, {
    required String label,
    required String videoId,
    required String title,
    required String channelName,
    required int durationSec,
  }) async {
    try {
      return await repo.fetchSyncedLyrics(
        videoId: videoId,
        title: title,
        channelName: channelName,
        durationSec: durationSec,
      );
    } catch (e) {
      debugPrint('$label lyrics lookup failed for "$videoId": $e');
      return null;
    }
  }

  void dispose() {
    _onDispose?.call();
  }
}
