// One visible layer at a time. Reuse the shape window's single-drive experiment.
// Scatter is a visual cue only. It never changes a model input or stored orbit.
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
    const ctx = canvas.getContext('2d', {alpha:false});
    const stars = ['117,203,253','92,235,215','236,248,255','255,205,130','255,141,82'].map(sprite);
    const reduced = matchMedia('(prefers-reduced-motion: reduce)');
    const tau = Math.PI*2;
    let xyz, rank, w, h, small, frame, yaw = -.28, pitch = -1.09, drag, time = 0, last = 0;
    // Particles keep their identity across frames, including a deterministic
    // direction and a phase. An excursion always returns to the moving path.
    const dust = Array.from({length:5400}, (_,i) => {
      const a = (i+.5)*2.399963, b = Math.sin(i*743.71)*.5+.5;
      return {u:(i*.618033989)%1, dx:Math.cos(a), dy:Math.sin(a), dz:2*b-1,
              seed:a%tau, size:.43+.65*b, jump:(i*37%101)/100, speed:.71+.45*((i*53%59)/58)};
    });
    function size() {
      w = canvas.clientWidth; h = canvas.clientHeight;
      if (!w || !h) return;
      small = h < 155;
      const ratio = Math.min(2, devicePixelRatio || 1);
      canvas.width = Math.round(w*ratio); canvas.height = Math.round(h*ratio);
      ctx.setTransform(ratio,0,0,ratio,0,0);
      draw();
    }
    function draw() {
      if (!xyz || !w || !h) return;
      const n = small ? 2000 : dust.length;
      const radius = small ? Math.min(w*.304,h*.89) : Math.min(w,h)*.409;
      const tilt = small ? -1.15 : pitch, turn = yaw + .123*time;
      const co = Math.cos(turn), si = Math.sin(turn), ct = Math.cos(tilt), st = Math.sin(tilt);
      const amp = Math.pow(rank,2.2);
      const count = xyz.length/3-1;
      ctx.globalCompositeOperation='source-over';
      ctx.globalAlpha=1; ctx.fillStyle='#000'; ctx.fillRect(0,0,w,h);
      ctx.globalCompositeOperation='lighter';
      // A fine thread through the dust keeps turns legible at home-screen scale.
      const trace = new Path2D();
      for (let j=0; j<xyz.length; j+=9) {
        const x=xyz[j], y=xyz[j+1], z=xyz[j+2];
        const side=si*x+co*y, depth=ct*side-st*z;
        const k=radius*(1-.1*amp)/(1-.08*depth);
        trace.lineTo(w/2+k*(co*x-si*y), h/2-k*(st*side+ct*z)*(small ? .46 : 1));
      }
      ctx.strokeStyle='rgba(127,216,249,'+(.17-.105*amp)+')';
      ctx.lineWidth=small ? .46 : .65;
      ctx.stroke(trace);
      for(let i=0;i<n;i++) {
        const p=dust[i], u=(p.u + time*.0021*p.speed)%1;
        const pos=u*count, j=3*Math.floor(pos), f=pos%1;
        let x=xyz[j]+(xyz[j+3]-xyz[j])*f;
        let y=xyz[j+1]+(xyz[j+4]-xyz[j+1])*f;
        let z=xyz[j+2]+(xyz[j+5]-xyz[j+2])*f;
        // A wave travels along the 3D path. Individual plumes rise and fall
        // at unequal speeds, with a brighter core left on the original orbit.
        const wave = Math.sin(pos*.032 - time*2.7);
        const lift = Math.max(0, Math.sin(p.seed + time*(3.2+p.speed*2.7)));
        const jump = amp * p.jump * p.jump * (.085 + .355*lift*lift);
        const scatter = .006 + .013*p.jump + jump;
        x += p.dx*scatter + .05*amp*wave;
        y += p.dy*scatter - .05*amp*wave;
        z += p.dz*scatter*.6 + (p.dz<0?-1:1)*jump*1.05 + .075*amp*wave;
        const side=si*x+co*y, depth=ct*side-st*z;
        const scale=radius*(1-.1*amp)/(1-.08*depth);
        const px=w/2+scale*(co*x-si*y), py=h/2-scale*(st*side+ct*z)*(small ? .46 : 1);
        const glint=Math.pow(Math.max(0,Math.sin(p.seed+time*2.5)),9);
        const stream=Math.pow(Math.max(0,Math.cos(u*19*tau-time*1.7)),8);
        const near=Math.max(.22,.7+.36*depth);
        const hot = p.jump < .09 || stream > .76;
        const color = jump>.09 ? 4 : hot ? 3 : (i%7===0 ? 2 : (side>0 ? 1 : 0));
        const diameter=(small?4.1:6.9)*p.size*(.75+near*.37+glint*.44+stream*.42);
        ctx.globalAlpha=Math.min(1,(.46+glint*.38+stream*.49+(jump>.09 ? .35 : 0))*near);
        ctx.drawImage(stars[color],px-diameter/2,py-diameter/2,diameter,diameter);
        if (i%10===0 || jump>.15) {
          ctx.globalAlpha *= .085;
          ctx.drawImage(stars[color],px-diameter*2.7,py-diameter*2.7,diameter*5.4,diameter*5.4);
        }
      }
    }
    function tick(now) {
      frame = null;
      if (document.hidden || reduced.matches) return;
      const elapsed = now-last;
      if (elapsed>=1000/(small?24:30)-1) {
        if (last && !drag) time+=Math.min(elapsed,65)/1000;
        last=now;
        draw();
      }
      frame=requestAnimationFrame(tick);
    }
    function refresh() {
      cancelAnimationFrame(frame);
      last=0;
      size();
      if (!document.hidden && !reduced.matches) frame=requestAnimationFrame(tick);
    }
    new ResizeObserver(size).observe(canvas);
    document.addEventListener('visibilitychange',refresh);
    reduced.addEventListener('change',refresh);
    canvas.onpointerdown=e=>{
      if(small) return;
      drag={x:e.clientX,y:e.clientY,yaw,pitch};
      canvas.setPointerCapture(e.pointerId);
    };
    canvas.onpointermove=e=>{
      if(!drag) return;
      yaw=drag.yaw+(e.clientX-drag.x)*.012;
      pitch=drag.pitch+(e.clientY-drag.y)*.012;
      if(reduced.matches) draw();
    };
    canvas.onlostpointercapture=()=>{drag=null};
    return data=>{xyz=normalize(data.points);rank=data.rank;refresh()};
  }
  globalThis.CoreRipple = {sample, orbit};
})();
