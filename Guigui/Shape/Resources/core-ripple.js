// One visible layer at a time. Reuse the shape window's single-drive experiment.
// Pulses displace only the projected line, never a model input or stored orbit.
(() => {
  function sample(chart, epochMs, index) {
    const enabled = [0,1,2,3,4].map(i => i === index + 1);
    const run = TaoModel.evaluate({chart, epochMs, enabled});
    const strength = run.raw_channel_norms[index + 1];
    let below = 0, equal = 0;
    for (let i = 0; i < 60; i++) {
      const vector = BaziEncodingV05.rawChannels8(chart.pillars, Array(4).fill(i))[0];
      const diff = Math.hypot(...vector) - strength;
      if (Math.abs(diff) <= 1e-9) equal++;
      else if (diff < 0) below++;
    }
    const rank = (below + equal / 2) / 60;
    const points = FlowExperiment.integrateSync(run.params, 600, 90).points;
    return {pillar:run.temporal.flowPillars[index], points, rank};
  }

  function normalize(points) {
    const lo = [Infinity,Infinity,Infinity], hi = lo.map(v => -v);
    points.forEach((x,i) => {
      const j = i % 3;
      lo[j] = Math.min(lo[j],x);
      hi[j] = Math.max(hi[j],x);
    });
    const mid = lo.map((x,i) => (hi[i]+x)/2);
    const xyz = points.map((x,i) => x-mid[i%3]);
    let r2 = 0;
    for (let i = 0; i < xyz.length; i += 3)
      r2 = Math.max(r2, xyz[i]**2 + xyz[i+1]**2 + xyz[i+2]**2);
    // Sample by distance, so slow turns in the integrator do not blow out
    // the middle of the image. Only interpolate between adjacent 3D points.
    const n = xyz.length / 3;
    const lengths = new Float64Array(n);
    for (let i=1; i<n; i++) {
      const j = i*3;
      lengths[i] = lengths[i-1]+Math.hypot(xyz[j]-xyz[j-3],xyz[j+1]-xyz[j-2],xyz[j+2]-xyz[j-1]);
    }
    const out = new Float32Array(xyz.length), r = Math.sqrt(r2);
    for (let i=0,k=1;i<n;i++) {
      const distance = lengths[n-1]*i/(n-1);
      while (k<n-1 && lengths[k]<distance) k++;
      const fraction=(distance-lengths[k-1])/(lengths[k]-lengths[k-1] || 1);
      for(let j=0;j<3;j++) out[i*3+j] = (xyz[k*3+j-3]*(1-fraction)+xyz[k*3+j]*fraction)/r;
    }
    return out;
  }

  function amplitude(rank) {
    return Math.max(0, Math.min(1, (rank - 1/3) / .54)) ** 1.55;
  }

  function band(rank) {
    const amp = amplitude(rank);
    return amp === 0 ? 0 : amp < .6 ? 1 : 2;
  }

  // normalize() samples by arc length. Move ONE short interval in that
  // ordered array; neither screen position nor proximity picks a neighbour.
  function deform(rest, path, heat, t, amp) {
    path.set(rest);
    heat.fill(0);
    const phase=t%3.84;
    if (!amp || phase>=2.72) return;
    const count=heat.length, radius=Math.round(.007*count);
    const beat=Math.floor(t/3.84);
    // Only restart near the beginning after a quiet gap, never join the two ends.
    const runs=11, travel=(count-1-2*radius)/runs;
    const center=radius+travel*((beat%runs)+phase/2.72);
    const fade=amp*Math.min(1,phase/.24,(2.72-phase)/.24);
    for (let i=Math.ceil(center-radius); i<=center+radius; i++) {
      const u=(i-center)/radius, j=3*i;
      const x=rest[j], y=rest[j+1], z=rest[j+2];
      const r=Math.hypot(x,y,z);
      // A broad leading crest, then one smaller trough. Zero slope at both ends.
      const envelope=.5+.5*Math.cos(Math.PI*u);
      const offset=fade*envelope*Math.sin(Math.PI*u)*(u>0 ? .53 : .34);
      const room=1.14-r;
      const lift=offset>0 ? room*Math.tanh(offset/room) : offset;
      const scale=1+lift/Math.max(.60,r);
      path[j]=x*scale; path[j+1]=y*scale; path[j+2]=z*scale;
      heat[i]=fade*envelope;
    }
  }

  function sprite(rgb) {
    const s = document.createElement('canvas');
    s.width = s.height = 48;
    const c = s.getContext('2d'), g = c.createRadialGradient(24,24,0,24,24,24);
    for (const [r,a] of [[0,1],[.105,.94],[.23,.38],[.45,.11],[1,0]])
      g.addColorStop(r,'rgba('+rgb+','+a+')');
    c.fillStyle = g;
    c.fillRect(0,0,48,48);
    return s;
  }

  function orbit(canvas) {
    const ctx = canvas.getContext('2d');
    const quiet = matchMedia('(prefers-reduced-motion: reduce)');
    const {sin,cos} = Math;
    const count = 9001;
    const px = new Float32Array(count), py = px.slice(), depth = px.slice();
    let width, height, xyz, s, amp, drag, xrot = -.7, yrot = -1.03;
    const heat = new Float32Array(count);
    let rest, frame, last = 0, time = 0;
    const stars = ['117,203,253','92,235,215','236,248,255','255,205,130','255,141,82'].map(sprite);
    const tau = Math.PI*2;
    // Particles keep their identity across frames, including a deterministic
    // direction and a phase. An excursion always returns to the moving path.
    const dust = Array.from({length:5400}, (_,i) => {
      const a = (i+.5)*2.399963, b = Math.sin(i*743.71)*.5+.5;
      return {u:(i*.618033989)%1, dx:Math.cos(a), dy:Math.sin(a), dz:2*b-1,
              seed:a%tau, size:.43+.65*b, jump:(i*37%101)/100, speed:.71+.45*((i*53%59)/58)};
    });

    // Grains interpolate the very same moving vertices as the filament.
    function paintDust(t, turn, tilt) {
      const a=cos(turn), b=sin(turn), c=cos(tilt), d=sin(tilt);

      for (let i=0;i<dust.length;i++) {
        const p=dust[i], u=(p.u + t*.0021*p.speed)%1;
        const pos=u*(count-1), j=3*Math.floor(pos), f=pos%1;
        const pulse=heat[Math.floor(pos)];
        const spread=.045+.135*amp+.075*pulse;
        const lift=Math.max(0, sin(p.seed + t*(1.2+p.speed*1.6)));
        const jump=spread*p.jump*p.jump*(.36+.64*lift*lift);
        const scatter=.008+.017*p.jump+jump;
        const x=xyz[j]+(xyz[j+3]-xyz[j])*f+p.dx*scatter;
        const y=xyz[j+1]+(xyz[j+4]-xyz[j+1])*f+p.dy*scatter;
        const z=xyz[j+2]+(xyz[j+5]-xyz[j+2])*f+p.dz*scatter*.6+Math.sign(p.dz)*jump;
        const side=b*x+a*y, near=c*side-d*z, scale=s/(1-.075*near);
        const sx=scale*(a*x-b*y), sy=scale*(-d*side-c*z);
        const edge=Math.min(width/2-Math.abs(sx),height/2-Math.abs(sy));
        if (edge<=0) continue;
        const glint=Math.max(0,sin(p.seed+t*2.5))**9;
        const stream=Math.max(0,cos(u*19*tau-t*1.7))**8;
        const light=Math.max(.22,.7+.36*near);
        const hot=p.jump<.09 || stream>.76 || pulse>.28;
        const color=jump>.09 ? 4 : hot ? 3 : (i%7===0 ? 2 : (side>0 ? 1 : 0));
        const diameter=6.9*p.size*(.75+light*.37+glint*.44+stream*.42+pulse*.34);
        ctx.globalAlpha=Math.min(1,(.46+glint*.38+stream*.49+(jump>.09 ? .35 : 0))*light)*Math.min(1,edge/12);
        ctx.drawImage(stars[color],sx-diameter/2,sy-diameter/2,diameter,diameter);
        if (i%10===0 || jump>.15) {
          ctx.globalAlpha *= .085;
          ctx.drawImage(stars[color],sx-diameter*2.7,sy-diameter*2.7,diameter*5.4,diameter*5.4);
        }
      }
      ctx.globalAlpha=1;
    }

    function project(turn,tilt){
      const a=cos(turn),b=sin(turn),c=cos(tilt),d=sin(tilt);
      for(let i=0;i<count;i++){
        const x=xyz[i*3],y=xyz[i*3+1],z=xyz[i*3+2],v=b*x+a*y;
        const near=c*v-d*z, k=1/(1-.075*near);
        px[i]=(a*x-b*y)*k;py[i]=(v*-d-c*z)*k;depth[i]=near;
      }
    }
    function paint(t){
      deform(rest,xyz,heat,t,amp);
      const turn=xrot+t*.115, tilt=yrot+.032*sin(t*.72);
      project(turn,tilt);
      ctx.clearRect(0,0,width,height);ctx.save();ctx.translate(width/2,height/2);
      ctx.globalCompositeOperation='lighter';
      const still=1-amp;
      const aura=ctx.createRadialGradient(0,0,0,0,0,1.24*s);
      aura.addColorStop(0,'rgba(220,231,244,'+(.029+.054*still)+')');
      aura.addColorStop(.65,'rgba(196,216,240,'+(.014+.015*still)+')');aura.addColorStop(1,'rgba(201,222,242,0)');
      ctx.fillStyle=aura;ctx.fillRect(-1.25*s,-1.25*s,2.5*s,2.5*s);
      // Continuous filament, with the original depth order left intact.
      const levels=Array.from({length:12},()=>new Path2D());
      let prev=-1;
      for(let i=0;i<count-1;i+=2){
        const glow=Math.round(heat[i]*6);
        const k=glow ? 5+glow : Math.min(5,Math.max(0,Math.floor(2.7+depth[i]*2.1+1.15*sin(i*.0105-t*1.39))));
        const p=levels[k];
        if(k!==prev)p.moveTo(px[i]*s,py[i]*s);
        p.lineTo(px[i+2]*s,py[i+2]*s);prev=k;
      }
      const light=.29+.39*still;
      ctx.lineJoin='round';
      for(let k=0;k<6;k++){
        const b=(.21+.165*k)*light;
        ctx.strokeStyle='rgba(209,227,249,'+b*.037*still+')';ctx.lineWidth=10.4;ctx.stroke(levels[k]);
        ctx.strokeStyle='rgba(217,228,249,'+b*(.07+.064*still)+')';ctx.lineWidth=4.4;ctx.stroke(levels[k]);
        ctx.strokeStyle='rgba(230,241,255,'+b*.34+')';ctx.lineWidth=1.65;ctx.stroke(levels[k]);
        ctx.strokeStyle='rgba(255,255,251,'+b*.83+')';ctx.lineWidth=.68+.17*still;ctx.stroke(levels[k]);
      }
      paintDust(t,turn,tilt);
      // A segment belongs to one brightness group only. Taper the same
      // bent filament into its neighbours without a straight chord underneath.
      for(let k=6;k<levels.length;k++){
        const g=(k-5)/6;
        ctx.strokeStyle='rgba(255,220,165,'+.16*g+')';ctx.lineWidth=7;ctx.stroke(levels[k]);
        ctx.strokeStyle='rgba(255,233,198,'+.36*g+')';ctx.lineWidth=3;ctx.stroke(levels[k]);
        ctx.strokeStyle='rgba(255,253,238,'+(.11+.87*g)+')';ctx.lineWidth=.7+.8*g;ctx.stroke(levels[k]);
      }
      ctx.restore();
    }

    function draw() {
      if (xyz && width > 8 && height > 8) paint(quiet.matches ? .94 : time);
    }

    function size() {
      width = canvas.clientWidth;
      height = canvas.clientHeight;
      const ratio = Math.min(2, devicePixelRatio || 1);
      canvas.width = Math.round(width * ratio);
      canvas.height = Math.round(height * ratio);
      ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
      s = .412 * Math.min(width, height);
      draw();
    }

    function tick(now) {
      if (document.hidden || quiet.matches) return;
      const elapsed = now - last;
      if (elapsed >= 1000/30 - 1) {
        if (last) time += Math.min(elapsed, 65)/1000;
        last = now;
        draw();
      }
      frame = requestAnimationFrame(tick);
    }

    function refresh() {
      cancelAnimationFrame(frame);
      last = 0;
      if (document.hidden || !xyz) return;
      size();
      if (!quiet.matches) frame = requestAnimationFrame(tick);
    }

    new ResizeObserver(size).observe(canvas);
    document.addEventListener('visibilitychange', refresh);
    quiet.addEventListener('change', refresh);
    canvas.onpointerdown = e => {
      drag = {x:e.clientX, y:e.clientY, turn:xrot, tilt:yrot};
      canvas.setPointerCapture(e.pointerId);
    };
    canvas.onpointermove = e => {
      if (!drag) return;
      xrot = drag.turn + (e.clientX - drag.x)*.011;
      yrot = drag.tilt + (e.clientY - drag.y)*.011;
      if (quiet.matches) draw();
    };
    canvas.onpointerup = e => {
      if (drag && Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < 5) {
        time = 0;
        draw();
      }
      drag = null;
    };
    canvas.onlostpointercapture = () => { drag = null; };
    return data => {
      rest = normalize(data.points);
      xyz = new Float32Array(rest.length);
      amp = amplitude(data.rank);
      time = 0;
      refresh();
    };
  }
  globalThis.CoreRipple = {sample, orbit, band, deform};
})();
