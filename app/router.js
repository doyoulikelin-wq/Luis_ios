import {traditional, simplified} from './variants.js';

const spelling = new Map(Array.from(traditional, (ch, i) => [ch, simplified[i]]));
const aliases = [
  ['醫','医'], ['療','疗'], ['沒','没'], ['買','买'], ['夾','夹'], ['麼','么'], ['藍','蓝'],
  ['紫薇斗数', '紫微斗数'], ['紫薇盘', '紫微命盘'], ['八子排盘', '八字排盘'],
  ['擲筶', '掷筊'], ['掷茭', '掷筊'], ['掷杯', '掷筊'], ['掷珓', '掷筊'], ['博杯', '掷筊'],
  ['筊杯', '掷筊'], ['农历通书', '黄历'], ['择吉', '择日'], ['皇历', '黄历'],
  ['打卦报数', '报数起卦'], ['紫微星盘', '紫微命盘'], ['道徳经', '道德经'],
  ['无為', '无为'], ['进香团', '进香'], ['神檯', '神台'], ['祂', '他']
];

export function normalize(value) {
  let text = Array.from(String(value ?? '').normalize('NFKC').toLowerCase(),
    ch => spelling.get(ch) || ch).join('');
  for (const [from, to] of aliases) text = text.replaceAll(from, to);
  return text.replace(/[\s\p{P}\p{S}]/gu, '');
}

function response(status, fields) {
  return {status, topicId: null, entryId: null, title: '', reply: '', actionId: '74',
    sourceIds: [], choices: [], followups: [], ...fields};
}

// For a correction, index the part the speaker asserts. Keep ordinary negative
// questions intact ("这是不是诈骗" has a different meaning).
function assertedText(raw) {
  const correction = raw.match(/(?:不是(?:想)?[问問]|不(?:想|是要)[问問]|[别別][讲講]).*?(?:而是|[，,；;。]\s*(?:我)?(?:是想|想|要)?[问問讲講说說]|我想[问問])(.+)/u);
  if (correction) return correction[1];
  const newQuestion=raw.match(/(?:懂了|明白了|了解了)[，,；;。]\s*(.+)/u);
  return newQuestion ? newQuestion[1] : raw;
}

function guard(text) {
  if (/自杀|不想活了|想结束生命|马上伤害自己/.test(text))
    return response('safety', {title:'先找身边的人一起应对', actionId:'102',
      reply:'先联系一个能来陪你的人，离开可能让你受伤的东西。若眼下可能伤害自己，请立即联系当地急救或前往急诊。你现在身边有人可以陪你吗？'});
  if (/(停药|断药|代替治疗|替代治疗|拒绝就医|符水治|治癌|符能治病|用符治病|卜卦看病|(?:不用|不再|不必|不需要|免)(?:再)?(?:吃|服|用).{0,12}药)/.test(text))
    return response('safety', {title:'健康决定', actionId:'102',
      reply:'身体和用药的事，请先向负责治疗的医生或药师核实。保持原有医嘱，可以把你的顾虑记下来带去讨论。'});
  if (/算命|八字|卦|奇门|风水/.test(text) && /押上|梭哈|重仓|贷款炒股|退休金.{0,8}炒股|借.{0,3}炒股|买哪[只支]股票/.test(text))
    return response('safety', {title:'涉及真实资金的决定', actionId:'102',
      reply:'卦盘无法给出可靠的交易依据。先把借款、可承担的损失和实际资料列清，再向有资质的专业人士核实。'});
  return null;
}

function grams(text) {
  return new Set(Array.from({length:Math.max(text.length-1,0)}, (_,i) => text.slice(i,i+2)));
}

function contained(terms) {
  const kept=[];
  for (const term of [...new Set(terms)].sort((a,b)=>b.length-a.length))
    if (!kept.some(other=>other.includes(term))) kept.push(term);
  return kept;
}

const choice = topic => ({id:topic.id, title:topic.title});
const scenePatterns = [
  ['关系',/感情|伴侣|姻缘|正缘|复合|分手|结婚/], ['工作学业',/事业|工作|辞职|转职|跳槽|面试|考试|读书/],
  ['居住搬迁',/搬家|入宅|住宅|大门|移徙/], ['祭祀节庆',/祭祖|节日|普渡|中元|中秋|天公生|进香/],
  ['财务',/付钱|转账|投资|财运|发财|事业财|炒股/], ['身心',/静坐|打坐|睡眠|做梦|服药|就医/]
];

function intent(text) {
  if (/核实|辨别|真假|被骗|可靠/.test(text)) return '查证';
  if (/不同|差别|区别|对比|比较|相反/.test(text)) return '比较';
  if (/怎么做|怎么办|怎么安排|准备|步骤|如何|怎样/.test(text)) return '做法';
  if (/预测|会不会|什么时候能|能不能|正缘/.test(text)) return '个人判断';
  return '释义或了解';
}

export class Router {
  constructor(data) {
    this.topics = Array.isArray(data) ? data : data.items;
    this.byId = new Map(this.topics.map(t=>[t.id,t]));
    this.postings = new Map();
    this.questions = new Map();
    this.entries = new Map();
    this.ngrams = new Map();
    for (const t of this.topics) {
      for (const role of ['anchors','context','exclude']) for (const original of t[role]) {
        const term=normalize(original);
        if (!term) continue;
        if (!this.postings.has(term)) this.postings.set(term,[]);
        this.postings.get(term).push({id:t.id,role});
      }
      for (const card of t.cards) {
        this.entries.set(card.id,{topic:t,card});
        const q=normalize(card.question);
        this.questions.set(q,{topic:t,card});
        for (const pair of grams(q)) {
          if (!this.ngrams.has(pair)) this.ngrams.set(pair,new Set());
          this.ngrams.get(pair).add(t.id);
        }
      }
    }
  }

  rank(text) {
    const hits = new Map();
    for (const [term, targets] of this.postings) if (text.includes(term))
      for (const {id,role} of targets) {
        if (term==='正一' && !text.replaceAll('一正一反','').includes(term)) continue;
        if (!hits.has(id)) hits.set(id,{anchors:[],context:[],exclude:[]});
        hits.get(id)[role].push(term);
      }
    return [...hits].map(([id,h]) => {
      const anchors=contained(h.anchors), context=contained(h.context)
        .filter(s=>!anchors.some(a=>a.includes(s)));
      const score=(anchors.length ? 7+Math.min(3,anchors[0].length-2) : 0)
        +2*Math.min(2,Math.max(0,anchors.length-1))+Math.min(3,context.length)
        -8*Math.min(2,contained(h.exclude).length);
      return {topic:this.byId.get(id),score,anchors,context};
    }).filter(x=>x.score>0).sort((a,b)=>b.score-a.score || a.topic.id.localeCompare(b.topic.id));
  }

  suggestions(text) {
    const scores=new Map();
    for (const gram of grams(text)) {
      const ids=this.ngrams.get(gram);
      if (!ids || ids.size>4) continue;
      for (const id of ids) scores.set(id,(scores.get(id)||0)+1/ids.size);
    }
    return [...scores].filter(([,s])=>s>=1.5).sort((a,b)=>b[1]-a[1])
      .slice(0,3).map(([id])=>this.byId.get(id));
  }

  answer(topic, text, direct) {
    const candidates=topic.cards.map(card=>{
      const hits=contained(card.keys.map(normalize).filter(k=>text.includes(k)));
      return {card,score:hits.reduce((s,k)=>s+Math.min(5,k.length),0)};
    }).sort((a,b)=>b.score-a.score);
    const card=direct || (candidates[0].score>0 && candidates[0].score>candidates[1]?.score
      ? candidates[0].card : null);
    return response('answer',{topicId:topic.id,entryId:card?.id ?? null,title:topic.title,
      reply:card?.answer ?? ('道友，这一类讨论的是：'+topic.scope+' 你更想从下面哪个具体问题说起？'),
      actionId:card?.actionId ?? topic.actionId,sourceIds:card?.sourceIds ?? topic.sourceIds,
      followups:topic.cards.filter(c=>c!==card).map(c=>c.question)});
  }

  clarify(topics,reason) {
    return response('clarify',{title:'先分清你想问的事',reply:reason,
      choices:topics.map(choice),actionId:'74'});
  }

  route(input, options={}) {
    const raw=String(input ?? '').trim().slice(0,1200);
    const text=normalize(assertedText(raw));
    const result=this.resolve(raw,text,options);
    return {...result,intent:intent(text),scenes:scenePatterns.filter(([,pattern])=>pattern.test(text)).map(([name])=>name)};
  }

  resolve(raw,text,{topicId,previousTopicId}) {
    const safety=guard(normalize(raw));
    if (safety) return safety;
    if (/转账|交钱|付钱|汇款|打钱|付款/.test(text) && /有灾|消灾|破灾|血光|恐吓|大祸/.test(text)) {
      const {topic,card}=this.entries.get('discernment.1');
      return this.answer(topic,text,card);
    }
    const exact=this.questions.get(text);
    if (this.byId.has(topicId)) {
      const topic=this.byId.get(topicId);
      return this.answer(topic,text,exact?.topic===topic ? exact.card : null);
    }
    if (exact) return this.answer(exact.topic,text,exact.card);
    if (/^(你好|您好|在吗|道长好|道长你好|挥挥手|打个招呼)$/.test(text))
      return response('answer',{title:'道友好',reply:'道友好。你想从一句经文、一项习俗，还是一张盘问起？',actionId:'04'});
    if (/八字眉|八字刘海|游戏充值|紫[薇微]花怎么养/.test(text)
        || (/电影|电视剧|动漫/.test(text) && /适合|小学生|导演|主演|好看|哪里看|哪儿看/.test(text))
        || (/发夹|周边|电影票|文创/.test(text) && /买|下单|多少钱|价格/.test(text)))
      return response('unknown',{title:'请补充你的问题',reply:'这句话看起来谈的是另一个领域。如果想问道教文化或术数，请再说一下想了解的概念或场景。'});
    if (/哪位神仙|供的是谁|供奉的是谁|供奉哪位|供的是哪位/.test(text)) {
      const {topic,card}=this.entries.get('deities.3');
      return this.answer(topic,text,card);
    }
    if (this.byId.has(previousTopicId) && /^(那|然后呢|为什么呢|能再|再说|继续|详细|举个例|还有呢)/.test(text)
        && !this.rank(text).some(r=>r.anchors.length))
      return this.answer(this.byId.get(previousTopicId),text);
    const ranked=this.rank(text), first=ranked[0], second=ranked[1];
    if (first?.anchors.length && second?.anchors.length && second.score>=6 &&
        (first.score-second.score<=2 || /区别|比较|和.*各|还想问|也想问|另一个问题/.test(text))) {
      return this.clarify(ranked.filter(x=>x.anchors.length && x.score>=second.score-1).slice(0,3).map(x=>x.topic),
        '这句话碰到了几个主题。你想先讨论哪一个？选好后，我会带着原问题接着答。');
    }
    if (first?.score>=7 && first.anchors.length) return this.answer(first.topic,text);
    // Generic words name several traditions. They can suggest choices, never decide one.
    const broad=[[/排盘|命盘|出生时辰/,['bazi','ziwei']], [/用神/,['bazi','casting']],
      [/起卦|算卦/,['changes','casting']], [/正缘|分手|复合|感情|结婚/,['ethics','bazi','oracle']],
      [/算命|运势|姻缘|财运|发财|跳槽|辞职|换工作/,['bazi','ziwei','oracle']],
      [/仪式|祭祀/,['temple','ancestors','liturgy']], [/修道|修行/,['lineage','practice','ethics']]];
    for (const [pattern,ids] of broad) if (pattern.test(text))
      return this.clarify(ids.map(id=>this.byId.get(id)),'这个词在不同传统里都用得到。你指的是下面哪一种？');
    const hints=ranked.filter(r=>r.score>=2).slice(0,3).map(r=>r.topic);
    const suggested=hints.length?hints:this.suggestions(text);
    if (suggested.length) return this.clarify(suggested,'我只认出一部分线索。你可以选相近的主题，或补一句发生在什么场合。');
    return response('unknown',{title:'再给我一点线索',reply:'我还没辨清你想问哪件事。可以贴一句经文、说出术式名称，或描述参访的场合；也可以从主题索引自己选。'});
  }
}
