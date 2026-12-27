import 'dart:convert';

import '../../core/strings.dart';
import 'party_queue.dart';

/// Only the main YouTube player can advance the room. YouTube reuses the same
/// element for ads, and may replace it during in-page navigation.
String partyPlayerJs(Request item, {required bool autoplay}) =>
    '''
(() => {
  const request = ${item.id}, videoId = ${jsonEncode(item.song.videoId)};
  const autoplay = $autoplay;
  const prompt = ${jsonEncode(S.lang == 'pt' ? 'Clique para tocar' : 'Click to play')};
'''
    r'''
  const matchesUrl = () => {
    const url = new URL(location.href);
    return url.searchParams.get('v') === videoId ||
      ['/shorts/','/live/','/embed/'].some(prefix => url.pathname === prefix + videoId);
  };
  if (!matchesUrl()) return;
  if (window._fkRequest === request) return;
  window._fkStopPlayer?.();
  window._fkRequest = request;
  let playing = false, tried = false, button, video, lastAd = 0;
  const send = type => FrankKaraoke.postMessage(JSON.stringify({type, request}));
  const player = () => document.querySelector('ytd-reel-video-renderer[is-active] #player-container .html5-video-player, #movie_player');
  const ad = () => player()?.matches('.ad-showing,.ad-interrupting');
  function active() {
    const id = player()?.getVideoData?.()?.video_id;
    return window._fkRequest === request && (!id || id === videoId) &&
      matchesUrl();
  }
  function ended() {
    if (!active() || ad() || !playing || !video) return;
    if (!video.ended && player()?.getPlayerState?.() !== 0) return;
    if (Number.isFinite(video.duration) && video.currentTime < video.duration - 1) return;
    send('roomEnd');
    stop();
  }
  function blocked() {
    if (playing || !active() || button || ad()) return;
    button = document.createElement('button');
    button.textContent = prompt;
    button.style.cssText = 'position:fixed;left:50%;top:46%;transform:translateX(-50%);z-index:100005;padding:18px 30px;background:#5946cd;color:white;border:0;border-radius:20px;cursor:pointer;font:bold 20px system-ui';
    button.onclick = () => video?.play().catch(() => {});
    document.body.append(button);
  }
  function check() {
    if (!matchesUrl()) { stop(); return; }
    if (ad()) {
      playing = false;
      if (Date.now() - lastAd > 5000) { send('roomAd'); lastAd = Date.now(); }
      return;
    }
    if (!active()) return;
    const root = player();
    const error = root?.querySelector('.ytp-error') || document.querySelector('ytd-player-error-message-renderer');
    if (error?.getClientRects().length) {
      send('roomError');
      stop();
      return;
    }
    const v = root?.querySelector('video.html5-main-video') || root?.querySelector('video');
    if (!v) return;
    if (video !== v) {
      video?.removeEventListener('ended', ended);
      video = v;
      v.addEventListener('ended', ended);
      tried = false;
    }
    if (!v.paused && !v.ended && v.readyState >= 2) {
      if (!playing) send('roomStarted');
      playing = true;
      button?.remove();
    } else if (v.ended || (playing && root.getPlayerState?.() === 0)) {
      ended();
    } else if (autoplay && !playing && !tried && v.readyState >= 1) {
      tried = true;
      v.play().catch(blocked);
    }
  }
  const timer = setInterval(check, 500);
  function stop() {
    clearInterval(timer);
    video?.removeEventListener('ended', ended);
    button?.remove();
    window._fkRequest = null;
  }
  window._fkStopPlayer = stop;
  check();
})();
''';

/// Leave the YouTube document during results so recommendations cannot
/// take over the player while the five-second timer is running.
String intermissionPage(PartyQueue queue) {
  final pt = S.lang == 'pt';
  final score = queue.snapshot()['score'];
  final label = pt ? 'PONTOS' : 'POINTS';
  return '''<!doctype html><meta charset="utf-8"><style>
    body{margin:0;height:100vh;display:grid;place-content:center;text-align:center;
      background:radial-gradient(ellipse at top,#35265e,#111124 70%);color:white;
      font:600 22px system-ui} b{font-size:clamp(72px,17vw,160px);color:#39dded}
    small{letter-spacing:4px}p{margin:40px 10vw;line-height:1.5;overflow-wrap:anywhere}
    div{height:5px;border-radius:4px;background:#fd79a8;animation:wait 5s linear forwards}
    @keyframes wait{to{transform:scaleX(0)}}</style>
    ${score == null ? '' : '<b>$score</b><small>$label</small>'}
    <p id="next">${htmlEscape.convert(_announcement(queue))}</p><div></div>''';
}

String _announcement(PartyQueue queue) {
  final pt = S.lang == 'pt';
  final next = queue.pending.firstOrNull;
  return next == null
      ? (pt ? 'Aguardando pedidos' : 'Waiting for requests')
      : '${pt ? 'A seguir' : 'Up next'} · ${next.song.title}';
}

String nextSongJs(PartyQueue queue) {
  return '(() => {const el=document.getElementById("next"); if(el) el.textContent=${jsonEncode(_announcement(queue))};})();';
}
