import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frank_karaoke/features/party/party_queue.dart';
import 'package:frank_karaoke/features/party/party_server.dart';

class _Assets extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(await File(key).readAsBytes());
}

class _Guest {
  _Guest(this.socket) : messages = StreamIterator(socket);
  final WebSocket socket;
  final StreamIterator<dynamic> messages;

  void send(Map<String, Object?> data) => socket.add(jsonEncode(data));

  Future<Map> read() async {
    expect(
      await messages.moveNext().timeout(const Duration(seconds: 3)),
      isTrue,
    );
    return jsonDecode(messages.current as String) as Map;
  }
}

void main() {
  late PartyQueue queue;
  late PartyServer server;
  late Uri ws;
  late Map<String, String> headers;
  setUp(() async {
    queue = PartyQueue();
    server = PartyServer(
      queue,
      (query) async => [Song('abcdefghijk', query)],
      assets: _Assets(),
    );
    await server.start(InternetAddress.loopbackIPv4);
    final url = server.url;
    ws = Uri.parse('ws://${url.authority}/ws/${url.fragment}');
    headers = {'Origin': url.origin};
  });
  tearDown(() async {
    await server.close();
    queue.dispose();
  });

  Future<_Guest> join() async {
    final socket = await WebSocket.connect(ws.toString(), headers: headers);
    addTearDown(() => socket.close());
    return _Guest(socket);
  }

  test(
    'guest assets load with the expected MIME types and no QR secret',
    () async {
      final client = HttpClient();
      addTearDown(client.close);
      for (final asset in {
        '/': 'text/html',
        '/party.css': 'text/css',
        '/party.js': 'text/javascript',
        '/logo.png': 'image/png',
      }.entries) {
        final request = await client.getUrl(server.url.resolve(asset.key));
        final response = await request.close();
        expect(response.statusCode, 200);
        expect(response.headers.contentType?.mimeType, asset.value);
        final data = await response.expand((bytes) => bytes).toList();
        expect(data, isNotEmpty);
        if (asset.value.startsWith('text/')) {
          expect(utf8.decode(data), isNot(contains(server.url.fragment)));
        }
      }
    },
  );

  test('requires both the QR secret and same origin', () async {
    await expectLater(
      WebSocket.connect(ws.resolve('/ws/wrong').toString(), headers: headers),
      throwsA(isA<WebSocketException>()),
    );
    await expectLater(
      WebSocket.connect(
        ws.toString(),
        headers: {'Origin': 'https://example.com'},
      ),
      throwsA(isA<WebSocketException>()),
    );
  });

  test(
    'guest searches add karaoke once before the shared search cache',
    () async {
      for (final entry in {
        ' Evidências ': 'Evidências karaoke',
        'Evidências karaokê': 'Evidências karaokê',
        'KARAOKE - Queen': 'KARAOKE - Queen',
        'A (KaraokÊ)': 'A (KaraokÊ)',
        'A karaokêzinho': 'A karaokêzinho karaoke',
        'KaraokeClub': 'KaraokeClub karaoke',
        'karaoke\u0302': 'karaoke\u0302',
      }.entries) {
        final guest = await join();
        await guest.read();
        guest.send({'type': 'search', 'seq': 1, 'query': entry.key});
        expect((await guest.read())['songs'].single['title'], entry.value);
      }
    },
  );

  test(
    'guests converge on simultaneous moves and stale moves resync',
    () async {
      const song = Song('same-video', 'Same title');
      queue
        ..add(song)
        ..add(song)
        ..add(song)
        ..add(song)
        ..add(song);
      final a = await join();
      final b = await join();
      expect(await a.read(), await b.read());
      a.send({'type': 'move', 'id': 5, 'beforeId': 2});
      b.send({'type': 'move', 'id': 3, 'beforeId': null});
      expect(await a.read(), await b.read());
      final state = await a.read();
      expect(state, await b.read());
      expect(state['pending'].map((r) => r['id']), [5, 2, 4, 3]);
      expect(state['current']['id'], 1);
      b.send({'type': 'remove', 'id': 4});
      final updated = await a.read();
      expect(updated, await b.read());
      a.send({'type': 'move', 'id': 5, 'beforeId': 4});
      expect(await a.read(), updated);
      a.send({'type': 'move', 'id': 5});
      expect(await a.read(), updated);
      a.send({'type': 'move', 'id': 5, 'beforeId': null});
      final last = await a.read();
      expect(last, await b.read());
      expect(last['pending'].map((r) => r['id']), [2, 3, 5]);
      expect(await (await join()).read(), last);
    },
  );

  test('two guests share updates, search privately and reconnect', () async {
    final a = await join();
    final b = await join();
    expect(await a.read(), await b.read());
    a.send({'type': 'search', 'seq': 1, 'query': 'Original query'});
    final results = await a.read();
    expect(results['songs'].single['title'], 'Original query karaoke');
    a.send({'type': 'add', 'videoId': 'abcdefghijk'});
    final first = await a.read();
    expect(first, await b.read());
    expect(first['current']['id'], 1);
    expect((await a.read())['type'], 'added');
    b.send({'type': 'add', 'videoId': 'abcdefghijk'});
    final next = await b.read();
    expect(next, await a.read());
    expect(next['pending'].single['id'], 2);
    expect((await b.read())['type'], 'added');
    await a.socket.close();
    final c = await join();
    expect(await c.read(), next);
    c.send({'type': 'skip', 'id': 1});
    final after = await b.read();
    expect(after, await c.read());
    expect(after['current']['id'], 2);
    final d = await join();
    await d.read();
    d.send({'type': 'add', 'videoId': 'https://example.com/'});
    expect((await d.read())['type'], 'error');
    expect(queue.pending, isEmpty);
  });
}
