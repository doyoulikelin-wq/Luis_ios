const VERSION = 1;
const DECISIONS = new Set(["ok", "issue"]);

function requireValue(valid, message) {
  if (!valid) throw new Error(message);
}

function validId(value) {
  return typeof value === "string" && value.trim().length > 0;
}

function normalizeTimes(values, duration) {
  requireValue(Array.isArray(values) && values.length > 0, "请至少标记一个问题时间。");
  const seconds = Array.from(values, (value) => {
    const decimal = typeof value === "string" && /^(?:\d+(?:\.\d*)?|\.\d+)$/.test(value.trim());
    requireValue(typeof value === "number" || decimal, "时间请填写为十进制秒数。");
    const time = Number(value);
    requireValue(Number.isFinite(time) && time >= 0 && time <= duration, "问题时间超出本片范围。");
    return time;
  });
  return [...new Set(seconds)].sort((a, b) => a - b);
}

export class VideoReview {
  #dataset;
  #clips;
  #records = new Map();
  #phase = "screen";
  #current;

  constructor(datasetId, clips, saved = null) {
    requireValue(validId(datasetId), "缺少视频库版本。");
    requireValue(Array.isArray(clips) && clips.length > 0, "视频清单为空。");
    this.#dataset = datasetId;
    this.#clips = clips.map(({ id, name, duration }) => {
      requireValue(validId(id) && !this.#records.has(id), "视频编号为空或重复。");
      requireValue(Number.isFinite(duration) && duration > 0, "视频时长无效。");
      this.#records.set(id, { decision: null, seconds: [] });
      return { id, name: name ?? id, duration };
    });
    this.#current = this.#clips[0].id;
    if (saved !== null) this.#restore(typeof saved === "string" ? JSON.parse(saved) : saved);
  }

  get phase() { return this.#phase; }
  get currentId() { return this.#current; }

  #record(id) {
    const record = this.#records.get(id);
    requireValue(record, "未找到视频编号。");
    return record;
  }

  decision(id) { return this.#record(id).decision; }
  times(id) { return [...this.#record(id).seconds]; }

  stats() {
    let ok = 0, issues = 0, detailed = 0;
    for (const { decision, seconds } of this.#records.values()) {
      if (decision === "ok") ok++;
      if (decision === "issue") issues++;
      if (seconds.length) detailed++;
    }
    const total = this.#clips.length;
    const screened = ok + issues;
    return { total, screened, ok, issues, detailed, remainingScreen: total - screened, remainingDetail: issues - detailed };
  }

  resume() {
    const unrated = this.#clips.find(({ id }) => this.decision(id) === null);
    if (unrated) {
      this.#phase = "screen";
      this.#current = unrated.id;
      return;
    }
    const needsTime = this.#clips.find(({ id }) => this.decision(id) === "issue" && !this.#record(id).seconds.length);
    this.#phase = needsTime ? "detail" : "done";
    this.#current = needsTime?.id ?? null;
  }

  open(phase, id) {
    const { decision } = this.#record(id);
    if (phase === "screen") {
      const next = this.#clips.find((clip) => this.decision(clip.id) === null);
      requireValue(decision !== null || next?.id === id, "请先审核前面的视频。");
    } else {
      requireValue(phase === "detail" && decision === "issue" && !this.stats().remainingScreen, "该视频还不能标记时间。");
    }
    this.#phase = phase;
    this.#current = id;
  }

  decide(decision) {
    requireValue(this.#phase === "screen" && DECISIONS.has(decision), "请在第一轮选择有无问题。");
    const record = this.#record(this.#current);
    record.decision = decision;
    if (decision === "ok") record.seconds = [];
    this.resume();
  }

  saveTimes(values) {
    requireValue(this.#phase === "detail", "请先进入第二轮。");
    const clip = this.#clips.find(({ id }) => id === this.#current);
    this.#record(clip.id).seconds = normalizeTimes(values, clip.duration);
    this.resume();
  }

  serialize() {
    const records = this.#clips.map(({ id, duration }) => ({ id, duration, ...this.#record(id) }));
    return JSON.stringify({ version: VERSION, datasetId: this.#dataset, phase: this.#phase, currentId: this.#current, records });
  }

  #restore(saved) {
    requireValue(saved?.version === VERSION && saved.datasetId === this.#dataset, "审核存档版本或视频库不匹配。");
    requireValue(Array.isArray(saved.records) && saved.records.length === this.#clips.length, "审核存档中的视频清单不完整。");
    let pendingSeen = false;
    this.#clips.forEach(({ id, duration }, index) => {
      const row = saved.records[index];
      requireValue(row?.id === id && row.duration === duration, "审核存档中的视频顺序、编号或时长已变化。");
      requireValue(row.decision === null || DECISIONS.has(row.decision), "存档含未知审核结论。");
      requireValue(!pendingSeen || row.decision === null, "存档中的首轮审核顺序不连续。");
      if (row.decision === null) pendingSeen = true;
      requireValue(Array.isArray(row.seconds) && (!row.seconds.length || row.decision === "issue"), "时间标记与首轮结论不符。");
      const seconds = row.seconds.length ? normalizeTimes(row.seconds, duration) : [];
      requireValue(seconds.length === row.seconds.length && seconds.every((n, i) => n === row.seconds[i]), "时间记录格式异常。");
      this.#records.set(id, { decision: row.decision, seconds });
    });
    const stats = this.stats();
    requireValue(!stats.remainingScreen || !stats.detailed, "尚未完成首轮，却已有第二轮记录。");
    if (saved.phase === "done") {
      requireValue(saved.currentId === null && !stats.remainingScreen && !stats.remainingDetail, "存档尚未达到完成条件。");
      this.resume();
    } else {
      this.open(saved.phase, saved.currentId);
    }
  }

  exportReport() {
    const items = this.#clips.map((clip) => ({
      ...clip, decision: this.decision(clip.id), seconds: this.times(clip.id),
    }));
    const stats = this.stats();
    return {
      version: VERSION, datasetId: this.#dataset, exportedAt: new Date().toISOString(),
      phase: this.#phase, currentId: this.#current,
      complete: stats.remainingScreen === 0 && stats.remainingDetail === 0,
      stats, items,
    };
  }
}
