import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/data/db/app_database.dart';
import 'package:stagecast/features/queue/queue_models.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('creates exact singers, singer_song_prefs, and queue_items tables',
      () async {
    final List<QueryRow> tables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' ORDER BY name",
        )
        .get();
    expect(
      tables.map((QueryRow r) => r.read<String>('name')).toList(),
      equals(<String>['queue_items', 'singer_song_prefs', 'singers']),
    );

    Future<List<String>> columnsFor(String table) async {
      final List<QueryRow> rows =
          await db.customSelect('PRAGMA table_info($table)').get();
      return rows.map((QueryRow r) => r.read<String>('name')).toList();
    }

    expect(
      await columnsFor('singers'),
      equals(<String>['id', 'name', 'avatar_color', 'created_at']),
    );
    expect(
      await columnsFor('singer_song_prefs'),
      equals(<String>[
        'singer_id',
        'video_id',
        'title',
        'channel_name',
        'duration_sec',
        'thumbnail_url',
        'semitone_offset',
        'tempo_multiplier',
        'vocal_cut_default',
        'vocal_volume_default',
        'lyrics_default',
        'last_sung_at',
      ]),
    );
    expect(
      await columnsFor('queue_items'),
      equals(<String>[
        'id',
        'video_id',
        'title',
        'channel_name',
        'duration_sec',
        'thumbnail_url',
        'singer_name',
        'semitone_offset',
        'tempo_multiplier',
        'vocal_cut',
        'vocal_volume',
        'lyrics_enabled',
        'position',
      ]),
    );
  });

  test('upsertSinger is case-insensitive and assigns avatar_color', () async {
    final SingerProfile first = await db.upsertSinger('Alex');
    final SingerProfile duplicate = await db.upsertSinger('  alex  ');
    final SingerProfile second = await db.upsertSinger('Sam');

    expect(duplicate.id, equals(first.id));
    expect(duplicate.name, equals('Alex'));
    expect(first.avatarColor, startsWith('#'));
    expect(second.id, isNot(equals(first.id)));

    final List<SingerProfile> all = await db.getAllSingers();
    expect(all.map((SingerProfile s) => s.name).toList(), <String>['Alex', 'Sam']);
    expect(
      all.first.toApiJson(),
      equals(<String, Object?>{
        'id': first.id,
        'name': 'Alex',
        'avatarColor': first.avatarColor,
      }),
    );
  });

  test('saveSingerSongPref upserts and recalls with ON DELETE CASCADE',
      () async {
    await db.saveSingerSongPref(
      singerName: 'Alex',
      videoId: 'vid-1',
      title: 'Song One',
      semitoneOffset: -2,
      tempoMultiplier: 0.95,
      vocalCutDefault: true,
      vocalVolumeDefault: 0.25,
      lyricsDefault: true,
    );

    final SingerSongPref? recalled =
        await db.getSingerSongPref('alex', 'vid-1');
    expect(recalled, isNotNull);
    expect(recalled!.semitoneOffset, equals(-2));
    expect(recalled.tempoMultiplier, closeTo(0.95, 1e-6));
    expect(recalled.vocalCutDefault, isTrue);
    expect(recalled.vocalVolumeDefault, closeTo(0.25, 1e-6));
    expect(recalled.lyricsDefault, isTrue);

    // Update existing preference and verify clamping.
    await db.saveSingerSongPref(
      singerName: 'ALEX',
      videoId: 'vid-1',
      title: 'Song One (Updated)',
      semitoneOffset: 10,
      tempoMultiplier: 2.0,
      vocalCutDefault: false,
      vocalVolumeDefault: 1.5,
      lyricsDefault: false,
    );

    final SingerSongPref? updated =
        await db.getSingerSongPref('Alex', 'vid-1');
    expect(updated, isNotNull);
    expect(updated!.title, equals('Song One (Updated)'));
    expect(updated.semitoneOffset, equals(6));
    expect(updated.tempoMultiplier, closeTo(1.25, 1e-6));
    expect(updated.vocalCutDefault, isFalse);
    expect(updated.vocalVolumeDefault, closeTo(1.0, 1e-6));
    expect(updated.lyricsDefault, isFalse);

    // Deleting the singer cascades to singer_song_prefs.
    await db.customStatement(
      'DELETE FROM singers WHERE id = ?',
      <Object>[updated.singerId],
    );
    expect(await db.getSingerSongPref('Alex', 'vid-1'), isNull);
  });

  test('replaceQueueItems and loadQueueItems preserve order and DSP metadata',
      () async {
    const List<QueueItem> items = <QueueItem>[
      QueueItem(
        id: 'q-1',
        videoId: 'v-1',
        title: 'First Song',
        channelName: 'Ch 1',
        durationSec: 180,
        thumbnailUrl: 'https://example.invalid/1.jpg',
        singerName: 'Alex',
        semitoneOffset: -1,
        tempoMultiplier: 0.9,
        vocalCut: true,
        vocalVolume: 0.2,
        lyricsEnabled: true,
      ),
      QueueItem(
        id: 'q-2',
        videoId: 'v-2',
        title: 'Second Song',
        channelName: 'Ch 2',
        durationSec: 210,
        thumbnailUrl: 'https://example.invalid/2.jpg',
        singerName: 'Sam',
        semitoneOffset: 2,
        tempoMultiplier: 1.05,
        vocalCut: false,
        vocalVolume: 0.0,
        lyricsEnabled: true,
      ),
    ];

    await db.replaceQueueItems(items);
    final List<QueueItem> loaded = await db.loadQueueItems();
    expect(loaded.length, equals(2));
    expect(loaded[0].id, equals('q-1'));
    expect(loaded[0].semitoneOffset, equals(-1));
    expect(loaded[0].tempoMultiplier, closeTo(0.9, 1e-6));
    expect(loaded[0].vocalCut, isTrue);
    expect(loaded[0].vocalVolume, closeTo(0.2, 1e-6));
    expect(loaded[0].lyricsEnabled, isTrue);
    expect(loaded[1].id, equals('q-2'));
    expect(loaded[1].singerName, equals('Sam'));
    expect(loaded[1].semitoneOffset, equals(2));
    expect(loaded[1].vocalCut, isFalse);
    expect(loaded[1].vocalVolume, closeTo(0.0, 1e-6));
    expect(loaded[1].lyricsEnabled, isTrue);

    await db.replaceQueueItems(const <QueueItem>[]);
    expect(await db.loadQueueItems(), isEmpty);
  });

  test('getRecentFavorites returns newest first and deduplicates by video_id',
      () async {
    final SingerProfile alex = await db.upsertSinger('Alex');
    final SingerProfile sam = await db.upsertSinger('Sam');

    await db.customStatement(
      'INSERT INTO singer_song_prefs '
      '(singer_id, video_id, title, semitone_offset, tempo_multiplier, vocal_cut_default, last_sung_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?, ?)',
      <Object>[
        alex.id,
        'vid-old',
        'Old Song',
        -1,
        1.0,
        0,
        1000,
        sam.id,
        'vid-new',
        'New Song',
        2,
        1.05,
        1,
        3000,
        alex.id,
        'vid-new',
        'New Song',
        0,
        1.0,
        0,
        2000,
      ],
    );

    final List<RecentFavorite> favorites = await db.getRecentFavorites();
    expect(favorites.length, equals(2));
    expect(favorites[0].videoId, equals('vid-new'));
    expect(favorites[0].singerName, equals('Sam'));
    expect(favorites[0].semitoneOffset, equals(2));
    expect(favorites[1].videoId, equals('vid-old'));
    expect(favorites[1].singerName, equals('Alex'));
    expect(
      favorites[0].effectiveThumbnailUrl,
      equals('https://i.ytimg.com/vi/vid-new/mqdefault.jpg'),
    );
  });

  test('saveSingerSongPref persists metadata and preserves non-empty values on conflict',
      () async {
    await db.saveSingerSongPref(
      singerName: 'Alex',
      videoId: 'meta-1',
      title: 'Metadata Song',
      semitoneOffset: -1,
      tempoMultiplier: 1.0,
      vocalCutDefault: false,
      lyricsDefault: true,
      channelName: 'Official Artist',
      durationSec: 215,
      thumbnailUrl: 'https://cdn.example/meta-1.jpg',
    );

    // Updating prefs without metadata must keep the stored values.
    await db.saveSingerSongPref(
      singerName: 'Alex',
      videoId: 'meta-1',
      title: 'Metadata Song',
      semitoneOffset: 2,
      tempoMultiplier: 1.05,
      vocalCutDefault: true,
      lyricsDefault: false,
    );

    final List<RecentFavorite> favorites = await db.getRecentFavorites();
    expect(favorites, hasLength(1));
    final RecentFavorite fav = favorites.single;
    expect(fav.channelName, equals('Official Artist'));
    expect(fav.durationSec, equals(215));
    expect(fav.thumbnailUrl, equals('https://cdn.example/meta-1.jpg'));
    expect(fav.effectiveThumbnailUrl, equals('https://cdn.example/meta-1.jpg'));
    expect(fav.semitoneOffset, equals(2));
    expect(fav.lyricsDefault, isFalse);

    final track = fav.toYoutubeTrack();
    expect(track.videoId, equals('meta-1'));
    expect(track.channelName, equals('Official Artist'));
    expect(track.durationSec, equals(215));
    expect(track.thumbnailUrl, equals('https://cdn.example/meta-1.jpg'));
  });

  test('migrates schema v2 database to v3 preserving rows and fallback thumbnail',
      () async {
    final NativeDatabase raw = NativeDatabase.memory(
      setup: (rawDb) {
        rawDb.execute('''
CREATE TABLE singers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  avatar_color TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
        rawDb.execute('''
CREATE TABLE singer_song_prefs (
  singer_id INTEGER NOT NULL REFERENCES singers(id) ON DELETE CASCADE,
  video_id TEXT NOT NULL,
  title TEXT NOT NULL,
  semitone_offset INTEGER NOT NULL DEFAULT 0,
  tempo_multiplier REAL NOT NULL DEFAULT 1.0,
  vocal_cut_default INTEGER NOT NULL DEFAULT 0,
  vocal_volume_default REAL NOT NULL DEFAULT 0.0,
  lyrics_default INTEGER NOT NULL DEFAULT 0,
  last_sung_at INTEGER NOT NULL,
  PRIMARY KEY (singer_id, video_id)
);
''');
        rawDb.execute('''
CREATE TABLE queue_items (
  id TEXT PRIMARY KEY,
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
        rawDb.execute(
          "INSERT INTO singers (id, name, avatar_color, created_at) VALUES (1, 'Sam', '#3FB950', 1000);",
        );
        rawDb.execute(
          "INSERT INTO singer_song_prefs (singer_id, video_id, title, semitone_offset, tempo_multiplier, vocal_cut_default, vocal_volume_default, lyrics_default, last_sung_at) VALUES (1, 'v2id', 'V2 Song', 1, 1.0, 0, 0.0, 1, 2000);",
        );
        rawDb.execute('PRAGMA user_version = 2;');
      },
    );

    final AppDatabase migrated = AppDatabase.forTesting(raw);
    addTearDown(migrated.close);

    final List<RecentFavorite> favorites = await migrated.getRecentFavorites();
    expect(favorites, hasLength(1));
    expect(favorites.single.videoId, equals('v2id'));
    expect(favorites.single.channelName, equals(''));
    expect(favorites.single.durationSec, equals(0));
    expect(favorites.single.lyricsDefault, isTrue);
    expect(
      favorites.single.effectiveThumbnailUrl,
      equals('https://i.ytimg.com/vi/v2id/mqdefault.jpg'),
    );
  });

  test('migrates schema v1 database to v2 preserving existing rows', () async {
    final NativeDatabase raw = NativeDatabase.memory(
      setup: (rawDb) {
        rawDb.execute('''
CREATE TABLE singers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  avatar_color TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
        rawDb.execute('''
CREATE TABLE singer_song_prefs (
  singer_id INTEGER NOT NULL REFERENCES singers(id) ON DELETE CASCADE,
  video_id TEXT NOT NULL,
  title TEXT NOT NULL,
  semitone_offset INTEGER NOT NULL DEFAULT 0,
  tempo_multiplier REAL NOT NULL DEFAULT 1.0,
  vocal_cut_default INTEGER NOT NULL DEFAULT 0,
  last_sung_at INTEGER NOT NULL,
  PRIMARY KEY (singer_id, video_id)
);
''');
        rawDb.execute('''
CREATE TABLE queue_items (
  id TEXT PRIMARY KEY,
  video_id TEXT NOT NULL,
  title TEXT NOT NULL,
  channel_name TEXT NOT NULL,
  duration_sec INTEGER NOT NULL,
  thumbnail_url TEXT NOT NULL,
  singer_name TEXT NOT NULL,
  semitone_offset INTEGER NOT NULL DEFAULT 0,
  tempo_multiplier REAL NOT NULL DEFAULT 1.0,
  vocal_cut INTEGER NOT NULL DEFAULT 0,
  position INTEGER NOT NULL
);
''');
        rawDb.execute(
          "INSERT INTO singers (id, name, avatar_color, created_at) VALUES (1, 'Alex', '#00E5FF', 1000);",
        );
        rawDb.execute(
          "INSERT INTO singer_song_prefs (singer_id, video_id, title, semitone_offset, tempo_multiplier, vocal_cut_default, last_sung_at) VALUES (1, 'v1', 'Legacy Song', -2, 0.95, 1, 2000);",
        );
        rawDb.execute(
          "INSERT INTO queue_items (id, video_id, title, channel_name, duration_sec, thumbnail_url, singer_name, semitone_offset, tempo_multiplier, vocal_cut, position) VALUES ('q1', 'v1', 'Legacy Song', 'Ch', 180, 'https://example.invalid/1.jpg', 'Alex', -2, 0.95, 1, 0);",
        );
        rawDb.execute('PRAGMA user_version = 1;');
      },
    );

    final AppDatabase migrated = AppDatabase.forTesting(raw);
    addTearDown(migrated.close);

    final SingerSongPref? pref = await migrated.getSingerSongPref('Alex', 'v1');
    expect(pref, isNotNull);
    expect(pref!.semitoneOffset, equals(-2));
    expect(pref.vocalCutDefault, isTrue);
    expect(pref.vocalVolumeDefault, closeTo(0.0, 1e-6));
    expect(pref.lyricsDefault, isFalse);

    final List<QueueItem> queue = await migrated.loadQueueItems();
    expect(queue, hasLength(1));
    expect(queue.single.vocalCut, isTrue);
    expect(queue.single.vocalVolume, closeTo(0.0, 1e-6));
    expect(queue.single.lyricsEnabled, isFalse);
  });
}
