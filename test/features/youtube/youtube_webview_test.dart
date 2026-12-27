import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frank_karaoke/features/audio/mic_capture_service.dart';
import 'package:frank_karaoke/features/party/party_queue.dart';
import 'package:frank_karaoke/features/youtube/youtube_audio_service.dart';
import 'package:frank_karaoke/features/youtube/youtube_webview.dart';
import 'package:frank_karaoke/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart'
    show AudioStreamInfo;

void main() {
  testWidgets(
    'macOS can start scoring and return to search during a stalled lookup',
    (tester) async {
      final oldPlatform = WebViewPlatform.instance;
      final platform = _WebViewPlatform();
      WebViewPlatform.instance = platform;
      addTearDown(() {
        if (oldPlatform != null) WebViewPlatform.instance = oldPlatform;
      });
      SharedPreferences.setMockInitialValues({'welcome_dismissed': true});

      final audio = _PendingAudioLookup();
      final mic = _Microphone();
      addTearDown(mic.frames.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            youtubeAudioServiceProvider.overrideWithValue(audio),
            micCaptureServiceProvider.overrideWithValue(mic),
          ],
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: YouTubeWebView(),
          ),
        ),
      );

      platform.navigation.pageFinished(
        'https://www.youtube.com/results?search_query=sing',
      );
      platform.navigation.urlChanged(
        UrlChange(url: 'https://www.youtube.com/watch?v=test123'),
      );
      await tester.pump();

      expect(audio.streamLookups, 1);
      expect(audio.stream.isCompleted, isFalse);
      expect(audio.title.isCompleted, isFalse);
      expect(mic.starts, 1);
      expect(
        platform.controller.scripts.any(
          (script) => script.contains('.pause()'),
        ),
        isFalse,
      );
      expect(
        platform.controller.scripts.any(
          (script) => script.contains('tp-yt-paper-dialog{display:none'),
        ),
        isFalse,
      );

      platform.navigation.urlChanged(
        UrlChange(url: 'https://www.youtube.com/results?search_query=sing'),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(YouTubeWebView)),
      );
      expect(container.read(currentVideoIdProvider), isNull);
      expect(mic.stops, 1);

      audio.title.complete('Previous video');
      audio.stream.complete(null);
      await tester.pump();
      expect(
        platform.controller.scripts.any(
          (script) => script.contains('Previous video'),
        ),
        isFalse,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );
  testWidgets(
    'the Mac cycles through three queued videos and returns to idle',
    (tester) async {
      final oldPlatform = WebViewPlatform.instance;
      final platform = _WebViewPlatform();
      WebViewPlatform.instance = platform;
      addTearDown(() {
        if (oldPlatform != null) WebViewPlatform.instance = oldPlatform;
      });
      SharedPreferences.setMockInitialValues({'welcome_dismissed': true});
      final mic = _Microphone();
      final queue = PartyQueue();
      addTearDown(queue.dispose);
      addTearDown(mic.frames.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            youtubeAudioServiceProvider.overrideWithValue(
              _PendingAudioLookup(),
            ),
            micCaptureServiceProvider.overrideWithValue(mic),
          ],
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: YouTubeWebView(
              room: queue,
              roomUrl: Uri.parse('http://127.0.0.1:8000/#test'),
            ),
          ),
        ),
      );
      final c = platform.controller;
      expect(mic.permissionRequests, 1);
      expect(mic.starts, 0);
      platform.navigation.pageFinished(c.loads.single.toString());
      await tester.pump();
      expect(c.scripts.any((s) => s.contains('fk-room')), isTrue);
      queue
        ..add(const Song('one', 'First'))
        ..add(const Song('two', 'Second'))
        ..add(const Song('two', 'Repeat'));
      for (var id = 1; id <= 3; id++) {
        expect(c.loads.last.queryParameters['v'], id == 1 ? 'one' : 'two');
        platform.navigation.pageFinished(c.loads.last.toString());
        c.receive('roomStarted', id);
        await tester.pump();
        expect(mic.starts, id);
        c.receive('roomEnd', id);
        c.receive('roomEnd', id);
        platform.navigation.pageFinished('about:blank');
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(mic.stops, id);
        expect(queue.intermission, isTrue);
        expect(c.results.length, id);
        await tester.pump(const Duration(seconds: 5));
      }
      expect(queue.current, isNull);
      expect(mic.permissionRequests, 1);
      expect(c.loads.length, 5);
      expect(c.loads.first, c.loads.last);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );
}

class _PendingAudioLookup extends Fake implements YouTubeAudioService {
  final title = Completer<String?>();
  final stream = Completer<AudioStreamInfo?>();
  int streamLookups = 0;

  @override
  Future<String?> getVideoTitle(String videoId) => title.future;

  @override
  Future<AudioStreamInfo?> getAudioStreamInfo(String videoId) {
    streamLookups++;
    return stream.future;
  }
}

class _Microphone extends Fake implements MicCaptureService {
  final frames = StreamController<MicFrame>.broadcast();
  int permissionRequests = 0;
  int starts = 0;
  int stops = 0;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<bool> start() async {
    starts++;
    return true;
  }

  @override
  Stream<MicFrame> get pcmStream => frames.stream;

  @override
  Future<void> stop() async => stops++;
}

class _WebViewPlatform extends WebViewPlatform {
  late _Controller controller;
  late _Navigation navigation;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = _Controller(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => navigation = _Navigation(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _WebView(params);
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params) : super.implementation();

  final scripts = <String>[];
  final loads = <Uri>[];
  final results = <String>[];
  late JavaScriptChannelParams bridge;
  void receive(String type, int id) => bridge.onMessageReceived(
    JavaScriptMessage(message: '{"type":"$type","request":$id}'),
  );

  @override
  Future<void> runJavaScript(String javaScript) async =>
      scripts.add(javaScript);

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async {
    if (javaScriptChannelParams.name == 'FrankKaraoke') {
      bridge = javaScriptChannelParams;
    }
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async =>
      loads.add(params.uri);

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async =>
      results.add(html);
}

class _Navigation extends PlatformNavigationDelegate {
  _Navigation(super.params) : super.implementation();

  late UrlChangeCallback urlChanged;
  late PageEventCallback pageFinished;

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async =>
      urlChanged = onUrlChange;

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async =>
      pageFinished = onPageFinished;
}

class _WebView extends PlatformWebViewWidget {
  _WebView(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
