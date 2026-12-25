/* Keep printed labels separate from the moving particles and hit targets. */
(() => {
  'use strict';
  const order=['火','土','金','水','木'];
  const tau=Math.PI*2;
  const clamp=(v,a,b)=>Math.max(a,Math.min(b,v));
  const mix=(a,b,t)=>a+(b-a)*t;
  const typeface='"PingFang SC",sans-serif';
  let marks={};
  function setMarks(next){marks=next;}
  // Native masks are decoded once per font revision. Cache the small, fixed
  // set of element/highlight tints, never rasterize on an animation tick.
  function mark(ctx,text,x,y,size,color,alpha,borderAlpha){
    const label=marks[text];
    if(!label)return false;
    let tint=label.variants.get(color);
    if(!tint){
      tint=document.createElement('canvas');
      tint.width=label.fill.naturalWidth;tint.height=label.fill.naturalHeight;
      const brush=tint.getContext('2d');
      brush.drawImage(label.fill,0,0);
      brush.globalCompositeOperation='source-in';
      brush.fillStyle=color;brush.fillRect(0,0,tint.width,tint.height);
      label.variants.set(color,tint);
    }
    const side=size*1.5,left=x-side/2,top=y-side/2;
    ctx.globalAlpha=borderAlpha;ctx.drawImage(label.border,left,top,side,side);
    ctx.globalAlpha=alpha;ctx.drawImage(tint,left,top,side,side);
    return true;
  }
  function sampledPath(at,segments){
    const route=new Path2D(),start=at(0);
    route.moveTo(start.x,start.y);
    for(let i=1;i<=segments;i++){const p=at(i/segments);route.lineTo(p.x,p.y);}
    return route;
  }
  function layout(w,h,rotation=0,tilt=0,zoom=1){
    const x=w*.5, y=h*.456;
    const orbitRadius=Math.min(w*.365,h*.346)*zoom;
    const r=orbitRadius*.311, centerR=orbitRadius*.478;
    const shortSide=Math.min(w,h);
    const unit=clamp(shortSide/425,.78,1.13);
    const labelSize=Math.min(clamp(shortSide*.072,25,35),shortSide*.11)*clamp(Math.sqrt(zoom),.82,1.24);
    const coreClearance=centerR+labelSize*.56;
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
      // As the upper orbit tips inwards, stop the glyph at the edge of the central cloud.
      const maxY=p.y<y&&Math.abs(labelX-x)<coreClearance
        ?y-Math.sqrt(coreClearance**2-(labelX-x)**2):h-labelInset+overscan;
      const labelY=clamp(p.y+size*.67+labelSize*.26,labelInset-overscan,maxY);
      nodes[el]={x:p.x,y:p.y,r:size,angle,labelX,labelY,labelSize};
    });
    return {w,h,unit,order,nodes,center,orbitRadius,orbitAt,ring:sampledPath(t=>orbitAt(t*tau),128)};
  }
  function tinted(hex,ratio){
    const s=/^#[\da-f]{6}$/i.test(hex)?hex:'#c8e6ec';
    const v=parseInt(s.slice(1),16);
    return 'rgb('+[v>>>16,v>>>8&255,v&255].map(e=>Math.round(mix(e,255,ratio))).join(',')+')';
  }
  function glyph(ctx,text,x,y,size,color,opacity=1){
    if(!text||size<3||opacity<=0)return;
    ctx.save();
    if(mark(ctx,text,x,y,size,color,opacity,opacity*.78)){ctx.restore();return;}
    ctx.font='600 '+size+'px '+typeface;ctx.textAlign='center';ctx.textBaseline='middle';
    const m=ctx.measureText(text),cy=y+(m.actualBoundingBoxAscent-m.actualBoundingBoxDescent)/2;
    ctx.lineJoin='round';ctx.lineWidth=2.2;ctx.strokeStyle='#110e10';
    ctx.globalAlpha=opacity*.78;ctx.strokeText(text,x,cy);
    ctx.globalAlpha=opacity;ctx.fillStyle=color;ctx.fillText(text,x,cy);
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
    const size=clamp(chart.orbitRadius*.092,13.5,18);
    const tracks=relationPaths(chart);
    const samples=tracks.map(track=>Array.from({length:25},(_,i)=>track.at(i/24)));
    result=[];
    const distance=(a,b)=>Math.hypot(a.x-b.x,a.y-b.y);
    const nodes=Object.values(chart.nodes),radius=size*.56;
    const glyphs=nodes.map(n=>({x:n.labelX,y:n.labelY,r:n.labelSize*.56}));
    function clearance(p){
      let gap=Infinity;
      for(const g of glyphs)gap=Math.min(gap,distance(p,g)-g.r);
      return gap;
    }
    // Keep the usual positions unless they overlap text or the central cloud.
    for(const [i,track] of tracks.entries()){
      const candidates=track.inner?[.18,.22,.14,.26,.12,.76,.80,.84,.72,.87]:[.5,.43,.57,.36,.64];
      let point,best=-Infinity;
      for(const [rank,t] of candidates.entries()){
        const p=track.at(t),center=chart.center;
        const gap=clearance(p),coreGap=distance(p,center)-center.r;
        let score;
        if(gap<radius)score=gap-size*2;
        else if(coreGap<radius)score=coreGap-size;
        else{
          let room=Math.min(gap,coreGap+center.r*.06);
          for(const n of nodes)room=Math.min(room,distance(p,n)-n.r*.85);
          for(const [j,other] of samples.entries()){
            if(j!==i)for(const q of other)room=Math.min(room,distance(p,q));
          }
          score=Math.min(room,size*1.48)-rank*.26;
        }
        if(score>best){point=p;best=score;}
      }
      result.push({track,point,size});
      glyphs.push({...point,r:radius});
    }
    // Back up along the same track just far enough to fit the largest (highlighted) arrow.
    const {unit}=chart;
    for(const entry of result){
      let best=-Infinity;
      for(let k=0;k<24;k++){
        const u=.965-k*.035;
        const tip=entry.track.at(u),dir=entry.track.heading(u);
        const gap=clearance({x:tip.x-dir.x*4.5*unit,y:tip.y-dir.y*4.5*unit});
        if(gap>best){entry.arrowPosition=u;best=gap;}
        if(best>=6*unit)break;
      }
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
      const color=tinted(colors[track.from],hot?.79:.66),alpha=opacity*(hot?1:active?.59:.90);
      if(mark(ctx,text,point.x,point.y,size,color,alpha,opacity))continue;
      ctx.font=(hot?'700 ':'600 ')+size+'px '+typeface;
      ctx.strokeStyle='#120f13';ctx.lineWidth=clamp(size*.29,3,5);
      ctx.globalAlpha=opacity;ctx.strokeText(text,point.x,point.y);
      ctx.fillStyle=color;ctx.globalAlpha=alpha;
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
    const {unit}=chart;
    const highlighted=new Set(hits.map(h=>h.from+h.to));
    // The five colored sectors share this full orbit, including the stretches behind the nodes.
    ctx.strokeStyle='#c9af87';ctx.globalAlpha=opacity*(active?.12:.20);ctx.lineWidth=unit*.85;
    ctx.stroke(chart.ring);
    for(const {track,arrowPosition} of annotations(chart)){
      const {from,to,inner}=track,hot=active&&highlighted.has(from+to);
      const color=colors[from],light=tinted(color,hot?.28:.12);
      const base=hot?.98:active?(inner?.18:.29):(inner?.37:.52);
      ctx.strokeStyle=light;ctx.globalAlpha=base*opacity;
      ctx.lineWidth=unit*(hot?1.94:inner?.9:1.0);
      ctx.setLineDash(inner&&!hot?[2*unit,3.5*unit]:[]);ctx.stroke(track.route);ctx.setLineDash([]);
      if(hot){
        ctx.globalAlpha=.10*opacity;ctx.lineWidth=6*unit;ctx.strokeStyle=color;ctx.stroke(track.route);
      }
      arrow(ctx,track.at(arrowPosition),track.heading(arrowPosition),unit*(hot?9:inner?6.7:7.8),light,
        opacity*(hot?1:active?.46:inner?.77:.86));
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
        ctx.globalAlpha=opacity*.87;ctx.lineWidth=1;ctx.strokeStyle=colors[el];
        ctx.beginPath();ctx.arc(n.x,n.y,n.r*.82,Math.PI*.68,Math.PI*2.32);ctx.stroke();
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
      glyph(ctx,el,n.labelX,n.labelY,n.labelSize*(target?1.07:1),colors[el],
            opacity*coverage*(active&&!sources.has(el)&&!target?.84:1));
    }
    ctx.restore();
  }
  globalThis.Constellation=Object.freeze({layout,edges,labels,glyph,setMarks});
})();
