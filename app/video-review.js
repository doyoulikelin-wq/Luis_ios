import { VideoReview } from './video-review-state.js';

const el = id => document.getElementById(id);
const show = (id, visible) => { el(id).hidden = !visible; };
const put = (id, text) => { el(id).textContent = text; };

let review, catalog, clips, availability, stateKey, active, video = el('video');
let playingReady = false;
let marks = [];
let mediaVersion = 0;

function make(tag, text, className) {
  const element = document.createElement(tag);
  element.textContent = text;
  if (className) element.className = className;
  return element;
}

function feedback(message = '') {
  put('feedback', message);
  show('feedback', Boolean(message));
}

function storageWarning() {
  put('storage-notice', '浏览器无法保存本次进度。关闭网页前请导出审核记录。');
  show('storage-notice', true);
  put('save-status', '当前进度仅保存在已打开的页面。');
}

function persist() {
  try {
    localStorage.setItem(stateKey, review.serialize());
  } catch { storageWarning(); }
}

function draftKey(id) { return stateKey + ':time:' + id; }

function writeDraft() {
  if (review.phase !== 'detail' || !active) return;
  try {
    localStorage.setItem(draftKey(active.id), JSON.stringify({ marks, typed: el('seconds').value }));
  } catch { storageWarning(); }
}

function readDraft() {
  marks = review.times(active.id);
  el('seconds').value = '';
  try {
    const draft = JSON.parse(localStorage.getItem(draftKey(active.id)));
    if (!draft || !Array.isArray(draft.marks)) return;
    const duration = active.length / catalog.fps;
    if (draft.marks.every(t => Number.isFinite(t) && t >= 0 && t <= duration)) {
      marks = [...new Set(draft.marks)].sort((a, b) => a - b);
      el('seconds').value = typeof draft.typed === 'string' ? draft.typed : '';
    }
  } catch { /* Saved decisions stay usable when a draft is unavailable. */ }
}

function removeDraft(id) {
  try { localStorage.removeItem(draftKey(id)); } catch { storageWarning(); }
}

function clock(seconds) { return seconds.toFixed(3); }

function durationMsFloor() {
  return Math.floor(active.length / catalog.fps * 1000 + 1e-7) / 1000;
}

function frameIndex(time) {
  return Math.min(active.length - 1, Math.max(0, Math.floor(time * catalog.fps + 1e-6)));
}

function updateTransport() {
  const time = Math.max(0, video.currentTime || 0);
  el('seek').value = String(time);
  put('now', clock(Math.min(time, durationMsFloor())));
  el('seek').setAttribute('aria-valuetext', clock(time) + ' 秒');
  put('frame-count', '第 ' + (frameIndex(time) + 1) + ' / ' + active.length + ' 帧');
  const playing = playingReady && !video.paused && !video.ended;
  el('play').classList.toggle('playing', playing);
  el('play').setAttribute('aria-label', playing ? '暂停' : '播放');
}

function enableMedia(ready) {
  playingReady = ready;
  for (const id of ['play', 'seek', 'replay', 'back-frame', 'next-frame', 'ok', 'issue', 'capture', 'add-time', 'save-times', 'seconds']) {
    el(id).disabled = !ready;
  }
}

function clearMedia() {
  mediaVersion++;
  video.pause();
  const replacement = document.createElement('video');
  replacement.id = 'video';
  replacement.muted = true;
  replacement.playsInline = true;
  replacement.preload = 'auto';
  replacement.setAttribute('aria-label', '当前审核视频');
  const retired = video;
  video.replaceWith(replacement);
  video = replacement;
  retired.removeAttribute('src');
  retired.load();
  enableMedia(false);
}

function mediaProblem(message) {
  enableMedia(false);
  put('media-error', message);
  show('media-error', true);
}

function loadVideo() {
  clearMedia();
  const revision = mediaVersion;
  show('media-error', false);
  el('seek').max = String(active.length / catalog.fps);
  put('duration', clock(durationMsFloor()) + ' s');
  updateTransport();
  if (availability && !availability.has(active.id)) {
    mediaProblem('本机缺少已校验的 ' + active.id + ' 号视频。补齐素材后刷新即可续审。');
    return;
  }
  for (const type of ['timeupdate', 'seeked', 'play', 'pause', 'ended']) {
    video.addEventListener(type, () => { if (revision === mediaVersion) updateTransport(); });
  }
  video.addEventListener('loadeddata', () => {
    if (revision !== mediaVersion) return;
    if (Math.abs(video.duration - active.length / catalog.fps) > 1 / catalog.fps) {
      mediaProblem('这个视频的时长与发行清单不符，请核对素材。');
      return;
    }
    enableMedia(true);
    updateTransport();
    video.play().catch(() => { /* The play button remains available if autoplay is blocked. */ });
  }, { once: true });
  video.addEventListener('error', () => {
    if (revision === mediaVersion) mediaProblem('视频未能载入。请在仓库运行 python tools/serve_video_review.py，再打开本机审核页。');
  });
  video.addEventListener('click', togglePlay);
  video.src = availability ? '/review-media/' + active.id + '.mp4' : './assets/' + active.media.preview.local;
}

function togglePlay() {
  if (!playingReady) return;
  if (!video.paused && !video.ended) video.pause();
  else {
    if (video.ended) video.currentTime = 0;
    video.play().catch(() => feedback('未能开始播放，请再点一次播放。'));
  }
}

function seekTo(seconds) {
  if (!playingReady) return;
  video.pause();
  video.currentTime = Math.max(0, Math.min(seconds, video.duration));
  updateTransport();
}

function stepFrame(delta) {
  if (!playingReady) return;
  const index = Math.max(0, Math.min(active.length - 1, frameIndex(video.currentTime) + delta));
  seekTo(index / catalog.fps + 0.00001);
}

function renderMarks() {
  const list = el('marks');
  list.replaceChildren();
  for (const t of marks) {
    const li = document.createElement('li');
    const jump = make('button', clock(t) + ' s');
    jump.title = '回看这个时间点';
    jump.onclick = () => seekTo(t);
    const remove = make('button', '×');
    remove.setAttribute('aria-label', '移除 ' + clock(t) + ' 秒');
    remove.onclick = () => {
      marks = marks.filter(value => value !== t);
      renderMarks();
      writeDraft();
    };
    li.append(jump, remove);
    list.append(li);
  }
}

function addTime(value) {
  const duration = active.length / catalog.fps;
  if (value === '' || !Number.isFinite(value) || value < 0 || value > duration) {
    feedback('请输入 0 到 ' + clock(durationMsFloor()) + ' 之间的秒数。');
    return false;
  }
  if (!marks.includes(value)) marks = [...marks, value].sort((a, b) => a - b);
  el('seconds').value = '';
  feedback();
  renderMarks();
  writeDraft();
  return true;
}

function addTyped() {
  const input = el('seconds');
  return addTime(input.value === '' ? '' : input.valueAsNumber);
}

function renderHistory() {
  const stats = review.stats();
  put('history-count', '已初审 ' + stats.screened + ' / ' + stats.total);
  if (!el('history').open) return;
  const fragment = document.createDocumentFragment();
  for (const clip of clips.values()) {
    const decision = review.decision(clip.id);
    const times = review.times(clip.id);
    const row = make('div', '', 'list-row');
    const status = decision === 'ok' ? '没有问题' : decision === 'issue' ? (times.length ? times.length + ' 个时间点' : '有问题') : '待初审';
    row.append(make('span', clip.id, 'row-id'), make('span', clip.name),
      make('span', status, 'row-status' + (decision === 'issue' ? ' flagged' : '')));
    if (decision !== null) {
      const edit = make('button', '改判断', 'outline');
      edit.setAttribute('aria-label', '修改 ' + clip.id + ' 的判断');
      edit.onclick = () => openEntry('screen', clip.id);
      row.append(edit);
      if (decision === 'issue' && stats.remainingScreen === 0) {
        const detail = make('button', '标时间', 'outline');
        detail.setAttribute('aria-label', '标注 ' + clip.id + ' 的时间');
        detail.onclick = () => openEntry('detail', clip.id);
        row.append(detail);
      }
    }
    fragment.append(row);
  }
  el('history-list').replaceChildren(fragment);
}

function openEntry(phase, id) {
  review.open(phase, id);
  persist();
  el('history').open = false;
  render();
  el('viewer').scrollIntoView({ block: 'nearest' });
}

function render() {
  feedback();
  const stats = review.stats();
  const phase = review.phase;
  active = clips.get(review.currentId);
  const detail = phase === 'detail';
  const done = phase === 'done';
  show('workspace', !done);
  show('finished', done);
  for (const [id, current, complete] of [
    ['phase-one', phase === 'screen', phase !== 'screen'],
    ['phase-two', detail, done],
  ]) {
    el(id).classList.toggle('active', current);
    el(id).classList.toggle('complete', complete);
    if (current) el(id).setAttribute('aria-current', 'step');
    else el(id).removeAttribute('aria-current');
  }
  renderHistory();
  if (done) {
    clearMedia();
    const points = [...clips.keys()].reduce((count, id) => count + review.times(id).length, 0);
    put('done-summary', '已审核 ' + stats.total + ' 条视频，其中 ' + stats.issues + ' 条有问题，共记录 ' + points + ' 个时间点。');
    return;
  }
  put('clip-id', active.id);
  put('clip-name', active.name);
  put('clip-meta', active.length + ' 帧 · ' + catalog.fps + ' fps');
  put('round', detail ? '第二轮' : '第一轮');
  const [count, total] = detail ? [stats.detailed, stats.issues] : [stats.screened, stats.total];
  put('counter', '已完成 ' + count + ' / ' + total);
  el('progress').max = total;
  el('progress').value = count;
  put('decision-heading', detail ? '标注问题时间' : '这段视频有问题吗？');
  put('hint', detail ? '可以暂停取点，也可以手动输入多个秒数。' : '选择后自动播放下一条。');
  put('ok-count', stats.ok);
  put('issue-count', stats.issues);
  put('left-count', detail ? stats.remainingDetail : stats.remainingScreen);
  put('left-label', detail ? '待标注' : '待初审');
  show('screen-actions', !detail);
  show('detail-actions', detail);
  show('frame-tools', detail);
  if (detail) {
    el('seconds').max = String(active.length / catalog.fps);
    readDraft();
    renderMarks();
  }
  loadVideo();
}

function vote(decision, event) {
  if (!playingReady || review.phase !== 'screen' || event.detail > 1) return;
  const id = active.id;
  review.decide(decision);
  if (decision === 'ok') removeDraft(id);
  persist();
  render();
}

function saveTimes() {
  if (!playingReady || review.phase !== 'detail') return;
  if ((el('seconds').value !== '' || el('seconds').validity.badInput) && !addTyped()) return;
  const id = active.id;
  try { review.saveTimes(marks); }
  catch (error) { feedback(error.message); return; }
  persist();
  removeDraft(id);
  render();
}

function exportReport() {
  const report = review.exportReport();
  report.fps = catalog.fps;
  for (const item of report.items) {
    const clip = clips.get(item.id);
    item.previewSha256 = clip.media.preview.sha256;
    item.framesZeroBased = item.seconds.map(t => Math.min(clip.length - 1, Math.floor(t * catalog.fps + 1e-6)));
  }
  const blob = new Blob([JSON.stringify(report, null, 2)], { type: 'application/json;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = '动画审核-' + (report.complete ? '已完成-' : '进行中-') + report.exportedAt.slice(0, 19).replace(/:/g, '-') + '.json';
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

el('ok').onclick = event => vote('ok', event);
el('issue').onclick = event => vote('issue', event);
el('capture').onclick = () => {
  if (!playingReady) return;
  video.pause();
  addTime(Math.min(video.currentTime, active.length / catalog.fps));
};
el('add-time').onclick = addTyped;
el('save-times').onclick = saveTimes;
el('seconds').oninput = writeDraft;
el('seconds').onkeydown = event => { if (event.key === 'Enter') { event.preventDefault(); addTyped(); } };
el('play').onclick = togglePlay;
el('replay').onclick = () => { if (playingReady) { video.currentTime = 0; video.play().catch(() => {}); } };
el('seek').oninput = () => seekTo(Number(el('seek').value));
el('back-frame').onclick = () => stepFrame(-1);
el('next-frame').onclick = () => stepFrame(1);
el('export').onclick = exportReport;
el('done-export').onclick = exportReport;
el('history').ontoggle = () => { if (review) renderHistory(); };
document.addEventListener('keydown', event => {
  if (!playingReady || event.defaultPrevented || event.repeat || event.altKey || event.ctrlKey || event.metaKey ||
      event.target.closest('button,input,textarea,select,a,summary,[contenteditable=true]')) return;
  if (event.code === 'Space') { event.preventDefault(); togglePlay(); }
  if (review.phase === 'detail' && ['ArrowLeft', 'ArrowRight'].includes(event.key)) {
    event.preventDefault();
    stepFrame(event.key === 'ArrowLeft' ? -1 : 1);
  }
});

async function init() {
  const [index, capability] = await Promise.all([
    fetch('./assets/catalog.json').then(r => { if (!r.ok) throw new Error('无法读取动画清单。'); return r.json(); }),
    fetch('/review-media/available.json').then(r => r.ok ? r.json() : null).catch(() => null),
  ]);
  catalog = index;
  if (capability && capability.archiveSha256 !== catalog.archive.sha256) throw new Error('审核服务与素材清单版本不一致。');
  availability = capability ? new Set(capability.available) : null;
  clips = new Map(catalog.actions.map(c => [c.id, c]));
  const items = [...clips.values()].map(c => ({ id: c.id, name: c.name, duration: c.length / catalog.fps }));
  stateKey = 'wendao:video-review:v1:' + catalog.archive.sha256;
  let saved = null;
  try { saved = localStorage.getItem(stateKey); } catch { storageWarning(); }
  try { review = new VideoReview(catalog.archive.sha256, items, saved); }
  catch (error) { throw new Error('无法恢复当前存档。' + error.message + ' 原存档已保留。'); }
  el('export').disabled = false;
  show('boot', false);
  show('history', true);
  show('foot', true);
  render();
}
init().catch(error => { put('boot', error.message); });
