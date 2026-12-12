/* Project each numerical trajectory into one shared camera. All sprites and
   transfer markers use corresponding path indices from the selected chart. */
(() => {
  'use strict';
  const defaults = {木:'#0eec7d', 火:'#db350f', 土:'#dba970', 金:'#dfe302', 水:'#0579f5'};
  const ids = ['dayun','year','month','day','hour'];
  const elements = ['木','火','土','金','水'];
  const startYaw = -1.14, startPitch = .37;
  const clamp = (x, a, b) => Math.max(a, Math.min(b, x));
  const mix = (x, y, t) => x + (y - x) * t;
  function coordinates(objects,minimumRadius=.65) {
    const lo=[Infinity,Infinity,Infinity], hi=[-Infinity,-Infinity,-Infinity];
    for (const ob of objects) for (const p of ob.path) for (let k=0;k<3;k++) {
      if (p[k]<lo[k]) lo[k]=p[k];
      if (p[k]>hi[k]) hi[k]=p[k];
    }
    if (!Number.isFinite(lo[0])) return {center:[0,0,0], radius:1};
    const center=lo.map((v,k)=>(v+hi[k])/2);
    let radius=0;
    for (const ob of objects) for (const p of ob.path) {
      const x=p[0]-center[0], y=p[1]-center[1], z=p[2]-center[2];
      radius=Math.max(radius,x*x+y*y+z*z);
    }
    return {center,radius: Math.max(minimumRadius,Math.sqrt(radius))};
  }
  function create(canvas) {
    const ctx = canvas.getContext('2d', {alpha:false});
    if (!ctx) throw new Error('此浏览器未启用 Canvas 2D。');
    const volume = VolumeParticles.create();
    const options={diagram:false,influence:null,detailComparison:null,split:false,particle:'dust',layout:'overlay',core:true,flow:true,layers:ids,focus:null,
      colors:{...defaults},playing:true,connections:true};
    let model=null, cameraBirth='', bounds=null, centers=null;
    let elementPaths={}, fittedViews=new WeakMap();
    const starOrder=['火','土','金','水','木'];
    let progress=0, target=0, lastInteraction=-Infinity;
    const separationMs=1350;
    let coefficients;
    let w=1,h=1,ratio=1,yaw=startYaw,pitch=startPitch,zoom=1,rotation=0,tilt=0;
    const surface=canvas.parentElement, pointers=new Map();
    let pinch=null, multiTouch=false, suppressClick=false, dragging=false;
    let visible=true,dirty=true,gone=false,raf=0,tick=0,last=0,clock=0;
    const mq=window.matchMedia('(prefers-reduced-motion: reduce)');
    const cellFont='11px -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif';
    function elementCenters(cloud){
      const center={};
      for(const el of starOrder){
        const indices=cloud.byElement[el], n=indices.length;
        const xyz=[0,0,0];
        for(const i of indices){
          const p=cloud.points[i];
          for(let j=0;j<3;j++)xyz[j]+=p[j];
        }
        center[el]=n?xyz.map(v=>v/n):bounds.center.slice();
      }
      return center;
    }
    function detailBounds(element,layer){
      const selected=elementPaths[element];
      if(!selected?.path.length && !layer)return bounds;
      const key=layer||model.core.cloud;
      if(!fittedViews.has(key))fittedViews.set(key,new Map());
      const cache=fittedViews.get(key);
      if(!cache.has(element)){
        const paths=selected?.path.length?[selected]:[];
        if(layer)paths.push(layer);
        const fit=coordinates(paths,0);
        // Include the radius of the particle tube, keep a margin around the
        // full 3-D support as it rotates, and limit magnification of a tiny arc.
        fit.radius=Math.max(bounds.radius*.14,(fit.radius+bounds.radius*.075)*1.08);
        cache.set(element,fit);
      }
      return cache.get(element);
    }
    function cameraCoefficients(){
      const a=Math.cos(yaw), b=Math.sin(yaw), c=Math.cos(pitch), d=Math.sin(pitch);
      const rc=Math.cos(-.21),rs=Math.sin(-.21);
      return [a*rc+b*d*rs,-b*rc+a*d*rs,-c*rs,
              -a*rs+b*d*rc,b*rs+a*d*rc,-c*rc,
              c*b,c*a,d];
    }
    let chartLayout=null;
    function placeTargets(chart){
      const buttons=canvas.parentElement.querySelectorAll('#starMap [data-element]');
      for(const button of buttons){
        const n=chart.nodes[button.dataset.element] || chart.center;
        const center=n===chart.center;
        const r=Math.max(22,center?n.r:n.r*.79);
        const glyphHalf=center?0:n.labelSize*.70;
        const left=center?n.x-r:Math.min(n.x-r,n.labelX-glyphHalf);
        const right=center?n.x+r:Math.max(n.x+r,n.labelX+glyphHalf);
        const top=center?n.y-r:Math.min(n.y-r,n.labelY-glyphHalf);
        const bottom=center?n.y+r:Math.max(n.y+r,n.labelY+glyphHalf);
        Object.assign(button.style,{left:left+'px',top:top+'px',width:(right-left)+'px',height:(bottom-top)+'px'});
      }
    }
    // At fraction 0 every element shares the birth coordinate system. At 1 the same
    // points are translated to five labeled miniatures, with the same scale for each.
    function projector(frame,fraction,layout){
      const camera=frame.viewBounds||bounds;
      const m=coefficients,R=camera.radius, origins={};
      const fixed={center:camera.center,x:frame.x,y:frame.y,scale:frame.s};
      if(fraction>0){
        for(const el of starOrder){
          const stop=layout[el],center=centers[el];
          origins[el]={center:bounds.center.map((v,i)=>mix(v,center[i],fraction)),
              x:mix(frame.x,stop.x,fraction),y:mix(frame.y,stop.y,fraction),
              scale:mix(frame.s,stop.r,fraction)};
        }
      }
      return (x,y,z,el)=>{
        const f=origins[el]||fixed;
        x=(x-f.center[0])/R;y=(y-f.center[1])/R;z=(z-f.center[2])/R;
        const depth=m[6]*x+m[7]*y+m[8]*z;
        const scale=f.scale*5.8/Math.max(3.7,5.8-depth);
        return [f.x+scale*(m[0]*x+m[1]*y+m[2]*z),f.y+scale*(m[3]*x+m[4]*y+m[5]*z),depth];
      };
    }
    function visibleLayers(){
      return options.flow ? model.layers.filter(l=>options.layers.includes(l.id)) : [];
    }
    function scene() {
      const layers=visibleLayers();
      const objects=[...(options.core ? [{...model.core,id:'core',label:'生辰核',active:true}] : []),...layers];
      const frames=new Map();
      if(!objects.length) return {objects,frames};
      const mode=options.flow ? options.layout : 'overlay';
      if(mode==='windows' && objects.length>1) {
        const gap=7,pad=9;
        const cols=objects.length<3 ? (w>h*1.13?2:1) : (w/h>=1.25?3:2);
        const rows=Math.ceil(objects.length/cols), cw=(w-pad*2-(cols-1)*gap)/cols, ch=(h-pad*2-(rows-1)*gap)/rows;
        objects.forEach((ob,i)=>{
          const left=pad+i%cols*(cw+gap), top=pad+Math.floor(i/cols)*(ch+gap);
          frames.set(ob.id,{x:left+cw*.50,y:top+ch*.56,s:Math.min(cw*.51,ch*.49)*zoom,
            rect:{x:left,y:top,w:cw,h:ch}, window:true});
        });
      } else if(mode==='stack' && objects.length>1){
        const shared=Math.min(w*(w<450?.26:.20),h*.19)*zoom;
        objects.forEach((ob,i)=>{
          const t=i/(objects.length-1);
          frames.set(ob.id,{x:w*(.38+.35*t),y:h*(.21+.58*t),
            s:shared, labelY:h*(.21+.58*t),stack:true});
        });
      } else {
        const f={x:w*.5,y:h*.50,s:Math.min(w*.47,h*.48)*zoom};
        for(const ob of objects) frames.set(ob.id,f);
      }
      return {objects,frames};
    }
    function background(){
      ctx.globalCompositeOperation='source-over';
      ctx.globalAlpha=1;
      ctx.fillStyle='#0a141f';ctx.fillRect(0,0,w,h);
      const glow=ctx.createRadialGradient(w*.49,h*.50,10,w*.49,h*.50,Math.max(w,h)*.65);
      glow.addColorStop(0,'#142638');glow.addColorStop(.55,'#0d1b29');glow.addColorStop(1,'#09131d');
      ctx.fillStyle=glow;ctx.fillRect(0,0,w,h);
      ctx.strokeStyle='#89a7bf1c';ctx.lineWidth=1;ctx.beginPath();
      for(let x=24;x<w-15;x+=24){ctx.moveTo(x+.5,h-5);ctx.lineTo(x+.5,h-(x%96===0?11:8));}
      ctx.stroke();
    }
    function frameBody(ob,f){
      if(!f.window) return;
      const r=f.rect, focus=options.focus===ob.id;
      ctx.fillStyle=focus?'#172b3bd9':'#0f1c29c9';
      ctx.strokeStyle=focus?'#68889e':'#30404d';
      ctx.lineWidth=1;
      ctx.beginPath();ctx.roundRect(r.x+.5,r.y+.5,r.w-1,r.h-1,7);ctx.fill();ctx.stroke();
    }
    function frameText(ob,f){
      if(!f.window && !f.stack) return;
      const focus=options.focus===ob.id;
      let x,y;
      ctx.globalAlpha=1;ctx.globalCompositeOperation='source-over';
      if(f.window){x=f.rect.x+10;y=f.rect.y+17;}
      if(f.stack){
        x=12;y=f.labelY;
        ctx.lineWidth=1;ctx.strokeStyle=focus?'#8499a9':'#38505f';
        ctx.beginPath();ctx.moveTo(x+30,y+4);ctx.lineTo(f.x-f.s*.95,y+4);ctx.stroke();
      }
      ctx.font=(focus?'600 ':'')+cellFont;ctx.fillStyle=focus?'#ecf6fa':'#afc1d0';
      ctx.fillText(ob.label,x,y);
      if(f.window && ob.pillar && ob.active!==false){
        ctx.textAlign='right';ctx.fillStyle='#8fa4b4';ctx.fillText(ob.pillar,f.rect.x+f.rect.w-10,y);ctx.textAlign='left';
      }
      if(ob.active===false){
        ctx.fillStyle='#8192a0';ctx.textAlign='center';ctx.fillText('未起运',f.x,f.y);ctx.textAlign='left';
      }
    }
    function paintCloud(ob,f,emphasis,fraction,layout){
      if(ob.active===false || ob.path.length<2) return;
      const cloud=ob.id==='core'?ob.cloud:null;
      const split=cloud?fraction:0;
      ctx.save();
      if(f.window){
        const r=f.rect;ctx.beginPath();ctx.rect(r.x+1,r.y+23,r.w-2,Math.max(1,r.h-25));ctx.clip();
      }
      volume.paint(ctx,{
        path:cloud?cloud.points:ob.path, owners:cloud?cloud.owners:ob.elements,
        periods:cloud?24:6,spans:cloud?.spans,filter:cloud&&!options.flow&&!options.diagram?options.natalElement:null,
        project:projector(f,split,layout),worldRadius:bounds.radius,
        pixelScale:split?mix(f.s,layout['火'].r,split):f.s*bounds.radius/(f.viewBounds?.radius??bounds.radius), time:clock*.001,
        colors:options.colors,style:options.particle,emphasis,compact:!!(f.window||f.stack||f.mini)
      });
      ctx.restore();
    }
    function sourceMarker(x,y,color){
      ctx.fillStyle='#0b1925';ctx.strokeStyle=color;ctx.lineWidth=1.7;
      ctx.beginPath();ctx.moveTo(x,y-5);ctx.lineTo(x+5,y);ctx.lineTo(x,y+5);ctx.lineTo(x-5,y);ctx.closePath();
      ctx.fill();ctx.stroke();
    }
    function drawTransfer(item,fromFrame,toFrame,link,weight,mark,detail){
      if(!item.path.length || !model.core.path.length) return null;
      const ai=clamp(link.layerIndex,0,item.path.length-1), bi=clamp(link.coreIndex,0,model.core.path.length-1);
      if(!Number.isInteger(ai) || !Number.isInteger(bi)) return null;
      const [ax,ay]=projector(fromFrame,0)(...item.path[ai]);
      const color=options.colors[link.element]||options.colors['金'];
      if(detail?.sourceOnly){
        ctx.save();sourceMarker(ax,ay,color);ctx.restore();
        return null;
      }
      const targetProject=detail?.projectTarget||projector(toFrame,0);
      const [bx,by]=targetProject(...model.core.path[bi],detail?.targetElement);
      const dx=bx-ax,dy=by-ay,dist=Math.hypot(dx,dy),scale=Math.min(fromFrame.s,toFrame.s);
      const raise=clamp(scale*.15,10,30);
      const cx=(ax+bx)/2+(dist>1?-dy/dist*raise:raise), cy=(ay+by)/2+(dist>1?dx/dist*raise:-raise);
      ctx.save();
      if(mark){
        ctx.strokeStyle='#091624';ctx.lineWidth=3.6;ctx.globalAlpha=.75;ctx.beginPath();ctx.moveTo(ax,ay);ctx.quadraticCurveTo(cx,cy,bx,by);ctx.stroke();
      }
      ctx.strokeStyle=color;ctx.fillStyle=color;ctx.lineWidth=mark?1.5:.8;ctx.globalAlpha=weight*(mark?.90:.64);
      ctx.setLineDash(mark?[]:[2,4]);ctx.beginPath();ctx.moveTo(ax,ay);ctx.quadraticCurveTo(cx,cy,bx,by);ctx.stroke();
      ctx.setLineDash([]);
      const beads=mark?8:4;
      for(let k=0;k<beads;k++){
        const phase=(k/beads+clock*.00019)%1;
        const t=detail?.reverse?1-phase:phase,u=1-t;
        const x=u*u*ax+2*u*t*cx+t*t*bx,y=u*u*ay+2*u*t*cy+t*t*by;
        const r=mark?2.3:1.4;ctx.fillStyle=color;ctx.globalAlpha=weight*.30;
        ctx.beginPath();ctx.arc(x,y,r*1.9,0,2*Math.PI);ctx.fill();
        ctx.globalAlpha=weight;ctx.beginPath();ctx.arc(x,y,r,0,2*Math.PI);ctx.fill();
      }
      if(mark){
        ctx.globalAlpha=weight*.95;ctx.strokeStyle=color;ctx.lineWidth=1.25;
        sourceMarker(ax,ay,color);
        ctx.fillStyle='#0c1925';ctx.strokeStyle=options.colors[detail?.targetElement]||color;
        ctx.beginPath();ctx.arc(bx,by,6.2,0,Math.PI*2);ctx.fill();ctx.stroke();ctx.fillStyle=color;ctx.fillRect(bx-1.3,by-1.3,2.6,2.6);
      }
      ctx.restore();
      return {x:bx,y:by,color:color,text:item.label+' · 本命落点 '+link.target};
    }
    function transfers(objs,frames){
      if(!options.flow || !options.connections) return;
      const selected=objs.filter(o=>o.id!=='core' && o.active!==false && o.links?.length);
      const active=options.focus ? selected.find(o=>o.id===options.focus) : selected[0];
      if(!selected.length) return;
      let label=null;
      for(const ob of selected) {
        const primary=ob===active;
        const local=frames.get(ob.id);
        const target=frames.get('core')||local;
        const ordered=ob.links.slice().sort((a,b)=>order(a)-order(b));
        function order(link) {return link.kind==='preview'?0:link.kind==='current'?1:2;}
        ordered.forEach((link,i)=>{
          const mark=primary && i===0;
          const weight=primary ? (mark?.98:.48) : .18;
          const result=drawTransfer(ob,local,target,link,weight,mark);
          if(mark)label=result;
        });
      }
      if(label){
        ctx.save();ctx.font=cellFont;
        const tw=Math.min(w-12,ctx.measureText(label.text).width+13);
        let x=label.x+10, y=label.y-26;
        x=clamp(x,5,w-tw-5);y=clamp(y,5,h-24);
        ctx.fillStyle='#09131ef2';ctx.fillRect(x,y,tw,19);
        ctx.strokeStyle=label.color;ctx.lineWidth=2;ctx.beginPath();ctx.moveTo(x+.5,y+1);ctx.lineTo(x+.5,y+18);ctx.stroke();
        ctx.fillStyle='#e2eaf0';ctx.fillText(label.text,x+6,y+13,Math.max(1,tw-11));ctx.restore();
      }
    }
    function paintTemporalDetail(layer,fraction,chart,settings){
      const big={x:w*.5,y:h*.5,s:Math.min(w*.47,h*.48)*zoom};
      const element=options.natalElement, spread=element||options.detailComparison?0:fraction;
      if(element)big.viewBounds=detailBounds(element,layer);
      const reveal=clamp((spread-.25)/.75,0,1);
      const flowFrame={viewBounds:big.viewBounds,x:mix(big.x,chart.center.x,spread),y:mix(big.y,chart.center.y,spread),
        s:mix(big.s,chart.center.r,spread),mini:spread>.90};
      const natal={...model.core,id:'core'};
      const index=options.influence?.linkIndex??0;
      const link=layer.links?.[index],hit=link&&ShapeInfluence.describe(layer,link);
      const config={...settings,active:true,hits:hit?[hit]:[],opacity:reveal};
      if(reveal>0)Constellation.edges(ctx,chart,config);
      if(element){
        // Preserve the complete driven orbit as context even if the selected natal element is absent.
        paintCloud(layer,big,.43,0,null);
        paintCloud(natal,big,.98,0,null);
      }else{
        paintCloud(natal,big,mix(.35,.98,spread),spread,chart.nodes);
        paintCloud(layer,flowFrame,.98,0,null);
      }
      if(link&&hit&&Number.isFinite(link.layerFraction)&&Number.isFinite(link.natalFraction)){
        // The native model encodes normalized locations in its original integration window.
        // Resolve each against its own sampled path; both projections share the same camera.
        const anchored={...link,layerIndex:Math.round(link.layerFraction*(layer.path.length-1)),
          coreIndex:Math.round(link.natalFraction*(natal.path.length-1))};
        drawTransfer(layer,flowFrame,big,anchored,1,true,{
          projectTarget:projector(big,spread,chart.nodes),targetElement:hit.target,
          sourceOnly:!!element&&hit.target!==element,reverse:hit.kind!=='same'&&hit.from!==hit.source
        });
      }
      if(reveal>0)Constellation.labels(ctx,chart,config);
      if(element)Constellation.glyph(ctx,element,w*.5,h*.9,Math.min(36,h*.082),options.colors[element],clock*.001);
    }
    function draw(){
      if(!model || !w || !h)return;
      ctx.setTransform(ratio,0,0,ratio,0,0);background();
      coefficients=cameraCoefficients();
      const fraction=progress*progress*(3-2*progress);
      if(!chartLayout){
        chartLayout=Constellation.layout(w,h,rotation,tilt,zoom);
        placeTargets(chartLayout);
      }
      const chart=chartLayout, layout=chart.nodes;
      const settings={colors:options.colors,time:clock*.001,weights:model.core.weights};
      const reveal=clamp((fraction-.25)/.75,0,1);
      if(options.diagram){
        const layer=options.influence && model.layers.find(item=>item.id===options.influence.layerId);
        const hit=options.connections && layer && ShapeInfluence.of(layer,options.influence.linkIndex);
        const config={...settings,opacity:reveal,active:!!layer,hits:hit?[hit]:[]};
        Constellation.edges(ctx,chart,config);
        const natal={...model.core,id:'core'};
        paintCloud(natal,{x:w*.5,y:h*.50,s:Math.min(w*.47,h*.48)*zoom},.98,fraction,layout);
        const c=chart.center, centerFrame={x:c.x,y:c.y,s:c.r,mini:true};
        const hasFlow=layer?.active && layer.path.length>1;
        paintCloud(natal,centerFrame,(hasFlow?.29:.96)*reveal,0,null);
        if(hasFlow)paintCloud(layer,centerFrame,.98*reveal,0,null);
        Constellation.labels(ctx,chart,config);
        return;
      }
      const drivenId=options.influence?.layerId||options.detailComparison;
      const driven=drivenId&&model.layers.find(layer=>layer.id===drivenId&&layer.active&&layer.path.length>1);
      if(driven){
        paintTemporalDetail(driven,fraction,chart,settings);
        return;
      }
      const {objects,frames}=scene();
      if(options.natalElement&&!options.flow&&frames.has('core')){
        frames.get('core').viewBounds=detailBounds(options.natalElement,null);
      }
      if(reveal>0)Constellation.edges(ctx,chart,{...settings,opacity:reveal});
      objects.forEach(ob=>frameBody(ob,frames.get(ob.id)));
      const focus=objects.find(o=>o.id===options.focus && o.active!==false);
      const overlay=objects.length>1 && ![...frames.values()].some(f=>f.stack || f.window);
      const sorted=objects.slice().sort((a,b)=>priority(a)-priority(b));
      function priority(ob){return ob.id==='core'?2:ob===focus?1:0;}
      sorted.forEach(ob=>{
        let strength=.98;
        if(frames.get(ob.id).stack && focus && ob!==focus && ob.id!=='core')strength=.53;
        if(overlay && ob.id!=='core'){
          strength=ob===focus?(options.core?.66:.98):focus?(options.core?.16:.28):(options.core?.28:.58);
        }
        paintCloud(ob,frames.get(ob.id),strength,fraction,layout);
      });
      objects.forEach(ob=>frameText(ob,frames.get(ob.id)));
      transfers(objects,frames);
      if(reveal>0)Constellation.labels(ctx,chart,{...settings,opacity:reveal});
      if(options.natalElement && !options.flow){
        const el=options.natalElement;
        Constellation.glyph(ctx,el,w*.5,h*.9,Math.min(36,h*.082),options.colors[el],clock*.001);
      }
      if(!objects.length || objects.every(ob=>ob.active===false)){
        const message=objects.length?'此时尚未起运，大运轨迹将在起运后出现':'选择一个流盘层查看轨迹';
        ctx.font=cellFont;ctx.fillStyle='#aabcc9';ctx.textAlign='center';ctx.fillText(message,w/2,h/2);ctx.textAlign='left';
      }
    }
    function stop(){if(raf)cancelAnimationFrame(raf);raf=0;last=0;tick=0;}
    function schedule(){
      if(gone || !model || !visible || document.hidden)return;
      if(!raf)raf=requestAnimationFrame(run);
    }
    function run(now){
      raf=0;if(gone || !visible || document.hidden)return;
      const anim=options.playing && !mq.matches;
      if(mq.matches)progress=target;
      const moving=progress!==target;
      if(dirty || ((anim || moving) && now-tick>=32)){
        const elapsed=last?clamp(now-last,0,90):0;
        if(anim){
          clock+=elapsed;
          if(!pointers.size && now-lastInteraction>1200)yaw=(yaw+elapsed*.000105)%(2*Math.PI);
        }
        if(moving){
          const delta=elapsed/separationMs;
          progress=target>progress?Math.min(target,progress+delta):Math.max(target,progress-delta);
        }
        last=(anim||progress!==target)?now:0;tick=now;dirty=false;draw();
      }
      if(anim || progress!==target)schedule();
    }
    function invalidate(){dirty=true;schedule();}
    function resize(){
      const box=canvas.getBoundingClientRect();w=Math.max(1,box.width);h=Math.max(1,box.height);
      ratio=Math.min(window.devicePixelRatio||1,2);
      const px=Math.round(w*ratio),py=Math.round(h*ratio);
      if(canvas.width!==px || canvas.height!==py){canvas.width=px;canvas.height=py;}
      chartLayout=null;
      invalidate();
    }
    function onDocument(){if(document.hidden){cancelGesture();stop();}else invalidate();}
    function orbit(dx,dy){
      lastInteraction=performance.now();
      yaw+=dx;pitch=clamp(pitch+dy,-1.25,1.25);
      rotation=(rotation+dx)%(2*Math.PI);
      tilt=clamp(tilt+dy,-.67,.67);
      chartLayout=null;invalidate();
    }
    function camera(){return {yaw,pitch,zoom,rotation,tilt};}
    function restoreView(view){
      cancelGesture();lastInteraction=performance.now();
      ({yaw,pitch,zoom,rotation,tilt}=view||{yaw:startYaw,pitch:startPitch,zoom:1,rotation:0,tilt:0});
      chartLayout=null;invalidate();
    }
    function resetView(){restoreView(null);}
    function setZoom(value){
      lastInteraction=performance.now();
      const next=clamp(value,.60,3);
      if(next!==zoom){zoom=next;chartLayout=null;invalidate();}
    }
    function zoomBy(factor){setZoom(zoom*factor);}
    function distance(){
      const [a,b]=pointers.values();
      return Math.hypot(a.x-b.x,a.y-b.y);
    }
    function baselinePinch(){
      pinch=pointers.size===2?{distance:Math.max(1,distance()),zoom}:null;
    }
    function onDown(e){
      if(e.button!==0 || pointers.has(e.pointerId))return;
      if(!pointers.size){multiTouch=false;suppressClick=false;dragging=false;}
      lastInteraction=performance.now();
      const target=e.target;
      pointers.set(e.pointerId,{x:e.clientX,y:e.clientY,startX:e.clientX,startY:e.clientY,target});
      // Retaining capture on the original button preserves a genuine tap and keyboard activation.
      if(target.hasPointerCapture && !target.hasPointerCapture(e.pointerId))target.setPointerCapture(e.pointerId);
      if(pointers.size>1){multiTouch=true;suppressClick=true;baselinePinch();}
    }
    function onMove(e){
      const p=pointers.get(e.pointerId);if(!p)return;
      const dx=e.clientX-p.x,dy=e.clientY-p.y;
      p.x=e.clientX;p.y=e.clientY;
      if(multiTouch){
        if(pinch)setZoom(pinch.zoom*distance()/pinch.distance);
        return;
      }
      if(!dragging){
        const x=p.x-p.startX,y=p.y-p.startY;
        if(Math.hypot(x,y)<6)return;
        dragging=true;suppressClick=true;orbit(x*.008,y*.006);
      }else if(dx||dy)orbit(dx*.008,dy*.006);
    }
    function onEnd(e){
      if(!pointers.has(e.pointerId))return;
      if(e.type==='pointerup')onMove(e);
      else {suppressClick=true;multiTouch=true;}
      pointers.delete(e.pointerId);
      if(e.type==='pointerup' && multiTouch && pointers.size===1){
        const [remaining]=pointers.values();
        remaining.startX=remaining.x;remaining.startY=remaining.y;
        multiTouch=false;dragging=false;
      }
      baselinePinch();lastInteraction=performance.now();
    }
    function cancelGesture(){
      if(pointers.size)suppressClick=true;
      for(const [id,p] of pointers){
        if(p.target.hasPointerCapture?.(id))p.target.releasePointerCapture(id);
      }
      pointers.clear();pinch=null;multiTouch=false;dragging=false;
    }
    function guardClick(e){
      if(suppressClick && e.detail!==0){e.preventDefault();e.stopImmediatePropagation();}
    }
    function onWheel(e){e.preventDefault();zoomBy(Math.exp(-clamp(e.deltaY,-160,160)*.002));}
    function onKey(e){
      const change={ArrowLeft:[-.14,0],ArrowRight:[.14,0],ArrowUp:[0,.1],ArrowDown:[0,-.1]}[e.key];
      if(change){e.preventDefault();orbit(change[0],change[1]);}
      if(e.key==='Home'){e.preventDefault();resetView();}
      if(['+','=','-'].includes(e.key)){e.preventDefault();zoomBy(e.key==='-'?.90:1.1);}
    }
    const watch=new ResizeObserver(resize);watch.observe(canvas);
    const onScreen=new IntersectionObserver(entries=>{
      visible=entries[0].isIntersecting;if(visible)invalidate();else stop();
    });onScreen.observe(canvas);
    const listeners=[['pointerdown',onDown],['pointermove',onMove],['pointerup',onEnd],['pointercancel',onEnd],['lostpointercapture',onEnd],['keydown',onKey]];
    listeners.forEach(([k,fn])=>surface.addEventListener(k,fn));surface.addEventListener('wheel',onWheel,{passive:false});
    surface.addEventListener('click',guardClick,true);
    canvas.addEventListener('dblclick',resetView);
    if(!canvas.hasAttribute('tabindex'))canvas.tabIndex=0;
    if(!canvas.hasAttribute('aria-label'))canvas.setAttribute('aria-label','吸引子粒子图。方向键旋转，加减键缩放，Home 复位。');
    mq.addEventListener('change',invalidate);document.addEventListener('visibilitychange',onDocument);
    resize();
    return {
      update(nextModel,nextOptions={}){
        if(!nextModel?.core?.path || !Array.isArray(nextModel.layers))return;
        const chartKey=nextModel.birth+':'+nextModel.gender;
        model=nextModel;
        // Match the app camera: fit birth and flow together once, then preserve
        // the common world coordinates while the observation date moves.
        const newBirth=!bounds || cameraBirth!==chartKey;
        if(newBirth){
          bounds=coordinates([model.core,...model.layers]);cameraBirth=chartKey;
          const cloud=model.core.cloud;
          centers=elementCenters(cloud);
          elementPaths=Object.fromEntries(starOrder.map(el=>[el,{path:cloud.byElement[el].map(i=>cloud.points[i])}]));
          fittedViews=new WeakMap();progress=0;clock=0;resetView();
        }
        const changedView=['diagram','split','natalElement'].some(k=>k in nextOptions && options[k]!==nextOptions[k]) ||
          ('detailComparison' in nextOptions && !!options.detailComparison!==!!nextOptions.detailComparison);
        if(changedView)cancelGesture();
        Object.assign(options,nextOptions);
        const canSplit=options.diagram || (options.core && !options.flow && !options.natalElement && !options.detailComparison && !canvas.hidden);
        target=canSplit && (options.diagram || options.split)?1:0;
        if(!canSplit || newBirth || mq.matches)progress=target;
        invalidate();
      },
      resetView,zoomBy,camera,restoreView,cancelGesture,
      destroy(){
        gone=true;cancelGesture();stop();watch.disconnect();onScreen.disconnect();
        mq.removeEventListener('change',invalidate);document.removeEventListener('visibilitychange',onDocument);
        listeners.forEach(([k,fn])=>surface.removeEventListener(k,fn));surface.removeEventListener('wheel',onWheel);
        surface.removeEventListener('click',guardClick,true);canvas.removeEventListener('dblclick',resetView);
      }
    };
  }
  window.ShapeRenderer=Object.freeze({create});
})();
