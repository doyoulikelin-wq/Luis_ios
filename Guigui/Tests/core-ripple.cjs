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

test('midrank includes half of ties and follows the natal chart across switches',()=>{
  // Among 60 raw channel norms, 癸亥 has 27 lower and 2 tied for the
  // first chart, 40 lower and 2 tied for the second. 甲子 has 52 lower and 1 tied.
  const rank=(c,time)=>sample(c,at(time),3).rank;
  assert.equal(rank(chart,'21:00'),28/60);
  assert.equal(rank(other,'21:00'),41/60);
  assert.equal(rank(chart,'21:00'),28/60);
  assert.equal(rank(chart,'23:00'),52.5/60);
});

test('pulse labels follow the visual amplitude on both sides of the rank cutoffs',()=>{
  const {band}=app.CoreRipple;
  // Actual midranks occur in 1/120 steps. 86/120 and 87/120 straddle
  // the visible pulse threshold, which lies above the upper tercile.
  assert.deepEqual([0,40,41,80,86,87,120].map(step=>band(step/120)),[0,0,1,1,1,2,2]);
});
