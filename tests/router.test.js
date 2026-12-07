import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {Router} from '../app/router.js';

const read = path => JSON.parse(readFileSync(new URL(path, import.meta.url),'utf8'));
const topics = read('../data/topics.json');
const sources = new Map(read('../data/sources.json').items.map(s=>[s.id,s]));
const media = read('../assets/animations.json');
const router = new Router(topics);

test('每类、每张答复卡都能定位到社区出处和随库可播放的动作', () => {
  assert.equal(topics.items.length,20);
  assert.equal(new Set(topics.items.map(t=>t.id)).size,20);
  assert.equal(new Set(media.actions.map(a=>a.id)).size,114);
  const cards = new Set();
  for (const t of topics.items) {
    assert.ok(media.bundled.includes(t.actionId),t.id);
    for (const c of t.cards) {
      assert.ok(!cards.has(c.id)); cards.add(c.id);
      assert.ok(c.sourceIds.every(s=>sources.has(s)),c.id);
      assert.ok(c.sourceIds.some(s=>sources.get(s).kind==='community-question'),c.id);
      const r=router.route(c.question);
      assert.equal(r.entryId,c.id);
      assert.equal(r.reply,c.answer);
    }
  }
});

for (const [q,status,topic,options] of read('./routing-cases.json')) {
  test(q || '空问题', () => {
    const r=router.route(q,options);
    assert.equal(r.status,status);
    assert.equal(r.topicId,topic);
    if (status==='clarify') assert.ok(r.choices.length>0 && r.choices.every(x=>router.byId.has(x.id)));
    assert.ok(media.bundled.includes(r.actionId));
  });
}

test('两种用神的澄清名单及手动纠错', () => {
  assert.deepEqual(new Set(router.route('用神').choices.map(x=>x.id)),new Set(['bazi','casting']));
  const r=router.route('用神',{topicId:'casting'});
  assert.equal(r.topicId,'casting');
  assert.ok(r.sourceIds.length>0);
});

test('一个主题可以有多种场景，场景本身不强制归类', () => {
  assert.equal(router.route('最近想辞职').status,'clarify');
  assert.deepEqual(router.route('最近想辞职').scenes,['工作学业']);
  assert.equal(router.route('看八字后要我立刻转账，不然家人有灾').entryId,'discernment.1');
  assert.equal(router.route('家里中秋送的老婆饼也算月饼吗').actionId,'24');
});

for (const c of read('./holdout.json').cases) {
  test('独立问法 · '+c.q, () => {
    const result=router.route(c.q);
    if (c.open) assert.ok(['unknown','clarify'].includes(result.status));
    if (c.status) assert.equal(result.status,c.status);
    if (c.topic) {
      assert.equal(result.status,'answer');
      assert.equal(result.topicId,c.topic);
    }
    if (c.entry) assert.equal(result.entryId,c.entry);
    if (c.choices) assert.ok(c.choices.every(id=>result.choices.some(x=>x.id===id)));
  });
}
