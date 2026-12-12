/* Element glyphs are sampled from local glyph masks. No font or sprite requests. */
(() => {
  'use strict';
  const order=['火','土','金','水','木'];
  const tau=Math.PI*2;
  const clamp=(v,a,b)=>Math.max(a,Math.min(b,v));
  const mix=(a,b,t)=>a+(b-a)*t;
  const rand=(i,s)=>{
    let a=Math.imul(i+713,0x9e3779b1)^Math.imul(s+643,0x85ebca6b);
    a=Math.imul(a^(a>>>16),0xc2b2ae35);
    return ((a^(a>>>13))>>>0)/4294967296;
  };
  function sampledPath(at,segments){
    const route=new Path2D(),start=at(0);
    route.moveTo(start.x,start.y);
    for(let i=1;i<=segments;i++){const p=at(i/segments);route.lineTo(p.x,p.y);}
    return route;
  }
  function layout(w,h,rotation=0,tilt=0,zoom=1){
    const x=w*.5, y=h*.511;
    const orbitRadius=Math.min(w*.375,h*.365)*zoom;
    const r=orbitRadius*.335, centerR=orbitRadius*.52;
    const shortSide=Math.min(w,h);
    const labelSize=Math.min(clamp(shortSide*.082,26,40),shortSide*.11)*clamp(Math.sqrt(zoom),.82,1.24);
    // Keep every glyph inside the fitted view as the lowest node changes.
    // Beyond fit, expand this boundary with the camera so magnified content can leave the frame.
    const labelInset=labelSize*.70+2;
    const overscan=Math.max(0,zoom-1)*Math.max(w,h);
    const sinTilt=Math.sin(tilt),cosTilt=Math.cos(tilt);
    function orbitAt(angle){
      const s=Math.sin(angle),depth=1/(1-.22*sinTilt*s);
      return {x:x+orbitRadius*Math.cos(angle)*depth,y:y+orbitRadius*s*cosTilt*depth,depth};
    }
    const center={x,y,r:centerR};
    const nodes={};
    order.forEach((el,i)=>{
      const angle=i*tau/5-Math.PI/2+rotation;
      const p=orbitAt(angle),size=r*p.depth;
      const labelX=clamp(p.x,labelInset-overscan,w-labelInset+overscan);
      const labelY=clamp(p.y+size*.69+labelSize*.30,labelInset-overscan,h-labelInset+overscan);
      nodes[el]={x:p.x,y:p.y,r:size,angle,labelX,labelY,labelSize};
    });
    return {w,h,order,nodes,center,orbitRadius,orbitAt,ring:sampledPath(t=>orbitAt(t*tau),128)};
  }
  // Cache a transparent particle atlas for each Han character. The texture is
  // oversampled so its grains survive Ctrl+wheel, high-DPI screens and scaling.
  const shapes=new Map(), glyphCache=new Map();
  const maskWidth=128;
  function glyphShape(character){
    let samples=shapes.get(character);if(samples)return samples;
    const size=maskWidth,c=document.createElement('canvas');c.width=c.height=size;
    const g=c.getContext('2d',{willReadFrequently:true});
    g.font='800 106px "PingFang SC","Hiragino Sans GB","Microsoft YaHei","Noto Sans CJK SC",sans-serif';
    g.textAlign='left';g.textBaseline='alphabetic';
    const m=g.measureText(character),l=m.actualBoundingBoxLeft,r=m.actualBoundingBoxRight;
    const up=m.actualBoundingBoxAscent,down=m.actualBoundingBoxDescent;
    g.fillText(character,(size+l-r)*.5,(size+up-down)*.5);
    const a=g.getImageData(0,0,size,size).data;
    samples=[];
    let id=0;
    for(let iy=0;iy<42;iy++){
      for(let ix=0;ix<40;ix++){
        const x=3+(ix+((iy%2)*.46)+(rand(id,1)-.5)*.29)*3.03;
        const y=3+iy*2.9+(rand(id,2)-.5)*.80;
        const opacity=a[(Math.floor(y)*size+Math.floor(x))*4+3]/255;
        if(opacity>.22)samples.push({x,y,r:1.08+rand(id,3)*.56,b:rand(id,4),alpha:.77+.23*opacity});
        id++;
      }
    }
    shapes.set(character,samples);return samples;
  }
  function tinted(hex,ratio){
    const s=/^#[\da-f]{6}$/i.test(hex)?hex:'#c8e6ec';
    const v=parseInt(s.slice(1),16);
    return 'rgb('+[v>>>16,v>>>8&255,v&255].map(e=>Math.round(mix(e,255,ratio))).join(',')+')';
  }
  function makeGlyph(character,color){
    const samples=glyphShape(character);
    const sprite=document.createElement('canvas');sprite.width=sprite.height=maskWidth;
    const ctx=sprite.getContext('2d');
    // Only particle silhouettes are drawn. A low-luminance rear scatter separates
    // the letter from a bright cloud without adding a rectangular or round plaque.
    const colors=[tinted(color,.19),tinted(color,.38),tinted(color,.68)];
    for(const p of samples){
      ctx.globalAlpha=p.alpha*.55;ctx.fillStyle='#06121a';
      ctx.beginPath();ctx.arc(p.x+.7,p.y+1.3,p.r+1.12,0,tau);ctx.fill();
    }
    for(const p of samples){
      ctx.globalAlpha=p.alpha;ctx.fillStyle=colors[Math.min(2,Math.floor(p.b*3))];
      ctx.beginPath();ctx.arc(p.x,p.y,p.r,0,tau);ctx.fill();
    }
    return {sprite,glints:samples.filter(p=>p.b>.969).slice(0,13)};
  }
  function glyph(ctx,text,x,y,size,color,time=0,opacity=1){
    if(!text||size<3||opacity<=0)return;
    const key=text+color;let tile=glyphCache.get(key);
    if(!tile){
      if(glyphCache.size>=72)glyphCache.clear();
      tile=makeGlyph(text,color);glyphCache.set(key,tile);
    }
    const box=size*1.28, scale=box/maskWidth;
    const left=x-box/2,top=y-box/2;
    ctx.save();ctx.globalAlpha*=clamp(opacity,0,1);
    ctx.drawImage(tile.sprite,left,top,box,box);
    const inherited=ctx.globalAlpha;
    ctx.fillStyle=tinted(color,.82);
    for(let i=0;i<tile.glints.length;i++){
      const p=tile.glints[i],burst=.5+.5*Math.cos(time*1.43+i*2.6);
      ctx.globalAlpha=inherited*(.17+.70*burst**4);
      ctx.beginPath();ctx.arc(left+p.x*scale,top+p.y*scale,Math.max(.39,p.r*scale*1.24),0,tau);ctx.fill();
    }
    ctx.restore();
  }
  const pathCache=new WeakMap();
  function relationPaths(chart){
    let tracks=pathCache.get(chart);if(tracks)return tracks;
    tracks=[];
    const {orbitRadius,orbitAt}=chart;
    if(!(orbitRadius>0))return tracks;
    for(const offset of [2,1]){
      for(const [i,from] of order.entries()){
        const to=order[(i+offset)%5],a=chart.nodes[from],c=chart.nodes[to];
        const inner=offset===2;
        let at,heading,route;
        if(inner){
          const dx=c.x-a.x,dy=c.y-a.y,distance=Math.hypot(dx,dy);
          const start=a.r*.60/distance,end=1-c.r*.60/distance;
          const dir={x:dx/distance,y:dy/distance};
          at=t=>{
            const u=mix(start,end,t);
            return {x:a.x+dx*u,y:a.y+dy*u};
          };
          heading=()=>dir;
          route=sampledPath(at,1);
        }else{
          // Rails, arrowheads and meteors sample the same projected orbit.
          const trim=2*Math.asin(a.r*.49/(2*orbitRadius));
          const start=a.angle+trim,end=a.angle+tau/5-trim;
          const angle=t=>mix(start,end,t);
          at=t=>orbitAt(angle(t));
          heading=t=>{
            const p=at(t),q=at(t+.001),dx=q.x-p.x,dy=q.y-p.y,len=Math.hypot(dx,dy);
            return {x:dx/len,y:dy/len};
          };
          route=sampledPath(at,28);
        }
        tracks.push({from,to,inner,at,heading,route,i});
      }
    }
    pathCache.set(chart,tracks);return tracks;
  }
  const annotationCache=new WeakMap();
  function annotations(chart){
    let result=annotationCache.get(chart);
    if(result)return result;
    const size=clamp(chart.orbitRadius*.095,13,19);
    const tracks=relationPaths(chart);
    const samples=tracks.map(track=>Array.from({length:25},(_,i)=>track.at(i/24)));
    result=[];
    const distance=(a,b)=>Math.hypot(a.x-b.x,a.y-b.y);
    // Pick a point on the actual orbit or chord, away from crossings, arrowheads and glyphs.
    // The placements depend only on layout so they stay put while the particles move.
    for(const [i,track] of tracks.entries()){
      const candidates=track.inner?[.18,.22,.14,.26,.12,.76,.80,.84,.72,.87]:[.5,.43,.57,.36,.64];
      let point,best=-Infinity;
      for(const [rank,t] of candidates.entries()){
        const p=track.at(t),center=chart.center;
        let room=distance(p,center)-center.r*.94;
        for(const n of Object.values(chart.nodes)){
          room=Math.min(room,distance(p,n)-n.r*.85,
            Math.hypot(p.x-n.labelX,p.y-n.labelY)-n.labelSize*.56);
        }
        for(const entry of result)room=Math.min(room,distance(p,entry.point)-size);
        for(const [j,other] of samples.entries()){
          if(j!==i)for(const q of other)room=Math.min(room,distance(p,q));
        }
        const score=Math.min(room,size*1.48)-rank*.26;
        if(score>best){point=p;best=score;}
      }
      result.push({track,point,size});
    }
    annotationCache.set(chart,result);
    return result;
  }
  function writeRelations(ctx,chart,colors,active,hits,opacity){
    ctx.save();
    ctx.textAlign='center';ctx.textBaseline='middle';ctx.lineJoin='round';
    for(const {track,point,size} of annotations(chart)){
      const hot=active&&hits.some(hit=>hit.from===track.from&&hit.to===track.to);
      const text=track.inner?'克':'生';
      ctx.font=(hot?'700 ':'600 ')+size+'px "PingFang SC","Microsoft YaHei",sans-serif';
      ctx.strokeStyle='#10202d';ctx.lineWidth=clamp(size*.29,3,5);
      ctx.globalAlpha=opacity;ctx.strokeText(text,point.x,point.y);
      ctx.fillStyle=tinted(colors[track.from],hot?.79:.66);
      ctx.globalAlpha=opacity*(hot?1:active?.69:.94);
      ctx.fillText(text,point.x,point.y);
    }
    ctx.restore();
  }
  function arrow(ctx,p,dir,size,color,alpha){
    if(alpha<=0)return;
    ctx.globalAlpha=alpha;ctx.fillStyle=color;ctx.beginPath();
    const wing=size*.42;
    ctx.moveTo(p.x,p.y);
    ctx.lineTo(p.x-dir.x*size-dir.y*wing,p.y-dir.y*size+dir.x*wing);
    ctx.lineTo(p.x-dir.x*size+dir.y*wing,p.y-dir.y*size-dir.x*wing);
    ctx.closePath();ctx.fill();
  }
  function meteor(ctx,track,t,color,amp,focus,unit){
    const head=track.at(t),fade=clamp(Math.min(t,1-t)*17,0,1);
    if(fade<=0)return;
    ctx.lineCap='round';
    const count=9, tail=track.inner?.17:.22;
    for(let j=0;j<count;j++){
      const lo=clamp(t-tail*(1-j/count),0,1);
      const hi=clamp(t-tail*(1-(j+1)/count),0,1);
      if(hi<=lo)continue;
      const a=track.at(lo),b=track.at(hi),q=(j+1)/count;
      ctx.globalAlpha=amp*fade*q*q*.90;ctx.strokeStyle=color;
      ctx.lineWidth=unit*((focus?1.8:.75)*q+.45);
      ctx.beginPath();ctx.moveTo(a.x,a.y);ctx.lineTo(b.x,b.y);ctx.stroke();
    }
    const radius=unit*(focus?2.7:1.65);
    ctx.fillStyle=color;ctx.globalAlpha=amp*fade*.18;
    ctx.beginPath();ctx.arc(head.x,head.y,radius*2.7,0,tau);ctx.fill();
    ctx.globalAlpha=amp*fade;ctx.fillStyle=tinted(color,.55);
    ctx.beginPath();ctx.arc(head.x,head.y,radius*.83,0,tau);ctx.fill();
  }
  function flightPhase(track,time){
    const cycle=track.inner?5.4:4.35;
    return ((time/cycle+track.i*.193+(track.inner?.47:.08))%1+1)%1;
  }
  function impact(phase,moment){
    const d=Math.abs((phase-moment+1.5)%1-.5);
    return Math.max(0,1-d/.15)**2;
  }
  // 'from' and 'to' are the generative/controlling relation's true direction,
  // while 'target' is the chart slot affected by the selected time layer.
  function edges(ctx,chart,{colors,time=0,active=false,hits=[],opacity=1}){
    if(!chart||opacity<=0)return;
    ctx.save();ctx.globalCompositeOperation='source-over';
    const unit=clamp(Math.min(chart.w,chart.h)/425,.78,1.13);
    const highlighted=new Set(hits.map(h=>h.from+h.to));
    // The five colored sectors share this full orbit, including the stretches behind the nodes.
    ctx.strokeStyle='#8eafbb';ctx.globalAlpha=opacity*(active?.12:.20);ctx.lineWidth=unit*.85;
    ctx.stroke(chart.ring);
    for(const track of relationPaths(chart)){
      const {from,to,inner}=track,hot=active&&highlighted.has(from+to);
      const color=colors[from],light=tinted(color,hot?.24:.17);
      const base=hot?.67:active?(inner?.13:.22):(inner?.34:.47);
      ctx.strokeStyle=light;ctx.globalAlpha=base*opacity;
      ctx.lineWidth=unit*(hot?1.65:inner?.9:1.05);
      ctx.setLineDash(inner&&!hot?[2*unit,3.5*unit]:[]);ctx.stroke(track.route);ctx.setLineDash([]);
      if(hot){
        ctx.globalAlpha=.10*opacity;ctx.lineWidth=6*unit;ctx.strokeStyle=color;ctx.stroke(track.route);
      }
      arrow(ctx,track.at(.985),track.heading(.985),unit*(hot?8:inner?5.8:6.8),light,
        opacity*(hot?1:active?.34:inner?.70:.80));
      const t=flightPhase(track,time);
      meteor(ctx,track,t,color,opacity*(hot?1:active?.18:inner?.53:.77),hot,unit);
      if(hot){
        const second=(t+.48)%1;
        meteor(ctx,track,second,color,opacity*.78,true,unit);
        const flare=Math.max(impact(t,.98),impact(second,.98));
        if(flare>0){
          const end=track.at(1),radius=unit*(5+5*flare);
          const glow=ctx.createRadialGradient(end.x,end.y,0,end.x,end.y,radius);
          glow.addColorStop(0,tinted(color,.78));glow.addColorStop(.19,color);glow.addColorStop(1,color+'00');
          ctx.globalAlpha=opacity*flare*.85;ctx.fillStyle=glow;
          ctx.fillRect(end.x-radius,end.y-radius,radius*2,radius*2);
        }
      }
    }
    ctx.restore();
  }
  function labels(ctx,chart,{colors,time=0,active=false,hits=[],weights={},opacity=1}){
    if(!chart||opacity<=0)return;
    ctx.save();
    writeRelations(ctx,chart,colors,active,hits,opacity);
    const targets=new Set(hits.map(h=>h.target).filter(Boolean));
    const sources=new Set(hits.flatMap(h=>[h.from,h.to]).filter(Boolean));
    const affectedPulse={};
    if(active&&targets.size){
      const tracks=relationPaths(chart);
      for(const h of hits){
        const track=tracks.find(p=>p.from===h.from&&p.to===h.to);
        if(!track)continue;
        const t=flightPhase(track,time),moment=h.target===track.from?.02:.98;
        affectedPulse[h.target]=Math.max(affectedPulse[h.target]||0,impact(t,moment),impact((t+.48)%1,moment));
      }
    }
    for(const [i,el] of order.entries()){
      const n=chart.nodes[el],target=active&&targets.has(el);
      if(target){
        const pulse=affectedPulse[el]??((1+Math.cos(time*2.95-i*.74))*.5);
        const radius=n.r*(.77+.18*pulse);
        const bloom=ctx.createRadialGradient(n.x,n.y,0,n.x,n.y,radius);
        const color=colors[el];
        bloom.addColorStop(0,color+'50');bloom.addColorStop(.25,color+'30');bloom.addColorStop(1,color+'00');
        ctx.globalAlpha=opacity*(.47+.53*pulse);
        ctx.fillStyle=bloom;ctx.fillRect(n.x-radius,n.y-radius,radius*2,radius*2);
      }
      ctx.globalAlpha=1;
      const coverage=weights[el]===0?.59:1;
      glyph(ctx,el,n.labelX,n.labelY,n.labelSize*(target?1.07:1),colors[el],time,
            opacity*coverage*(active&&!sources.has(el)&&!target?.72:1));
    }
    ctx.restore();
  }
  globalThis.Constellation=Object.freeze({layout,edges,labels,glyph});
})();
