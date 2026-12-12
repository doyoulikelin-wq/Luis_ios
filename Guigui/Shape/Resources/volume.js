/* Only shading and motion live here. Each seed retains the owner of its
   original interval; moving along a strip never interpolates across its ends. */
(() => {
  'use strict';
  const TAU=2*Math.PI;
  const clamp=(x,lo,hi)=>Math.max(lo,Math.min(hi,x));
  function random(id,salt) {
    let v=Math.imul(id+27,0x6c8e9cf5)^Math.imul(salt+19,0x9e3779b9);
    v=Math.imul(v^(v>>>16),0x85ebca6b);
    return ((v^(v>>>13))>>>0)/4294967296;
  }
  function brush(color) {
    function sprite(stops) {
      const c=document.createElement('canvas');c.width=c.height=64;
      const g=c.getContext('2d'), grad=g.createRadialGradient(32,32,0,32,32,31);
      for(const [r,a] of stops)grad.addColorStop(r,color+a);
      g.fillStyle=grad;g.fillRect(0,0,64,64);return c;
    }
    // A grain has a tiny spray of pigment around its luminous centre. This
    // texture is stamped once per seed, so low-share elements stay sparse.
    const sprays=Array.from({length:5},(_,v)=>{
      const tile=document.createElement('canvas');tile.width=tile.height=64;
      const c=tile.getContext('2d');c.fillStyle=color;
      for(let j=0;j<29;j++){
        const id=v*41+j, angle=TAU*random(id,21);
        const rr=5+24*Math.sqrt(random(id,23));
        const x=32+Math.cos(angle)*rr,y=32+Math.sin(angle)*rr;
        c.globalAlpha=.30+.58*random(id,25);
        c.beginPath();c.arc(x,y,.65+1.0*random(id,27),0,TAU);c.fill();
      }
      return tile;
    });
    return {
      sprays,
      spark:sprite([[0,'ff'],[.14,'ff'],[.24,'ed'],[.37,'92'],[.58,'2c'],[.82,'0b'],[1,'00']]),
      bloom:sprite([[0,'98'],[.2,'78'],[.44,'48'],[.7,'16'],[1,'00']])
    };
  }
  // A transported normal keeps each cross-section perpendicular to the
  // centerline without the sudden flips a fixed world-up axis would cause.
  function prepare(path) {
    const n=path.length;
    const frames=new Float32Array(n*6), seeds=new Float32Array(n*4);
    let nx=0,ny=0,nz=1;
    let minX=Infinity,minY=Infinity,minZ=Infinity,maxX=-Infinity,maxY=-Infinity,maxZ=-Infinity;
    for(let i=0;i<n;i++){
      const p=path[i],prev=path[Math.max(0,i-1)],next=path[Math.min(n-1,i+1)];
      minX=Math.min(minX,p[0]);maxX=Math.max(maxX,p[0]);minY=Math.min(minY,p[1]);maxY=Math.max(maxY,p[1]);minZ=Math.min(minZ,p[2]);maxZ=Math.max(maxZ,p[2]);
      let tx=next[0]-prev[0],ty=next[1]-prev[1],tz=next[2]-prev[2];
      const length=Math.hypot(tx,ty,tz);
      if(length>1e-12){tx/=length;ty/=length;tz/=length;}else{tx=1;ty=0;tz=0;}
      let dot=nx*tx+ny*ty+nz*tz;
      nx-=dot*tx;ny-=dot*ty;nz-=dot*tz;
      let norm=Math.hypot(nx,ny,nz);
      if(norm<.12) {
        nx=Math.abs(tx)<.8?1:0;ny=1-nx;nz=0;
        dot=nx*tx+ny*ty;nx-=dot*tx;ny-=dot*ty;nz-=dot*tz;
        norm=Math.hypot(nx,ny,nz);
      }
      nx/=norm;ny/=norm;nz/=norm;
      const j=i*6;frames[j]=nx;frames[j+1]=ny;frames[j+2]=nz;
      frames[j+3]=ty*nz-tz*ny;frames[j+4]=tz*nx-tx*nz;frames[j+5]=tx*ny-ty*nx;
      const s=i*4;
      seeds[s]=TAU*random(i,1);seeds[s+1]=Math.sqrt(random(i,2));
      seeds[s+2]=random(i,3);seeds[s+3]=random(i,4);
    }
    return {frames,seeds,extent:Math.max(maxX-minX,maxY-minY,maxZ-minZ)};
  }
  function create() {
    const cache=new WeakMap(), brushes=new Map();
    function paint(ctx,{path,owners,periods,spans,filter,project,worldRadius,pixelScale,time=0,colors,style='dust',emphasis=1,isCenter=false,compact=false}) {
      const n=path?.length;
      if(!n||n<2||emphasis<=0)return;
      let geometry=cache.get(path);
      if(!geometry){geometry=prepare(path);cache.set(path,geometry);}
      const {frames,seeds,extent}=geometry;
      const radius=Math.min(worldRadius*.049,extent*.052);
      const nominalPixels=Math.max(.45,pixelScale*radius/worldRadius);
      const dotscale=clamp(nominalPixels/11,.48,1.36);
      const isCore=periods===24, isComet=style==='comet', isMist=style==='mist';
      // In small flow windows fewer samples suffice. The 2,400 natal IDs
      // always survive at every size, including a single-element inspection.
      const stride=isCore?1:compact?4:2;
      ctx.save();ctx.lineCap='round';ctx.lineJoin='round';
      const runs=spans?.length??periods;
      for(let k=0;k<runs;k++){
        const span=spans?.[k];
        const start=span?.start??Math.ceil(k*n/periods);
        const end=span?.end??(Math.ceil((k+1)*n/periods)-1);
        if(end<start)continue;
        const element=span?.element??owners[start], color=(isCenter&&isCore)?'#ebdbc1':colors[element];
        if((filter&&filter!==element)||!color)continue;
        const hidden=span?.kind==='hidden';
        let b=brushes.get(color);
        if(!b){if(brushes.size>40)brushes.clear();b=brush(color);brushes.set(color,b);}
        const count=end-start+1;
        // A shorter interval gets fewer grains. Their speed is relative to that
        // same interval in every view, so changing the camera never reseeds it.
        const speed=.075+.018*Math.sin((span?Math.floor(start*periods/n):k)*2.131);
        const travel=time*speed;
        function location(pos,rad,angle) {
          const j=Math.min(Math.max(start,end-1),Math.max(start,Math.floor(pos)));
          const next=Math.min(j+1,end),t=clamp(pos-j,0,1);
          const a=path[j],b=path[next],o=6*j,delta=6*(next-j);
          const u=rad*Math.cos(angle),v=rad*Math.sin(angle);
          const x=a[0]+(b[0]-a[0])*t+(frames[o]+(frames[o+delta]-frames[o])*t)*u+(frames[o+3]+(frames[o+delta+3]-frames[o+3])*t)*v;
          const y=a[1]+(b[1]-a[1])*t+(frames[o+1]+(frames[o+delta+1]-frames[o+1])*t)*u+(frames[o+4]+(frames[o+delta+4]-frames[o+4])*t)*v;
          const z=a[2]+(b[2]-a[2])*t+(frames[o+2]+(frames[o+delta+2]-frames[o+2])*t)*u+(frames[o+5]+(frames[o+delta+5]-frames[o+5])*t)*v;
          return project(x,y,z,element);
        }
        function trace(from,to,step,rad,angle,twist) {
          const line=new Path2D();
          for(let s=from,first=true;;s=Math.min(s+step,to),first=false){
            const p=location(s,rad,angle+twist*(s-start)/Math.max(1,count-1));
            if(first)line.moveTo(p[0],p[1]);else line.lineTo(p[0],p[1]);
            if(s===to)break;
          }
          return line;
        }
        ctx.strokeStyle=color;ctx.fillStyle=color;
        // A hidden stem is visible through its own moving grains. Drawing the
        // bright tube or decorative comet heads here would overstate its share.
        if(!hidden && count>1){
          const skeleton=trace(start,end,1,0,0,0);
          // Low-opacity bloom binds the sampled grains into a glowing tube.
          // Its width is in the same coordinate scale as the actual cross-section.
          ctx.globalCompositeOperation='screen';
          for(const [diameter,opacity] of [[2.9,.009],[1.1,.018],[.45,.032],[.038,.235]]){
            ctx.globalAlpha=emphasis*opacity*(isMist?1.65:1);
            ctx.lineWidth=Math.max(.50,nominalPixels*diameter);ctx.stroke(skeleton);
          }
          if(!compact||isCenter){
            // Two soft filaments wrap opposite walls of the same tube.
            for(let flank=0;flank<2;flank++){
              const ribbon=trace(start,end,compact?2:1,radius*(flank?.61:.8),k*1.62+flank*2.7+time*.20,7.8);
              ctx.globalAlpha=emphasis*(flank?.105:.18);
              ctx.lineWidth=Math.max(.39,dotscale*.64);ctx.stroke(ribbon);
            }
          }
        }
        ctx.globalCompositeOperation='source-over';
        for(let i=start;i<=end;i+=stride){
          const s=i*4;
          const u=((i-start)/count+travel)%1;
          const pos=start+Math.min(count-1,u*count);
          const edge=count===1?1:clamp(Math.min(u,1-u)*26,0,1);
          const angle=seeds[s]+time*(.23+.15*seeds[s+2])+u*2.8;
          const r=radius*seeds[s+1]*(isMist?1.16:isComet?.73:1);
          const p=location(pos,r,angle);
          const depth=clamp(.75+.34*(p[2]||0),.36,1.1);
          const big=seeds[s+3], wellLit=.80+.20*Math.cos(angle-1.5);
          const alpha=emphasis*edge*(.65+.45*big)*depth*wellLit;
          const unit=dotscale*(.79+.29*depth);
          const size=hidden?Math.max(2.1,unit*(2.8+1.65*big)):unit*(1.6+2.88*big*big);
          if(!compact&&!hidden){
            const spread=unit*(isMist?12:10)*(0.77+seeds[s+2]*.72);
            ctx.globalAlpha=clamp(alpha*(isMist?.50:.46),0,1);
            ctx.drawImage(b.sprays[i%5],p[0]-spread,p[1]-spread,spread*2,spread*2);
          }
          ctx.globalAlpha=clamp(alpha,0,1);
          ctx.drawImage(b.spark,p[0]-size,p[1]-size,size*2,size*2);
          if(isMist||(!compact&&big>.76)){
            const halo=isMist?unit*(5.4+6.4*big):size*(1.5+big);
            ctx.globalAlpha=alpha*(isMist?.48:.23);
            ctx.drawImage(b.bloom,p[0]-halo,p[1]-halo,2*halo,2*halo);
          }
          if(!compact && (isComet||hidden) && big>.57){
            const lag=hidden?.58:1.6+big*2.7;
            const before=location(Math.max(start,pos-lag),r,angle-.036);
            const dx=before[0]-p[0],dy=before[1]-p[1];
            const tail=hidden?Math.min(1,Math.max(3,6*unit)/Math.max(.001,Math.hypot(dx,dy))):1;
            ctx.globalAlpha=(hidden?.65:.50)*alpha;ctx.lineWidth=unit*(.62+big);
            ctx.beginPath();ctx.moveTo(p[0]+tail*dx,p[1]+tail*dy);ctx.lineTo(p[0],p[1]);ctx.stroke();
          }
          if(!compact&&!isMist&&big>.963){
            const arm=size*(.65+.39*Math.cos(time*1.3+seeds[s]));
            ctx.globalAlpha=alpha*.78;ctx.lineWidth=Math.max(.45,unit*.62);
            ctx.beginPath();ctx.moveTo(p[0]-arm,p[1]);ctx.lineTo(p[0]+arm,p[1]);ctx.moveTo(p[0],p[1]-arm);ctx.lineTo(p[0],p[1]+arm);ctx.stroke();
          }
        }
        if(hidden||count<2)continue;
        // Moving heads with tapered tails show the actual forward direction.
        // Their trails stop at a run boundary and fade before recycling.
        ctx.globalCompositeOperation='screen';
        const packetCount=compact?1:isComet?3:2;
        for(let lead=0;lead<packetCount;lead++){
          const progress=(travel*1.12+random(k+13*lead,91)+lead/packetCount)%1;
          const head=start+(count-1)*progress;
          const fade=clamp(Math.min(progress,1-progress)*12,0,1);
          const phi=k*1.42+lead*3.2+time*.30,ring=radius*(lead?.32:.62);
          const L=(count-1)*(isComet?.17:.090);
          for(let j=0;j<4;j++){
            const lo=Math.max(start,head-L*(1-j/4)),hi=Math.max(start,head-L*(1-(j+1)/4));
            if(hi<=lo)continue;
            const path2=trace(lo,hi,Math.max(.5,(hi-lo)/5),ring,phi,3.0);
            ctx.lineWidth=Math.max(.42,(.45+j*.39)*dotscale);
            ctx.globalAlpha=emphasis*fade*(.11+.16*j);ctx.stroke(path2);
          }
          const tip=location(head,ring,phi+3*progress);
          const size=(compact?3.8:7.4)*dotscale;
          ctx.globalAlpha=clamp(emphasis*fade*.98,0,1);
          ctx.drawImage(b.spark,tip[0]-size,tip[1]-size,size*2,size*2);
        }
      }
      ctx.restore();
    }
    return {paint};
  }
  globalThis.VolumeParticles={create};
})();
