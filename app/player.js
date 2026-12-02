// Frame geometry, timing and phase conventions come from the accepted offline player.
const assetURL = path => new URL('assets/' + path, document.baseURI).href;
const normalizeId = id => String(id).padStart(2, '0');

async function readJSON(path) {
  const response = await fetch(assetURL(path));
  if (!response.ok && response.status !== 0) throw new Error(`无法读取 ${path}（${response.status}）`);
  return response.json();
}

async function decodePage(page) {
  const img = new Image();
  img.decoding = 'async';
  img.src = assetURL(page.file);
  await img.decode();
  if (typeof createImageBitmap === 'function') {
    try { return await createImageBitmap(img); } catch { /* Some WebKit versions only expose the decoded Image. */ }
  }
  return img;
}

export async function mountPlayer(canvas, {onState, onStart, onError} = {}) {
  const [library, installed] = await Promise.all([
    readJSON('catalog.json'), readJSON('frames/available.json').catch(() => null)
  ]);
  const clips = new Map(library.actions.map(clip => [clip.id, clip]));
  const idle = clips.get(library.idleId);
  const available = new Set(library.bundled);
  if (installed?.archiveSha256 === library.archive.sha256 && Array.isArray(installed.ids)) {
    for (const id of installed.ids) if (clips.has(id)) available.add(id);
  }
  const period = 1000 / library.fps;
  canvas.width = library.width;
  canvas.height = library.height;
  const ctx = canvas.getContext('2d', {alpha: true});
  if (!ctx) throw new Error('无法建立动画画布');
  ctx.imageSmoothingEnabled = false;

  let active = null;
  let pending = null;
  let idleFrames = null;
  let idleNext = 0;
  let due = null;
  let request = 0;
  let stopped = false;

  function signalState() {
    onState?.({activeId: active?.clip.id ?? idle.id, pendingId: pending?.clip.id ?? null,
      loading: Boolean(pending && !pending.images)});
  }

  function release(images) {
    if (!images || images === idleFrames || images === active?.images || images === pending?.images) return;
    for (const image of images) image.close?.();
  }

  async function decodeClip(clip, current) {
    const images = [];
    try {
      for (let i = 0; i < clip.pages.length && current(); i += 2) {
        const batch = await Promise.allSettled(clip.pages.slice(i, i + 2).map(decodePage));
        for (const outcome of batch) if (outcome.status === 'fulfilled') images.push(outcome.value);
        const failure = batch.find(outcome => outcome.status === 'rejected');
        if (failure) throw failure.reason;
      }
      if (current()) return images;
      release(images);
      return null;
    } catch (error) {
      release(images);
      throw error;
    }
  }

  function draw(clip, images, index) {
    const pageIndex = Math.floor(index / library.pageSize);
    const page = clip.pages[pageIndex];
    const cell = index % library.pageSize;
    const sx = cell % library.cols * page.w;
    const sy = Math.floor(cell / library.cols) * page.h;
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(images[pageIndex], sx, sy, page.w, page.h, page.x, page.y, page.w, page.h);
    canvas.dataset.clip = clip.id;
    canvas.dataset.frame = String(index);
  }

  function advance() {
    let justReturned = false;
    if (active && active.next === active.clip.length) {
      const previous = active;
      active = null;
      idleNext = previous.clip.resume;
      justReturned = true;
      release(previous.images);
      signalState();
    }
    if (!active && !justReturned && pending?.images && idleNext === pending.clip.entry) {
      active = {...pending, next: 0};
      pending = null;
      signalState();
    }
    if (active) {
      const first = active.next === 0;
      draw(active.clip, active.images, active.next++);
      if (first) onStart?.(active.clip.id, active.token);
    } else {
      draw(idle, idleFrames, idleNext);
      idleNext = (idleNext + 1) % idle.length;
    }
  }

  function tick(time) {
    if (stopped) return;
    if (!document.hidden && (due === null || time >= due)) {
      advance();
      // Resume with one displayed frame per clock tick, even after a stalled or hidden tab.
      due = due === null || time - due >= period ? time + period : due + period;
    }
    if (!stopped) request = requestAnimationFrame(tick);
  }

  function queue(actionId, token) {
    const id = normalizeId(actionId);
    if (stopped || id === idle.id || !available.has(id)) return false;
    if (pending?.clip.id === id) {
      pending.token = token;
      return true;
    }
    const previous = pending;
    const selected = {clip: clips.get(id), token, images: active?.clip.id === id ? active.images : null};
    pending = selected;
    release(previous?.images);
    signalState();
    if (!selected.images) {
      decodeClip(selected.clip, () => !stopped && pending === selected).then(images => {
        if (pending === selected && images) { selected.images = images; signalState(); }
        else release(images);
      }).catch(error => {
        if (pending === selected && !stopped) {
          pending = null;
          signalState();
          onError?.(error, id, selected.token);
        }
      });
    }
    return true;
  }

  function cancelPending() {
    const previous = pending;
    pending = null;
    release(previous?.images);
    signalState();
  }

  function resetClock() { due = null; }
  function dispose() {
    if (stopped) return;
    stopped = true;
    cancelAnimationFrame(request);
    document.removeEventListener('visibilitychange', resetClock);
    const allImages = new Set([idleFrames, pending?.images, active?.images]);
    idleFrames = pending = active = null;
    for (const images of allImages) release(images);
  }

  try { idleFrames = await decodeClip(idle, () => true); }
  catch (error) { onError?.(error, idle.id, null); throw error; }
  draw(idle, idleFrames, 0);
  idleNext = 1;
  due = performance.now() + period;
  document.addEventListener('visibilitychange', resetClock);
  signalState();
  request = requestAnimationFrame(tick);
  return {queue, cancelPending, dispose, ids: [...clips.keys()], availableIds: [...available]};
}
