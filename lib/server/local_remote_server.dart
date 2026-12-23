import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/constants.dart';
import '../data/db/app_database.dart';
import '../data/youtube/stream_extractor.dart';
import '../features/queue/queue_controller.dart';
import '../features/settings/app_settings.dart';
import '../features/settings/settings_controller.dart';
import '../player/karaoke_player_controller.dart';

/// Live snapshot of the embedded LAN HTTP + WebSocket remote server.
@immutable
class RemoteServerInfo {
  const RemoteServerInfo({
    required this.isRunning,
    this.lanIp,
    required this.port,
    this.connectedClients = 0,
    this.errorMessage,
  });

  final bool isRunning;
  final String? lanIp;
  final int port;
  final int connectedClients;
  final String? errorMessage;

  static const RemoteServerInfo stopped = RemoteServerInfo(
    isRunning: false,
    port: kRemoteServerPort,
  );

  String? get url {
    final String? ip = lanIp;
    if (!isRunning || ip == null || ip.isEmpty) {
      return null;
    }
    return 'http://$ip:$port';
  }

  RemoteServerInfo copyWith({
    bool? isRunning,
    String? lanIp,
    int? port,
    int? connectedClients,
    String? errorMessage,
    bool clearLanIp = false,
    bool clearError = false,
  }) {
    return RemoteServerInfo(
      isRunning: isRunning ?? this.isRunning,
      lanIp: clearLanIp ? null : (lanIp ?? this.lanIp),
      port: port ?? this.port,
      connectedClients: connectedClients ?? this.connectedClients,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class RemoteServerInfoNotifier extends Notifier<RemoteServerInfo> {
  @override
  RemoteServerInfo build() => RemoteServerInfo.stopped;

  void update(RemoteServerInfo next) {
    state = next;
  }
}

final remoteServerInfoProvider =
    NotifierProvider<RemoteServerInfoNotifier, RemoteServerInfo>(
  RemoteServerInfoNotifier.new,
);

/// Embedded server lifecycle provider. Intentionally does NOT call `start()`
/// during provider creation so widget tests mounting [StageScreen] never bind
/// a real socket; `StageCastApp` starts it explicitly on boot.
final localRemoteServerProvider = Provider<LocalRemoteServer>((Ref ref) {
  final KaraokePlayerController player =
      ref.read(karaokePlayerControllerProvider);
  final LocalRemoteServer server = LocalRemoteServer(
    extractor: ref.read(streamExtractorProvider),
    stageController: ref.read(stageControllerProvider.notifier),
    readStageState: () => ref.read(stageControllerProvider),
    readSettings: () => ref.read(appSettingsProvider),
    readPositionMs: () => player.value.positionMs,
    onInfoChanged: (RemoteServerInfo info) {
      ref.read(remoteServerInfoProvider.notifier).update(info);
    },
    singersLoader: () async {
      final List<SingerProfile> singers =
          await ref.read(appDatabaseProvider).getAllSingers();
      return singers
          .map((SingerProfile s) => s.toApiJson())
          .toList(growable: false);
    },
  );

  void onPlayerTick() {
    server.broadcastState(ref.read(stageControllerProvider));
  }

  player.addListener(onPlayerTick);

  ref.listen<StageState>(
    stageControllerProvider,
    (StageState? prev, StageState next) {
      server.broadcastState(next);
    },
  );

  ref.onDispose(() {
    player.removeListener(onPlayerTick);
    unawaited(server.stop());
  });

  return server;
});

const String _kFallbackRemoteHtml = '''
<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>StageCast Remote</title></head>
<body style="background:#0D1117;color:#F0F6FC;font-family:sans-serif;padding:24px;">
  <h1>StageCast Remote</h1>
  <p>Remote UI asset could not be loaded.</p>
</body>
</html>
''';

/// Embedded `shelf` HTTP + WebSocket hub serving the self-contained mobile
/// guest remote and synchronizing playback/queue/DSP state over the local LAN.
class LocalRemoteServer {
  LocalRemoteServer({
    required StreamExtractorRepository extractor,
    required StageController stageController,
    required StageState Function() readStageState,
    AppSettings Function()? readSettings,
    int Function()? readPositionMs,
    void Function(RemoteServerInfo info)? onInfoChanged,
    int port = kRemoteServerPort,
    InternetAddress? bindAddress,
    Future<String> Function()? htmlLoader,
    Future<String?> Function()? lanIpResolver,
    Future<List<Map<String, Object?>>> Function()? singersLoader,
  })  : _extractor = extractor,
        _stageController = stageController,
        _readStageState = readStageState,
        _readSettings = readSettings ?? (() => AppSettings.defaults),
        _readPositionMs = readPositionMs,
        _onInfoChanged = onInfoChanged,
        _port = port,
        _bindAddress = bindAddress,
        _htmlLoader =
            htmlLoader ?? (() => rootBundle.loadString(kRemoteHtmlAssetPath)),
        _lanIpResolver = lanIpResolver ?? discoverLanIp,
        _singersLoader =
            singersLoader ?? (() async => const <Map<String, Object?>>[]);

  final StreamExtractorRepository _extractor;
  final StageController _stageController;
  final StageState Function() _readStageState;
  final AppSettings Function() _readSettings;
  final int Function()? _readPositionMs;
  final void Function(RemoteServerInfo info)? _onInfoChanged;
  int _port;
  final InternetAddress? _bindAddress;
  final Future<String> Function() _htmlLoader;
  final Future<String?> Function() _lanIpResolver;
  final Future<List<Map<String, Object?>>> Function() _singersLoader;

  HttpServer? _httpServer;
  String _cachedHtml = _kFallbackRemoteHtml;
  final Set<WebSocketChannel> _clients = <WebSocketChannel>{};
  String? _lastBroadcastJson;
  StageState? _lastBroadcastStageState;
  int? _lastBroadcastPositionSec;
  bool _starting = false;
  int? _startingPort;
  int _lifecycleToken = 0;

  RemoteServerInfo _currentInfo = RemoteServerInfo.stopped;
  RemoteServerInfo get currentInfo => _currentInfo;

  /// Discovers the dongle's LAN IPv4 address via `network_info_plus`, falling
  /// back to scanning `NetworkInterface.list` for Ethernet-connected boxes.
  static Future<String?> discoverLanIp() async {
    try {
      final String? wifiIp = (await NetworkInfo().getWifiIP())?.trim();
      if (_isUsableLanIpv4(wifiIp)) {
        return wifiIp;
      }
    } catch (_) {
      // Fall back to enumerating local network interfaces.
    }

    try {
      final List<NetworkInterface> interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? nonLinkLocalFallback;
      for (final NetworkInterface iface in interfaces) {
        for (final InternetAddress addr in iface.addresses) {
          final String value = addr.address.trim();
          if (!_isUsableLanIpv4(value)) continue;
          if (_isPrivateRfc1918(value)) {
            return value;
          }
          if (!value.startsWith('169.254.')) {
            nonLinkLocalFallback ??= value;
          }
        }
      }
      return nonLinkLocalFallback;
    } catch (_) {
      return null;
    }
  }

  static bool _isUsableLanIpv4(String? ip) {
    if (ip == null || ip.isEmpty) return false;
    if (ip == '0.0.0.0' || ip.startsWith('127.')) return false;
    return true;
  }

  static bool _isPrivateRfc1918(String ip) {
    if (ip.startsWith('192.168.') || ip.startsWith('10.')) return true;
    final List<String> parts = ip.split('.');
    if (parts.length == 4 && parts[0] == '172') {
      final int? second = int.tryParse(parts[1]);
      return second != null && second >= 16 && second <= 31;
    }
    return false;
  }

  /// Starts the HTTP + WebSocket server and caches `assets/web/remote.html`.
  /// When [port] differs from the currently bound port, the server restarts
  /// cleanly on the new port.
  Future<void> start({int? port}) async {
    final int targetPort = port ?? _port;
    if (targetPort != _port) {
      if (_httpServer != null) {
        await stop();
      }
      _port = targetPort;
    }

    if (_httpServer != null) return;
    if (_starting && _startingPort == targetPort) return;

    final int token = ++_lifecycleToken;
    _starting = true;
    _startingPort = targetPort;

    try {
      try {
        _cachedHtml = await _htmlLoader();
      } catch (e, st) {
        debugPrint('Failed to load $kRemoteHtmlAssetPath: $e\n$st');
        _cachedHtml = _kFallbackRemoteHtml;
      }
      if (token != _lifecycleToken) return;

      final String? lanIp = await _lanIpResolver();
      if (token != _lifecycleToken) return;

      final Router router = Router()
        ..get('/', _handleRoot)
        ..get('/favicon.ico', _handleFavicon)
        ..get('/api/search', _handleSearch)
        ..get('/api/singers', _handleSingers)
        ..get(
          '/ws',
          webSocketHandler((WebSocketChannel socket, String? protocol) {
            _handleWebSocketClient(socket);
          }),
        );

      final HttpServer server = await shelf_io.serve(
        router.call,
        _bindAddress ?? InternetAddress.anyIPv4,
        targetPort,
      );
      if (token != _lifecycleToken) {
        try {
          await server.close(force: true);
        } catch (_) {
          // Ignore errors closing a superseded bind.
        }
        return;
      }
      _httpServer = server;
      _emitInfo(
        RemoteServerInfo(
          isRunning: true,
          lanIp: lanIp,
          port: server.port,
          connectedClients: _clients.length,
        ),
      );
    } catch (e, st) {
      if (token != _lifecycleToken) return;
      debugPrint(
        'Failed to start LocalRemoteServer on port $targetPort: $e\n$st',
      );
      _emitInfo(
        RemoteServerInfo(
          isRunning: false,
          port: targetPort,
          errorMessage: 'Remote server unavailable on port $targetPort.',
        ),
      );
    } finally {
      if (token == _lifecycleToken) {
        _starting = false;
        _startingPort = null;
      }
    }
  }

  /// Re-checks the device LAN IP (e.g. after returning from Wi-Fi settings).
  Future<void> refreshLanIp() async {
    if (_httpServer == null) return;
    final String? nextIp = await _lanIpResolver();
    if (nextIp != _currentInfo.lanIp) {
      _emitInfo(
        _currentInfo.copyWith(
          lanIp: nextIp,
          clearLanIp: nextIp == null,
        ),
      );
    }
  }

  /// Stops the server and closes all active WebSocket connections.
  Future<void> stop() async {
    _lifecycleToken++;
    _starting = false;
    _startingPort = null;

    final List<WebSocketChannel> clients = List<WebSocketChannel>.from(_clients);
    _clients.clear();
    _lastBroadcastJson = null;
    _lastBroadcastStageState = null;
    _lastBroadcastPositionSec = null;

    for (final WebSocketChannel client in clients) {
      try {
        await client.sink.close();
      } catch (_) {
        // Ignore errors while tearing down stale sockets.
      }
    }

    final HttpServer? server = _httpServer;
    _httpServer = null;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {
        // Ignore errors while closing server.
      }
    }

    _emitInfo(
      RemoteServerInfo(
        isRunning: false,
        port: _port,
      ),
    );
  }

  Response _handleRoot(Request request) {
    return Response.ok(
      _cachedHtml,
      headers: const <String, String>{
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-cache',
      },
    );
  }

  Response _handleFavicon(Request request) => Response(204);

  Future<Response> _handleSearch(Request request) async {
    final String query = (request.url.queryParameters['q'] ?? '').trim();
    if (query.isEmpty) {
      return _jsonResponse(const <Object?>[]);
    }

    final String karaokeParam =
        (request.url.queryParameters['karaoke'] ?? 'true').trim().toLowerCase();
    final bool karaokeOnly = karaokeParam != 'false' && karaokeParam != '0';

    try {
      final List<YoutubeTrack> tracks =
          await _extractor.search(query, karaokeOnly: karaokeOnly);
      final List<Map<String, Object?>> body = tracks
          .map(
            (YoutubeTrack t) => <String, Object?>{
              'videoId': t.videoId,
              'title': t.title,
              'channel': t.channelName,
              'durationSec': t.durationSec,
              'thumbnailUrl': t.thumbnailUrl,
            },
          )
          .toList(growable: false);
      return _jsonResponse(body);
    } catch (e, st) {
      final String message = toUserFacingErrorMessage(
        e,
        fallback: 'YouTube search failed.',
        stackTrace: st,
      );
      return _jsonResponse(
        <String, Object?>{'error': message},
        statusCode: HttpStatus.badGateway,
      );
    }
  }

  Future<Response> _handleSingers(Request request) async {
    try {
      final List<Map<String, Object?>> singers = await _singersLoader();
      return _jsonResponse(singers);
    } catch (e, st) {
      debugPrint('Failed to load singers list: $e\n$st');
      return _jsonResponse(const <Object?>[]);
    }
  }

  Response _jsonResponse(
    Object body, {
    int statusCode = HttpStatus.ok,
  }) {
    return Response(
      statusCode,
      body: jsonEncode(body),
      headers: const <String, String>{
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-cache',
      },
    );
  }

  void _handleWebSocketClient(WebSocketChannel socket) {
    _clients.add(socket);
    _updateClientCount();

    // Immediately sync the newly connected phone.
    final StageState initialState = _readStageState();
    final int initialPosMs = _readPositionMs?.call() ?? initialState.playback.positionMs;
    final int initialPosSec = initialPosMs > 0 ? initialPosMs ~/ 1000 : 0;
    final String initialPayload = jsonEncode(
      buildStateSyncPayload(initialState, positionMs: initialPosMs),
    );
    _lastBroadcastJson = initialPayload;
    _lastBroadcastStageState = initialState;
    _lastBroadcastPositionSec = initialPosSec;
    _safeSend(socket, initialPayload);

    socket.stream.listen(
      (dynamic message) {
        _handleClientMessage(message);
      },
      onDone: () {
        if (_clients.remove(socket)) {
          _updateClientCount();
        }
      },
      onError: (Object error) {
        debugPrint('WebSocket client error: $error');
        if (_clients.remove(socket)) {
          _updateClientCount();
        }
      },
      cancelOnError: true,
    );
  }

  void _safeSend(WebSocketChannel socket, String encodedJson) {
    try {
      socket.sink.add(encodedJson);
    } catch (_) {
      if (_clients.remove(socket)) {
        _updateClientCount();
      }
    }
  }

  void _updateClientCount() {
    if (_clients.isEmpty) {
      _lastBroadcastJson = null;
      _lastBroadcastStageState = null;
      _lastBroadcastPositionSec = null;
    }
    if (_httpServer != null) {
      _emitInfo(_currentInfo.copyWith(connectedClients: _clients.length));
    }
  }

  void _emitInfo(RemoteServerInfo next) {
    _currentInfo = next;
    _onInfoChanged?.call(next);
  }

  /// Broadcasts a deduplicated `STATE_SYNC` frame to all connected phones.
  void broadcastState(StageState state) {
    if (_clients.isEmpty) {
      _lastBroadcastJson = null;
      _lastBroadcastStageState = null;
      _lastBroadcastPositionSec = null;
      return;
    }

    final int posMs = _readPositionMs?.call() ?? state.playback.positionMs;
    final int posSec = posMs > 0 ? posMs ~/ 1000 : 0;
    if (identical(state, _lastBroadcastStageState) &&
        posSec == _lastBroadcastPositionSec) {
      return;
    }

    _lastBroadcastStageState = state;
    _lastBroadcastPositionSec = posSec;

    final String encoded = jsonEncode(
      buildStateSyncPayload(state, positionMs: posMs),
    );
    if (encoded == _lastBroadcastJson) {
      return;
    }
    _lastBroadcastJson = encoded;

    for (final WebSocketChannel client in List<WebSocketChannel>.from(_clients)) {
      _safeSend(client, encoded);
    }
  }

  /// Serializes [StageState] strictly per `docs/03_API_Contract.md` §3.2.
  static Map<String, Object?> buildStateSyncPayload(
    StageState state, {
    int? positionMs,
  }) {
    final String status = _mapWireStatus(state);
    final int effectivePositionMs = positionMs ?? state.playback.positionMs;
    final int positionSec =
        effectivePositionMs > 0 ? effectivePositionMs ~/ 1000 : 0;
    final int durationSec = state.playback.durationMs > 0
        ? state.playback.durationMs ~/ 1000
        : (state.currentTrack?.durationSec ?? 0);

    final QueueItem? track = state.currentTrack;
    final Map<String, Object?>? currentTrackJson = track == null
        ? null
        : <String, Object?>{
            'id': track.id,
            'videoId': track.videoId,
            'title': track.title,
            'singerName': track.singerName,
            'semitoneOffset': state.playback.semitones,
            'tempoMultiplier': state.playback.tempo,
            'vocalCut': track.vocalCut,
            'vocalVolume': track.effectiveVocalVolume,
            'lyricsEnabled': track.lyricsEnabled,
            'lyricsAvailable': state.lyricsAvailable,
          };

    final List<Map<String, Object?>> queueJson = state.queue
        .map(
          (QueueItem item) => <String, Object?>{
            'id': item.id,
            'title': item.title,
            'singerName': item.singerName,
            'semitoneOffset': item.semitoneOffset,
          },
        )
        .toList(growable: false);

    return <String, Object?>{
      'type': 'STATE_SYNC',
      'payload': <String, Object?>{
        'status': status,
        'positionSec': positionSec,
        'durationSec': durationSec,
        'currentTrack': currentTrackJson,
        'queue': queueJson,
        'hostLocked': state.hostLocked,
      },
    };
  }

  static String _mapWireStatus(StageState state) {
    if (state.extractionError != null ||
        state.playback.status == KaraokePlaybackStatus.error) {
      return 'ERROR';
    }
    if (state.isResolvingStream ||
        state.playback.status == KaraokePlaybackStatus.buffering) {
      return 'BUFFERING';
    }
    if (state.currentTrack == null) {
      return 'IDLE';
    }
    return switch (state.playback.status) {
      KaraokePlaybackStatus.playing => 'PLAYING',
      KaraokePlaybackStatus.paused => 'PAUSED',
      KaraokePlaybackStatus.ended => 'ENDED',
      KaraokePlaybackStatus.buffering => 'BUFFERING',
      KaraokePlaybackStatus.error => 'ERROR',
      KaraokePlaybackStatus.idle => 'IDLE',
    };
  }

  void _handleClientMessage(dynamic raw) {
    if (raw is! String) return;

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map<Object?, Object?>) return;

    final String? type = (decoded['type'] as String?)?.trim().toUpperCase();
    if (type == null || type.isEmpty) return;

    final Object? rawPayload = decoded['payload'];
    final Map<String, Object?> payload = rawPayload is Map
        ? rawPayload.map(
            (Object? key, Object? value) =>
                MapEntry<String, Object?>(key.toString(), value),
          )
        : const <String, Object?>{};

    switch (type) {
      case 'QUEUE_ADD':
        _handleQueueAdd(payload);
      case 'QUEUE_REORDER':
        _handleQueueReorder(payload);
      case 'QUEUE_REMOVE':
        _handleQueueRemove(payload);
      case 'SET_PITCH':
        _handleSetPitch(payload);
      case 'SET_TEMPO':
        _handleSetTempo(payload);
      case 'TOGGLE_VOCAL_CUT':
        _handleToggleVocalCut(payload);
      case 'SET_VOCAL_VOLUME':
        _handleSetVocalVolume(payload);
      case 'TOGGLE_LYRICS':
        _handleToggleLyrics(payload);
      case 'PLAYER_ACTION':
        _handlePlayerAction(payload);
      case 'PLAY_SFX':
        _handlePlaySfx(payload);
      default:
        break;
    }
  }

  void _handleQueueAdd(Map<String, Object?> payload) {
    final int maxQueue = _readSettings().maxGuestQueueLength;
    if (maxQueue > 0 && _readStageState().queue.length >= maxQueue) {
      return;
    }

    final String videoId = (payload['videoId'] as String?)?.trim() ?? '';
    final String title = (payload['title'] as String?)?.trim() ?? '';
    if (videoId.isEmpty || title.isEmpty) return;

    final String channelName =
        ((payload['channelName'] ?? payload['channel']) as String?)?.trim() ??
            '';
    final int durationSec = (payload['durationSec'] as num?)?.toInt() ?? 0;
    final String thumbnailUrl =
        (payload['thumbnailUrl'] as String?)?.trim() ?? '';
    final String rawSinger = (payload['singerName'] as String?)?.trim() ?? '';
    final String singerName = rawSinger.isEmpty ? 'Guest' : rawSinger;

    unawaited(
      _stageController.enqueue(
        YoutubeTrack(
          videoId: videoId,
          title: title,
          channelName: channelName,
          durationSec: durationSec < 0 ? 0 : durationSec,
          thumbnailUrl: thumbnailUrl,
        ),
        singerName: singerName,
      ),
    );
  }

  void _handleQueueReorder(Map<String, Object?> payload) {
    if (!_readSettings().allowGuestQueueReorder) return;
    final int? fromIndex = (payload['fromIndex'] as num?)?.toInt();
    final int? toIndex = (payload['toIndex'] as num?)?.toInt();
    if (fromIndex == null || toIndex == null) return;
    _stageController.moveQueueItem(fromIndex, toIndex);
  }

  void _handleQueueRemove(Map<String, Object?> payload) {
    if (_readStageState().hostLocked) return;
    final String id = (payload['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) return;
    _stageController.removeFromQueue(id);
  }

  void _handleSetPitch(Map<String, Object?> payload) {
    final num? semitones = payload['semitoneOffset'] as num?;
    if (semitones == null) return;
    unawaited(_stageController.setPitch(semitones.round()));
  }

  void _handleSetTempo(Map<String, Object?> payload) {
    final num? tempo = payload['tempoMultiplier'] as num?;
    if (tempo == null) return;
    unawaited(_stageController.setTempo(tempo.toDouble()));
  }

  void _handleToggleVocalCut(Map<String, Object?> payload) {
    final Object? enabled = payload['enabled'];
    if (enabled is! bool) return;
    unawaited(_stageController.setVocalCut(enabled));
  }

  void _handleSetVocalVolume(Map<String, Object?> payload) {
    final num? volume = payload['vocalVolume'] as num?;
    if (volume == null) return;
    unawaited(_stageController.setVocalVolume(volume.toDouble()));
  }

  void _handleToggleLyrics(Map<String, Object?> payload) {
    final Object? enabled = payload['enabled'];
    if (enabled is! bool) return;
    unawaited(_stageController.setLyricsEnabled(enabled));
  }

  void _handlePlayerAction(Map<String, Object?> payload) {
    final AppSettings settings = _readSettings();
    final String action =
        (payload['action'] as String?)?.trim().toUpperCase() ?? '';
    switch (action) {
      case 'PLAY_PAUSE':
        if (!settings.allowGuestPlaybackControls) return;
        unawaited(_stageController.togglePlayPause());
      case 'NEXT':
        if (_readStageState().hostLocked) return;
        unawaited(_stageController.skipToNext());
      case 'RESTART':
        if (!settings.allowGuestPlaybackControls) return;
        unawaited(_stageController.restartCurrent());
      case 'SEEK_REL':
        if (!settings.allowGuestPlaybackControls) return;
        final int deltaMs;
        if (payload['deltaMs'] is num) {
          deltaMs = (payload['deltaMs'] as num).round();
        } else if (payload['deltaSec'] is num) {
          deltaMs = ((payload['deltaSec'] as num).toDouble() * 1000).round();
        } else {
          deltaMs = settings.seekStepSeconds * 1000;
        }
        unawaited(_stageController.seekRelative(deltaMs));
      default:
        break;
    }
  }

  void _handlePlaySfx(Map<String, Object?> payload) {
    if (!_readSettings().allowGuestSfx) return;
    final String sfxId =
        (payload['sfxId'] as String?)?.trim().toLowerCase() ?? '';
    if (sfxId.isEmpty) return;
    _stageController.triggerSfx(sfxId);
  }
}
