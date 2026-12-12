// A single renderer clock drives both the particles and the landscape.
// The ink is decorative. The chart still works on a canvas without floating-point WebGL.
(() => {
  'use strict';

  // Incompressible ink. The velocity and wet pigment use separate grids.
  function createInk(){
   const canvas=document.createElement('canvas'), gl=canvas.getContext('webgl2',{alpha:false,antialias:false,depth:false,stencil:false,preserveDrawingBuffer:true});
   if(!gl || !gl.getExtension('EXT_color_buffer_float')) return null;
   // Only the chart needs a simulation grid. Pigment has twice the flow resolution.
   const W=192,H=296,D=2;
   canvas.width=W*D;canvas.height=H*D;
   const vertex=`#version 300 es
   precision highp float;
   out vec2 uv;
   void main(){uv=vec2(ivec2((gl_VertexID<<1)&2,gl_VertexID&2));gl_Position=vec4(uv*2.-1.,0.,1.);}`;
   const header=`#version 300 es
   precision highp float;
   precision highp sampler2D;
   uniform sampler2D a,b;
   uniform vec4 pen;
   uniform vec4 brush;
   in vec2 uv;
   out vec4 pix;
   const vec2 sz=vec2(${W}.,${H}.);
   const vec2 dx=vec2(1./${W}.,0),dy=vec2(0,1./${H}.);
   vec2 vel(vec2 p){return texture(a,p).xy;}
   float samp(vec2 p){return texture(b,p).r;}
   vec2 perp(vec2 p){return vec2(p.y,-p.x);}
   float hash(vec2 p){
    vec3 s=fract(vec3(p.xyx)*vec3(.1231,.103,.147));
    s+=dot(s,s.yzx+33.33);return fract((s.x+s.y)*s.z);
   }
   float noise(vec2 p){
    vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
    return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+1.),f.x),f.y);
   }
   void main(){`;
   function shader(type,source){
    const s=gl.createShader(type);gl.shaderSource(s,source);gl.compileShader(s);
    if(!gl.getShaderParameter(s,gl.COMPILE_STATUS))throw Error(gl.getShaderInfoLog(s));
    return s;
   }
   const v=shader(gl.VERTEX_SHADER,vertex);
   function program(source){
    const p=gl.createProgram(), fragment=shader(gl.FRAGMENT_SHADER,header+source+'}');
    gl.attachShader(p,v);gl.attachShader(p,fragment);gl.linkProgram(p);gl.deleteShader(fragment);
    if(!gl.getProgramParameter(p,gl.LINK_STATUS))throw Error(gl.getProgramInfoLog(p));
    const loc=n=>gl.getUniformLocation(p,n);
    gl.useProgram(p);gl.uniform1i(loc('a'),0);gl.uniform1i(loc('b'),1);
    return {p,pen:loc('pen'),brush:loc('brush')};
   }
   function tex(k,layout,format){
    const w=W*k,h=H*k,t=gl.createTexture(),f=gl.createFramebuffer();gl.bindTexture(gl.TEXTURE_2D,t);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.LINEAR);gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_S,gl.CLAMP_TO_EDGE);gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_T,gl.CLAMP_TO_EDGE);
    gl.texImage2D(gl.TEXTURE_2D,0,layout,w,h,0,format,gl.HALF_FLOAT,null);
    gl.bindFramebuffer(gl.FRAMEBUFFER,f);gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_2D,t,0);
    if(gl.checkFramebufferStatus(gl.FRAMEBUFFER)!==gl.FRAMEBUFFER_COMPLETE)throw Error('Ink framebuffer unavailable');
    return {w,h,t,f};
   }
   function pair(...args){return {r:tex(...args),w:tex(...args),swap(){const c=this.w;this.w=this.r;this.r=c}}}
   const flow=pair(1,gl.RG16F,gl.RG),pigment=pair(D,gl.RG16F,gl.RG),press=pair(1,gl.R16F,gl.RED),div=tex(1,gl.R16F,gl.RED),curl=tex(1,gl.R16F,gl.RED);
   const rot=program(`pix.x=.5*(vel(uv+dx).y-vel(uv-dx).y-vel(uv+dy).x+vel(uv-dy).x);`);
   const stir=program(`
    vec2 p=uv-vel(uv)/sz;
    vec2 v=vel(p)*exp(-.019);
    vec2 n=abs(vec2(samp(uv+dx),samp(uv+dy)))-abs(vec2(samp(uv-dx),samp(uv-dy)));
    v+=.207*perp(n)/(length(n)+.0008)*samp(uv);
    if(brush.x>0.){
     vec2 q=(uv-pen.xy)*sz/brush.x;
     vec2 m=pen.zw;
     float ring=exp(-dot(q,q)*.68);
     float turb=noise(q*3.+brush.z)*.4+noise(q*8.-brush.z)*.16-.28;
     vec2 side=perp(m)/max(.2,length(m));
     vec2 j=q-.62*side,k=q+.62*side;
     vec2 kick=perp(j)*exp(-dot(j,j)*1.9)-perp(k)*exp(-dot(k,k)*1.9);
     v+=ring*(m*(.015+.28*turb)+perp(q)*(.31*brush.w+1.26*turb)) + kick*.27*min(1.0,length(m));
    }
    if(uv.x<dx.x||uv.x>1.-dx.x)v.x=0.;
    if(uv.y<dy.y||uv.y>1.-dy.y)v.y=0.;
    pix.xy=clamp(v,vec2(-5.5),vec2(5.5));
   `);
   const divergence=program(`pix.x=.5*(vel(uv+dx).x-vel(uv-dx).x+vel(uv+dy).y-vel(uv-dy).y);`);
   const solve=program(`pix.x=.25*(samp(uv+dx)+samp(uv-dx)+samp(uv+dy)+samp(uv-dy)-texture(a,uv).r);`);
   const correct=program(`pix.xy=vel(uv)-.5*vec2(samp(uv+dx)-samp(uv-dx),samp(uv+dy)-samp(uv-dy));`);
   const advect=program(`
    vec2 p=uv-vel(uv-.5*vel(uv)/sz)/sz;
    vec2 ink=texture(b,p).rg*exp(-vec2(.0105,.024));
    if(brush.x>0.){
     vec2 q=(uv-pen.xy)*sz/brush.x;
     float f=noise(q*3.+brush.z)*.55+noise(q*7.-brush.z)*.3+noise(q*19.+brush.z)*.15;
     float r=length(q)+.75*(f-.5);
     float v=(1.-smoothstep(.08,.91,r))*brush.y;
     ink=mix(ink,vec2(.96+.3*f+.20*sin(brush.z*26.+r*9.),f),min(1.,v));
    }
    pix.rg=ink;
   `);
   const show=program(`
    vec2 ink=texture(b,uv).rg; float c=ink.x;
    float edge=length(vec2(dFdx(c),dFdy(c)));
    float g=clamp((ink.y+.015)/(c+.04),0.,1.);
    float wave=sin(32.*c+12.*g)*.5+.5;
    float d=(.12*c+.79*smoothstep(.025,1.,c))*(.75+.24*g+.23*wave);
    d+=min(.34,edge*4.25)*smoothstep(.018,.2,c);
    d*=1.+(hash(gl_FragCoord.xy)-.5)*.052;
    pix=vec4(clamp(d,0.,1.)*vec3(1.,.963,.906),1.);
   `);
   gl.deleteShader(v);
   let pen=[0,0,0,0],brush=[0,0,0,0];
   function pass(op,target,a,b){
    gl.useProgram(op.p);
    if(op.pen)gl.uniform4fv(op.pen,pen);
    if(op.brush)gl.uniform4fv(op.brush,brush);
    gl.activeTexture(gl.TEXTURE0);gl.bindTexture(gl.TEXTURE_2D,a.t);
    gl.activeTexture(gl.TEXTURE1);gl.bindTexture(gl.TEXTURE_2D,b?.t||null);
    gl.bindFramebuffer(gl.FRAMEBUFFER,target?.f||null);gl.viewport(0,0,target?.w||W*D,target?.h||H*D);gl.drawArrays(gl.TRIANGLES,0,3);
   }
   function tick(s){
    if(s){pen=[s.x/390,1-s.y*W/(390*H),s.vx,-s.vy];brush=[s.r*W/390,s.amount,s.phase,s.turn]}
    else brush[0]=0;
    pass(rot,curl,flow.r);pass(stir,flow.w,flow.r,curl);flow.swap();
    pass(divergence,div,flow.r);
    for(let i=0;i<8;i++){pass(solve,press.w,div,press.r);press.swap()}
    pass(correct,flow.w,flow.r,press.r);flow.swap();
    pass(advect,pigment.w,flow.r,pigment.r);pigment.swap();
   }
   function clear(){
    for(const slot of [flow.r,flow.w,press.r,press.w,pigment.r,pigment.w]){
     gl.bindFramebuffer(gl.FRAMEBUFFER,slot.f);gl.clearColor(0,0,0,0);gl.clear(gl.COLOR_BUFFER_BIT)
    }
   }
   return {canvas,tick,clear,available:()=>!gl.isContextLost(),show(){pass(show,null,flow.r,pigment.r)}};
  }

  // Build the five textured silhouettes once. Only their camera offsets vary.
  function createMountains() {
    const d=2, width=690, height=154, top=277;
    let seed = 46135;
    const rand = () => ((seed = Math.imul(seed, 1664525) + 1013904223 | 0) >>> 0) / 4294967296;
    const field = Float32Array.from({ length: 65536 }, () => rand() * 2 - 1);
    const smooth = x => x * x * (3 - 2 * x);
    function noise(x, y) {
      const i = Math.floor(x), j = Math.floor(y), u = smooth(x - i), v = smooth(y - j), n = i + (j << 8);
      return (field[n & 65535] * (1-u) + field[n+1 & 65535] * u) * (1-v)
            + (field[n+256 & 65535] * (1-u) + field[n+257 & 65535] * u) * v;
    }
    function plate(w, h, shade) {
      const c = document.createElement('canvas');
      c.width = w*d; c.height = h*d;
      const g = c.getContext('2d'), im = g.createImageData(w*d,h*d);
      shade(im.data);
      g.putImageData(im,0,0);
      return c;
    }
    // Independent silhouettes. The wash follows the contours and falls into the valleys.
    function peak(index, anchors, light, depth, base, rough) {
      const z = index * 45.8 + 8.7;
      const ridge = new Float32Array(width*d);
      let i = 0;
      for (let j=0;j<ridge.length;j++) {
        const x = j/d - 150;
        while (anchors[i+2] < x) i+=2;
        const u = (x - anchors[i])/(anchors[i+2] - anchors[i]);
        ridge[j] = anchors[i+1] + (anchors[i+3]-anchors[i+1])*(u*.84+smooth(u)*.16) +
          rough*(4.1*noise(x/10,z)+2.8*noise(x/4.4,z+2)+1.3*noise(x/2,z+4)+.74*noise(x/.9,z+6)+.29*noise(x/.44,z+8));
      }
      return plate(width,height,p => {
        for (let j=0;j<ridge.length;j++) {
          const x=j/d, y0=ridge[j], slope=(ridge[Math.min(ridge.length-1,j+5*d)]-ridge[Math.max(0,j-5*d)])/10;
          const distance = depth * (1+noise(x/30,z+9)*.15);
          const wet = noise(x/16,z+15)*.06;
          for (let k=Math.max(0,Math.floor((y0-top)*d));k<height*d;k++) {
            const a = (k*ridge.length + j)*4;
            const y = top+k/d, h = y-y0;
            if (h<0 && h*d<=-1) continue;
            const f = noise(x*.035+z,y*.049);
            const fold = x-(y-360)*.67 + 6*f+2*noise(x*.14,y*.12+z);
            const tooth = noise(fold*.11,y*.019+z);
            const fibre = noise(fold*.63,y*.086+z);
            const vein = .056*tooth + .044*f + .032*fibre + .014*noise(x*.86,y*.2) + wet;
            const mist = noise(x*.02 + z,y*.28)*.035 + .019*noise(x*.034,y*.58);
            const decay = Math.max(0,1 - Math.max(0,h*.70 + (y-base)*.30 + (f*3+tooth*2)) / distance);
            const wash = Math.max(.08,decay*(.24+.76*decay)) * (1 + vein*1.6 + mist - .092*slope);
            const value = (.935*wash+.065*Math.max(0,1-h/2.0)) * light
                         + (rand()-.5) * (11*wash + 3);
            p[a] = 13+value; p[a+1]=11+value*.968; p[a+2]=15+value*.874;
            p[a+3] = 255*Math.min(1,1+h*d);
          }
        }
      });
    }
    const layers = [
      peak(0,[-150,361,-68,318,-45,333,0,340,37,352,67,336,90,340,118,319,126,320,143,301,155,316,175,320,208,355,236,350,265,332,283,336,317,315,331,331,366,336,410,354,475,319,540,358],195,128,330,1.07),
      peak(1,[-150,344,-42,365,40,320,53,333,73,339,115,358,152,345,172,358,192,362,214,347,225,345,240,327,249,335,259,325,281,354,325,365,353,349,383,352,441,315,540,351],155,92,347,.97),
      peak(2,[-150,370,-10,344,29,357,45,355,79,339,91,348,104,348,123,369,159,372,172,363,203,385,235,386,264,362,303,355,319,342,326,347,335,340,371,368,407,371,484,336,540,345],89,72,365,.75),
      peak(3,[-150,358,-34,334,-16,313,13,326,37,350,60,362,73,360,92,373,118,386,149,394,187,405,229,395,245,381,259,380,287,367,322,365,375,324,385,317,402,323,423,311,540,366],48,66,360,.56),
      peak(4,[-150,336,-45,349,0,367,38,383,52,378,105,403,152,411,184,419,235,422,296,393,316,391,351,370,370,354,398,353,433,337,468,350,540,339],23,62,370,.41)
    ];
    const vapor = plate(690,92,p => {
      for (let j=0;j<690*d;j++) for (let k=0;k<92*d;k++) {
        const x=j/d,y=k/d;
        const flow=y+noise(x*.012,5)*6+noise(x*.033,y*.11)*1.9;
        const m = noise(x*.007,flow*.065+3)+.51*noise(x*.02,flow*.18)+.22*noise(x*.04,flow*.52)+rand()*.22;
        const a=(k*690*d+j)*4;
        p[a]=217;p[a+1]=208;p[a+2]=185;
        p[a+3]= Math.max(0,m+.37) * 28 * Math.pow(Math.sin(y/92*Math.PI),3);
      }
    });
    return (ctx,t,pan) => {
      ctx.save();
      const alpha=ctx.globalAlpha;
      for(let i=0;i<layers.length;i++) {
        const depth = (i+1)/layers.length;
        const zoom = 1 + (.065*Math.sin(t*.25-.42)+.048)*depth;
        const dx = pan*(8+91*depth*depth) - Math.sin(.18*t-.36)*(5+27*depth);
        ctx.globalAlpha = alpha;
        ctx.drawImage(layers[i],195-width/2*zoom+dx,399-(399-top)*zoom,width*zoom,height*zoom);
        if(i==1||i==3||i==4) {
          ctx.globalAlpha = alpha * (i === 1 ? .85 : i === 3 ? 1 : .52);
          ctx.drawImage(vapor,-150 + (i===1?-1:1)*Math.sin(.22*t+i)*52 + pan*(i*12),327+13*i,690,92);
        }
      }
      ctx.restore();
    };
  }

  function create() {
    const mountains=createMountains();
    const layers=['natal','dayun','year','month','day','hour'];
    const offsets=[-.56,.54,-.9,.87,-.37,.44];
    let key,started=0,previousStep=-1,lastPen=null,pan=0,startPan=0;
    let ink;
    function stroke(n,k) {
      const side=k%2?1:-1;
      const t=n/60,u=Math.min(1,t/1.13),v=u*u*(3-2*u);
      let pen=null;
      if(u<1){
        const x=195+side*(82+112*v+30*Math.sin(v*6.28+1.06*k));
        const y=117+23*Math.sin(k*1.2)+63*Math.cos(v*5.8+k*.36)+93*v;
        pen={x,y,vx:lastPen?(x-lastPen.x)*.21:.1,vy:lastPen?(y-lastPen.y)*.21:.25,
          r:52+15*Math.sin(v*12),amount:.27,turn:side*Math.sin(u*7.4),phase:t*.68+k*.73};
      }
      ink.tick(pen);
      lastPen=pen;
    }
    function paint(ctx,w,h,time,rotation,options,model,reduced) {
      const layer=options.influence?.layerId||'natal';
      const k=layers.indexOf(layer);
      const next=[model.birth,layer,model.layers[0]?.epochMs,options.influence?.linkIndex].join(':');
      if(next!==key){
        key=next;started=time;previousStep=-1;lastPen=null;startPan=pan;
        ink?.clear();
      }
      const age=time-started,t=Math.min(1,age/1.3);
      pan=startPan+((offsets[k]||0)-startPan)*(reduced?1:t*t*(3-2*t));
      ctx.globalAlpha=1;ctx.globalCompositeOperation='source-over';
      const halo=ctx.createRadialGradient(w*.5,h*.46,0,w*.5,h*.46,w*.55);
      halo.addColorStop(0,'#272021');halo.addColorStop(.66,'#151114');halo.addColorStop(1,'#0d0b0f');
      ctx.fillStyle=halo;ctx.fillRect(0,0,w,h);

      if(!reduced && options.playing && age<4){
        if(ink===undefined){
          try { ink=createInk(); }
          catch(error){ ink=null;console.warn('Ink unavailable',error); }
        }
        if(ink?.available()){
          // Limit catch-up after a slow frame or a camera gesture.
          const n=Math.floor(age*47)+3;
          for(let i=Math.max(previousStep+1,n-3);i<=n;i++)stroke(i,k);
          previousStep=n;
          ink.show();
          ctx.save();
          ctx.globalCompositeOperation='screen';
          ctx.globalAlpha=(options.diagram?.26:.12)*Math.min(1,(4-age)*1.4);
          ctx.drawImage(ink.canvas,0,-10,w,h+20);
          ctx.restore();

          // Thin the wash over the orbit so the arrows remain readable.
          ctx.save();
          ctx.globalAlpha=Math.min(1,4-age);
          const mask=ctx.createRadialGradient(w*.5,h*.456,w*.17,w*.5,h*.456,w*.55);
          mask.addColorStop(0,'#140f14c0');mask.addColorStop(.67,'#110e1280');mask.addColorStop(1,'#0d0b0f00');
          ctx.fillStyle=mask;ctx.fillRect(0,0,w,h);
          const top=ctx.createLinearGradient(0,0,0,39);
          top.addColorStop(0,'#0d0b0f');top.addColorStop(1,'#0d0b0f00');
          ctx.fillStyle=top;ctx.fillRect(0,0,w,40);
          ctx.restore();
        }
      }
      ctx.save();
      const sy=Math.min(1,h/450)*.57;
      ctx.translate(0,h-407*sy);ctx.scale(w/390,sy);
      ctx.globalAlpha=options.diagram?.61:.25;
      mountains(ctx,time*.51,Math.max(-1,Math.min(1,pan+.3*Math.sin(rotation))));
      ctx.restore();
    }
    return {paint};
  }
  globalThis.InkLandscape=Object.freeze({create});
})();
