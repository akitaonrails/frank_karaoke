import 'package:flutter/foundation.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

/// Extracts audio stream URLs from YouTube videos using youtube_explode_dart.
class YouTubeAudioService {
  static const _lookupTimeout = Duration(seconds: 10);
  final _yt = YoutubeExplode();

  /// Extract the best audio-only stream URL for a given video ID.
  /// Returns null if extraction fails.
  Future<AudioStreamInfo?> getAudioStreamInfo(String videoId) async {
    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(videoId)
          .timeout(_lookupTimeout);
      return selectAudioStream(manifest.audioOnly, defaultTargetPlatform);
    } catch (e) {
      debugPrint('Failed to extract audio for $videoId: $e');
      return null;
    }
  }

  @visibleForTesting
  static AudioStreamInfo? selectAudioStream(
    Iterable<AudioStreamInfo> streams,
    TargetPlatform platform,
  ) {
    if (platform == TargetPlatform.macOS) {
      // AVFoundation reads AAC in MP4 containers for reference audio.
      return streams
          .where(
            (stream) =>
                stream.container == StreamContainer.mp4 &&
                stream.audioCodec.startsWith('mp4a.40.'),
          )
          .sortByBitrate()
          .firstOrNull;
    }
    return streams.sortByBitrate().lastOrNull;
  }

  /// Get the video title for display.
  Future<String?> getVideoTitle(String videoId) async {
    try {
      final video = await _yt.videos.get(videoId).timeout(_lookupTimeout);
      return video.title;
    } catch (e) {
      debugPrint('Failed to get title for $videoId: $e');
      return null;
    }
  }

  void dispose() {
    _yt.close();
  }
}
