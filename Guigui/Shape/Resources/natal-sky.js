// This view consumes the orbit already resolved by the app's calendar and shape engine.
(() => {
  'use strict';
  const $=id=>document.getElementById(id);
  const colors={木:'#8dceb0',火:'#f08e73',土:'#d5ab84',金:'#efcf82',水:'#8bbbdc'};
  const names={natal:'本命',dayun:'大运',year:'流年',month:'流月',day:'流日',hour:'流时'};
  const keys={火:'fire',土:'earth',金:'metal',水:'water',木:'wood',all:'core'};
  const post=data=>window.webkit.messageHandlers.sky.postMessage(data);
  const canvas=$('shape.natal.cloud');
  let model=null, selected='natal', screen='map', linkIndex=0, active=true, separated=false;
  let pending=false, failure='', lastReading='';
  const rememberedChannel=new Map();
  let lastHit='all', preferredChannel='', mapCamera=null;
  function button(parent,id,text,fn){
    const el=document.createElement('button');
    el.type='button';el.id=id;el.textContent=text;el.onclick=fn;parent.append(el);return el;
  }
  for(const [id,label] of Object.entries(names)){
    button($('layers'),'shape.sky.'+id,label,()=>{ if(model)post({type:'tap',code:'shape.'+id}); choose(id); });
  }
  for(const [element,key] of Object.entries(keys)){
    const el=button($('starMap'),'shape.natal.'+key,'',()=>{ if(model)post({type:'tap',code:element==='all'?'shape.core':'shape.element'}); detail(element); });
    el.dataset.element=element;
    el.setAttribute('aria-label',element==='all'?'中央生辰核，查看五行合轨':element+'，查看三维分轨');
  }
  const renderer=ShapeRenderer.create(canvas);
  function pathOf(flat,stride=1){
    const points=[];
    for(let i=0;i<flat.length;i+=3*stride)points.push([flat[i],flat[i+1],flat[i+2]]);
    if((flat.length/3-1)%stride)points.push(flat.slice(-3));
    return points;
  }
  function publish(reading){
    const message={type:'reading',...reading};
    const signature=JSON.stringify(message);
    if(signature!==lastReading){lastReading=signature;post(message);}
  }
  function setNatal({key,natal,pillars,hiddenStems}){
    if(model?.birth===key)return;
    const cloud=NatalParticles.build(natal,pillars,hiddenStems);
    if(!cloud){
      if(!model)publish({screen:'map',title:'生辰核',caption:'等待完整的生辰轨迹。',
        channelLabels:[],linkIndex:0,selected:'natal',loading:true,empty:true,split:false,error:false});
      return;
    }
    model={birth:key,gender:'',core:{path:pathOf(natal,3),cloud,
      weights:Object.fromEntries(Object.keys(colors).map(e=>[e,cloud.byElement[e].length/cloud.owners.length]))},layers:[]};
    // Swift retains its requested time layer when the birth profile updates.
    screen='map';linkIndex=0;separated=false;lastHit='all';failure='';mapCamera=null;
    rememberedChannel.clear();preferredChannel='';pending=selected!=='natal';
    render();
  }
  function channel(link){
    const [part,symbol]=link.source.trim().split(/\s+/);
    const field=part.endsWith('干')?'天干':'地支';
    return {field,label:field+' · '+(symbol||link.element)};
  }
  function setLayer(data){
    if(!model||data.id!==selected)return;
    if(data.loading||data.error){
      pending=!!data.loading;failure=data.error||'';
      render(false);
      return;
    }
    const path=pathOf(data.samples||[]), pair=data.elements||[], links=data.links||[];
    if(data.active&&path.length<2){
      pending=false;failure='轨迹数据不完整';render(false);return;
    }
    const layer={...data,path,elements:path.map((_,i)=>pair[Math.floor(i*6/path.length)%2]),links};
    if(!data.active&&screen==='compare')screen='map';
    const match=links.findIndex(link=>channel(link).field===(rememberedChannel.get(data.id)||preferredChannel));
    linkIndex=match<0?0:match;
    if(links[linkIndex])rememberedChannel.set(data.id,channel(links[linkIndex]).field);
    model.layers=[layer];pending=false;failure='';
    render();
  }
  function choose(id){
    if(!model)return;
    if(id===selected&&!failure){
      if(screen!=='map')detail('map');
      return;
    }
    selected=id;pending=id!=='natal';failure='';
    if(screen==='compare'&&id==='natal')screen='all';
    // Keep the last plotted layer together with its reading until the native result arrives.
    if(id==='natal'){model.layers=[];linkIndex=0;}
    render();post({type:'layer',id});
  }
  function selectLink(index){
    const layer=model?.layers[0];
    if(!Number.isInteger(index)||!layer?.links[index]||layer.id!==selected||pending||index===linkIndex)return;
    linkIndex=index;preferredChannel=channel(layer.links[index]).field;
    rememberedChannel.set(layer.id,preferredChannel);
    render();
  }
  function restore(ref){
    if(!model||!Object.hasOwn(names,ref.layer))return;
    const wanted=ref.channel==='branch'?'地支':ref.channel==='stem'?'天干':'';
    if(wanted)rememberedChannel.set(ref.layer,wanted);
    if(ref.layer!==selected)choose(ref.layer);
    screen=ref.screen==='element'&&Object.hasOwn(colors,ref.element)?ref.element:
      ['compare','all'].includes(ref.screen)?ref.screen:'map';
    separated=screen==='all'&&ref.split===true;
    lastHit=Object.hasOwn(colors,screen)?screen:'all';
    mapCamera=null;renderer.resetView();
    render();
  }
  function detail(key){
    const fromMap=screen==='map';
    if(fromMap && key!=='map')mapCamera=renderer.camera();
    screen=key;separated=false;
    if(!(fromMap && key==='all'))renderer.restoreView(key==='map'?mapCamera:null);
    render();
    if(key==='map')$('shape.natal.'+keys[lastHit]).focus({preventScroll:true});
    else{
      if(keys[key])lastHit=key;
      $('shape.natal.overview').focus({preventScroll:true});
    }
  }
  $('shape.natal.overview').onclick=()=>detail('map');
  $('compare').onclick=()=>detail('compare');
  $('split').onclick=()=>{
    if(screen==='map'){mapCamera=renderer.camera();screen='all';separated=false;}
    else {screen='all';separated=!separated;}
    lastHit='all';render();
  };
  $('shape.natal.zoomIn').onclick=()=>renderer.zoomBy(1.2);
  $('shape.natal.zoomOut').onclick=()=>renderer.zoomBy(1/1.2);
  $('shape.natal.reset').onclick=()=>renderer.resetView();
  function elementCaption(element){
    const sources=model.core.cloud.sources[element], columns=['年','月','日','时'];
    const descriptions=[];
    for(let i=0;i<columns.length;i++){
      for(const source of sources.visible.filter(s=>s.pillar===i)){
        descriptions.push(columns[i]+(source.slot%2?'支':'干')+source.symbol+element);
      }
      for(const source of sources.hidden.filter(s=>s.pillar===i)){
        descriptions.push(columns[i]+'支'+source.branch+'藏'+source.symbol+element);
      }
    }
    return descriptions.length?descriptions.join('，'):'本命四柱及藏干均未见'+element;
  }
  function showLegend(link,element){
    const legend=$('legend');
    legend.hidden=!link;
    if(!link)return;
    const [origin,natal]=legend.children;
    const target=link.target.slice(-1);
    origin.style.color=colors[link.element];
    origin.querySelector('b').textContent=link.source.replace(/\s/g,'');
    natal.style.color=colors[target];
    natal.querySelector('b').textContent='本命'+link.target.replace(/\s/g,'');
    natal.querySelector('i').hidden=!!element&&target!==element;
  }
  function render(paint=true){
    if(!model)return;
    const map=screen==='map',compare=screen==='compare',element=colors[screen]?screen:null;
    const layer=model.layers[0], hit=layer&&ShapeInfluence.of(layer,linkIndex);
    const empty=!!element&&!model.core.cloud.byElement[element].length;
    const displayLayer=layer?.id||selected;
    const hasDriven=!!layer?.active;
    const blankScene=empty&&!hasDriven;
    const layerName=names[displayLayer], layerTitle=layerName+(hasDriven&&layer.pillar?' · '+layer.pillar:'');
    for(const id of Object.keys(names))$('shape.sky.'+id).setAttribute('aria-pressed',String(id===selected));
    $('starMap').hidden=!map;
    let title='生辰核',caption='外圈流星相生，内星流星相克。点五行看分轨，点中央粒子看合轨。';
    if(map&&selected!=='natal'){
      title=layerTitle;
      if(hit)caption=hit.sentence+(hit.kind==='same'?hit.target+'核同处闪耀。':hit.target+'核亮起标出本命落点。');
      else if(layer&&!layer.active)caption='此时尚未起运，中央显示本命轨迹。';
      else if(pending)caption='正在计算'+names[selected]+'轨迹。';
      else caption='中央淡轨是本命，亮轨是所选时间层的轨迹。';
    }else if(!map){
      title=compare?'本命与'+layerTitle:element?element+'行分轨':separated?'五行分轨':'五行合核';
      if(selected!=='natal'&&!compare)title+=' · '+layerTitle;
      if(hasDriven){
        if(element){
          const context='淡轨是'+layerName+'的完整轨迹。';
          caption=elementCaption(element)+'。'+context;
          if(hit)caption+=hit.sentence+(hit.target===element?'圆环标出本命落点。':'菱形标出流层起点，本次落点在'+hit.target+'。');
        }else{
          caption=separated?'中央是'+layerName+'轨迹，外围是拆开的本命五行。':'淡轨是本命，亮轨是'+layerName+'单独作用后的轨迹。';
          if(hit)caption+=hit.sentence+'菱形标出流层起点，圆环标出本命落点。';
        }
      }else if(selected!=='natal'){
        caption=layer&&!layer.active?'此时尚未起运，保留本命视图。':'正在计算'+names[selected]+'轨迹。';
        if(element)caption+=elementCaption(element)+'。';
      }else if(element)caption=elementCaption(element);
      else caption='本命轨迹来自出生四柱。选择时间层可查看它在当前观测时刻的作用。';
    }
    if(failure)caption+=(layer?' ':'')+'此层更新未完成，再点'+names[selected]+'可重试。';
    const channelLabels=hasDriven?layer.links.map(link=>channel(link).label):[];
    const link=layer?.id===selected&&!pending&&!failure?layer.links[linkIndex]:null;
    showLegend(!map&&!separated ? link : null,element);
    publish({screen,title,caption,channelLabels,linkIndex,selected,loading:pending,empty,split:separated,error:!!failure,
      epochMs:layer?.id===selected?layer.epochMs:null, pillar:layer?.active?layer.pillar:null,
      channel:link?.channel||null,targetSlot:link?.targetSlot??null,
      relation:hit?hit.target+'核亮起 · '+hit.sentence:''});
    $('compare').hidden=!(map&&layer?.active&&layer.id===selected);
    $('shape.natal.overview').hidden=map;
    for(const id of ['shape.natal.zoomIn','shape.natal.zoomOut','shape.natal.reset'])$(id).hidden=blankScene;
    $('split').hidden=compare||!!element;
    $('split').setAttribute('aria-label',map||separated?'合为一核':'分开五行');
    $('split').querySelector('span').textContent=map||separated?'合核':'分开';
    canvas.setAttribute('aria-label',(map?'五行粒子星图，外圈相生，内星相克。':title+'。')+'单指拖动旋转，双指张合缩放。方向键旋转，加减键缩放，Home 复位。');
    if(!paint)return;
    renderer.update(model,{diagram:map,core:true,flow:false,particle:'dust',colors,
      natalElement:element,split:separated,influence:layer?{layerId:layer.id,linkIndex}:null,
      detailComparison:compare?displayLayer:null,playing:active&&!blankScene&&!window.guiguiStillSky});
  }
  function setActive(value) {
    active=value;
    document.querySelector('.scene').inert=!active;
    $('tools').inert=!active;
    if(!active)renderer.cancelGesture();
    render();
  }
  window.NatalSky=Object.freeze({setNatal,setLayer,selectLink,restore,setActive});
  document.fonts.ready.then(()=>post({type:'ready'}));
})();
