import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';
import '../../features/queue/queue_models.dart';
import '../youtube/stream_extractor.dart';

/// Returns the standard YouTube medium-quality thumbnail URL fallback for [videoId].
String youtubeThumbnailFallbackUrl(String videoId) {
  final String trimmed = videoId.trim();
  if (trimmed.isEmpty) return '';
  return 'https://i.ytimg.com/vi/$trimmed/mqdefault.jpg';
}

const List<String> _kAvatarPalette = <String>[
  '#00E5FF',
  '#3FB950',
  '#D29922',
  '#F778BA',
  '#A371F7',
  '#58A6FF',
  '#FF7B72',
  '#79C0FF',
];

@immutable
class SingerProfile {
  const SingerProfile({
    required this.id,
    required this.name,
    required this.avatarColor,
    required this.createdAt,
  });

  final int id;
  final String name;
  final String avatarColor;
  final int createdAt;

  Map<String, Object?> toApiJson() => <String, Object?>{
        'id': id,
        'name': name,
        'avatarColor': avatarColor,
      };
}

@immutable
class SingerSongPref {
  const SingerSongPref({
    required this.singerId,
    required this.videoId,
    required this.title,
    required this.semitoneOffset,
    required this.tempoMultiplier,
    required this.vocalCutDefault,
    this.vocalVolumeDefault = kDefaultVocalCutVolume,
    this.lyricsDefault = false,
    required this.lastSungAt,
  });

  final int singerId;
  final String videoId;
  final String title;
  final int semitoneOffset;
  final double tempoMultiplier;
  final bool vocalCutDefault;
  final double vocalVolumeDefault;
  final bool lyricsDefault;
  final int lastSungAt;
}

@immutable
class RecentFavorite {
  const RecentFavorite({
    required this.videoId,
    required this.title,
    required this.singerName,
    required this.semitoneOffset,
    required this.tempoMultiplier,
    required this.lastSungAt,
    this.channelName = '',
    this.durationSec = 0,
    this.thumbnailUrl = '',
    this.lyricsDefault = false,
  });

  final String videoId;
  final String title;
  final String singerName;
  final int semitoneOffset;
  final double tempoMultiplier;
  final int lastSungAt;
  final String channelName;
  final int durationSec;
  final String thumbnailUrl;
  final bool lyricsDefault;

  /// Returns the persisted thumbnail URL, or a standard YouTube fallback derived
  /// from [videoId] for legacy rows migrated from earlier schemas.
  String get effectiveThumbnailUrl => thumbnailUrl.trim().isNotEmpty
      ? thumbnailUrl.trim()
      : youtubeThumbnailFallbackUrl(videoId);

  /// Converts this recent play entry into a playable [YoutubeTrack].
  YoutubeTrack toYoutubeTrack() {
    return YoutubeTrack(
      videoId: videoId,
      title: title,
      channelName: channelName.isNotEmpty ? channelName : singerName,
      durationSec: durationSec,
      thumbnailUrl: effectiveThumbnailUrl,
    );
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final Directory dir = await getApplicationDocumentsDirectory();
    final File file =
        File('${dir.path}${Platform.pathSeparator}stagecast.sqlite');
    return NativeDatabase.createInBackground(file);
  });
}

String _pickAvatarColor(String name) {
  final String normalized = name.trim().toLowerCase();
  int hash = 0;
  for (int i = 0; i < normalized.length; i++) {
    hash = ((hash * 31) + normalized.codeUnitAt(i)) & 0x7FFFFFFF;
  }
  return _kAvatarPalette[hash % _kAvatarPalette.length];
}

double _clampAndRoundTempo(double tempo) {
  final double clamped = tempo.clamp(kMinTempo, kMaxTempo);
  return (clamped * 100).round() / 100.0;
}

double _clampAndRoundVocalVolume(double volume) {
  final double clamped = volume.clamp(kMinVocalVolume, kMaxVocalVolume);
  return (clamped * 100).round() / 100.0;
}

/// Drift SQLite persistence matching the exact schema in
/// `docs/02_TDD_Architecture.md` §2.4 without requiring build_runner codegen.
class AppDatabase extends GeneratedDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 3;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      const <TableInfo<Table, Object?>>[];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await customStatement('''
CREATE TABLE singers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  avatar_color TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
          await customStatement('''
CREATE TABLE singer_song_prefs (
  singer_id INTEGER NOT NULL REFERENCES singers(id) ON DELETE CASCADE,
  video_id TEXT NOT NULL,
  title TEXT NOT NULL,
  channel_name TEXT NOT NULL DEFAULT '',
  duration_sec INTEGER NOT NULL DEFAULT 0,
  thumbnail_url TEXT NOT NULL DEFAULT '',
  semitone_offset INTEGER NOT NULL DEFAULT 0,   -- -6 to +6
  tempo_multiplier REAL NOT NULL DEFAULT 1.0,   -- 0.75 to 1.25
  vocal_cut_default INTEGER NOT NULL DEFAULT 0, -- boolean
  vocal_volume_default REAL NOT NULL DEFAULT 0.0, -- 0.0 (cut) to 1.0 (full)
  lyrics_default INTEGER NOT NULL DEFAULT 0,    -- boolean
  last_sung_at INTEGER NOT NULL,
  PRIMARY KEY (singer_id, video_id)
);
''');
          await customStatement('''
CREATE TABLE queue_items (
  id TEXT PRIMARY KEY, -- UUID
  video_id TEXT NOT NULL,
  title TEXT NOT NULL,
  channel_name TEXT NOT NULL,
  duration_sec INTEGER NOT NULL,
  thumbnail_url TEXT NOT NULL,
  singer_name TEXT NOT NULL,
  semitone_offset INTEGER NOT NULL DEFAULT 0,
  tempo_multiplier REAL NOT NULL DEFAULT 1.0,
  vocal_cut INTEGER NOT NULL DEFAULT 0,
  vocal_volume REAL NOT NULL DEFAULT 0.0,
  lyrics_enabled INTEGER NOT NULL DEFAULT 0,
  position INTEGER NOT NULL
);
''');
        },
        onUpgrade: (Migrator m, int from, int to) async {
          if (from < 2) {
            await customStatement(
              'ALTER TABLE singer_song_prefs ADD COLUMN vocal_volume_default REAL NOT NULL DEFAULT 0.0',
            );
            await customStatement(
              'ALTER TABLE singer_song_prefs ADD COLUMN lyrics_default INTEGER NOT NULL DEFAULT 0',
            );
            await customStatement(
              'ALTER TABLE queue_items ADD COLUMN vocal_volume REAL NOT NULL DEFAULT 0.0',
            );
            await customStatement(
              'ALTER TABLE queue_items ADD COLUMN lyrics_enabled INTEGER NOT NULL DEFAULT 0',
            );
          }
          if (from < 3) {
            await customStatement(
              "ALTER TABLE singer_song_prefs ADD COLUMN channel_name TEXT NOT NULL DEFAULT ''",
            );
            await customStatement(
              'ALTER TABLE singer_song_prefs ADD COLUMN duration_sec INTEGER NOT NULL DEFAULT 0',
            );
            await customStatement(
              "ALTER TABLE singer_song_prefs ADD COLUMN thumbnail_url TEXT NOT NULL DEFAULT ''",
            );
          }
        },
        beforeOpen: (OpeningDetails details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  /// Inserts a singer if missing (case-insensitive) and returns the stored row.
  Future<SingerProfile> upsertSinger(String name) async {
    final String normalized = name.trim().isEmpty ? 'Guest' : name.trim();
    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    final String color = _pickAvatarColor(normalized);

    await customInsert(
      'INSERT OR IGNORE INTO singers (name, avatar_color, created_at) '
      'VALUES (?, ?, ?)',
      variables: <Variable<Object>>[
        Variable.withString(normalized),
        Variable.withString(color),
        Variable.withInt(nowMs),
      ],
    );

    final QueryRow row = await customSelect(
      'SELECT id, name, avatar_color, created_at '
      'FROM singers WHERE name = ? COLLATE NOCASE LIMIT 1',
      variables: <Variable<Object>>[Variable.withString(normalized)],
    ).getSingle();

    return SingerProfile(
      id: row.read<int>('id'),
      name: row.read<String>('name'),
      avatarColor: row.read<String>('avatar_color'),
      createdAt: row.read<int>('created_at'),
    );
  }

  /// Returns all known singer profiles ordered alphabetically (case-insensitive).
  Future<List<SingerProfile>> getAllSingers() async {
    final List<QueryRow> rows = await customSelect(
      'SELECT id, name, avatar_color, created_at '
      'FROM singers ORDER BY name COLLATE NOCASE ASC',
    ).get();

    return rows
        .map(
          (QueryRow row) => SingerProfile(
            id: row.read<int>('id'),
            name: row.read<String>('name'),
            avatarColor: row.read<String>('avatar_color'),
            createdAt: row.read<int>('created_at'),
          ),
        )
        .toList(growable: false);
  }

  /// Looks up a singer's remembered key/tempo/vocal-cut preference for [videoId].
  Future<SingerSongPref?> getSingerSongPref(
    String singerName,
    String videoId,
  ) async {
    final String normalizedName =
        singerName.trim().isEmpty ? 'Guest' : singerName.trim();
    final String normalizedVideoId = videoId.trim();
    if (normalizedVideoId.isEmpty) return null;

    final QueryRow? row = await customSelect(
      'SELECT p.singer_id, p.video_id, p.title, p.semitone_offset, '
      'p.tempo_multiplier, p.vocal_cut_default, p.vocal_volume_default, '
      'p.lyrics_default, p.last_sung_at '
      'FROM singer_song_prefs p '
      'INNER JOIN singers s ON s.id = p.singer_id '
      'WHERE s.name = ? COLLATE NOCASE AND p.video_id = ? '
      'LIMIT 1',
      variables: <Variable<Object>>[
        Variable.withString(normalizedName),
        Variable.withString(normalizedVideoId),
      ],
    ).getSingleOrNull();

    if (row == null) return null;

    return SingerSongPref(
      singerId: row.read<int>('singer_id'),
      videoId: row.read<String>('video_id'),
      title: row.read<String>('title'),
      semitoneOffset: row.read<int>('semitone_offset'),
      tempoMultiplier: row.read<double>('tempo_multiplier'),
      vocalCutDefault: row.read<int>('vocal_cut_default') != 0,
      vocalVolumeDefault:
          _clampAndRoundVocalVolume(row.read<double>('vocal_volume_default')),
      lyricsDefault: row.read<int>('lyrics_default') != 0,
      lastSungAt: row.read<int>('last_sung_at'),
    );
  }

  /// Upserts a singer's key/tempo/vocal-cut/lyrics preference for [videoId].
  Future<void> saveSingerSongPref({
    required String singerName,
    required String videoId,
    required String title,
    required int semitoneOffset,
    required double tempoMultiplier,
    required bool vocalCutDefault,
    double vocalVolumeDefault = kDefaultVocalCutVolume,
    bool lyricsDefault = false,
    String channelName = '',
    int durationSec = 0,
    String thumbnailUrl = '',
  }) async {
    final String normalizedVideoId = videoId.trim();
    if (normalizedVideoId.isEmpty) return;

    final int clampedSemitones =
        semitoneOffset.clamp(kMinSemitones, kMaxSemitones);
    final double clampedTempo = _clampAndRoundTempo(tempoMultiplier);
    final double clampedVocalVolume =
        _clampAndRoundVocalVolume(vocalVolumeDefault);
    final String normalizedChannel = channelName.trim();
    final int normalizedDuration = durationSec < 0 ? 0 : durationSec;
    final String normalizedThumbnail = thumbnailUrl.trim();
    final int nowMs = DateTime.now().millisecondsSinceEpoch;

    await transaction(() async {
      final SingerProfile singer = await upsertSinger(singerName);
      await customStatement(
        'INSERT INTO singer_song_prefs ('
        'singer_id, video_id, title, channel_name, duration_sec, thumbnail_url, '
        'semitone_offset, tempo_multiplier, vocal_cut_default, '
        'vocal_volume_default, lyrics_default, last_sung_at'
        ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(singer_id, video_id) DO UPDATE SET '
        'title = excluded.title, '
        "channel_name = CASE WHEN excluded.channel_name <> '' THEN excluded.channel_name ELSE singer_song_prefs.channel_name END, "
        'duration_sec = CASE WHEN excluded.duration_sec > 0 THEN excluded.duration_sec ELSE singer_song_prefs.duration_sec END, '
        "thumbnail_url = CASE WHEN excluded.thumbnail_url <> '' THEN excluded.thumbnail_url ELSE singer_song_prefs.thumbnail_url END, "
        'semitone_offset = excluded.semitone_offset, '
        'tempo_multiplier = excluded.tempo_multiplier, '
        'vocal_cut_default = excluded.vocal_cut_default, '
        'vocal_volume_default = excluded.vocal_volume_default, '
        'lyrics_default = excluded.lyrics_default, '
        'last_sung_at = excluded.last_sung_at',
        <Object>[
          singer.id,
          normalizedVideoId,
          title,
          normalizedChannel,
          normalizedDuration,
          normalizedThumbnail,
          clampedSemitones,
          clampedTempo,
          vocalCutDefault ? 1 : 0,
          clampedVocalVolume,
          lyricsDefault ? 1 : 0,
          nowMs,
        ],
      );
    });
  }

  /// Returns recently sung songs ordered by `last_sung_at DESC`, deduplicated
  /// by `video_id`.
  Future<List<RecentFavorite>> getRecentFavorites({int limit = 12}) async {
    final List<QueryRow> rows = await customSelect(
      'SELECT p.video_id, p.title, p.channel_name, p.duration_sec, '
      'p.thumbnail_url, s.name AS singer_name, p.semitone_offset, '
      'p.tempo_multiplier, p.lyrics_default, p.last_sung_at '
      'FROM singer_song_prefs p '
      'INNER JOIN singers s ON s.id = p.singer_id '
      'ORDER BY p.last_sung_at DESC '
      'LIMIT ?',
      variables: <Variable<Object>>[Variable.withInt(limit * 4)],
    ).get();

    final Set<String> seenVideoIds = <String>{};
    final List<RecentFavorite> favorites = <RecentFavorite>[];
    for (final QueryRow row in rows) {
      final String videoId = row.read<String>('video_id');
      if (!seenVideoIds.add(videoId)) continue;
      favorites.add(
        RecentFavorite(
          videoId: videoId,
          title: row.read<String>('title'),
          channelName: row.read<String>('channel_name'),
          durationSec: row.read<int>('duration_sec'),
          thumbnailUrl: row.read<String>('thumbnail_url'),
          singerName: row.read<String>('singer_name'),
          semitoneOffset: row.read<int>('semitone_offset'),
          tempoMultiplier: row.read<double>('tempo_multiplier'),
          lyricsDefault: row.read<int>('lyrics_default') != 0,
          lastSungAt: row.read<int>('last_sung_at'),
        ),
      );
      if (favorites.length >= limit) break;
    }
    return List<RecentFavorite>.unmodifiable(favorites);
  }

  /// Loads persisted queue items ordered by `position ASC`.
  Future<List<QueueItem>> loadQueueItems() async {
    final List<QueryRow> rows = await customSelect(
      'SELECT id, video_id, title, channel_name, duration_sec, thumbnail_url, '
      'singer_name, semitone_offset, tempo_multiplier, vocal_cut, '
      'vocal_volume, lyrics_enabled '
      'FROM queue_items ORDER BY position ASC',
    ).get();

    return rows
        .map(
          (QueryRow row) => QueueItem(
            id: row.read<String>('id'),
            videoId: row.read<String>('video_id'),
            title: row.read<String>('title'),
            channelName: row.read<String>('channel_name'),
            durationSec: row.read<int>('duration_sec'),
            thumbnailUrl: row.read<String>('thumbnail_url'),
            singerName: row.read<String>('singer_name'),
            semitoneOffset: row.read<int>('semitone_offset'),
            tempoMultiplier: row.read<double>('tempo_multiplier'),
            vocalCut: row.read<int>('vocal_cut') != 0,
            vocalVolume:
                _clampAndRoundVocalVolume(row.read<double>('vocal_volume')),
            lyricsEnabled: row.read<int>('lyrics_enabled') != 0,
          ),
        )
        .toList(growable: false);
  }

  /// Replaces the persisted queue table transactionally with `0..N-1` positions.
  Future<void> replaceQueueItems(List<QueueItem> items) async {
    await transaction(() async {
      await customStatement('DELETE FROM queue_items');
      for (int i = 0; i < items.length; i++) {
        final QueueItem item = items[i];
        await customStatement(
          'INSERT INTO queue_items ('
          'id, video_id, title, channel_name, duration_sec, thumbnail_url, '
          'singer_name, semitone_offset, tempo_multiplier, vocal_cut, '
          'vocal_volume, lyrics_enabled, position'
          ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          <Object>[
            item.id,
            item.videoId,
            item.title,
            item.channelName,
            item.durationSec,
            item.thumbnailUrl,
            item.singerName,
            item.semitoneOffset.clamp(kMinSemitones, kMaxSemitones),
            _clampAndRoundTempo(item.tempoMultiplier),
            item.vocalCut ? 1 : 0,
            _clampAndRoundVocalVolume(item.vocalVolume),
            item.lyricsEnabled ? 1 : 0,
            i,
          ],
        );
      }
    });
  }
  /// Returns lightweight singer and saved song preference counts for Settings.
  Future<({int singers, int songPrefs})> getLibraryStats() async {
    final QueryRow singerRow =
        await customSelect('SELECT COUNT(*) AS cnt FROM singers').getSingle();
    final QueryRow prefRow =
        await customSelect('SELECT COUNT(*) AS cnt FROM singer_song_prefs')
            .getSingle();
    return (
      singers: singerRow.read<int>('cnt'),
      songPrefs: prefRow.read<int>('cnt'),
    );
  }

  /// Deletes all saved singer profiles and per-song key/tempo preferences
  /// without modifying the database schema.
  Future<void> clearSingerHistory() async {
    await transaction(() async {
      await customStatement('DELETE FROM singer_song_prefs');
      await customStatement('DELETE FROM singers');
    });
  }
}

final appDatabaseProvider = Provider<AppDatabase>((Ref ref) {
  final AppDatabase db = AppDatabase();
  ref.onDispose(() {
    unawaited(db.close());
  });
  return db;
});
