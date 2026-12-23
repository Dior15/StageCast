import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/core/constants.dart';

void main() {
  const int maxSoundPoolBytes = 1024 * 1024; // 1 MB Android SoundPool safety cap.

  test('every allowed SFX id has a valid bundled audio asset under 1 MB', () {
    for (final String sfxId in kAllowedSfxIds) {
      final File oggFile = File('assets/sfx/$sfxId.ogg');
      final File wavFile = File('assets/sfx/$sfxId.wav');
      final File? assetFile = oggFile.existsSync()
          ? oggFile
          : (wavFile.existsSync() ? wavFile : null);

      expect(
        assetFile,
        isNotNull,
        reason: 'Missing assets/sfx/$sfxId.ogg or assets/sfx/$sfxId.wav',
      );

      final List<int> bytes = assetFile!.readAsBytesSync();
      expect(
        bytes.length,
        greaterThan(44),
        reason: '${assetFile.path} is unexpectedly small (${bytes.length} B)',
      );
      expect(
        bytes.length,
        lessThanOrEqualTo(maxSoundPoolBytes),
        reason: '${assetFile.path} exceeds 1 MB SoundPool cap',
      );

      if (assetFile.path.endsWith('.wav')) {
        final String riff = ascii.decode(bytes.sublist(0, 4), allowInvalid: true);
        final String wave = ascii.decode(bytes.sublist(8, 12), allowInvalid: true);
        expect(riff, equals('RIFF'), reason: '${assetFile.path} missing RIFF header');
        expect(wave, equals('WAVE'), reason: '${assetFile.path} missing WAVE header');
      } else {
        final String ogg = ascii.decode(bytes.sublist(0, 4), allowInvalid: true);
        expect(ogg, equals('OggS'), reason: '${assetFile.path} missing OggS header');
      }
    }
  });
}
