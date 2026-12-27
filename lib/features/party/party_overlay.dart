import 'dart:convert';

import 'package:qr/qr.dart';

import '../../core/strings.dart';
import 'party_queue.dart';

/// Render QR modules locally. No external QR service or invitation URL in page links.
List<String> qrRows(Uri url) {
  final image = QrImage(
    QrCode.fromData(
      data: url.toString(),
      errorCorrectLevel: QrErrorCorrectLevel.M,
    ),
  );
  final size = image.moduleCount;
  return [
    for (var y = 0; y < size; y++)
      List.generate(size, (x) => image.isDark(y, x) ? '1' : '0').join(),
  ];
}

String roomUpdateJs(PartyQueue room) =>
    'window._fkRenderRoom?.(${jsonEncode(room.snapshot())});';

String roomOverlayJs(Uri? url, PartyQueue room) =>
    '''
(() => {
  const rows = ${jsonEncode(url == null ? null : qrRows(url))};
  const pt = ${S.lang == 'pt'};
'''
    r'''
  if (!document.body || (!location.hostname.endsWith('.youtube.com') &&
      location.hostname !== 'youtube.com' && location.protocol !== 'about:')) return;
  document.getElementById('fk-room')?.remove();
  const host = document.createElement('div');
  host.id = 'fk-room';
  host.style.cssText = 'all:initial;position:fixed;top:72px;right:16px;z-index:100004;';
  const root = host.attachShadow({mode:'closed'});
  const t = (en,br) => pt ? br : en;
  const make = (tag, parent, text) => {
    const n = document.createElement(tag);
    if (text) n.textContent = text;
    parent.append(n);
    return n;
  };
  make('style',root,`
    article{font:500 14px system-ui;color:white;background:#151528f7;
      border:1px solid #ffffff29;border-radius:16px;padding:8px;
      box-shadow:0 6px 25px #0005;text-align:center;max-height:calc(100vh - 112px);overflow:auto}
    article.open{width:min(310px,75vw);padding:16px}
    button{font:inherit;color:inherit;background:transparent;border:0;cursor:pointer;padding:0}
    canvas{display:block;border-radius:7px;max-width:100%;margin:auto}
    b{display:block;color:#66edee;margin-top:6px;font-size:12px}
    section{margin-top:12px}
    p{margin:8px 0;color:#d6d6ee;line-height:1.45}
    ul{list-style:none;padding:0;margin:0}
    li{border-top:1px solid #ffffff22;display:flex;align-items:center;
       text-align:left;padding:9px 0;gap:8px}
    li span{flex:1;overflow-wrap:anywhere}
    li button{border-radius:8px;background:#ffffff16;padding:8px;min-width:36px}
  `);
  const box = make('article',root);
  const toggle = make('button',box);
  toggle.title = t('Scan to join · Click for queue','Escaneie para entrar · Clique para ver a fila');
  const canvas = make('canvas',toggle);
  function paint(scale) {
    if (!rows) { canvas.style.display='none'; return; }
    canvas.width = canvas.height = (rows.length+8)*scale;
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = '#fff';
    ctx.fillRect(0,0,canvas.width,canvas.height);
    ctx.fillStyle = '#11111e';
    rows.forEach((row,y) => Array.from(row).forEach((bit,x) => {
      if (bit === '1') ctx.fillRect((x+4)*scale,(y+4)*scale,scale,scale);
    }));
  }
  paint(3);
  const badge = make('b',toggle);
  const panel = make('section',box);
  panel.hidden = true;
  make('p',panel,rows ? t('Join on the same Wi-Fi','Entre pelo mesmo Wi-Fi')
    : t('Connect the Mac to a local network','Conecte o Mac a uma rede local'));
  const list = make('ul',panel);
  toggle.onclick = e => {
    e.stopPropagation();
    panel.hidden = !panel.hidden;
    box.classList.toggle('open',!panel.hidden);
    paint(panel.hidden ? 3 : 7);
  };
  function row(item,index) {
    const li = make('li',list);
    make('span',li,(index ? index+'. ' : '▶ ') + item.title);
    const button = make('button',li,index ? '×' : t('Skip','Pular'));
    button.title = index ? t('Remove','Remover') : t('Skip','Pular');
    button.onclick = () => {
      if (!index && !button.dataset.confirm) {
        button.textContent = t('Confirm?', 'Confirmar?');
        button.dataset.confirm = 'yes';
        setTimeout(() => {
          delete button.dataset.confirm;
          button.textContent = button.title;
        }, 4000);
        return;
      }
      FrankKaraoke.postMessage(JSON.stringify({type:index?'roomRemove':'roomSkip',request:item.id}));
    };
  }
  window._fkRenderRoom = state => {
    badge.textContent = (rows ? '' : '⚠ ') + t('Queue','Fila')+' · '+state.pending.length;
    list.replaceChildren();
    if (state.current) row(state.current,0);
    state.pending.forEach((song,i) => row(song,i+1));
    if (!list.childElementCount) make('p',list,t('Waiting for requests','Aguardando pedidos'));
  };
  document.body.append(host);
  const move = () => {
    const parent = document.fullscreenElement || document.body;
    if (host.parentNode !== parent) parent.append(host);
    host.style.top = document.fullscreenElement ? '16px' : '72px';
  };
  if (window._fkMoveRoom) document.removeEventListener('fullscreenchange',window._fkMoveRoom);
  window._fkMoveRoom = move;
  document.addEventListener('fullscreenchange',move);
  move();
})();
'''
    '${roomUpdateJs(room)}';
