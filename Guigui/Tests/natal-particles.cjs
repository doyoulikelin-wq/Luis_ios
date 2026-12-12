// Run with node --test Tests/natal-particles.cjs from the Xcode project root.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'), path=require('node:path'), vm=require('node:vm');
const app=vm.createContext({});
for(const file of ['CalendarResources/lunar-1.7.7.js','CalendarResources/guigui-calendar.js',
                   'Shape/Resources/taoniq-engine.js','Shape/Resources/natal-particles.js']){
  const name=path.join(__dirname,'..',file);
  vm.runInContext(fs.readFileSync(name,'utf8'),app,{filename:name});
}
const fromPillars=(pillars,xyz=[0,0,0,1,1,1])=>app.NatalParticles.build(xyz,pillars,pillars.map(p=>app.LunarUtil.ZHI_HIDE_GAN[p[1]]));
const aggregate=cloud=>Object.fromEntries(Object.entries(cloud.byElement).map(([e,ids])=>[e,ids.length]));

test('reproduce the birth chart in the screenshot using the calendar, ODE, and displayed particle sources',()=>{
  const civil=[2000,6,19,21,24,0];
  const pillars=Object.values(app.Guiguical.natal(civil,civil));
  assert.deepEqual(pillars,['庚辰','壬午','戊申','癸亥']);
  const {points}=app.FlowExperiment.integrateSync(app.TaoMapper.map(pillars).values,600,90);
  assert.equal(points.length,9001*3);
  const cloud=fromPillars(pillars,points);
  assert.deepEqual(aggregate(cloud),{木:62,火:263,土:612,金:550,水:913});
  assert.equal(cloud.sources.木.visible.length,0);
  assert.deepEqual(Array.from(cloud.sources.木.hidden,s=>[s.pillar,s.symbol,s.branch]),[[0,'乙','辰'],[3,'甲','亥']]);
  assert.deepEqual(Array.from(cloud.spans.filter(s=>s.element==='木'),s=>s.end-s.start+1),[8,12,9,13,8,12]);
  assert.deepEqual(cloud.owners,fromPillars(pillars,points).owners);
  const ids=Object.values(cloud.byElement).flat().sort((a,b)=>a-b);
  assert.deepEqual(ids,Array.from({length:2400},(_,i)=>i));
  for(let i=0;i<2400;i++){
    const sample=(i+.5)/2400*(points.length/3-1), base=3*Math.floor(sample);
    const expected=[0,1,2].map(k=>points[base+k]+(sample%1)*(points[base+3+k]-points[base+k]));
    assert.deepEqual(Array.from(cloud.points[i]),expected);
  }
});

test('all twelve branches keep their visible slot midpoint and allocate 75 of 300 samples to hidden stems',()=>{
  const branches='子丑寅卯辰巳午未申酉戌亥',stems='甲乙丙丁戊己庚辛壬癸';
  for(const [index,branch] of Array.from(branches).entries()){
    const pillar=stems[index%10]+branch;
    const cloud=fromPillars(Array(4).fill(pillar));
    let next=0;
    for(const span of cloud.spans){
      assert.equal(span.start,next);
      assert.ok(span.end>=span.start);
      assert.ok(cloud.owners.slice(span.start,span.end+1).every(e=>e===span.element));
      next=span.end+1;
    }
    assert.equal(next,2400);
    const branchElement=app.LunarUtil.WU_XING_ZHI[branch];
    for(let slot=0;slot<24;slot++){
      for(const offset of [49,50]){
        const id=100*slot+offset, span=cloud.spans.find(s=>s.start<=id&&id<=s.end);
        assert.equal(span.kind,'visible');
        assert.equal(span.symbol,slot%2?branch:pillar[0]);
        assert.equal(cloud.owners[id],slot%2?branchElement:app.LunarUtil.WU_XING_GAN[pillar[0]]);
      }
    }
    const firstBranch=cloud.spans.filter(s=>s.slot===1 && s.kind==='hidden');
    const tally=Object.create(null);
    for(const s of firstBranch) tally[s.symbol]=(tally[s.symbol]||0)+s.end-s.start+1;
    assert.equal(Object.values(tally).reduce((a,b)=>a+b,0),75);
    assert.ok(Math.max(...Object.values(tally))-Math.min(...Object.values(tally))<=1);
  }
});

test('all five elements may be hidden-only; genuinely absent elements receive no star dust',()=>{
  const charts={金:'己卯 丙子 戊午 癸丑',水:'己卯 丁丑 乙丑 丁丑',火:'庚辰 戊寅 壬辰 辛亥',
                木:'庚辰 庚辰 壬辰 庚戌',土:'辛巳 庚寅 庚子 辛巳'};
  for(const [element,text] of Object.entries(charts)){
    const cloud=fromPillars(text.split(' '));
    assert.equal(cloud.sources[element].visible.length,0);
    assert.ok(cloud.sources[element].hidden.length>0);
    assert.ok(cloud.byElement[element].length>0);
  }
  const missingDates={木:[1989,5,9,12,15,0],火:[1985,3,11,0,15,0],土:[1985,1,1,0,15,0],
                      金:[1985,1,3,4,15,0],水:[1986,2,11,4,15,0]};
  for(const [element,civil] of Object.entries(missingDates)){
    const cloud=fromPillars(Object.values(app.Guiguical.natal(civil,civil)));
    assert.equal(cloud.byElement[element].length,0);
    assert.equal(cloud.sources[element].visible.length+cloud.sources[element].hidden.length,0);
    assert.equal(cloud.owners.length,2400);
  }
  for(const hidden of [null,[],[[]],Array(4).fill([]),Array(4).fill(['子'])]){
    assert.equal(app.NatalParticles.build([0,0,0,1,1,1],Array(4).fill('甲子'),hidden),null);
  }
});

test('tilting and shrinking the sky keeps element glyphs clear of the core and other labels',()=>{
  const sky=vm.createContext({Path2D:class {moveTo(){} lineTo(){}}});
  const file=path.join(__dirname,'../Shape/Resources/constellation.js');
  vm.runInContext(fs.readFileSync(file,'utf8'),sky,{filename:file});
  for(const [w,h] of [[375,306],[375,326],[420,461]]){
    for(const tilt of [-.67,0,.67])for(const zoom of [.6,1])for(const degrees of [0,6,36]){
      const chart=sky.Constellation.layout(w,h,degrees*Math.PI/180,tilt,zoom);
      const drawn=[];
      const ctx={
        save(){},restore(){},strokeText(){},measureText(){return {actualBoundingBoxAscent:0,actualBoundingBoxDescent:0};},
        fillText(text,x,y){
          const r=Number(this.font.match(/([\d.]+)px/)[1])/2;
          if('木火土金水'.includes(text)){
            const center=chart.center;
            assert.ok(Math.hypot(x-center.x,y-center.y)>=r+center.r,text+' overlaps the central core');
          }
          for(const other of drawn){
            assert.ok(Math.hypot(x-other.x,y-other.y)>=r+other.r,text+' overlaps '+other.text);
          }
          drawn.push({text,x,y,r});
        }
      };
      sky.Constellation.labels(ctx,chart,{colors:{}});
      assert.equal(drawn.length,15);
    }
  }
});
