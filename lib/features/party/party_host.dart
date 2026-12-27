import 'dart:async';

import 'package:flutter/widgets.dart';

import '../youtube/youtube_webview.dart';
import 'party_queue.dart';
import 'party_search.dart';
import 'party_server.dart';

/// The queue outlives network changes and WebView page loads.
class PartyHost extends StatefulWidget {
  const PartyHost({super.key});

  @override
  State<PartyHost> createState() => _PartyHostState();
}

class _PartyHostState extends State<PartyHost> {
  final _queue = PartyQueue();
  final _search = PartySearch();
  PartyServer? _server;
  Timer? _timer;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _checkNetwork();
    _timer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _checkNetwork(),
    );
  }

  Future<void> _checkNetwork() async {
    if (_checking) return;
    _checking = true;
    try {
      final address = await PartyServer.lanAddress();
      if (!mounted || address?.address == _server?.url.host) return;
      final previous = _server;
      setState(() => _server = null);
      await previous?.close();
      if (address == null || !mounted) return;
      final next = PartyServer(_queue, _search.search);
      await next.start(address);
      if (!mounted) {
        await next.close();
        return;
      }
      setState(() => _server = next);
    } catch (error) {
      debugPrint('Could not host the room: $error');
    } finally {
      _checking = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_server?.close());
    _search.dispose();
    _queue.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      YouTubeWebView(room: _queue, roomUrl: _server?.url);
}
