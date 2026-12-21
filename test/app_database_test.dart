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
        'semitone_offset',
        'tempo_multiplier',
        'vocal_cut_default',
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
    );

    final SingerSongPref? recalled =
        await db.getSingerSongPref('alex', 'vid-1');
    expect(recalled, isNotNull);
    expect(recalled!.semitoneOffset, equals(-2));
    expect(recalled.tempoMultiplier, closeTo(0.95, 1e-6));
    expect(recalled.vocalCutDefault, isTrue);

    // Update existing preference and verify clamping.
    await db.saveSingerSongPref(
      singerName: 'ALEX',
      videoId: 'vid-1',
      title: 'Song One (Updated)',
      semitoneOffset: 10,
      tempoMultiplier: 2.0,
      vocalCutDefault: false,
    );

    final SingerSongPref? updated =
        await db.getSingerSongPref('Alex', 'vid-1');
    expect(updated, isNotNull);
    expect(updated!.title, equals('Song One (Updated)'));
    expect(updated.semitoneOffset, equals(6));
    expect(updated.tempoMultiplier, closeTo(1.25, 1e-6));
    expect(updated.vocalCutDefault, isFalse);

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
      ),
    ];

    await db.replaceQueueItems(items);
    final List<QueueItem> loaded = await db.loadQueueItems();
    expect(loaded.length, equals(2));
    expect(loaded[0].id, equals('q-1'));
    expect(loaded[0].semitoneOffset, equals(-1));
    expect(loaded[0].tempoMultiplier, closeTo(0.9, 1e-6));
    expect(loaded[0].vocalCut, isTrue);
    expect(loaded[1].id, equals('q-2'));
    expect(loaded[1].singerName, equals('Sam'));
    expect(loaded[1].semitoneOffset, equals(2));
    expect(loaded[1].vocalCut, isFalse);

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
  });
}
