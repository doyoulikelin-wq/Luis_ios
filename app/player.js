// Keep the displayed clip on screen while the next WebP is fetched and decoded.
const assetURL = path => new URL('assets/' + path, document.baseURI).href;
const normalizeId = id => String(id).padStart(2, '0');

async function read(path, type, signal) {
  const response = await fetch(assetURL(path), {signal});
  if (!response.ok) throw new Error('无法读取 ' + path + '（' + response.status + '）');
  return response[type]();
}

export async function mountPlayer(stage, {onState, onStart, onError} = {}) {
  const library = await read('animations.json', 'json');
  const clips = new Map(library.actions.map(clip => [clip.id, clip]));
  const idle = clips.get(library.idleId);
  const idleBlob = await read(idle.file, 'blob');
  let pending = null, active = null, displayedURL = null;
  let stopped = false, timer = 0, showingIdle = false;

  function state() {
    onState?.({activeId: active?.id ?? idle.id, pendingId: pending?.clip.id ?? null,
      loading: Boolean(pending && !pending.blob)});
  }

  async function display(blob, clip, valid) {
    // A new object URL starts the animation from frame zero, even for two identical taps.
    const url = URL.createObjectURL(blob);
    const image = new Image();
    image.alt = '';
    image.src = url;
    try {
      await image.decode();
      if (stopped || !valid()) return false;
      stage.replaceChildren(image);
      if (displayedURL) URL.revokeObjectURL(displayedURL);
      displayedURL = url;
      stage.dataset.clip = clip.id;
      return true;
    } finally {
      if (displayedURL !== url) URL.revokeObjectURL(url);
    }
  }

  async function showIdle() {
    showingIdle = true;
    try {
      if (await display(idleBlob, idle, () => true)) {
        active = null;
        state();
      }
    } finally {
      showingIdle = false;
      if (!stopped) startPending();
    }
  }

  async function startPending() {
    const selected = pending;
    if (stopped || active || showingIdle || !selected?.blob || selected.starting) return;
    selected.starting = true;
    try {
      if (!await display(selected.blob, selected.clip, () => pending === selected)) return;
      pending = null;
      active = selected.clip;
      state();
      timer = setTimeout(() => {
        showIdle().catch(error => onError?.(error, idle.id, null));
      }, active.durationMs);
      onStart?.(active.id, selected.token);
    } catch (error) {
      if (pending === selected && !stopped) {
        pending = null;
        state();
        onError?.(error, selected.clip.id, selected.token);
      }
    }
  }

  function cancelPending() {
    pending?.controller.abort();
    pending = null;
    state();
  }

  function queue(actionId, token) {
    const clip = clips.get(normalizeId(actionId));
    if (stopped || !clip || clip === idle) return false;
    if (pending?.clip === clip) {
      pending.token = token;
      return true;
    }
    pending?.controller.abort();
    const selected = {clip, token, controller: new AbortController()};
    pending = selected;
    state();
    read(clip.file, 'blob', selected.controller.signal).then(blob => {
      if (pending !== selected || stopped) return;
      selected.blob = blob;
      state();
      startPending();
    }).catch(error => {
      if (pending !== selected || stopped) return;
      pending = null;
      state();
      onError?.(error, clip.id, selected.token);
    });
    return true;
  }

  function dispose() {
    stopped = true;
    clearTimeout(timer);
    pending?.controller.abort();
    pending = null;
    stage.replaceChildren();
    if (displayedURL) URL.revokeObjectURL(displayedURL);
    displayedURL = null;
  }

  await showIdle();
  return {queue, cancelPending, dispose, ids: [...clips.keys()], availableIds: [...clips.keys()]};
}
