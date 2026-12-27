import 'dart:async';

import 'package:flutter/foundation.dart';

class Song {
  const Song(this.videoId, this.title, {this.channel = '', this.duration});

  final String videoId;
  final String title;
  final String channel;
  final int? duration;

  Map<String, Object?> toJson() => {
    'videoId': videoId,
    'title': title,
    'channel': channel,
    'duration': duration,
  };
}

class Request {
  Request(this.id, this.song);

  final int id;
  Song song;

  Map<String, Object?> toJson() => {'id': id, ...song.toJson()};
}

/// All changes (including actual player events) are serialized on the Mac.
class PartyQueue extends ChangeNotifier {
  final _pending = <Request>[];
  int _serial = 0;
  Request? _current;
  Timer? _timer;
  bool _loading = false;
  bool _intermission = false;
  int? _score;

  Request? get current => _current;
  bool get loading => _loading;
  bool get intermission => _intermission;
  List<Request> get pending => List.unmodifiable(_pending);

  // Called only for room-driven navigation, never for manual YouTube clicks.
  VoidCallback? navigate;

  Map<String, Object?> snapshot() => {
    'type': 'state',
    'current': _current?.toJson(),
    'pending': _pending.map((r) => r.toJson()).toList(),
    'intermission': _intermission,
    'score': _score,
    'loading': _loading,
  };

  void add(Song song) {
    _pending.add(Request(++_serial, song));
    if (_current == null && !_intermission) {
      _advance();
    } else {
      notifyListeners();
    }
  }

  void remove(int id) {
    final count = _pending.length;
    _pending.removeWhere((r) => r.id == id);
    if (_pending.length != count) notifyListeners();
  }

  /// Anchor moves to request IDs so another guest's edits cannot shift a
  /// numeric destination. An explicit null destination means the end.
  bool move(int id, {required int? beforeId}) {
    final from = _pending.indexWhere((r) => r.id == id);
    final before = beforeId == null
        ? _pending.length
        : _pending.indexWhere((r) => r.id == beforeId);
    if (from < 0 || before < 0 || before == from || before == from + 1) {
      return false;
    }
    final request = _pending.removeAt(from);
    _pending.insert(before > from ? before - 1 : before, request);
    notifyListeners();
    return true;
  }

  void skip(int id) {
    if (_current?.id == id) _advance();
  }

  void _advance() {
    _timer?.cancel();
    _intermission = false;
    _score = null;
    _current = _pending.isEmpty ? null : _pending.removeAt(0);
    _loading = _current != null;
    if (_loading) _watchStart(_current!.id);
    navigate?.call();
    notifyListeners();
  }

  // A page that never loads or reports an error must not block the party.
  void _watchStart(int id) {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 45), () => skip(id));
  }

  void adPlaying(int id) {
    if (_current?.id == id && _loading) _watchStart(id);
  }

  void started(int id) {
    if (_current?.id != id || !_loading) return;
    _timer?.cancel();
    _loading = false;
    notifyListeners();
  }

  void ended(int id, int? score) {
    if (_current?.id != id || _loading) return;
    _timer?.cancel();
    _current = null;
    _intermission = true;
    _score = score;
    _timer = Timer(const Duration(seconds: 5), _advance);
    navigate?.call();
    notifyListeners();
  }

  void manual(String? videoId) {
    if (_intermission || _current?.song.videoId == videoId) return;
    _timer?.cancel();
    _loading = false;
    _current = videoId == null
        ? null
        : Request(++_serial, Song(videoId, videoId));
    if (videoId == null && _pending.isNotEmpty) {
      _advance();
    } else {
      notifyListeners();
    }
  }

  void updateTitle(String videoId, String title) {
    final item = _current;
    if (item == null ||
        item.song.videoId != videoId ||
        item.song.title != videoId) {
      return;
    }
    item.song = Song(videoId, title);
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
