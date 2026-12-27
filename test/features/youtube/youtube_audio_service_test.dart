import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frank_karaoke/features/youtube/youtube_audio_service.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

class _AudioStream extends Fake implements AudioStreamInfo {
  @override
  final StreamContainer container;

  @override
  final String audioCodec;

  @override
  final Bitrate bitrate;

  _AudioStream(this.container, this.audioCodec, this.bitrate);
}

void main() {
  final lowerAac = _AudioStream(
    StreamContainer.mp4,
    'mp4a.40.2',
    Bitrate(64000),
  );
  final higherAac = _AudioStream(
    StreamContainer.mp4,
    'mp4a.40.2',
    Bitrate(128000),
  );
  final webm = _AudioStream(StreamContainer.webM, 'opus', Bitrate(160000));
  final nonAacMp4 = _AudioStream(StreamContainer.mp4, 'opus', Bitrate(192000));

  test('macOS selects the highest bitrate AAC stream in MP4', () {
    expect(
      YouTubeAudioService.selectAudioStream([
        webm,
        lowerAac,
        nonAacMp4,
        higherAac,
      ], TargetPlatform.macOS),
      same(higherAac),
    );
  });

  test('macOS returns null without a compatible reference stream', () {
    expect(
      YouTubeAudioService.selectAudioStream([
        webm,
        nonAacMp4,
      ], TargetPlatform.macOS),
      isNull,
    );
  });

  test('Android preserves its existing stream preference', () {
    expect(
      YouTubeAudioService.selectAudioStream([
        higherAac,
        webm,
        lowerAac,
      ], TargetPlatform.android),
      same(lowerAac),
    );
  });
}
