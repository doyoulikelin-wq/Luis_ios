// The selected layer determines geometry. Only today's day and hour
// determine the preview's clarity reading, regardless of the selected layer.
(() => {
  // Keep the original opposing energy as the primary key. Break ties
  // by day/hour distance, then by the hourly stem/branch contrast on
  // each natal pillar. Quantize only to suppress floating point noise.
  function disagreement(day, hour, slot) {
    let opposed=0, distance=0, contrast=0;
    for(let i=0;i<day.length;i++) {
      if(day[i]*hour[i]<0) opposed+=Math.min(day[i]**2,hour[i]**2);
      distance+=(day[i]-hour[i])**2;
      if(i%2===1) contrast+=(hour[i]-hour[i-1])**2;
    }
    return {slot, opposed:Math.round(opposed*1e9),
            distance:Math.round(distance*1e9), contrast:Math.round(contrast*1e9)};
  }

  function compare(a,b) {
    return a.opposed-b.opposed || a.distance-b.distance || a.contrast-b.contrast;
  }

  function rankCycle(pillars) {
    const channels=Array.from({length:60},(_,i)=>BaziEncodingV05.rawChannels8(pillars,[i,i,i,i])[0]);
    // 60 days x 12 hours. The 子 hour stem repeats every five days.
    const cycle=Array.from({length:720},(_,slot)=>
      disagreement(channels[Math.floor(slot/12)],channels[slot%60],slot)
    ).sort(compare);
    const ranks=new Float64Array(cycle.length);
    for(let i=0;i<cycle.length;) {
      let end=i+1;
      while(end<cycle.length && compare(cycle[i],cycle[end])===0) end++;
      // Exact ties keep their midrank, regardless of chronological order.
      const rank=(i+end)/(2*cycle.length);
      while(i<end) ranks[cycle[i++].slot]=rank;
    }
    return ranks;
  }

  function turbidity(pillars, day, hour) {
    const [d,h]=BaziEncodingV05.indices([day,hour,day,hour]);
    if(Math.floor(h/12)!==d%5) throw Error('Invalid day/hour pair');
    return rankCycle(pillars)[12*d+h%12];
  }

  // Round only the displayed complement. Guidance and motion keep the original rank.
  function clarityText(rank) {
    const tenths=Math.round(10-rank*10);
    return tenths===0 ? '清不足一成' : '清'+'一二三四五六七八九十'[tenths-1]+'成';
  }

  function settle(rank) { return rank>=2/3; }
  function flowRate(rank) { return 1.36-1.03*rank; }

  function sample(chart, epochMs, index) {
    const enabled = [0,1,2,3,4].map(i => i === index + 1);
    const run = TaoModel.evaluate({chart, epochMs, enabled});
    const flow = run.temporal.flowPillars;
    const day=flow[2], hour=flow[3];
    const rank=turbidity(chart.pillars,day,hour);
    const points = FlowExperiment.integrateSync(run.params, 600, 90).points;
    return {pillar:flow[index], day, hour, points, rank};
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

  // WidgetKit needs future civil-time boundaries. Evaluate just the isolated
  // day layer once per distinct day, leaving the interactive clock untouched.
  function widgetSchedule(input, times) {
    const chart=TaoModel.chart(input), ranks=rankCycle(chart.pillars);
    const driveConfig={...TAO_DATA.examples.legacyDrive,...chart.profile.candidate};
    delete driveConfig.mapping_mode;
    delete driveConfig.birth_profiles;
    const paths=[], days=new Map();
    const slots=times.map(time=>{
      const flow=TaoModel.pillarsAt(time);
      const [,,day,hour]=BaziEncodingV05.indices(flow);
      if(!days.has(day)){
        const {params}=FlowExperiment.evaluate({
          birthPillars:chart.pillars, birthParameters:chart.parameters, driveConfig,
          dayunPillar:null, flowPillars:flow, enabled:[false,false,false,true,false]
        });
        const xyz=normalize(FlowExperiment.integrateSync(params,600,90).points);
        const path=[];
        // One complete 3D point out of every five, signed bytes encoded as UInt8.
        for(let i=0;i<xyz.length;i+=15)
          for(let j=0;j<3;j++) path.push(Math.round(127*xyz[i+j])&255);
        days.set(day,paths.length);
        paths.push(path);
      }
      const rank=ranks[12*day+hour%12];
      return {path:days.get(day), rank, settle:settle(rank)};
    });
    return {paths,slots};
  }

  function sprite() {
    const s = document.createElement('canvas');
    s.width=s.height=48;
    const c=s.getContext('2d'), g=c.createRadialGradient(24,24,0,24,24,24);
    for(const [r,a] of [[0,1],[.14,.95],[.26,.38],[.46,.095],[1,0]])
      g.addColorStop(r,'rgba(250,250,250,'+a+')');
    c.fillStyle=g;
    c.fillRect(0,0,48,48);
    return s;
  }

  function orbit(canvas, active=true) {
    const ctx = canvas.getContext('2d');
    const quiet = matchMedia('(prefers-reduced-motion: reduce)');
    const {sin,cos} = Math;
    let width, height, xyz, s, strength, drag, xrot = -.7, yrot = -1.03;
    let frame, target, last = 0, time = 0, drift = 0;
    const star = sprite();
    // A grain keeps its own phase as it flows. Deriving phase from arc
    // position would make the grains form a wave travelling along the line.
    const dust = Array.from({length:5400}, (_,i) => {
      const a = (i+.5)*2.399963, b = Math.sin(i*743.71)*.5+.5;
      const weight = (i*37%101)/100;
      const spread = .006 + .012*weight + .053*weight**4;
      const hash = Math.sin(i*78.233+1.17)*43758.5453;
      return {u:(i*.618033989)%1, dx:Math.cos(a)*spread, dy:Math.sin(a)*spread,
              dz:(2*b-1)*spread, size:.43+.65*b, speed:.71+.45*((i*53%59)/58),
              weight, phase:2*Math.PI*(hash-Math.floor(hash)), rate:3.6+1.8*((i*31%73)/72)};
    });

    function paint(t) {
      ctx.clearRect(0,0,width,height);
      ctx.save();
      ctx.translate(width/2,height/2);
      ctx.globalCompositeOperation='lighter';
      // The orbit guides particle positions only. No path or background glow.
      const turn=xrot+drift*.115, tilt=yrot;
      const segments=xyz.length/3-1;
      const brightness=1+.28*(1-strength);
      const a=cos(turn), b=sin(turn), c=cos(tilt), d=sin(tilt);
      const amplitude=quiet.matches ? 0 : s*.084*strength*(.44+.56*strength);
      for (const p of dust) {
        const u=(p.u + drift*.0021*p.speed)%1;
        const pos=u*segments, j=3*Math.floor(pos), f=pos%1;
        const x=xyz[j]+(xyz[j+3]-xyz[j])*f+p.dx;
        const y=xyz[j+1]+(xyz[j+4]-xyz[j+1])*f+p.dy;
        const z=xyz[j+2]+(xyz[j+5]-xyz[j+2])*f+p.dz;
        const side=b*x+a*y, near=c*side-d*z, scale=s/(1-.075*near);
        // Keep the lift vertical on screen, even when the user rotates the core.
        const lift=amplitude*(.35+.65*p.weight)*sin(p.phase+t*p.rate);
        const sx=scale*(a*x-b*y), sy=scale*(-d*side-c*z)+lift;
        const edge=Math.min(width/2-Math.abs(sx),height/2-Math.abs(sy));
        if (edge<=0) continue;
        const glint=Math.max(0,sin(p.phase+t*1.63))**6;
        const light=Math.max(.22,.7+.36*near);
        const core=Math.min(1,Math.hypot(sx,sy)/(s*.51));
        const diameter=5.75*p.size*(.86+light*.31+glint*.26);
        ctx.globalAlpha=Math.min(1,(.42+glint*.38+.25*p.weight)
          *brightness*light*(.32+.68*core)*Math.min(1,edge/12));
        ctx.drawImage(star,sx-diameter/2,sy-diameter/2,diameter,diameter);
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
      if (!active || document.hidden || quiet.matches) return;
      const elapsed = now - last;
      if (elapsed >= 1000/30 - 1) {
        if (last) {
          const dt=Math.min(elapsed,65)/1000;
          // Keep the grain positions continuous as a new hour starts.
          strength+=(target-strength)*(1-Math.exp(-3*dt));
          time+=dt;
          drift+=dt*flowRate(strength);
        }
        last = now;
        draw();
      }
      frame = requestAnimationFrame(tick);
    }

    function refresh() {
      cancelAnimationFrame(frame);
      last = 0;
      if (!xyz || (active && document.hidden)) return;
      size();
      if (active && !quiet.matches) frame = requestAnimationFrame(tick);
    }

    new ResizeObserver(() => {
      // WKWebView may first lay out at zero size. Keep the first usable still until resume.
      if (active || !(width > 8 && height > 8)) size();
    }).observe(canvas);
    const redraw = () => { if (active) refresh(); };
    document.addEventListener('visibilitychange', redraw);
    quiet.addEventListener('change', redraw);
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
        time = drift = 0;
        draw();
      }
      drag = null;
    };
    canvas.onlostpointercapture = () => { drag = null; };
    const show = (data, sameOrbit=false) => {
      target=data.rank;
      if (!sameOrbit) {
        xyz=normalize(data.points);
        time=drift=0;
      }
      if (!sameOrbit || quiet.matches) strength=target;
      refresh();
    };
    show.setActive = value => {
      if (active === value) return;
      active = value;
      if (active) refresh();
      else {
        drag = null;
        cancelAnimationFrame(frame);
      }
    };
    return show;
  }
  globalThis.CoreRipple = {sample, widgetSchedule, orbit, settle, clarityText, turbidity, rankCycle, flowRate};
})();
