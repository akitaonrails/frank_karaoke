import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'party_queue.dart';

/// Share in-flight requests and recent results across all guests.
class PartySearch {
  final _yt = YoutubeExplode();
  final _cache = <String, ({DateTime expires, List<Song> songs})>{};
  final _inFlight = <String, Future<List<Song>>>{};

  Future<List<Song>> search(String query) async {
    final key = query.toLowerCase();
    final cached = _cache[key];
    if (cached != null && cached.expires.isAfter(DateTime.now())) {
      return cached.songs;
    }
    final running = _inFlight[key];
    if (running != null) return running;
    if (_inFlight.length >= 5) throw StateError('Search busy');
    try {
      final result = await (_inFlight[key] = _fetch(query));
      if (_cache.length >= 50) _cache.remove(_cache.keys.first);
      _cache[key] = (
        expires: DateTime.now().add(const Duration(minutes: 5)),
        songs: result,
      );
      return result;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<List<Song>> _fetch(String query) async {
    final results = await _yt.search
        .search(query)
        .timeout(const Duration(seconds: 12));
    return [
      for (final video in results)
        Song(
          video.id.value,
          video.title,
          channel: video.author,
          duration: video.duration?.inSeconds,
        ),
    ];
  }

  void dispose() => _yt.close();
}
