import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../core/audio_preset.dart';
import '../../core/logo_assets.dart';
import '../../core/constants.dart';
import '../../core/scoring_mode.dart';
import '../../core/strings.dart';
import '../../state/providers.dart';
import '../overlay/webview_overlay.dart';
import '../party/party_overlay.dart';
import '../party/party_player.dart';
import '../party/party_queue.dart';
import '../scoring/scoring_session.dart';
import 'youtube_url_parser.dart';

class YouTubeWebView extends ConsumerStatefulWidget {
  const YouTubeWebView({super.key, this.room, this.roomUrl});

  final Uri? roomUrl;

  final PartyQueue? room;

  @override
  ConsumerState<YouTubeWebView> createState() => _YouTubeWebViewState();
}

class _YouTubeWebViewState extends ConsumerState<YouTubeWebView> {
  late final WebViewController _controller;
  String? _expectedVideo;
  bool _adPlaying = false;
  bool _isReady = false;

  ScoringSession? _scoringSession;
  Future<void> _scoringChange = Future.value();
  StreamSubscription<ScoringUpdate>? _scoreSub;
  int _lastInjectedScore = -1;
  bool _overlayInjected = false;
  Timer? _videoEndTimer;
  bool _celebrationShown = false;
  bool _welcomeShown = false;
  bool _welcomeDismissedPermanently = false;

  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      unawaited(ref.read(micCaptureServiceProvider).requestPermission());
    }
    _loadSavedSettings();
    _initWebView();
    widget.room?.navigate = _navigateRoom;
    widget.room?.addListener(_roomChanged);
  }

  Future<void> _loadSavedSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPreset = prefs.getString('audio_preset');
    if (savedPreset != null) {
      final preset = AudioPreset.values.where((p) => p.name == savedPreset).firstOrNull;
      if (preset != null) ref.read(audioPresetProvider.notifier).state = preset;
    }
    final savedMode = prefs.getString('scoring_mode');
    if (savedMode != null) {
      final mode = ScoringMode.values.where((m) => m.name == savedMode).firstOrNull;
      if (mode != null) ref.read(scoringModeProvider.notifier).state = mode;
    }
    _welcomeDismissedPermanently = prefs.getBool('welcome_dismissed') ?? false;
    // Don't load saved calibration — it may be from a different device/mic.
    // User should recalibrate on each device via the settings panel.
  }

  Future<void> _saveSetting(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  void _initWebView() {
    final params = WebViewPlatform.instance is WebKitWebViewPlatform
        ? WebKitWebViewControllerCreationParams(
            mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
          )
        : const PlatformWebViewControllerCreationParams();
    _controller = WebViewController.fromPlatformCreationParams(params)
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: _onPageLoaded,
          onUrlChange: (change) => _onUrlChange(change.url),
        ),
      )
      ..addJavaScriptChannel('FrankKaraoke', onMessageReceived: _onJsMessage)
      ..addJavaScriptChannel('FrankPreset', onMessageReceived: (m) => _onPresetChange(m.message))
      ..addJavaScriptChannel('FrankMode', onMessageReceived: (m) => _onModeChange(m.message))
      ..addJavaScriptChannel('FrankPitch', onMessageReceived: (m) => _onPitchChange(m.message))
      ..addJavaScriptChannel('FrankRestart', onMessageReceived: (_) => _restartScoring())
      ..addJavaScriptChannel('FrankCalibrate', onMessageReceived: (_) => _calibrateMic())
      ..addJavaScriptChannel('FrankDismissWelcome', onMessageReceived: (_) => _dismissWelcome())
      ..addJavaScriptChannel('FrankScoreInfo', onMessageReceived: (_) => _showScoreInfo())
      ..loadRequest(Uri.parse(kYouTubeDesktopUrl));
  }

  @override
  void didUpdateWidget(YouTubeWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isReady && oldWidget.roomUrl != widget.roomUrl) _showRoom();
  }

  void _showRoom() {
    final room = widget.room;
    if (room != null) _runJs(roomOverlayJs(widget.roomUrl, room));
  }

  void _roomChanged() {
    final room = widget.room!;
    _runJs(roomUpdateJs(room));
    if (room.intermission) _runJs(nextSongJs(room));
  }

  Future<void> _navigateRoom() async {
    final room = widget.room!;
    final item = room.current;
    _expectedVideo = item?.song.videoId;
    _changeVideo(null);
    try {
      if (room.intermission) {
        await _controller.loadHtmlString(intermissionPage(room));
      } else {
        final uri = item == null
            ? Uri.parse(kYouTubeDesktopUrl)
            : Uri.https('www.youtube.com', '/watch', {'v': item.song.videoId});
        await _controller.loadRequest(uri);
      }
    } catch (error) {
      debugPrint('Room navigation failed: $error');
      if (mounted && item != null) room.skip(item.id);
    }
  }

  void _attachPlayer() {
    final room = widget.room;
    final item = room?.current;
    if (room != null && item != null && _expectedVideo == null) {
      _runJs(partyPlayerJs(item, autoplay: room.loading));
    }
  }

  void _onPageLoaded(String url) {
    if (!mounted) return;
    setState(() => _isReady = true);
    _showRoom();
    if (widget.room?.intermission == true) {
      _roomChanged();
      return;
    }
    _injectBridge();
    _runJs(_cleanYouTubeUiJs);
    _runJs(_replaceLogoJs);
    if (!_welcomeShown && !_welcomeDismissedPermanently) {
      _welcomeShown = true;
      _runJs(WebviewOverlay.welcomeOverlayJs);
    }
    if (_overlayInjected) _reinjectOverlay();
    _onUrlChange(url);
    _attachPlayer();
  }

  void _injectBridge() {
    _runJs('''
      (function() {
        // Disconnect previous observers if page reloaded.
        if (window._fkBridgeObserver) window._fkBridgeObserver.disconnect();
        if (window._fkVideoObserver) window._fkVideoObserver.disconnect();

        let lastUrl = location.href;
        window._fkBridgeObserver = new MutationObserver(() => {
          if (location.href !== lastUrl) {
            lastUrl = location.href;
            FrankKaraoke.postMessage(JSON.stringify({type:'urlChange',url:lastUrl}));
          }
        });
        window._fkBridgeObserver.observe(document.body, {childList:true,subtree:true});

        // Monitor video play/pause/seek for scoring sync.
        // Uses MutationObserver to re-attach when YouTube replaces the video element.
        function guardVideo(v) {
          if (v._fkBridged) return;
          v._fkBridged = true;
          v.addEventListener('play', function() {
            FrankKaraoke.postMessage(JSON.stringify({type:'play'}));
          });
          v.addEventListener('pause', function() {
            FrankKaraoke.postMessage(JSON.stringify({type:'pause'}));
          });
          v.addEventListener('seeked', function() {
            FrankKaraoke.postMessage(JSON.stringify({
              type:'seeked', time: v.currentTime
            }));
          });
          v.addEventListener('timeupdate', function() {
            FrankKaraoke.postMessage(JSON.stringify({
              type:'timeupdate', time: v.currentTime
            }));
          });
        }
        document.querySelectorAll('video').forEach(guardVideo);
        window._fkVideoObserver = new MutationObserver(function() {
          document.querySelectorAll('video').forEach(guardVideo);
        });
        window._fkVideoObserver.observe(document.body || document.documentElement, {childList:true, subtree:true});
      })();
    ''');
  }

  static const _cleanYouTubeUiJs = '''
    (function() {
      if (document.getElementById('fk-yt-cleanup')) return;
      var s = document.createElement('style');
      s.id = 'fk-yt-cleanup';
      s.textContent = '#secondary{display:none!important}'
        + '#comments{display:none!important}'
        + '#related{display:none!important}'
        + 'ytd-watch-next-secondary-results-renderer{display:none!important}'
        + 'ytd-mealbar-promo-renderer{display:none!important}'
        + 'ytm-promoted-sparkles-web-renderer{display:none!important}'
        + '.c3-module-companion{display:none!important}';
      document.head.appendChild(s);
    })();
  ''';

  static String get _replaceLogoJs => '''
    (function() {
      var logoDataUri = 'data:image/png;base64,$kLogoDarkBase64';
      function replaceLogo() {
        // CSS-based replacement using exact selectors from the live DOM.
        // YouTube mobile uses: ytm-home-logo > button > c3-icon.mobile-topbar-logo > svg
        // YouTube desktop uses: ytd-topbar-logo-renderer > a > yt-icon > svg
        var styleId = 'fk-logo-style';
        if (!document.getElementById(styleId)) {
          var st = document.createElement('style');
          st.id = styleId;
          st.textContent = ''
            // Hide YouTube's SVG logos.
            + 'c3-icon.mobile-topbar-logo svg,'
            + 'c3-icon#home-icon svg,'
            + 'ytm-home-logo svg,'
            + 'ytd-topbar-logo-renderer svg,'
            + 'ytd-topbar-logo-renderer yt-icon'
            + '{ display:none!important; }'
            // Show our logo via ::after on the button/link that contains it.
            + 'ytm-home-logo .mobile-topbar-header-endpoint::before,'
            + 'ytd-topbar-logo-renderer a::before'
            + '{ content:"";display:inline-block;width:120px;height:22px;'
            + 'background:url("' + logoDataUri + '") no-repeat left center/contain;'
            + 'vertical-align:middle; }';
          document.head.appendChild(st);
        }
      }
      replaceLogo();
      setTimeout(replaceLogo, 1000);
      setTimeout(replaceLogo, 3000);
      setTimeout(replaceLogo, 6000);

      // Hide "Open App" / "Open" button in YouTube's top bar.
      function hideOpenApp() {
        var header = document.querySelector('header, #masthead, ytm-mobile-topbar-renderer');
        if (!header) return;
        header.querySelectorAll('a, button').forEach(function(el) {
          var t = (el.textContent || '').trim();
          if (/^(open|open app|get app|use app)\$/i.test(t)) {
            el.style.display = 'none';
          }
        });
      }
      hideOpenApp();
      setTimeout(hideOpenApp, 2000);
      setTimeout(hideOpenApp, 5000);
    })();
  ''';

  void _onUrlChange(String? url) {
    if (!mounted || url == null) return;
    final videoId = extractVideoId(url);
    final room = widget.room;
    if (room?.intermission == true) return;
    if (_expectedVideo != null && _expectedVideo != videoId) return;
    _expectedVideo = null;
    final currentId = ref.read(currentVideoIdProvider);
    if (videoId == currentId) return;
    // YouTube can briefly report a URL with no video ID during a transition.
    if (videoId == null && !isYouTubeBrowsePage(url)) return;

    room?.manual(videoId);
    if (_expectedVideo != null) return;
    _changeVideo(videoId);
    _attachPlayer();
  }

  void _changeVideo(String? videoId) {
    _adPlaying = false;
    ref.read(currentVideoIdProvider.notifier).state = videoId;
    ref.read(currentVideoTitleProvider.notifier).state = null;
    ref.read(isVideoPlayingProvider.notifier).state = videoId != null;
    _runJs(WebviewOverlay.processingOverlayJs(false));
    if (videoId == null) {
      ref.read(isAudioSyncingProvider.notifier).state = false;
      unawaited(_queueScoringChange(null));
    } else {
      _onVideoDetected(videoId);
    }
  }

  void _onJsMessage(JavaScriptMessage message) {
    try {
      final data = jsonDecode(message.message);
      if (data is! Map) return;
      final room = widget.room;
      final request = data['request'];
      if (request is int && room != null && data['type'] == 'roomRemove') {
        room.remove(request);
        return;
      }
      if (request is int && room != null && request == room.current?.id) {
        switch (data['type']) {
          case 'roomStarted':
            _adPlaying = false;
            room.started(request);
            _scoringSession?.resume();
          case 'roomAd':
            _adPlaying = true;
            _scoringSession?.pause();
            room.adPlaying(request);
          case 'roomEnd':
            room.ended(request, _scoringSession?.finalScore);
          case 'roomSkip':
          case 'roomError':
            room.skip(request);
        }
        return;
      }
      if (_adPlaying && data['type'] != 'urlChange') return;
      switch (data['type']) {
        case 'urlChange':
          _onUrlChange(data['url'] as String?);
        case 'play':
          _onVideoPlay();
        case 'pause':
          _onVideoPause();
        case 'seeked':
          _onVideoSeeked();
        case 'timeupdate':
          final time = (data['time'] as num?)?.toDouble() ?? 0;
          _scoringSession?.updateVideoTime(time);
      }
    } catch (_) {}
  }

  void _onVideoPlay() {
    debugPrint('Video: play');
    final session = _scoringSession;
    if (session == null || !session.isPaused) return;
    // Was paused — resume after a short delay.
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && _scoringSession == session && !_adPlaying) {
        session.resume();
        debugPrint('Scoring: resumed');
      }
    });
  }

  void _onVideoPause() {
    debugPrint('Video: pause');
    _scoringSession?.pause();
  }

  void _onVideoSeeked() {
    debugPrint('Video: seeked — resetting score');
    if (_scoringSession != null) {
      _scoringSession!.resetScore();
    }
  }

  bool _isCurrentVideo(String? videoId) =>
      mounted && ref.read(currentVideoIdProvider) == videoId;

  void _onVideoDetected(String videoId) {
    debugPrint('Video detected: $videoId');
    // Scoring starts with the mic while YouTube handles video playback.
    final startingScoring = _queueScoringChange(videoId);
    unawaited(_loadVideoTitle(videoId));
    unawaited(_loadReferenceAudio(videoId, startingScoring));
  }

  Future<void> _loadVideoTitle(String videoId) async {
    final title = await ref
        .read(youtubeAudioServiceProvider)
        .getVideoTitle(videoId);
    if (!_isCurrentVideo(videoId) || title == null) return;
    widget.room?.updateTitle(videoId, title);
    ref.read(currentVideoTitleProvider.notifier).state = title;
    _runJs(WebviewOverlay.updateSingerJs(title));
  }

  Future<void> _loadReferenceAudio(
    String videoId,
    Future<void> startingScoring,
  ) async {
    ref.read(isAudioSyncingProvider.notifier).state = true;
    try {
      final streamInfo = await ref
          .read(youtubeAudioServiceProvider)
          .getAudioStreamInfo(videoId);
      if (!_isCurrentVideo(videoId) || streamInfo == null) return;

      _runJs(WebviewOverlay.processingOverlayJs(
        true,
        message: S.processingLoadingSong,
      ));
      final oracle = ref.read(pitchOracleProvider);
      final built = await oracle.buildForVideo(videoId, streamInfo);
      debugPrint('PitchOracle: ${built ? "ready (${oracle.entryCount} entries)" : "failed"}');

      if (!built || !_isCurrentVideo(videoId)) return;
      await startingScoring;
      if (_isCurrentVideo(videoId) && oracle.isReadyFor(videoId)) {
        _scoringSession?.setOracle(oracle);
      }
    } catch (e) {
      debugPrint('PitchOracle: error: $e');
    } finally {
      if (_isCurrentVideo(videoId)) {
        ref.read(isAudioSyncingProvider.notifier).state = false;
        _runJs(WebviewOverlay.processingOverlayJs(false));
      }
    }
  }

  // --- Scoring ---

  Future<void> _queueScoringChange(String? videoId) {
    _scoringChange = _scoringChange
        .then((_) => _changeScoring(videoId))
        .catchError((Object error) => debugPrint('Scoring: $error'));
    return _scoringChange;
  }

  Future<void> _changeScoring(String? videoId) async {
    if (!_isCurrentVideo(videoId)) return;
    await _stopScoring();
    if (!_isCurrentVideo(videoId) || videoId == null) return;

    final mic = ref.read(micCaptureServiceProvider);
    final preset = ref.read(audioPresetProvider);
    final mode = ref.read(scoringModeProvider);
    final calGate = ref.read(calibratedNoiseGateProvider);
    final calSinging = ref.read(calibratedSingingThresholdProvider);

    final pitchShift = ref.read(pitchShiftProvider);
    final oracle = ref.read(pitchOracleProvider);
    final session = ScoringSession(
      mic: mic,
      preset: preset,
      mode: mode,
      pitchShift: pitchShift,
      oracle: oracle.isReadyFor(videoId) ? oracle : null,
      calibratedNoiseGate: calGate,
      calibratedSingingThreshold: calSinging,
    );

    _scoringSession = session;
    final started = await session.start();
    if (!_isCurrentVideo(videoId) || _scoringSession != session) return;
    if (!started) {
      _scoringSession = null;
    } else if (_adPlaying || widget.room?.loading == true) {
      session.pause();
    }

    if (started && defaultTargetPlatform == TargetPlatform.android) {
      // Some Android devices pause video when the recorder takes audio focus.
      await Future.delayed(const Duration(milliseconds: 500));
      if (!_isCurrentVideo(videoId)) return;
      _runJs('''(function(){var v=document.querySelector('video');if(v&&v.paused)v.play();})();''');
    }

    // Inject overlay
    final title = ref.read(currentVideoTitleProvider) ?? '';
    try {
      await _runJs(WebviewOverlay.injectOverlayJs(
        singerName: title,
        activePreset: preset.name,
        pitchShift: pitchShift,
      ));
      if (!_isCurrentVideo(videoId)) return;
      _overlayInjected = true;
      _lastInjectedScore = -1;
      await _runJs(WebviewOverlay.updateScoreJs(0, 0));
    } catch (e) {
      debugPrint('Overlay: injection failed: $e');
    }

    if (!_isCurrentVideo(videoId)) return;
    ref.read(currentScoreProvider.notifier).state = 0;
    _scoreSub = _scoringSession?.scoreStream.listen(_onScoreUpdate);

    _celebrationShown = false;
    _videoEndTimer?.cancel();
    if (widget.room == null) {
      _videoEndTimer = Timer.periodic(const Duration(seconds: 2), (_) => _checkVideoEnd());
    }
  }

  void _onScoreUpdate(ScoringUpdate update) {
    if (!_overlayInjected) return;

    if (update.totalScore != _lastInjectedScore ||
        _scoringSession?.mode == ScoringMode.streak) {
      _lastInjectedScore = update.totalScore;
      _runJs(WebviewOverlay.updateScoreJs(
        update.totalScore,
        update.overallScore,
        streakCount: update.streakCount,
        modeName: _scoringSession?.mode.label ?? '',
      ));
      ref.read(currentScoreProvider.notifier).state = update.totalScore;
    }

    final normalizedPitch = update.singerPitchHz > 0
        ? _logNormalize(update.singerPitchHz, 100, 800)
        : 0.0;
    _runJs(WebviewOverlay.updatePitchTrailJs(normalizedPitch, update.frameScore));

    final normalizedRms = (update.rmsEnergy * 100).clamp(0.0, 1.0);
    _runJs(WebviewOverlay.updateNoteAndRmsJs(update.noteName, normalizedRms));

    _runJs(WebviewOverlay.updateDebugJs(
      primaryScore: update.primaryScore,
      confidence: update.confidence,
      stability: update.stabilityScore,
      frameScore: update.frameScore,
      rms: update.rmsEnergy,
      pitchHz: update.singerPitchHz,
      streak: update.streakCount,
    ));
  }

  Future<void> _stopScoring() async {
    _videoEndTimer?.cancel();
    _videoEndTimer = null;
    await _scoreSub?.cancel();
    _scoreSub = null;
    if (_scoringSession != null) {
      await _scoringSession!.dispose();
      _scoringSession = null;
    }
    if (_overlayInjected) {
      _runJs(WebviewOverlay.removeOverlayJs);
      _overlayInjected = false;
    }
  }

  Future<void> _restartScoring() async {
    final videoId = ref.read(currentVideoIdProvider);
    _runJs('''(function(){var v=document.querySelector('video');if(v){v.currentTime=0;v.play();}})();''');
    await _queueScoringChange(videoId);
  }

  void _reinjectOverlay() {
    if (!_overlayInjected) return;
    final title = ref.read(currentVideoTitleProvider) ?? '';
    final preset = ref.read(audioPresetProvider);
    final pitchShift = ref.read(pitchShiftProvider);
    _runJs(WebviewOverlay.injectOverlayJs(
      singerName: title,
      activePreset: preset.name,
      pitchShift: pitchShift,
    ));
  }

  Future<void> _checkVideoEnd() async {
    if (_celebrationShown) return;
    try {
      final result = await _controller.runJavaScriptReturningResult('''
        (function(){var v=document.querySelector('video');
        if(!v||!v.duration||v.duration===Infinity)return'-1';
        return v.currentTime+'|'+v.duration;})();
      ''');
      final str = result is String ? result : result.toString();
      if (str.contains('|')) {
        final parts = str.replaceAll('"', '').split('|');
        final current = double.tryParse(parts[0]) ?? 0;
        final duration = double.tryParse(parts[1]) ?? 0;
        if (duration > 30 && current > 10 && (duration - current) < 5) {
          _celebrationShown = true;
          _videoEndTimer?.cancel();
          _runJs(WebviewOverlay.celebrationJs(
            _scoringSession?.finalScore ?? _lastInjectedScore,
          ));
        }
      }
    } catch (_) {}
  }

  // --- Settings handlers ---

  void _onPresetChange(String presetId) {
    final preset = AudioPreset.values.where((p) => p.name == presetId).firstOrNull;
    if (preset == null) return;
    ref.read(audioPresetProvider.notifier).state = preset;
    _saveSetting('audio_preset', preset.name);
    if (_overlayInjected) _runJs(WebviewOverlay.updatePresetJs(preset.name));
    if (_scoringSession != null) _restartScoring();
  }

  void _onModeChange(String modeId) {
    final mode = ScoringMode.values.where((m) => m.name == modeId).firstOrNull;
    if (mode == null) return;
    ref.read(scoringModeProvider.notifier).state = mode;
    _saveSetting('scoring_mode', mode.name);
    if (_scoringSession != null) _restartScoring();
  }

  void _onPitchChange(String direction) {
    final current = ref.read(pitchShiftProvider);
    final next = direction == 'up'
        ? (current + 1).clamp(kPitchShiftMin, kPitchShiftMax)
        : (current - 1).clamp(kPitchShiftMin, kPitchShiftMax);
    ref.read(pitchShiftProvider.notifier).state = next;
    if (_overlayInjected) _runJs(WebviewOverlay.updatePitchShiftJs(next));
    // Pitch-shift the video audio by adjusting playbackRate with
    // preservesPitch=false. Semitones to rate: 2^(semitones/12).
    _runJs('''
      (function(){
        var v=document.querySelector('video');
        if(!v)return;
        v.preservesPitch=false;
        v.playbackRate=Math.pow(2,$next/12);
      })();
    ''');
  }

  Future<void> _calibrateMic() async {
    _runJs(WebviewOverlay.updateCalibrateJs(S.calibCountdown(3), active: true));

    final mic = ref.read(micCaptureServiceProvider);
    final wasRecording = mic.isRecording;
    if (!wasRecording) {
      final started = await mic.start();
      if (!started) {
        _runJs(WebviewOverlay.updateCalibrateJs(S.calibMicUnavailable));
        return;
      }
    }

    final rmsValues = <double>[];
    final sub = mic.pcmStream.listen((frame) {
      rmsValues.add(frame.rawPeak);
    });

    for (var i = 2; i >= 0; i--) {
      await Future.delayed(const Duration(seconds: 1));
      if (i > 0) _runJs(WebviewOverlay.updateCalibrateJs(S.calibCountdown(i), active: true));
    }

    await sub.cancel();
    if (!wasRecording) await mic.stop();

    if (rmsValues.isEmpty) {
      _runJs(WebviewOverlay.updateCalibrateJs(S.calibNoData));
      return;
    }

    rmsValues.sort();
    final p90 = rmsValues[(rmsValues.length * 0.9).floor()];
    final noiseGate = p90 * 2.0;
    final singingThreshold = p90 * 4.0;

    ref.read(calibratedNoiseGateProvider.notifier).state = noiseGate;
    ref.read(calibratedSingingThresholdProvider.notifier).state = singingThreshold;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('calibrated_noise_gate', noiseGate);
    await prefs.setDouble('calibrated_singing_threshold', singingThreshold);

    _runJs(WebviewOverlay.updateCalibrateJs(S.calibDone));
    if (_scoringSession != null) _restartScoring();
  }

  void _showScoreInfo() {
    final mode = ref.read(scoringModeProvider);
    _runJs(WebviewOverlay.scoreInfoOverlayJs(mode.name));
  }

  Future<void> _dismissWelcome() async {
    _welcomeDismissedPermanently = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('welcome_dismissed', true);
  }

  // --- Helpers ---

  Future<void> _runJs(String source) {
    return _controller.runJavaScript(source).catchError((e) {
      debugPrint('runJs error: $e');
    });
  }

  double _logNormalize(double hz, double minHz, double maxHz) {
    if (hz <= minHz) return 0;
    if (hz >= maxHz) return 1;
    return (math.log(hz / minHz) / math.log(maxHz / minHz)).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    widget.room?.removeListener(_roomChanged);
    widget.room?.navigate = null;
    unawaited(_scoringChange.whenComplete(_stopScoring));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        WebViewWidget(controller: _controller),
        if (!_isReady)
          const Center(child: CircularProgressIndicator()),
      ],
    );
  }
}
