const $ = id => document.getElementById(id);
const show = (id, value) => { $(id).hidden = !value; };
const put = (id, text) => { $(id).textContent = text; };
const pad = frame => 'F' + String(frame).padStart(3, '0');
const seconds = n => n.toFixed(3) + ' 秒';

let session, manifest, assetById, item, asset, win, selectedFrame, citedFrame;
let mode = 'video', revision = 0, pending = false, conflict = false, generation = 0;
let presentedFrame = null;

function button(text, handler, cls) {
  const b = document.createElement('button');
  b.type = 'button';
  b.textContent = text;
  if (cls) b.className = cls;
  b.addEventListener('click', handler);
  return b;
}

async function getJSON(path) {
  const response = await fetch(path, {cache: 'no-store'});
  if (!response.ok) throw new Error('无法读取审核资料（' + response.status + '）。');
  return response.json();
}

function evidence(path) {
  const base = new URL('/evidence/', location.href);
  const url = new URL(path, base);
  if (url.origin !== base.origin || !url.pathname.startsWith(base.pathname)) throw new Error('截取文件路径无效。');
  return url.href;
}

function msg(text = '') { put('feedback', text); show('feedback', Boolean(text)); }

function key() { return 'wendao:disputed:' + session.reportSha256 + ':' + item.id; }
function draft() {
  if (!item || pending) return;
  try {
    localStorage.setItem(key(), JSON.stringify({revision, text: $('opinion').value, conclusion: $('verdict').value, frame: citedFrame}));
    put('draft-status', '草稿已记住');
  } catch { put('draft-status', '草稿仅在当前页面'); }
}
function loadAnswer() {
  const saved = session.answers[item.id];
  revision = saved?.revision ?? 0;
  let value = saved ?? {text: '', conclusion: null, frame: null};
  put('draft-status', '');
  try {
    const local = JSON.parse(localStorage.getItem(key()));
    if (local && local.revision === revision && typeof local.text === 'string') {
      value = local;
      put('draft-status', '已恢复草稿');
    }
  } catch { /* A missing draft has no bearing on submitted answers. */ }
  $('opinion').value = value.text;
  $('verdict').value = value.conclusion || '';
  citedFrame = value.frame ?? null;
  put('save-label', saved ? '这条已有保存记录' : '');
}

function frameAtTime() {
  if (mode === 'still') return selectedFrame;
  if (presentedFrame !== null && !$('movie').seeking) return presentedFrame;
  const localFrame = Math.floor(($('movie').currentTime || 0) * asset.fps + 0.000001);
  return Math.min(win.end_frame, Math.max(win.start_frame, win.start_frame + localFrame));
}
function timecode() {
  if (!win || !item) return;
  const f = frameAtTime();
  put('position', '原片 ' + pad(f) + ' · ' + seconds(f / asset.fps));
}
function mediaMessage(text = '') {
  put('media-message', text);
  show('media-message', Boolean(text));
}
function playMode() {
  mode = 'video';
  mediaMessage();
  show('movie', true);
  show('still', false);
  $('play-mode').setAttribute('aria-pressed', 'true');
  $('still-mode').setAttribute('aria-pressed', 'false');
  $('movie').play().catch(() => { /* Native controls support user-initiated playback. */ });
  timecode();
  renderStrip();
}

function setStill(f) {
  if (f < win.start_frame || f > win.end_frame) return;
  const frame = win.frames[f - win.start_frame];
  selectedFrame = f;
  mode = 'still';
  mediaMessage();
  const video = $('movie');
  video.pause();
  // Center the seek inside the source frame so play-mode resumes from the same exposure.
  if (video.readyState >= 1) video.currentTime = (f - win.start_frame + 0.1) / asset.fps;
  $('still').alt = item.name + '，原片 ' + pad(f) + '，' + seconds(frame.seconds);
  $('still').src = evidence(frame.image);
  show('movie', false);
  show('still', true);
  $('play-mode').setAttribute('aria-pressed', 'false');
  $('still-mode').setAttribute('aria-pressed', 'true');
  $('mark-select').value = String(f);
  if ($('mark-select').selectedIndex === -1) $('mark-select').value = '';
  renderStrip();
  timecode();
}

function renderStrip() {
  const strip = $('thumbs');
  const n = Math.min(5, win.frames.length);
  const start = Math.max(win.start_frame, Math.min(selectedFrame - Math.floor(n / 2), win.end_frame - n + 1));
  const fragment = document.createDocumentFragment();
  for (let i = start; i < start + n; i++) {
    const frame = win.frames[i - win.start_frame];
    const b = button('', () => setStill(i), 'thumb');
    const img = new Image();
    img.src = evidence(frame.image);
    img.alt = '';
    const label = document.createElement('span');
    label.textContent = pad(i) + (frame.representative ? ' · 复核' : frame.marked ? ' · 初审' : '');
    b.setAttribute('aria-label', '查看原片第 ' + i + ' 帧');
    b.setAttribute('aria-pressed', String(i === selectedFrame && mode === 'still'));
    b.append(img, label);
    fragment.append(b);
  }
  strip.replaceChildren(fragment);
  $('prev-frame').disabled = mode === 'still' && selectedFrame <= win.start_frame;
  $('next-frame').disabled = mode === 'still' && selectedFrame >= win.end_frame;
}

function chooseWindow(index, anchor = null, still = false) {
  const token = ++generation;
  presentedFrame = null;
  win = asset.windows[index];
  const representative = win.frames.find(f => f.representative) || win.frames.find(f => f.marked);
  selectedFrame = anchor ?? representative?.frame ?? win.start_frame;
  $('window').value = String(index);
  $('mark-select').value = String(selectedFrame);
  if ($('mark-select').selectedIndex === -1) $('mark-select').value = '';
  const old = $('movie');
  old.pause();
  const video = old.cloneNode(false);
  video.removeAttribute('src');
  old.replaceWith(video);
  old.removeAttribute('src');
  old.load();
  video.muted = true;
  video.onloadedmetadata = () => {
    if (generation === token && mode === 'still') video.currentTime = (selectedFrame - win.start_frame + 0.1) / asset.fps;
  };
  video.ontimeupdate = timecode;
  video.onseeked = timecode;
  video.onseeking = () => { if (generation === token) presentedFrame = null; };
  video.onerror = () => { if (generation === token && mode === 'video') mediaMessage('此片段未能播放，仍可查看下方的原帧。'); };
  if (typeof video.requestVideoFrameCallback === 'function') {
    const display = (_now, data) => {
      if (generation !== token) return;
      presentedFrame = Math.min(win.end_frame, win.start_frame + Math.round(data.mediaTime * asset.fps));
      if (mode === 'video') timecode();
      video.requestVideoFrameCallback(display);
    };
    video.requestVideoFrameCallback(display);
  }
  video.src = evidence(win.clip);
  still ? setStill(selectedFrame) : playMode();
}

function jumpMark(f) {
  const index = asset.windows.findIndex(w => w.start_frame <= f && f <= w.end_frame);
  if (index < 0) return;
  if (asset.windows[index] === win) setStill(f);
  else chooseWindow(index, f, true);
}

function renderMarks() {
  const menu = $('mark-select');
  menu.replaceChildren(new Option('选择帧号', ''));
  for (const w of asset.windows) {
    for (const f of w.frames.filter(f => f.marked || f.representative)) {
      const kind = f.marked && f.representative ? '初审＋复核' : f.marked ? '初审' : '复核';
      menu.add(new Option(pad(f.frame) + ' · ' + seconds(f.seconds) + ' · ' + kind, String(f.frame)));
    }
  }
}

function renderQueue() {
  put('count', session.completed + ' / ' + session.total);
  $('progress').max = session.total;
  $('progress').value = session.completed;
  put('queue-count', '已填 ' + session.completed + ' / ' + session.total);
  const fragment = document.createDocumentFragment();
  for (const row of session.items) {
    const div = document.createElement('div');
    div.className = 'qrow';
    const id = document.createElement('span');
    id.className = 'clip-id'; id.textContent = row.id;
    const name = document.createElement('span');
    name.className = 'qname'; name.textContent = row.name;
    const badge = document.createElement('small');
    const answered = Boolean(session.answers[row.id]);
    badge.textContent = answered ? '已填写' : '待填写';
    div.append(id, name, badge);
    if (answered || row.id === session.currentId) {
      const go = button(answered ? '回看' : '填写', () => {
        if (pending) return;
        $('queue').open = false;
        openItem(row.id);
        window.scrollTo(0, 0);
      }, 'outline');
      div.append(go);
    }
    fragment.append(div);
  }
  $('queue-list').replaceChildren(fragment);
}

function openItem(id) {
  renderQueue();
  msg();
  conflict = false;
  show('conflict', false);
  show('workspace', Boolean(id));
  show('finished', !id);
  if (!id) {
    generation++;
    item = win = null;
    $('movie').pause();
    put('done-summary', session.total + ' 条意见已保存到本机，可以回看和修改。');
    history.replaceState(null, '', '#done');
    return;
  }
  item = session.items.find(r => r.id === id);
  asset = assetById.get(id);
  const n = session.items.indexOf(item);
  history.replaceState(null, '', '#' + id);
  put('ordinal', '第 ' + (n + 1) + ' / ' + session.total + ' 条');
  put('initial', item.originalDecision === 'issue' ? '初审标为有问题' : '初审标为没有问题');
  put('clip-id', id);
  put('name', item.name);
  put('finding', item.finding);
  put('scope', item.scope);
  $('full-video').href = asset.source_url;
  $('previous').disabled = n === 0;
  $('save-next').disabled = false;
  put('save-next', session.completed === session.total ? '保存修改' :
      session.completed === session.total - 1 && !session.answers[id] ? '保存并完成 ✓' : '保存并看下一条 →');
  $('window').replaceChildren(...asset.windows.map((w, i) =>
    new Option((i + 1) + ' / ' + asset.windows.length + '　' + (w.start_frame / asset.fps).toFixed(2) + '–' + w.end_seconds_exclusive.toFixed(2) + ' 秒', String(i))));
  $('scope').parentElement.open = false;
  renderMarks();
  loadAnswer();
  const initial = citedFrame ?? asset.representative_frames[0] ?? asset.windows[0].start_frame;
  const index = asset.windows.findIndex(w => w.start_frame <= initial && initial <= w.end_frame);
  chooseWindow(Math.max(0, index), index >= 0 ? initial : null, citedFrame !== null && index >= 0);
}

function conflictHint(answer) {
  conflict = true;
  show('conflict', true);
  put('other-answer', answer ? '本机已有更新的意见：' + answer.text : '本机审核状态已变化。');
  msg('这条意见在另一个页面更新过。请选择要继续编辑的版本。');
  $('save-next').disabled = true;
}

async function submit(event) {
  event.preventDefault();
  if (pending || conflict) return;
  const text = $('opinion').value.trim();
  if (!text) { msg('请先写下这条的意见。'); $('opinion').focus(); return; }
  const data = {reportSha256: session.reportSha256, id: item.id, revision, text, frame: citedFrame, conclusion: $('verdict').value || null};
  pending = true;
  $('save-next').disabled = true;
  $('opinion').readOnly = true;
  $('verdict').disabled = $('cite').disabled = true;
  msg();
  try {
    const res = await fetch('/api/answers', {method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(data)});
    const body = await res.json();
    if (res.status === 409) {
      const latest = await getJSON('/api/session');
      if (latest.reportSha256 !== session.reportSha256) {
        conflict = true;
        msg('资料版本已变更，请复制当前意见后刷新。');
        return;
      }
      session = latest;
      renderQueue();
      conflictHint(body.answer ?? latest.answers[item.id]);
      return;
    }
    if (!res.ok) throw new Error(body.error || '保存未成功，请重试。');
    try { localStorage.removeItem(key()); } catch { /* The answer is already on disk. */ }
    session = body;
    openItem(session.currentId);
    window.scrollTo(0, 0);
  } catch (err) { msg(err.message || '本机服务未响应，请重试。'); }
  finally {
    pending = false;
    $('opinion').readOnly = false;
    $('verdict').disabled = $('cite').disabled = false;
    $('save-next').disabled = conflict;
  }
}

$('entry').onsubmit = submit;
$('opinion').oninput = draft;
$('verdict').onchange = draft;
$('opinion').onkeydown = e => {
  if ((e.ctrlKey || e.metaKey) && e.key === 'Enter') { e.preventDefault(); $('entry').requestSubmit(); }
};
$('cite').onclick = () => {
  const f = frameAtTime();
  setStill(f);
  citedFrame = f;
  const area = $('opinion');
  const prefix = '[' + pad(f) + ' · ' + seconds(f / asset.fps) + '] ';
  area.setRangeText(prefix, area.selectionStart, area.selectionEnd, 'end');
  area.focus();
  draft();
};
$('window').onchange = e => chooseWindow(Number(e.target.value));
$('mark-select').onchange = e => { if (e.target.value !== '') jumpMark(Number(e.target.value)); };
$('prev-frame').onclick = () => setStill(Math.max(win.start_frame, frameAtTime() - 1));
$('next-frame').onclick = () => setStill(Math.min(win.end_frame, frameAtTime() + 1));
$('play-mode').onclick = playMode;
$('still-mode').onclick = () => setStill(frameAtTime());
$('still').onerror = () => { if (mode === 'still') mediaMessage('原帧未能载入，请重新选择。'); };
$('previous').onclick = () => { if (!pending) { const n = session.items.indexOf(item); if (n > 0) openItem(session.items[n - 1].id); } };
$('edit-first').onclick = () => openItem(session.items[0].id);
$('use-other').onclick = () => {
  try { localStorage.removeItem(key()); } catch { /* Use server copy below. */ }
  openItem(item.id);
};
$('keep-mine').onclick = () => {
  revision = session.answers[item.id]?.revision ?? 0;
  conflict = false; show('conflict', false); msg(); $('save-next').disabled = false; draft();
};

async function init() {
  [session, manifest] = await Promise.all([getJSON('/api/session'), getJSON('/evidence/manifest.json')]);
  assetById = new Map(manifest.items.map(a => [a.id, a]));
  if (manifest.report_sha256 !== session.reportSha256 || session.items.length !== assetById.size ||
      !session.items.every(r => assetById.get(r.id)?.source_sha256 === r.previewSha256 && assetById.get(r.id).windows?.length)) {
    throw new Error('疑点截帧与本轮报告版本不一致。');
  }
  show('boot', false); show('overall', true); show('queue', true);
  const id = location.hash.slice(1);
  openItem(session.answers[id] ? id : session.currentId);
}
init().catch(error => put('boot', error.message));
