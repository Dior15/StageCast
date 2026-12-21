import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Persistence boundary for StageCast TV settings JSON storage.
abstract class SettingsStorage {
  Future<Map<String, Object?>?> load();
  Future<void> save(Map<String, Object?> json);
}

/// File-backed settings store at `<appDocumentsDir>/stagecast_settings.json`.
/// Gracefully degrades on headless test environments without path_provider.
class FileSettingsStorage implements SettingsStorage {
  const FileSettingsStorage({this.fileName = 'stagecast_settings.json'});

  final String fileName;

  Future<File> _resolveFile() async {
    final Directory dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  @override
  Future<Map<String, Object?>?> load() async {
    try {
      final File file = await _resolveFile();
      if (!await file.exists()) return null;
      final String raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return null;
      return decoded.map(
        (Object? key, Object? value) =>
            MapEntry<String, Object?>(key.toString(), value),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('SettingsStorage load platform error: $e');
      return null;
    } on FileSystemException catch (e) {
      debugPrint('SettingsStorage load file error: $e');
      return null;
    } on FormatException catch (e) {
      debugPrint('SettingsStorage load JSON error: $e');
      return null;
    }
  }

  @override
  Future<void> save(Map<String, Object?> json) async {
    try {
      final File file = await _resolveFile();
      await file.parent.create(recursive: true);
      final String encoded = jsonEncode(json);
      final File tmpFile = File('${file.path}.tmp');
      await tmpFile.writeAsString(encoded, flush: true);
      await tmpFile.rename(file.path);
    } on MissingPluginException {
      // Ignored in headless test environments.
    } on PlatformException catch (e) {
      debugPrint('SettingsStorage save platform error: $e');
    } on FileSystemException catch (e) {
      debugPrint('SettingsStorage save file error: $e');
    }
  }
}

/// In-memory [SettingsStorage] fake for unit and widget tests.
class MemorySettingsStorage implements SettingsStorage {
  MemorySettingsStorage([Map<String, Object?>? initial])
      : _data = initial == null ? null : Map<String, Object?>.from(initial);

  Map<String, Object?>? _data;

  Map<String, Object?>? get snapshot =>
      _data == null ? null : Map<String, Object?>.unmodifiable(_data!);

  @override
  Future<Map<String, Object?>?> load() async =>
      _data == null ? null : Map<String, Object?>.from(_data!);

  @override
  Future<void> save(Map<String, Object?> json) async {
    _data = Map<String, Object?>.from(json);
  }
}

final settingsStorageProvider = Provider<SettingsStorage>(
  (Ref ref) => const FileSettingsStorage(),
);
