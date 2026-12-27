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
  line.replaceChildren(...state.pending.map((song,i) => row(song, 'remove', i+1)));
  if (!next) line.append(element('p', t('No more songs in the queue.', 'Nenhuma música na fila.')));
}

function tab(queue) {
  byId('find').hidden = queue;
  line.hidden = !queue;
  byId('findTab').setAttribute('aria-pressed', String(!queue));
  byId('lineTab').setAttribute('aria-pressed', String(queue));
}
byId('findTab').textContent = searchLabel;
byId('findTab').onclick = () => tab(false);
byId('lineTab').onclick = () => tab(true);
query.placeholder = t('Search YouTube', 'Pesquisar no YouTube');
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
  if (!document.hidden) connect();
});
connect();
