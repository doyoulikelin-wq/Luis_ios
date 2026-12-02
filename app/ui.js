import { Router, normalize } from './router.js';

const el = id => document.getElementById(id);
const byTopic = new Map();
const bySource = new Map();
const actionKey = value => String(value ?? '').padStart(2, '0');
let router;
let player;
let playerLoading = true;
let voiceEnabled = false;
let activeUtterance;
let current;
let sequence = 0;
let queuedToken;

function notice(id, message) {
  const node = el(id);
  node.textContent = message;
  node.hidden = !message;
}

function voiceBridge() {
  return window.webkit?.messageHandlers?.daoVoice;
}

function speechAvailable() {
  return Boolean(voiceBridge() || (window.speechSynthesis && window.SpeechSynthesisUtterance));
}

function stopSpeech() {
  if (voiceBridge()) voiceBridge().postMessage({type: 'cancel'});
  else window.speechSynthesis?.cancel();
  activeUtterance = undefined;
}

function speak(turn) {
  if (turn !== current || !voiceEnabled || turn.spoken || !turn.reply) return;
  const bridge = voiceBridge();
  turn.spoken = true;
  try {
    if (bridge) {
      bridge.postMessage({type: 'speak', text: turn.reply});
      return;
    }
    const speech = new SpeechSynthesisUtterance(turn.reply);
    speech.lang = 'zh-CN';
    const voices = window.speechSynthesis.getVoices();
    const voice = voices.find(v => /^zh[-_](CN|Hans)/i.test(v.lang)) || voices.find(v => /^zh/i.test(v.lang));
    if (voice) speech.voice = voice;
    speech.rate = 0.96;
    speech.onerror = event => {
      if (turn === current && voiceEnabled && !['canceled', 'interrupted'].includes(event.error))
        notice('media-notice', '设备未能朗读这条回答，可以阅读下方字幕。');
    };
    activeUtterance = speech;
    window.speechSynthesis.speak(activeUtterance);
  } catch {
    notice('media-notice', '设备未能朗读这条回答，可以阅读下方字幕。');
  }
}

function toggleVoice() {
  if (!speechAvailable()) {
    notice('media-notice', '当前环境未提供语音，回答会显示为字幕。');
    return;
  }
  voiceEnabled = !voiceEnabled;
  el('voice').setAttribute('aria-pressed', String(voiceEnabled));
  el('voice').textContent = voiceEnabled ? '关闭语音' : '开启语音';
  if (!voiceEnabled) {
    stopSpeech();
    if (current) current.spoken = false;
  } else if (current?.ready) {
    current.spoken = false;
    speak(current);
  } else if (!voiceBridge() && window.speechSynthesis?.paused) {
    window.speechSynthesis.resume();
  }
}

function startTurnVoice(turn) {
  if (turn !== current) return;
  turn.ready = true;
  speak(turn);
}

function issueAction(turn) {
  if (turn !== current || playerLoading || queuedToken === turn.token) return;
  queuedToken = turn.token;
  const action = turn.actionId == null ? '' : actionKey(turn.actionId);
  if (!player || !action || !player.availableIds.map(actionKey).includes(action)) {
    if (player && action) notice('media-notice', '这个动作尚未安装，当前回答可读、可朗读。');
    startTurnVoice(turn);
    return;
  }
  try {
    if (player.queue(action, turn.token)) return;
  } catch { /* Keep the text and speech usable when decoding fails. */ }
  notice('media-notice', '这个动作暂时无法播放，当前回答可读、可朗读。');
  startTurnVoice(turn);
}

async function setupPlayer() {
  try {
    const {mountPlayer} = await import('./player.js');
    player = await mountPlayer(el('pet-canvas'), {
      onState({activeId, pendingId, loading}) {
        let state = '待机呼吸';
        if (activeId && actionKey(activeId) !== '01') state = '动作中';
        if (pendingId || loading) state = '动作准备中';
        el('player-state').textContent = state;
      },
      onStart(id, token) {
        if (!current || current.token !== token || actionKey(current.actionId) !== actionKey(id)) return;
        startTurnVoice(current);
      },
      onError(error, id, token) {
        if (!current || current.token !== token) return;
        notice('media-notice', '这段动画暂时无法播放，当前回答可读、可朗读。');
        startTurnVoice(current);
      }
    });
    el('poster').hidden = true;
    if (el('player-state').textContent === '准备中') el('player-state').textContent = '待机呼吸';
  } catch {
    el('player-state').textContent = '图像模式';
    notice('media-notice', '动画暂时无法加载，仍可提问、阅读和朗读。');
  } finally {
    playerLoading = false;
    if (current) issueAction(current);
  }
}

function addButton(parent, text, onClick) {
  const button = document.createElement('button');
  button.type = 'button';
  button.textContent = text;
  button.addEventListener('click', onClick);
  parent.append(button);
  return button;
}

function sourceLinks(ids) {
  const list = el('sources');
  list.replaceChildren();
  for (const id of new Set(ids || [])) {
    const source = bySource.get(String(id));
    if (!source) continue;
    let url;
    try { url = new URL(source.url); } catch { continue; }
    if (!['https:', 'http:'].includes(url.protocol)) continue;
    const item = document.createElement('li');
    const link = document.createElement('a');
    link.href = url.href;
    link.target = '_blank';
    link.rel = 'noopener noreferrer';
    link.textContent = source.community ? source.community + ' · ' + source.title : source.title;
    item.append(link);
    list.append(item);
  }
  el('source-detail').open = false;
  el('source-detail').hidden = !list.childElementCount;
}

function showResult(question, result, {focus = false, greeting = false} = {}) {
  if (voiceEnabled) stopSpeech();
  player?.cancelPending?.();
  if (player) notice('media-notice', '');
  const turn = {
    token: ++sequence, question, reply: result.reply, actionId: result.actionId, topicId: result.topicId,
    ready: false, spoken: false
  };
  current = turn;
  el('starters').hidden = true;
  el('answer').hidden = false;
  el('reply-title').textContent = question;
  el('topic-label').textContent = result.title || '';
  const entryLink = el('entry-link');
  entryLink.hidden = !result.entryId;
  if (result.entryId) entryLink.href = '#entry-' + encodeURIComponent(result.entryId);
  el('reply').textContent = turn.reply;
  const choices = el('choices');
  choices.replaceChildren();
  for (const choice of result.choices || []) {
    if (byTopic.has(String(choice.id)))
      addButton(choices, choice.title, () => ask(question, {topicId: choice.id, focus: true}));
  }
  sourceLinks(result.sourceIds);
  el('correction').hidden = greeting || result.status === 'safety' || !byTopic.size;
  el('correction').open = false;
  const selector = el('correct-topic');
  selector.value = result.topicId != null && byTopic.has(String(result.topicId)) ? String(result.topicId) : '';
  el('apply-topic').disabled = !selector.value;
  const next = el('followup-list');
  next.replaceChildren();
  for (const followup of result.followups || []) {
    const label = typeof followup === 'string' ? followup : followup.question;
    if (label) addButton(next, label, () => ask(label, {topicId: result.topicId, focus: true}));
  }
  el('followups').hidden = !next.childElementCount;
  issueAction(turn);
  if (focus) el('answer').scrollIntoView({block: 'nearest'});
}

function ask(question, {topicId, focus = false} = {}) {
  if (!router) return;
  const text = String(question ?? '').trim();
  if (!text) {
    el('question').focus();
    return;
  }
  const result = router.route(text, {topicId, previousTopicId: current?.topicId});
  el('question').value = text;
  showResult(text, result, {focus});
}

function greet() {
  showResult('与道长打个招呼', {
    status: 'answer', reply: '道友好，见面便是有缘。今天想聊典籍，还是问问宫观里的礼数？',
    actionId: '04', title: '问候', followups: []
  }, {greeting: true});
}

function topicQuestions(topic) {
  const questions = [...(topic.examples || []), ...(topic.cards || []).map(card => card.question)];
  return [...new Set(questions.filter(q => typeof q === 'string' && q.trim()))];
}

function setupTopics(items) {
  const select = el('correct-topic');
  select.append(new Option('选择主题', ''));
  for (const topic of items) {
    byTopic.set(String(topic.id), topic);
    select.append(new Option(topic.title, String(topic.id)));
  }
  const starter = el('starter-list');
  for (const id of ['texts', 'practice', 'bazi']) {
    const topic = byTopic.get(id);
    const sample = topic && topicQuestions(topic)[0];
    if (sample && !Array.from(starter.children).some(node => node.textContent === sample))
      addButton(starter, sample, () => ask(sample, {topicId: topic.id, focus: true}));
  }
  el('starters').hidden = !starter.childElementCount || Boolean(current);
  renderIndex();
  readFragment();
}

function topicFragment(id) { return '#topic-' + encodeURIComponent(String(id)); }

function renderIndex() {
  const key = normalize(el('filter').value);
  const grid = el('topic-grid');
  grid.replaceChildren();
  for (const topic of byTopic.values()) {
    const searchable = [topic.title, topic.scope, ...(topic.anchors || []), ...(topic.context || []), ...topicQuestions(topic)].join(' ');
    if (key && !normalize(searchable).includes(key)) continue;
    const anchor = document.createElement('a');
    anchor.className = 'topic-card';
    anchor.href = topicFragment(topic.id);
    anchor.dataset.id = topic.id;
    const title = document.createElement('span');
    title.textContent = topic.title;
    const arrow = document.createElement('span');
    arrow.setAttribute('aria-hidden', 'true');
    arrow.textContent = '↗';
    anchor.append(title, arrow);
    grid.append(anchor);
  }
  el('topic-count').textContent = key ? '找到 ' + grid.childElementCount + ' 个主题' : '共 ' + byTopic.size + ' 类 · 选择主题查看问法';
  el('no-topics').hidden = Boolean(grid.childElementCount);
  markTopic();
}

function markTopic() {
  for (const link of el('topic-grid').children) {
    if (topicFragment(link.dataset.id) === location.hash) link.setAttribute('aria-current', 'true');
    else link.removeAttribute('aria-current');
  }
}

function readFragment() {
  const fragment = location.hash;
  if (fragment.startsWith('#entry-') && router) {
    const entry = router.entries.get(fragment.slice(7));
    if (entry) {
      el('topic-detail').hidden = true;
      markTopic();
      ask(entry.card.question, {topicId: entry.topic.id, focus: true});
      return;
    }
  }
  let id;
  if (fragment.startsWith('#topic-')) {
    try { id = decodeURIComponent(fragment.slice(7)); } catch { /* Invalid external fragment. */ }
  }
  const topic = byTopic.get(id);
  const panel = el('topic-detail');
  panel.hidden = !topic;
  markTopic();
  if (!topic) return;
  el('detail-title').textContent = topic.title;
  el('detail-description').textContent = topic.scope || '';
  el('detail-description').hidden = !topic.scope;
  const examples = el('detail-examples');
  examples.replaceChildren();
  for (const example of topicQuestions(topic)) {
    const li = document.createElement('li');
    addButton(li, example, () => {
      location.hash = 'ask';
      ask(example, {topicId: topic.id});
      requestAnimationFrame(() => el('answer').scrollIntoView({block: 'nearest'}));
    });
    examples.append(li);
  }
  panel.focus({preventScroll: true});
  panel.scrollIntoView({block: 'nearest'});
}

async function fetchJson(name) {
  const response = await fetch(new URL('../data/' + name + '.json', import.meta.url));
  if (!response.ok && response.status !== 0) throw new Error('HTTP ' + response.status);
  return response.json();
}

el('voice').addEventListener('click', toggleVoice);
el('greet').addEventListener('click', greet);
el('pet-touch').addEventListener('click', greet);
el('poster').addEventListener('error', () => { el('poster').hidden = true; });
el('ask-form').addEventListener('submit', event => {
  event.preventDefault();
  ask(el('question').value, {focus: true});
});
el('question').addEventListener('keydown', event => {
  if (event.key !== 'Enter' || event.shiftKey || event.isComposing || event.keyCode === 229) return;
  event.preventDefault();
  if (!el('submit-question').disabled) el('ask-form').requestSubmit();
});
el('correct-topic').addEventListener('change', () => {
  el('apply-topic').disabled = !el('correct-topic').value;
});
el('apply-topic').addEventListener('click', () => {
  if (current && el('correct-topic').value) ask(current.question, {topicId: el('correct-topic').value, focus: true});
});
el('filter').addEventListener('input', renderIndex);
window.addEventListener('hashchange', readFragment);
window.addEventListener('pagehide', () => { if (voiceEnabled) stopSpeech(); });

setupPlayer();
try {
  const [topics, sources] = await Promise.all([fetchJson('topics'), fetchJson('sources').catch(() => ({items: []}))]);
  for (const source of sources.items) bySource.set(String(source.id), source);
  router = new Router(topics);
  setupTopics(topics.items);
  el('submit-question').disabled = false;
} catch {
  notice('data-notice', '问答索引未能加载，请检查连接并刷新页面。');
}
