import {mountPlayer} from './player.js';

const get = id => document.getElementById(id);
const read = async path => {
  const response = await fetch(new URL('assets/' + path, document.baseURI).href);
  if (!response.ok && response.status !== 0) throw new Error('无法读取 ' + path);
  return response.json();
};
const normalize = text => text.normalize('NFKC').toLocaleLowerCase().trim();
const node = (tag, text, className) => {
  const el = document.createElement(tag);
  if (text !== undefined) el.textContent = text;
  if (className) el.className = className;
  return el;
};

async function run() {
  const [catalog, install, release] = await Promise.all([
    read('catalog.json'), read('frames/available.json').catch(() => null), read('release.json').catch(() => null)
  ]);
  const clips = new Map(catalog.actions.map(clip => [clip.id, clip]));
  if (['http:', 'https:'].includes(location.protocol)) {
    fetch('./review-media/available.json')
      .then(response => response.ok ? response.json() : null)
      .then(info => {
        if (info?.archiveSha256 === catalog.archive.sha256 && info.available?.length) get('review-link').hidden = false;
      })
      .catch(() => {});
  }
  const confirmed = install?.archiveSha256 === catalog.archive.sha256 ? install : null;
  const available = new Set([...catalog.bundled, ...(confirmed?.ids ?? [])].filter(id => clips.has(id)));
  const videos = new Set(confirmed?.mediaIds ?? []);
  let player, state = {activeId: catalog.idleId, pendingId: null, loading: true};
  let selected = catalog.idleId;
  const cards = new Map();

  if (release?.release_url) get('release').href = release.release_url;
  get('summary').textContent = `${clips.size} 项素材 · ${available.size} 项已安装`;

  function showState() {
    const pending = clips.get(state.pendingId);
    const active = clips.get(state.activeId);
    if (pending) {
      get('animation-state').textContent = (state.loading ? '正在预载 · ' : '已排队 · ') + pending.name;
    } else {
      get('animation-state').textContent = active?.id === catalog.idleId ? '待机呼吸' : '播放中 · ' + active.name;
    }
  }

  function updateDetail() {
    const clip = clips.get(selected);
    const installed = available.has(clip.id);
    const isIdle = clip.id === catalog.idleId;
    get('chosen-id').textContent = clip.id;
    get('chosen-name').textContent = clip.name;
    get('meta').textContent = `${installed ? '图集已安装' : '图集待安装'} · ${clip.length} 帧 · ${catalog.fps} 帧/秒 · ${(clip.length / catalog.fps).toFixed(2)} 秒`;
    get('play').disabled = !player || !installed;
    get('play').textContent = isIdle ? '保持待机' : '播放动作';
    get('install').hidden = installed;
    get('command').textContent = 'python tools/install_assets.py "downloads/' + (release?.archive?.name ?? catalog.archive.file) + '" --ids ' + clip.id;
    get('media').replaceChildren();
    for (const [key, variant] of Object.entries(clip.media)) {
      const heading = node('dt', key === 'transparent' ? '透明 WebM' : '预览 MP4');
      if (videos.has(clip.id)) {
        const link = node('a', '打开已安装视频');
        link.href = new URL('assets/' + variant.local, document.baseURI).href;
        heading.append(' · ', link);
      }
      const path = node('dd');
      path.append(node('code', variant.path));
      const digest = node('dd');
      digest.append(node('code', 'SHA-256 ' + variant.sha256));
      get('media').append(heading, path, digest);
    }
  }

  function choose(id, navigate = false) {
    if (!clips.has(id)) return;
    cards.get(selected)?.removeAttribute('aria-current');
    selected = id;
    cards.get(id)?.setAttribute('aria-current', 'true');
    get('notice').textContent = '';
    updateDetail();
    if (navigate) {
      history.replaceState(null, '', '#action-' + id);
      get('selection').focus({preventScroll: true});
      get('selection').scrollIntoView({block:'nearest'});
    }
  }

  function filter() {
    const query = normalize(get('filter-action').value);
    const tokens = query.split(/\s+/).filter(Boolean);
    const numeric = query.match(/^#?(\d+)$/);
    let visible = 0;
    for (const clip of clips.values()) {
      const searchable = normalize(clip.id + ' ' + clip.name);
      const matches = numeric ? Number(numeric[1]) === Number(clip.id) : tokens.every(t => searchable.includes(t));
      const show = matches && (!get('installed-only').checked || available.has(clip.id));
      cards.get(clip.id).parentElement.hidden = !show;
      if (show) visible++;
    }
    get('matches').textContent = `显示 ${visible} / ${clips.size} 项`;
    get('empty').hidden = visible !== 0;
  }

  for (const clip of clips.values()) {
    const item = node('li'), button = node('button', undefined, 'action-row');
    button.type = 'button';
    button.dataset.id = clip.id;
    const ready = available.has(clip.id);
    button.append(node('span', clip.id, 'row-number'), node('span', clip.name, 'row-name'),
      node('span', ready ? '已安装' : '待安装', 'row-state' + (ready ? ' ready' : '')));
    button.addEventListener('click', () => choose(clip.id, true));
    cards.set(clip.id, button);
    item.append(button);
    get('actions').append(item);
  }
  const fromHash = () => {
    const match = location.hash.match(/^#action-(\d{1,3})$/);
    if (match) choose(String(Number(match[1])).padStart(2, '0'));
  };
  choose(selected); fromHash(); filter();
  window.addEventListener('hashchange', fromHash);
  get('filter-action').addEventListener('input', filter);
  get('installed-only').addEventListener('change', filter);
  get('play').addEventListener('click', () => {
    if (!player) return;
    if (selected === catalog.idleId) {
      player.cancelPending();
      get('notice').textContent = state.activeId === catalog.idleId ? '道长正在呼吸。' : '当前动作播完后继续待机呼吸。';
    } else if (player.queue(selected, selected)) {
      get('notice').textContent = '已选中' + clips.get(selected).name + '，会在呼吸接点开始。';
    }
  });
  try {
    player = await mountPlayer(get('stage'), {
      onState(next) { state = next; get('poster').hidden = true; showState(); },
      onStart(id) { if (selected === id) get('notice').textContent = '正在播放' + clips.get(id).name + '。'; },
      onError(error, id) { get('notice').textContent = '图集读取失败，请核对动作 ' + id + ' 的安装文件。'; }
    });
    updateDetail();
    window.addEventListener('pagehide', event => { if (!event.persisted) player.dispose(); }, {once:true});
  } catch {
    get('animation-state').textContent = '动画未就绪';
    get('notice').textContent = '待机图集未能载入，可继续查阅全部素材。';
  }
}

run().catch(error => {
  get('notice').textContent = '动作清单加载失败。' + error.message;
  get('animation-state').textContent = '清单未就绪';
});
