const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'), path=require('node:path'), vm=require('node:vm');
const app=vm.createContext({GuiguiOrbitClock:{offsetAt:()=>8*3600000}});
for(const file of ['CalendarResources/lunar-1.7.7.js','Shape/Resources/taoniq-engine.js','Shape/Resources/core-ripple.js']){
  const name=path.join(__dirname,'..',file);
  vm.runInContext(fs.readFileSync(name,'utf8'),app,{filename:name});
}
const chart=app.TaoModel.chart({birth:'2000-01-01T12:00',gender:'male'});
const other=app.TaoModel.chart({birth:'2005-12-25T08:00',gender:'female'});
const at=time=>Date.parse('2024-07-18T'+time+'+08:00');

const {sample}=app.CoreRipple;

test('year through hour each reproduce their isolated orbit, excluding dayun',()=>{
  const epochMs=at('21:00');
  for(let index=0;index<4;index++){
    const enabled=[0,1,2,3,4].map(i=>i===index+1);
    const ref=app.TaoModel.evaluate({chart,epochMs,enabled});
    const expected=app.FlowExperiment.integrateSync(ref.params,600,90).points;
    const {pillar,points}=sample(chart,epochMs,index);
    assert.equal(pillar,ref.temporal.flowPillars[index]);
    assert.equal(points.length,9001*3);
    assert.ok(expected.every((x,i)=>Number.isFinite(x) && x===points[i]));
  }
});

test('the hour turns at 21 and the civil day turns with the late Zi hour at 23',()=>{
  const pair=time=>[2,3].map(i=>sample(chart,at(time),i).pillar);
  assert.deepEqual(pair('20:59:59'),['癸未','壬戌']);
  assert.deepEqual(pair('21:00'),['癸未','癸亥']);
  assert.deepEqual(pair('22:59:59'),['癸未','癸亥']);
  assert.deepEqual(pair('23:00'),['甲申','甲子']);
});

test('only day and hour drive the same natal disagreement rank in every view',()=>{
  // Independent counts from 720 consecutive two-hour slots starting at
  // 2024-07-18 00:00 UTC+8. Each tie (including this slot) counts as half.
  for(const [time,day,hour,below,tied] of [
    ['20:59:59','癸未','壬戌',43,1],
    ['21:00','癸未','癸亥',376,1],
    ['23:00','甲申','甲子',137,1]
  ]){
    for(const index of [0,1,2,3]){
      const slot=sample(other,at(time),index);
      assert.deepEqual([slot.day,slot.hour],[day,hour]);
      assert.equal(slot.rank,(below+tied/2)/720);
    }
  }
  // Changing the owner changes the reference distribution too.
  assert.equal(sample(chart,at('21:00'),2).rank,27.5/720);
  assert.equal(sample(other,at('21:00'),2).rank,376.5/720);
});

test('successive hours resolve on the studio chart without reordering distinct opposition scores',()=>{
  const pillars=['庚辰','戊子','甲寅','己巳'];
  const ranks=app.CoreRipple.rankCycle(pillars);
  const channels=Array.from({length:60},(_,i)=>app.BaziEncodingV05.rawChannels8(pillars,[i,i,i,i])[0]);
  const baseline=[];
  assert.equal(ranks.length,720);
  for(let i=0;i<720;i++){
    const day=channels[Math.floor(i/12)], hour=channels[i%60];
    const score=day.reduce((n,d,j)=>n+(d*hour[j]<0?Math.min(d*d,hour[j]**2):0),0);
    baseline.push({score,rank:ranks[i]});
    assert.notEqual(Math.round(1000*ranks[i]),Math.round(1000*ranks[(i+1)%720]),'slot '+i);
  }
  baseline.sort((a,b)=>a.rank-b.rank);
  for(let i=1;i<720;i++) assert.ok(baseline[i].score>=baseline[i-1].score-1e-9);
  assert.deepEqual(Array.from(ranks.slice(37,39),r=>Math.round(1000*r)/10),[50.1,49.5]);
});

test('clarity uses Chinese tenths of the complement for every rank',()=>{
  const {clarityText}=app.CoreRipple;
  assert.equal(clarityText(0.86),'清一成');
  assert.equal(clarityText(0.14),'清九成');
  assert.equal(clarityText(0.16),'清八成');
  assert.equal(clarityText(0.25),'清八成');
  assert.equal(clarityText(0.976),'清不足一成');
  const grades=['不足一',...'一二三四五六七八九十'];
  for(let n=0;n<=1440;n++) {
    assert.equal(clarityText(n/1440),'清'+grades[Math.round((1440-n)/144)]+'成');
  }
});

test('the upper third suggests stillness before rounding for display',()=>{
  const {settle}=app.CoreRipple;
  assert.equal(settle(959/1440),false);
  assert.equal(settle(2/3),true);
  assert.equal(settle(sample(other,at('16:00'),2).rank),true);
  assert.equal(settle(sample(other,at('20:00'),2).rank),false);
});

test('only grains are drawn, brighter when calm and lifting farther at higher strength',()=>{
  const points=sample(chart,at('21:00'),3).points;
  let frame, tick;
  const noop=()=>{};
  const star={getContext:()=>({fillRect:noop,createRadialGradient:()=>({addColorStop:noop})})};
  const ctx={
    setTransform:noop,save:noop,restore:noop,translate:noop,
    clearRect(){frame={x:[],y:[],light:0}},
    stroke(){assert.fail('visible orbit line')},
    fillRect(){assert.fail('visible background glow')},
    drawImage(image,x,y,d){
      assert.equal(image,star);
      frame.light+=this.globalAlpha;
      frame.x.push(x+d/2); frame.y.push(y+d/2);
    }
  };
  const canvas={clientWidth:420,clientHeight:420,getContext:()=>ctx};
  Object.assign(app,{
    document:{createElement:()=>star,addEventListener:noop},devicePixelRatio:1,
    matchMedia:()=>({matches:false,addEventListener:noop}),ResizeObserver:class{observe(){}},
    requestAnimationFrame:fn=>{tick=fn},cancelAnimationFrame:noop
  });
  const show=app.CoreRipple.orbit(canvas);
  function render(rank){
    show({points,rank});
    const first=frame;
    tick(100); tick(160);
    const travel=frame.x.reduce((sum,x,i)=>sum+Math.abs(x-first.x[i]),0);
    return {...first,travel};
  }
  const low=render(0),mid=render(.5),high=render(1);
  assert.ok(low.travel>mid.travel && mid.travel>high.travel && high.travel>0);
  assert.ok(low.light>mid.light && mid.light>high.light);
  assert.equal(low.x.length,5400);
  // Compare at t=0, before different flow speeds move the grains along the orbit.
  for(const other of [mid,high]){
    assert.ok(other.x.length===low.x.length && other.x.every((x,i)=>Math.abs(x-low.x[i])<1e-8));
  }
  const dy=high.y.map((y,i)=>y-low.y[i]);
  assert.ok(Math.min(...dy)<-1 && Math.max(...dy)>1);
  const lift=shot=>shot.y.reduce((sum,y,i)=>sum+Math.abs(y-low.y[i]),0);
  assert.ok(lift(mid)>0 && lift(high)>lift(mid));
});

test('widget uses the same day path and hourly guidance as the home screen at both cutovers',()=>{
  const times=['20:59:59','21:00','22:59:59','23:00'].map(at);
  const plan=app.CoreRipple.widgetSchedule(other.input,times);
  assert.equal(plan.paths.length,2);
  assert.deepEqual(Array.from(plan.slots,s=>s.path),[0,0,0,1]);
  for(let i=0;i<times.length;i++) {
    const expected=sample(other,times[i],2);
    const slot=plan.slots[i];
    assert.equal(slot.rank,expected.rank);
    assert.equal(slot.settle,app.CoreRipple.settle(expected.rank));
    assert.equal(plan.paths[slot.path].length,5403);
  }
  assert.notDeepEqual(plan.paths[0],plan.paths[1]);
});
