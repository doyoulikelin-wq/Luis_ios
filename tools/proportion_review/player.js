const $ = id => document.getElementById(id);
const statuses = {verified:'指标通过', visual_checked:'已目视核对', review:'待人工复核', failed:'仍有差异', insufficient:'可测画面不足', stale:'当前图集缺少对应版本的审核结果'};
const state = {library:null, queue:[], item:null, sheets:null, frame:0, last:0, mode:'both',
  playing:false, token:0, raf:0, startAt:0, startedAt:0};

function stop() {
  state.playing = false;
  cancelAnimationFrame(state.raf);
  $('play').textContent = '播放';
}

function locate(clip, phase, resume) {
  const {idle} = state.library;
  const t = state.frame - idle.length;
  if (t < 0) return {clip:idle, frame:(phase + state.frame) % idle.length, label:'旧版待机'};
  if (t < clip.length) return {clip, frame:t, label:'动作'};
  return {clip:idle, frame:(resume + t - clip.length) % idle.length, label:'回到待机'};
}

function draw(kind, phase, resume) {
  const pos = locate(state.item[kind], phase, resume);
  const pageIndex = Math.floor(pos.frame / pos.clip.pageSize);
  const page = pos.clip.pages[pageIndex];
  const cell = pos.frame % pos.clip.pageSize;
  const ctx = $(kind).getContext('2d');
  ctx.clearRect(0, 0, ctx.canvas.width, ctx.canvas.height);
  ctx.imageSmoothingEnabled = false;
  ctx.drawImage(state.sheets.get(page.sha256), cell % pos.clip.cols * page.w,
    Math.floor(cell / pos.clip.cols) * page.h, page.w, page.h, page.x, page.y, page.w, page.h);
  $(kind+'-frame').textContent = pos.label + ' · F' + pos.frame;
  $(kind).dataset.frame = pos.frame;
  $(kind).dataset.phase = pos.label;
}

function paint() {
  if (!state.sheets) return;
  if (state.mode !== 'candidate') draw('original', 60, 60);
  const {entry,resume} = state.item.candidate;
  if (state.mode !== 'original') draw('candidate', entry, resume);
  $('seek').value = state.frame;
  const fps = state.library.fps;
  $('clock').textContent = (state.frame/fps).toFixed(2) + ' / ' + ((state.last+1)/fps).toFixed(2) + ' s';
}

function tick(now) {
  if (!state.playing) return;
  const frame = state.startAt + Math.floor((now - state.startedAt) * state.library.fps / 1000);
  if (frame > state.last && !$('loop').checked) {
    state.frame = state.last;
    paint();
    stop();
    return;
  }
  const pos = frame % (state.last+1);
  if (pos !== state.frame) {
    state.frame = pos;
    paint();
  }
  state.raf = requestAnimationFrame(tick);
}

function play() {
  if (!state.sheets) return;
  if (state.frame >= state.last) state.frame = 0;
  state.startAt = state.frame;
  state.startedAt = performance.now();
  state.playing = true;
  $('play').textContent = '暂停';
  paint();
  state.raf = requestAnimationFrame(tick);
}

function seek(value, run=false) {
  if (!state.sheets) return;
  stop();
  state.frame = Math.max(0, Math.min(state.last, value));
  paint();
  if (run) play();
}

function controls(enabled) {
  for (const id of ['play','back','forth','seek','entry','resume']) $(id).disabled = !enabled;
}

function route(id) {
  if (location.hash === '#'+id) openClip(id);
  else location.hash = id;
}

function fillQueue() {
  const review = $('scope').value === 'review';
  const ids = new Set(state.library.reviewIds);
  state.queue = state.library.actions.filter(row => !review || ids.has(row.id));
  const select = $('pick');
  select.replaceChildren(...state.queue.map(row => new Option(row.id + '　' + row.name, row.id)));
  $('count').textContent = state.library.actions.length + ' 个动作' +
    (state.library.reportReady ? ' · ' + ids.size + ' 个待复核' : '');
}

async function openClip(id) {
  if (!state.library) return;
  const item = state.queue.find(row => row.id === id);
  if (!item) {
    if (!state.queue.length) return;
    history.replaceState(null, '', '#'+state.queue[0].id);
    return openClip(state.queue[0].id);
  }
  const token = ++state.token;
  stop();
  controls(false);
  state.sheets = null;
  state.item = item;
  state.frame = 0;
  state.last = state.library.idle.length * 2 + Math.max(item.original.length,item.candidate.length) - 1;
  $('seek').max = state.last;
  $('seek').value = 0;
  $('pick').value = item.id;
  $('title').textContent = item.id + '　' + item.name;
  $('original-phase').textContent = '反事实 · 接入与恢复 F60';
  $('candidate-phase').textContent = '接入 F' + item.candidate.entry + ' · 恢复 F' + item.candidate.resume;
  $('prev').disabled = item === state.queue[0];
  $('next').disabled = item === state.queue.at(-1);
  $('status').textContent = '正在读取本条图集…';
  $('clock').textContent = '';
  for (const id of ['original','candidate']) {
    const canvas = $(id);
    canvas.width = state.library.width;
    canvas.height = state.library.height;
    $(id+'-frame').textContent = '';
  }
  const hashes = [...new Set([state.library.idle, item.original, item.candidate]
    .flatMap(clip => clip.pages.map(page => page.sha256)))];
  const sheets = new Map();
  let index = 0;
  async function loadNext() {
    while (token === state.token && index < hashes.length) {
      const sha = hashes[index++];
      const image = new Image();
      image.decoding = 'async';
      image.src = '/atlas/'+sha+'.webp';
      await image.decode();
      sheets.set(sha, image);
    }
  }
  try {
    await Promise.all(Array.from({length:4},loadNext));
    if (token !== state.token) return;
    state.sheets = sheets;
    $('status').textContent = statuses[item.status] || '';
    controls(true);
    paint();
    play();
  } catch {
    if (token !== state.token) return;
    $('status').textContent = '图集读取失败。请核对本条素材和指纹后刷新。';
  }
}

function advance(direction) {
  const index = state.queue.findIndex(row => row === state.item) + direction;
  if (state.queue[index]) route(state.queue[index].id);
}

$('pick').addEventListener('change', e => route(e.target.value));
$('prev').addEventListener('click', () => advance(-1));
$('next').addEventListener('click', () => advance(1));
$('scope').addEventListener('change', () => {
  const old = state.item?.id;
  fillQueue();
  route(state.queue.some(row => row.id === old) ? old : state.queue[0].id);
});
$('mode').addEventListener('click', e => {
  if (!e.target.dataset.mode) return;
  state.mode = e.target.dataset.mode;
  for (const button of $('mode').querySelectorAll('button')) {
    button.setAttribute('aria-pressed', String(button.dataset.mode === state.mode));
  }
  $('original-panel').hidden = state.mode === 'candidate';
  $('candidate-panel').hidden = state.mode === 'original';
  $('screens').classList.toggle('single', state.mode !== 'both');
  paint();
});
$('play').addEventListener('click', () => state.playing ? stop() : play());
$('seek').addEventListener('input', e => seek(Number(e.target.value)));
$('back').addEventListener('click', () => seek(state.frame-1));
$('forth').addEventListener('click', () => seek(state.frame+1));
$('entry').addEventListener('click', () => seek(state.library.idle.length - state.library.fps/2, true));
$('resume').addEventListener('click', () => {
  const clip = state.mode === 'original' ? state.item.original : state.item.candidate;
  seek(state.library.idle.length + clip.length - state.library.fps/2, true);
});
document.addEventListener('visibilitychange', () => { if (document.hidden) stop(); });
window.addEventListener('hashchange', () => openClip(location.hash.slice(1)));

try {
  const res = await fetch('/api/library');
  if (!res.ok) throw new Error(res.statusText);
  state.library = await res.json();
  const reviewOption = $('scope').querySelector('[value=review]');
  reviewOption.disabled = !state.library.reviewIds.length;
  fillQueue();
  const start = location.hash.slice(1) || (state.queue.some(row => row.id === '17') ? '17' : state.queue[0].id);
  history.replaceState(null, '', '#'+start);
  await openClip(start);
} catch {
  $('title').textContent = '候选目录读取失败';
  $('status').textContent = '请核对服务使用的候选图集与审核报告。';
}
