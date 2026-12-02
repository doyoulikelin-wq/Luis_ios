import assert from "node:assert/strict";
import test from "node:test";
import { VideoReview } from "../app/video-review-state.js";

const version = "catalog-sha-1";
const clips = [
  { id: "01", name: "待机", duration: 5 },
  { id: "02", duration: 4.5 },
  { id: "93", name: "开心跃动", duration: 130 / 24 },
];

function review(saved = null) { return new VideoReview(version, clips, saved); }

test("第一轮按清单播放，第二轮只定位有问题的视频，包括 0 秒和多个问题点", () => {
  const r = review();
  assert.deepEqual([r.phase, r.currentId], ["screen", "01"]);
  assert.equal(r.decision("01"), null);
  r.decide("issue");
  assert.equal(r.currentId, "02");
  assert.throws(() => r.open("detail", "01"));
  r.decide("ok");
  assert.equal(r.currentId, "93");
  r.decide("issue");
  assert.deepEqual([r.phase, r.currentId], ["detail", "01"]);
  r.saveTimes([5, 0, "2.4", "2.40"]);
  assert.deepEqual(r.times("01"), [0, 2.4, 5]);
  assert.deepEqual([r.phase, r.currentId], ["detail", "93"]);
  r.saveTimes(["4.5417"]);
  assert.deepEqual([r.phase, r.currentId], ["done", null]);
  assert.deepEqual(r.stats(), { total: 3, screened: 3, ok: 1, issues: 2, detailed: 2, remainingScreen: 0, remainingDetail: 0 });
  const report = r.exportReport();
  assert.equal(report.complete, true);
  assert.deepEqual(report.items.map(({ id, decision, seconds }) => [id, decision, seconds]), [
    ["01", "issue", [0, 2.4, 5]], ["02", "ok", []], ["93", "issue", [4.5417]],
  ]);
});

test("全部正常直接完成，重新分类时可以再进入第二轮", () => {
  const r = review();
  clips.forEach(() => r.decide("ok"));
  assert.equal(r.phase, "done");
  r.open("screen", "02");
  r.decide("issue");
  assert.deepEqual([r.phase, r.currentId], ["detail", "02"]);
  const restored = review(r.serialize());
  restored.saveTimes([1.04]);
  restored.open("detail", "02");
  restored.saveTimes([2.71]);
  assert.deepEqual(restored.times("02"), [2.71]);
  restored.open("screen", "02");
  restored.decide("ok");
  assert.deepEqual(restored.times("02"), []);
  assert.equal(restored.phase, "done");
  assert.throws(() => restored.open("detail", "02"));
});

test("无效时间不改变结论或进入下一条", () => {
  const r = review();
  r.decide("ok"); r.decide("issue"); r.decide("ok");
  for (const input of [null, [], [5], [-0.1], [""], [Infinity], [NaN], [null], [false], ["0xff"], ["1e-3"], new Array(1)]) {
    assert.throws(() => r.saveTimes(input));
    assert.equal(r.currentId, "02");
    assert.equal(r.stats().detailed, 0);
  }
  r.saveTimes(["4.5"]);
  assert.equal(r.phase, "done");
});

test("刷新恢复审核位置，回改已完成条目时保留其历史秒数，部分导出保留 null", () => {
  const r = review();
  assert.throws(() => r.open("screen", "93"));
  r.decide("issue");
  r.open("screen", "01");
  const restored = review(r.serialize());
  assert.deepEqual([restored.phase, restored.currentId], ["screen", "01"]);
  restored.decide("issue");
  assert.equal(restored.currentId, "02");
  let report = restored.exportReport();
  assert.equal(report.complete, false);
  assert.deepEqual(report.items.map((item) => item.decision), ["issue", null, null]);
  restored.decide("ok"); restored.decide("issue");
  restored.saveTimes([0]); restored.saveTimes([2]);
  const second = review(restored.serialize());
  assert.equal(second.phase, "done");
  second.open("screen", "01"); second.decide("issue");
  assert.deepEqual(second.times("01"), [0]);
  report = second.exportReport();
  report.items[0].seconds.push(999);
  assert.deepEqual(second.times("01"), [0]);
});

test("不兼容的素材、版本、次序和越界/越阶段记录都会被拒绝", () => {
  const saved = review().serialize();
  assert.throws(() => new VideoReview("other-catalog", clips, saved));
  assert.throws(() => new VideoReview(version, [...clips].reverse(), saved));
  assert.throws(() => new VideoReview(version, clips.map((c) => ({ ...c, duration: c.duration + .25 })), saved));
  const invalidEdits = [
    (s) => { s.version = 999; },
    (s) => { s.phase = "done"; s.currentId = null; },
    (s) => { s.phase = "detail"; },
    (s) => { s.currentId = "93"; },
    (s) => { s.records[2].decision = "ok"; },
    (s) => { s.records[0].decision = "wrong"; },
    (s) => { s.records[0].seconds = [0]; },
    (s) => { s.records[0].decision = "issue"; s.records[0].seconds = [0]; },
    (s) => { s.records[0].decision = "issue"; s.records[0].seconds = [6]; },
  ];
  for (const edit of invalidEdits) {
    const bad = JSON.parse(saved);
    edit(bad);
    assert.throws(() => review(bad));
  }
  assert.throws(() => review("broken JSON"));
  assert.throws(() => new VideoReview(version, [clips[0], clips[0]]));
});
