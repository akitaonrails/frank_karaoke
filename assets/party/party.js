'use strict';

const pt = navigator.language.toLowerCase().startsWith('pt');
document.documentElement.lang = pt ? 'pt-BR' : 'en';
const t = (en, br) => pt ? br : en;
const byId = id => document.getElementById(id);
const query = byId('query');
const results = byId('results');
const line = byId('line');
const submit = byId('submit');
const token = location.hash.slice(1);
let socket, retry, toastTimer, searching = false, seq = 0;
const searchLabel = t('Search', 'Buscar');
const searchError = t('Search failed. Try again.', 'A busca falhou. Tente novamente.');
const disconnected = t('Reconnecting…', 'Reconectando…');
const empty = t('No requests yet. Search for a song to start.', 'Fila vazia. Busque uma música para começar.');

function element(tag, text, style) {
  const node = document.createElement(tag);
  if (text) node.textContent = text;
  if (style) node.className = style;
  return node;
}

function toast(message) {
  clearTimeout(toastTimer);
  const el = byId('toast');
  el.textContent = message;
  el.hidden = false;
  toastTimer = setTimeout(() => el.hidden = true, 2500);
}

function send(message) {
  if (socket?.readyState !== WebSocket.OPEN) {
    toast(disconnected);
    return false;
  }
  socket.send(JSON.stringify(message));
  return true;
}

function row(song, action, position) {
  const node = element('div', '', 'row');
  const thumb = element('div', '', 'thumb');
  const img = element('img');
  img.alt = '';
  img.loading = 'lazy';
  img.src = 'https://i.ytimg.com/vi/' + encodeURIComponent(song.videoId) + '/mqdefault.jpg';
  thumb.append(img);
  if (song.duration) {
    const n = song.duration;
    const min = Math.floor(n / 60);
    const pad = x => String(x).padStart(2, '0');
    const duration = (min >= 60 ? Math.floor(min / 60) + ':' + pad(min % 60) : min) + ':' + pad(n % 60);
    thumb.append(element('time', duration));
  }
  const info = element('div', '', 'info');
  info.append(element('strong', (position ? position + '. ' : '') + song.title));
  if (song.channel) info.append(element('small', song.channel));
  const labels = {
    add: t('Add to queue', 'Adicionar à fila'),
    remove: t('Remove', 'Remover'),
    skip: t('Skip', 'Pular'),
  };
  const button = element('button', {add: '+', remove: '×', skip: labels.skip}[action], action);
  button.setAttribute('aria-label', labels[action] + ' · ' + song.title);
  button.onclick = () => {
    if (action === 'skip' && !confirm(t('Skip this song?', 'Pular esta música?'))) return;
    if (send({type:action, id:song.id, videoId:song.videoId})) {
      button.disabled = true;
      setTimeout(() => button.disabled = false, 900);
    }
  };
  node.append(thumb, info, button);
  return node;
}

function move(id, beforeId) {
  send({type: 'move', id, beforeId});
}

function queueRow(song, index, songs) {
  const node = row(song, 'remove', index + 1);
  node.dataset.id = song.id;
  const handle = element('span', '', 'grip');
  handle.title = t('Drag to reorder', 'Arraste para reordenar');
  handle.setAttribute('aria-hidden', 'true');
  if (songs.length > 1) {
    handle.onpointerdown = event => startDrag(event, node, song.id);
  }
  node.prepend(handle);
  const arrows = element('div', '', 'arrows');
  const up = element('button', '↑', 'up');
  const down = element('button', '↓', 'down');
  up.setAttribute('aria-label', t('Move up', 'Subir') + ' · ' + song.title);
  down.setAttribute('aria-label', t('Move down', 'Descer') + ' · ' + song.title);
  up.disabled = index === 0;
  down.disabled = index === songs.length - 1;
  up.onclick = () => move(song.id, songs[index - 1].id);
  down.onclick = () => move(song.id, songs[index + 2]?.id ?? null);
  arrows.append(up, down);
  node.insertBefore(arrows, node.lastChild);
  return node;
}

// Keep the original DOM order until the Mac confirms the move. Only the
// grip captures touch input, so swiping elsewhere still scrolls the page.
let drag;
function startDrag(event, node, id) {
  if (drag || !event.isPrimary || event.button !== 0) return;
  const grip = event.currentTarget;
  const start = event.clientY;
  const startScroll = window.scrollY;
  const bounds = line.getBoundingClientRect();
  const source = node.getBoundingClientRect();
  const others = Array.from(line.children).filter(el => el !== node);
  let y = start, frame, marker, before, moved = false;

  function position() {
    // Keep the dragged row inside the list. A transform beyond the last
    // row would extend the document and allow endless edge scrolling.
    const delta = y - start + window.scrollY - startScroll;
    const offset = Math.max(bounds.top - source.top, Math.min(bounds.bottom - source.bottom, delta));
    node.style.transform = 'translateY(' + offset + 'px)';
    before = others.find(el => {
      const rect = el.getBoundingClientRect();
      return y < rect.top + rect.height / 2;
    });
    const target = before || others[others.length - 1];
    const side = before ? 'insert-before' : 'insert-after';
    if (marker === target && marker.classList.contains(side)) return;
    marker?.classList.remove('insert-before', 'insert-after');
    marker = target;
    marker.classList.add(side);
  }

  function tick() {
    const edge = 72;
    const distance = y < edge ? y - edge : Math.max(0, y - window.innerHeight + edge);
    const oldScroll = window.scrollY;
    if (distance) window.scrollBy(0, Math.max(-14, Math.min(14, distance / 5)));
    position();
    frame = window.scrollY !== oldScroll ? requestAnimationFrame(tick) : null;
  }

  function finish(commit) {
    if (frame) cancelAnimationFrame(frame);
    drag = null;
    grip.onpointermove = grip.onpointerup = grip.onpointercancel = grip.onlostpointercapture = null;
    if (grip.hasPointerCapture(event.pointerId)) grip.releasePointerCapture(event.pointerId);
    node.classList.remove('dragging');
    node.style.transform = '';
    marker?.classList.remove('insert-before', 'insert-after');
    if (commit && moved && before !== (node.nextElementSibling || undefined)) {
      move(id, before ? Number(before.dataset.id) : null);
    }
  }

  grip.setPointerCapture(event.pointerId);
  drag = {cancel: () => finish(false)};
  grip.onpointermove = e => {
    if (e.pointerId !== event.pointerId) return;
    y = e.clientY;
    if (!moved && Math.abs(y - start) >= 5) {
      moved = true;
      node.classList.add('dragging');
    }
    if (moved && !frame) frame = requestAnimationFrame(tick);
  };
  grip.onpointerup = e => {
    if (e.pointerId !== event.pointerId) return;
    if (moved) {
      y = e.clientY;
      position();
    }
    finish(true);
  };
  grip.onpointercancel = grip.onlostpointercapture = drag.cancel;
}

function showState(state) {
  const next = state.pending[0];
  const playing = byId('playing');
  const current = byId('current');
  if (state.current) {
    playing.textContent = state.loading ? t('Loading', 'Carregando') : t('Now playing', 'Tocando agora');
    current.replaceChildren(row(state.current, 'skip'));
  } else {
    playing.textContent = state.intermission && state.score != null
      ? state.score + t(' points', ' pontos') : t('Up next', 'A seguir');
    current.replaceChildren(element('p', next ? next.title : empty));
  }
  byId('lineTab').textContent = t('Queue', 'Fila') + ' · ' + state.pending.length;
  if (drag) {
    const sameOrder = line.children.length === state.pending.length &&
      state.pending.every((song, i) => Number(line.children[i].dataset.id) === song.id);
    if (sameOrder) return;
    drag.cancel();
    toast(t('Queue changed. Drag again.', 'A fila mudou. Arraste novamente.'));
  }
  const focused = line.querySelector('.arrows button:focus-visible');
  const focusId = focused?.closest('.row').dataset.id;
  line.replaceChildren(...state.pending.map(queueRow));
  if (focusId) {
    const item = line.querySelector('[data-id="' + focusId + '"]');
    const button = item?.querySelector('.' + focused.className);
    const nextFocus = button?.disabled ? item.querySelector('.arrows button:enabled') : button;
    nextFocus?.focus({preventScroll: true});
  }
  if (!next) line.append(element('p', t('No more songs in the queue.', 'Nenhuma música na fila.')));
}

function tab(queue) {
  drag?.cancel();
  byId('find').hidden = queue;
  line.hidden = !queue;
  byId('findTab').setAttribute('aria-pressed', String(!queue));
  byId('lineTab').setAttribute('aria-pressed', String(queue));
}
byId('findTab').textContent = searchLabel;
byId('findTab').onclick = () => tab(false);
byId('lineTab').onclick = () => tab(true);
query.placeholder = t('Search for a song or artist', 'Buscar música ou artista');
query.setAttribute('aria-label', query.placeholder);
submit.setAttribute('aria-label', searchLabel);
showState({pending:[]});

document.querySelector('form').onsubmit = event => {
  event.preventDefault();
  const text = query.value.trim();
  if (!text || searching || !send({type:'search', query:text, seq:++seq})) return;
  query.blur();
  submit.disabled = searching = true;
  results.replaceChildren(element('p', t('Searching…', 'Buscando…')));
};

function receive(event) {
  const msg = JSON.parse(event.data);
  if (msg.type === 'state') showState(msg);
  if (msg.type === 'added') toast(t('Song added', 'Música adicionada'));
  if (msg.type === 'error' && msg.seq == null) toast(t('Try again', 'Tente novamente'));
  if (msg.seq !== seq) return;
  submit.disabled = searching = false;
  if (msg.type === 'results' && msg.songs.length) {
    results.replaceChildren(...msg.songs.map(song => row(song, 'add')));
  } else {
    results.replaceChildren(element('p', msg.type === 'error' ? searchError : t('No videos found.', 'Nenhum vídeo encontrado.')));
  }
}

function connect() {
  clearTimeout(retry);
  if (!/^[\w-]{24}$/.test(token)) {
    byId('status').textContent = t('Scan the QR code', 'Escaneie o QR Code');
    return;
  }
  if (socket && socket.readyState <= WebSocket.OPEN) return;
  byId('status').textContent = disconnected;
  const ws = new WebSocket('ws://' + location.host + '/ws/' + token);
  socket = ws;
  ws.onmessage = receive;
  ws.onopen = () => {
    document.body.classList.add('online');
    byId('status').textContent = t('Connected', 'Conectado');
    submit.disabled = false;
  };
  ws.onclose = () => {
    if (socket !== ws) return;
    drag?.cancel();
    document.body.classList.remove('online');
    byId('status').textContent = disconnected;
    submit.disabled = true;
    if (searching) results.replaceChildren(element('p', searchError));
    searching = false;
    retry = setTimeout(connect, 2000);
  };
}
window.addEventListener('pageshow', connect);
window.addEventListener('online', connect);
document.addEventListener('visibilitychange', () => {
  if (document.hidden) drag?.cancel();
  else connect();
});
connect();
