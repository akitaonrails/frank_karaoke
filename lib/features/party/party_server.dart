import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import '../../core/logo_assets.dart';
import 'party_queue.dart';

typedef Search = Future<List<Song>> Function(String query);

/// Serves the guest app and a same-origin WebSocket on one LAN interface.
class PartyServer {
  PartyServer(this.queue, this.search, {AssetBundle? assets})
    : _assets = assets ?? rootBundle;

  final PartyQueue queue;
  final Search search;
  final AssetBundle _assets;
  final _clients = <WebSocket>{};
  final _songs = <String, Song>{};
  static final _karaoke = RegExp(
    r'(?:^|[^\p{L}\p{M}\p{N}])karaok(?:[eêé]|e[\u0302\u0301])(?=$|[^\p{L}\p{M}\p{N}])',
    caseSensitive: false,
    unicode: true,
  );
  final _random = Random.secure();
  late final _token = base64Url.encode(
    List.generate(18, (_) => _random.nextInt(256)),
  );
  late final HttpServer _server;
  bool _closed = false;

  Uri get url => Uri(
    scheme: 'http',
    host: _server.address.address,
    port: _server.port,
    path: '/',
    fragment: _token,
  );

  static Future<InternetAddress?> lanAddress() async {
    final networks = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    // macOS names built-in Wi-Fi and Ethernet interfaces en0, en1, etc.
    networks.sort((a, b) => a.index.compareTo(b.index));
    for (final network in networks) {
      if (!network.name.startsWith('en')) continue;
      for (final ip in network.addresses) {
        if (!ip.isLinkLocal && !ip.isLoopback) return ip;
      }
    }
    return null;
  }

  Future<void> start(InternetAddress address) async {
    _server = await HttpServer.bind(address, 0);
    queue.addListener(_broadcast);
    _server.listen(_handle, onError: (Object _) {});
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.method != 'GET' ||
          request.headers.value('host') != url.authority) {
        response.statusCode = HttpStatus.forbidden;
      } else if (request.uri.path == '/logo.png') {
        response.headers.contentType = ContentType('image', 'png');
        response.add(base64Decode(kLogoLightBase64));
      } else if (request.uri.path == '/ws/$_token' &&
          request.headers.value('origin') == url.origin &&
          WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        if (_closed) {
          await socket.close();
        } else {
          _connect(socket);
        }
        return;
      } else {
        const pages = {
          '/': ('index.html', 'html'),
          '/party.css': ('party.css', 'css'),
          '/party.js': ('party.js', 'javascript'),
        };
        final path = pages[request.uri.path];
        if (path == null) {
          response.statusCode = HttpStatus.notFound;
        } else {
          final content = await _assets.loadString('assets/party/${path.$1}');
          response.headers
            ..contentType = ContentType('text', path.$2, charset: 'utf-8')
            ..set('Cache-Control', 'no-store')
            ..set('Referrer-Policy', 'no-referrer')
            ..set('X-Content-Type-Options', 'nosniff')
            ..set(
              'Content-Security-Policy',
              "default-src 'self'; connect-src ws://${url.authority}; img-src 'self' https://i.ytimg.com; frame-ancestors 'none'; base-uri 'none'",
            );
          response.write(content);
        }
      }
      await response.close();
    } catch (_) {
      // A guest may leave in the middle of any request.
      try {
        response.statusCode = HttpStatus.internalServerError;
        await response.close();
      } catch (_) {}
    }
  }

  void _connect(WebSocket socket) {
    _clients.add(socket);
    socket.pingInterval = const Duration(seconds: 20);
    socket.add(jsonEncode(queue.snapshot()));
    var lastSearch = DateTime(0);
    var lastAction = DateTime(0);
    var moveWindow = DateTime(0);
    var moves = 0;
    socket.listen(
      (data) {
        if (data is! String || data.length > 1024) return;
        try {
          final msg = jsonDecode(data);
          if (msg is! Map) return;
          final now = DateTime.now();
          if (msg['type'] == 'search') {
            final text = msg['query'];
            final seq = msg['seq'];
            if (text is! String ||
                text.trim().isEmpty ||
                text.length > 200 ||
                seq is! int) {
              return;
            }
            if (now.difference(lastSearch).inMilliseconds < 800) {
              socket.add(jsonEncode({'type': 'error', 'seq': seq}));
              return;
            }
            lastSearch = now;
            unawaited(_search(socket, text.trim(), seq));
            return;
          }
          final id = msg['id'];
          if (msg['type'] == 'move') {
            // Allow quick arrow taps without relaxing the limit on skips.
            if (now.difference(moveWindow).inSeconds >= 1) {
              moveWindow = now;
              moves = 0;
            }
            if (++moves > 12) {
              socket.add('{"type":"error"}');
              return;
            }
            final before = msg['beforeId'];
            if (id is! int ||
                !msg.containsKey('beforeId') ||
                (before != null && before is! int) ||
                !queue.move(id, beforeId: before as int?)) {
              socket.add(jsonEncode(queue.snapshot()));
            }
            return;
          }
          if (now.difference(lastAction).inMilliseconds < 150) {
            socket.add('{"type":"error"}');
            return;
          }
          lastAction = now;
          switch (msg['type']) {
            case 'add':
              // Never navigate to a guest-provided URL or trust their metadata.
              final song = _songs[msg['videoId']];
              if (song == null) {
                socket.add('{"type":"error"}');
                return;
              }
              queue.add(song);
              socket.add('{"type":"added"}');
            case 'skip':
              if (id is int) queue.skip(id);
            case 'remove':
              if (id is int) queue.remove(id);
          }
        } on FormatException {
          // Ignore invalid JSON without dropping the other guests.
        }
      },
      onDone: () => _clients.remove(socket),
      onError: (Object _) => _clients.remove(socket),
      cancelOnError: true,
    );
  }

  Future<void> _search(WebSocket socket, String text, int seq) async {
    try {
      final songs = await search(
        _karaoke.hasMatch(text) ? text : '$text karaoke',
      );
      if (!_clients.contains(socket)) return;
      for (final song in songs) {
        _songs[song.videoId] = song;
        if (_songs.length > 2000) _songs.remove(_songs.keys.first);
      }
      socket.add(jsonEncode({'type': 'results', 'seq': seq, 'songs': songs}));
    } catch (_) {
      if (_clients.contains(socket)) {
        socket.add(jsonEncode({'type': 'error', 'seq': seq}));
      }
    }
  }

  void _broadcast() {
    final state = jsonEncode(queue.snapshot());
    for (final client in _clients) {
      client.add(state);
    }
  }

  Future<void> close() async {
    _closed = true;
    queue.removeListener(_broadcast);
    for (final client in _clients) {
      unawaited(client.close(WebSocketStatus.goingAway));
    }
    _clients.clear();
    await _server.close(force: true);
  }
}
