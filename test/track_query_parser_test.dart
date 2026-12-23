import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/data/lyrics/lyrics_models.dart';

void main() {
  group('parseTrackQuery', () {
    test('Bruno Mars - Locked Out of Heaven (Official Music Video)', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Bruno Mars - Locked Out of Heaven (Official Music Video)',
        'Bruno Mars',
      );
      expect(parsed.artistName, equals('Bruno Mars'));
      expect(parsed.cleanTrackName, equals('Locked Out of Heaven'));
      expect(parsed.query, equals('Bruno Mars Locked Out of Heaven'));
      expect(parsed.isOrderAmbiguous, isFalse);
      expect(parsed.artistSource, equals(TrackArtistSource.title));
    });

    test('Locked Out of Heaven - Bruno Mars | Karaoke Version | KaraFun', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Locked Out of Heaven - Bruno Mars | Karaoke Version | KaraFun',
        'KaraFun Karaoke',
      );
      expect(parsed.artistName, equals('Bruno Mars'));
      expect(parsed.cleanTrackName, equals('Locked Out of Heaven'));
      expect(parsed.query, equals('Bruno Mars Locked Out of Heaven'));
      expect(parsed.isAggregatorChannel, isTrue);
      expect(parsed.isOrderAmbiguous, isTrue);
      expect(parsed.altArtistName, equals('Locked Out of Heaven'));
      expect(parsed.altTrackName, equals('Bruno Mars'));
    });

    test('Taylor Swift - Daylight (Official Audio) on TaylorSwiftVEVO', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Taylor Swift - Daylight (Official Audio)',
        'TaylorSwiftVEVO',
      );
      expect(parsed.artistName, equals('Taylor Swift'));
      expect(parsed.cleanTrackName, equals('Daylight'));
      expect(parsed.query, equals('Taylor Swift Daylight'));
      expect(parsed.isOrderAmbiguous, isFalse);
    });

    test('Daylight (Karaoke Version) with Lyrics on Sing King', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Daylight (Karaoke Version) with Lyrics',
        'Sing King',
      );
      expect(parsed.artistName, isEmpty);
      expect(parsed.isAggregatorChannel, isTrue);
      expect(parsed.artistSource, equals(TrackArtistSource.none));
      expect(parsed.cleanTrackName, equals('Daylight'));
      expect(parsed.query, equals('Daylight'));
    });

    test('Tate McRae - Just Keep Watching (From F1® The Movie) (Official Video)',
        () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Tate McRae - Just Keep Watching (From F1® The Movie) (Official Video)',
        'Tate McRae',
      );
      expect(parsed.artistName, equals('Tate McRae'));
      expect(parsed.cleanTrackName, equals('Just Keep Watching'));
      expect(parsed.query, equals('Tate McRae Just Keep Watching'));
      expect(parsed.isOrderAmbiguous, isFalse);
    });

    test('live metadata: 8ORKG0i07Dc Tate McRae - Just Keep Watching [Official Audio] on F1 The Album',
        () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Tate McRae - Just Keep Watching (From F1® The Movie) [Official Audio]',
        'F1 The Album',
      );
      expect(parsed.artistName, equals('Tate McRae'));
      expect(parsed.cleanTrackName, equals('Just Keep Watching'));
      expect(parsed.query, equals('Tate McRae Just Keep Watching'));
    });

    test('live metadata: u9raS7-NisU Taylor Swift - Daylight (Official Audio) on Taylor Swift',
        () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Taylor Swift - Daylight (Official Audio)',
        'Taylor Swift',
      );
      expect(parsed.artistName, equals('Taylor Swift'));
      expect(parsed.cleanTrackName, equals('Daylight'));
      expect(parsed.query, equals('Taylor Swift Daylight'));
      expect(parsed.isOrderAmbiguous, isFalse);
    });

    test('Just Keep Watching (From F1® The Movie) - Tate McRae (Lyrics) on 7clouds',
        () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Just Keep Watching (From F1® The Movie) - Tate McRae (Lyrics)',
        '7clouds',
      );
      expect(parsed.isAggregatorChannel, isTrue);
      expect(parsed.isOrderAmbiguous, isTrue);
      expect(parsed.altArtistName, equals('Tate McRae'));
      expect(parsed.altTrackName, equals('Just Keep Watching'));
    });

    test('extracts In the Style of artist from Stingray Karaoke title', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        "Don't Stop Believin' (In the Style of Journey) [Karaoke Version]",
        'Stingray Karaoke',
      );
      expect(parsed.artistName, equals('Journey'));
      expect(parsed.cleanTrackName, equals("Don't Stop Believin'"));
      expect(parsed.artistSource, equals(TrackArtistSource.inTheStyleOf));
      expect(parsed.isAggregatorChannel, isTrue);
    });

    test('trims trailing noise dash segment on 3-part titles', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Adele - Rolling in the Deep - Karaoke',
        'CC Karaoke',
      );
      expect(parsed.artistName, equals('Adele'));
      expect(parsed.cleanTrackName, equals('Rolling in the Deep'));
      expect(parsed.query, equals('Adele Rolling in the Deep'));
    });

    test('preserves hyphenated artist and track names', () {
      final ParsedTrackQuery blink = parseTrackQuery(
        'Blink-182 - All The Small Things (Official Music Video)',
        'blink182VEVO',
      );
      expect(blink.artistName, equals('Blink-182'));
      expect(blink.cleanTrackName, equals('All The Small Things'));
      expect(blink.isOrderAmbiguous, isFalse);

      final ParsedTrackQuery antiHero = parseTrackQuery(
        'Anti-Hero (Official Music Video)',
        'TaylorSwiftVEVO',
      );
      expect(antiHero.artistName, equals('Taylor Swift'));
      expect(antiHero.cleanTrackName, equals('Anti-Hero'));
      expect(antiHero.artistSource, equals(TrackArtistSource.vevoChannel));
    });

    test('extracts featured artists and strips ft. from cleanTrackName', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Mark Ronson - Uptown Funk (Official Video) ft. Bruno Mars',
        'MarkRonsonVEVO',
      );
      expect(parsed.artistName, equals('Mark Ronson'));
      expect(parsed.cleanTrackName, equals('Uptown Funk'));
      expect(parsed.featuredArtists, equals(<String>['Bruno Mars']));
      expect(parsed.query, equals('Mark Ronson Uptown Funk'));
    });

    test('does not false-split Stand By Me on by', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Stand By Me',
        'Ben E. King - Topic',
      );
      expect(parsed.artistName, equals('Ben E. King'));
      expect(parsed.cleanTrackName, equals('Stand By Me'));
      expect(parsed.artistSource, equals(TrackArtistSource.topicChannel));
    });

    test('splits Track by Artist when context is karaoke/aggregator', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Shape of You by Ed Sheeran | Karaoke',
        'Sing King',
      );
      expect(parsed.artistName, equals('Ed Sheeran'));
      expect(parsed.cleanTrackName, equals('Shape of You'));
      expect(parsed.query, equals('Ed Sheeran Shape of You'));
    });

    test('preserves genuine parenthetical in cleanTrackName and strips in bareTrackName',
        () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Good Riddance (Time of Your Life) (Official Video)',
        'Green Day',
      );
      expect(parsed.artistName, equals('Green Day'));
      expect(parsed.cleanTrackName, equals('Good Riddance (Time of Your Life)'));
      expect(parsed.bareTrackName, equals('Good Riddance'));
      expect(
        parsed.searchQueries,
        containsAllInOrder(<String>[
          'Green Day Good Riddance (Time of Your Life)',
          'Green Day Good Riddance',
        ]),
      );
    });

    test('handles CJK quoted title YOASOBI「アイドル」', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'YOASOBI「アイドル」 Official Music Video',
        'Ayase / YOASOBI',
      );
      expect(parsed.artistName, equals('YOASOBI'));
      expect(parsed.cleanTrackName, equals('アイドル'));
      expect(parsed.query, equals('YOASOBI アイドル'));
    });

    test('adds title-only fallback query for generic fan-upload channels', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Bohemian Rhapsody (Lyrics)',
        'RandomUser123',
      );
      expect(parsed.artistName, equals('RandomUser123'));
      expect(parsed.artistSource, equals(TrackArtistSource.genericChannel));
      expect(parsed.cleanTrackName, equals('Bohemian Rhapsody'));
      expect(
        parsed.searchQueries,
        equals(<String>['RandomUser123 Bohemian Rhapsody', 'Bohemian Rhapsody']),
      );
    });

    test('preserves acronyms in VEVO channels and handles artist-first reversal',
        () {
      final ParsedTrackQuery bts = parseTrackQuery(
        'Dynamite (Official MV)',
        'BTSVEVO',
      );
      expect(bts.artistName, equals('BTS'));
      expect(bts.cleanTrackName, equals('Dynamite'));

      final ParsedTrackQuery reversed = parseTrackQuery(
        'Bohemian Rhapsody - Queen',
        'Queen Official',
      );
      expect(reversed.artistName, equals('Queen'));
      expect(reversed.cleanTrackName, equals('Bohemian Rhapsody'));
      expect(reversed.isOrderAmbiguous, isFalse);
    });

    test('strips emojis, trademark symbols, and handles Track | Artist', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        '🎵 Bohemian Rhapsody | Queen ✨',
        'RandomChannel',
      );
      expect(parsed.artistName, equals('Bohemian Rhapsody'));
      expect(parsed.cleanTrackName, equals('Queen'));
      expect(parsed.isOrderAmbiguous, isTrue);
      expect(parsed.altArtistName, equals('Queen'));
      expect(parsed.altTrackName, equals('Bohemian Rhapsody'));
    });
  });

  group('scoreLyricsCandidate', () {
    test('prefers word-synced candidate within MV intro tolerance over closer line-synced',
        () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Bruno Mars - Locked Out of Heaven (Official Music Video)',
        'Bruno Mars',
      );

      final double? lineClose = scoreLyricsCandidate(
        parsed: parsed,
        candidateTrackName: 'Locked Out of Heaven',
        candidateArtistName: 'Bruno Mars',
        targetDurationSec: 234,
        candidateDurationSec: 233,
        isWordSynced: false,
      );
      final double? wordIntroDelta = scoreLyricsCandidate(
        parsed: parsed,
        candidateTrackName: 'Locked Out of Heaven',
        candidateArtistName: 'Bruno Mars',
        targetDurationSec: 234,
        candidateDurationSec: 240,
        isWordSynced: true,
      );

      expect(lineClose, isNotNull);
      expect(wordIntroDelta, isNotNull);
      expect(wordIntroDelta!, greaterThan(lineClose!));
    });

    test('rejects wrong artist and instrumental-only candidates', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Taylor Swift - Daylight (Official Audio)',
        'TaylorSwiftVEVO',
      );

      expect(
        scoreLyricsCandidate(
          parsed: parsed,
          candidateTrackName: 'Daylight',
          candidateArtistName: 'David Kushner',
          targetDurationSec: 293,
          candidateDurationSec: 293,
          isWordSynced: true,
        ),
        isNull,
      );
      expect(
        scoreLyricsCandidate(
          parsed: parsed,
          candidateTrackName: 'Daylight',
          candidateArtistName: 'Taylor Swift',
          targetDurationSec: 293,
          candidateDurationSec: 293,
          isWordSynced: true,
          isInstrumental: true,
        ),
        isNull,
      );
    });

    test('matches swapped order on ambiguous aggregator titles', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Just Keep Watching (From F1® The Movie) - Tate McRae (Lyrics)',
        '7clouds',
      );

      final double? score = scoreLyricsCandidate(
        parsed: parsed,
        candidateTrackName: 'Just Keep Watching (From F1® The Movie)',
        candidateArtistName: 'Tate McRae',
        targetDurationSec: 162,
        candidateDurationSec: 162,
        isWordSynced: true,
      );
      expect(score, isNotNull);
      expect(score!, greaterThan(110));
    });

    test('penalizes unrequested remix/live variants', () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Bruno Mars - Locked Out of Heaven',
        'Bruno Mars',
      );

      final double? studio = scoreLyricsCandidate(
        parsed: parsed,
        candidateTrackName: 'Locked Out of Heaven',
        candidateArtistName: 'Bruno Mars',
        targetDurationSec: 233,
        candidateDurationSec: 233,
        isWordSynced: false,
      );
      final double? remix = scoreLyricsCandidate(
        parsed: parsed,
        candidateTrackName: 'Locked Out of Heaven (Remix)',
        candidateArtistName: 'Bruno Mars',
        targetDurationSec: 233,
        candidateDurationSec: 233,
        isWordSynced: false,
      );

      expect(studio, isNotNull);
      expect(remix, isNotNull);
      expect(studio!, greaterThan(remix!));
    });

    test('matches Just Keep Watching against candidate with (From F1® The Movie)',
        () {
      final ParsedTrackQuery parsed = parseTrackQuery(
        'Tate McRae - Just Keep Watching (From F1® The Movie) (Official Video)',
        'Tate McRae',
      );

      final double? score = scoreLyricsCandidate(
        parsed: parsed,
        candidateTrackName: 'Just Keep Watching (From F1® The Movie)',
        candidateArtistName: 'Tate McRae',
        targetDurationSec: 162,
        candidateDurationSec: 164,
        isWordSynced: true,
      );
      expect(score, isNotNull);
      expect(score!, greaterThan(115));
    });
  });
}
