
(function () {
'use strict';
// Monotonically decreasing displacement, with a C2 join to the unaffected
// interior. The Gaussian shoulder makes sourceDistance' locally negative:
// this widens the reflected-looking fold without adding a duplicate image.
// This is a visual approximation, not Apple's shader or a ray-traced lens.
function sourceDistance(d) {
 if (d >= 112) return d;
 const t=d/112;
 const envelope=1-t*t*t*(10+t*(-15+6*t));
 const shoulder=Math.exp(-Math.pow(t/.22,2));
 return d+112*envelope*(.4+.34*shoulder);
}
// The outer stationary point is the local reflection axis. Locate it from
// the mapping instead of fixing it to the panel border or to text content.
let reflectionAxis=0;
for(let d=.1;d<112;d+=.1) {
 if(sourceDistance(d+.01)<sourceDistance(d-.01)) reflectionAxis=d;
}
function reflectionWeight(d) {
 // Keep the entire symmetric support inside the pane and the optical band.
 const sigma=Math.min(22,reflectionAxis/3,(112-reflectionAxis)/3);
 const delta=(d-reflectionAxis)/sigma;
 if(Math.abs(delta)>=3) return 0;
 const t=Math.abs(delta)/3;
 const window=1-t*t*t*(10+t*(-15+6*t));
 return .85*Math.exp(-.5*delta*delta)*window;
}
// A separate, compact edge treatment; zero before the reflection axis.
function edgeWeight(d) {
 const t=Math.min(1,Math.max(0,d/(10/.35)));
 return 1-t*t*t*(10+t*(-15+6*t));
}
const svgNS = 'http://www.w3.org/2000/svg';
function svgNode(name, attrs) { const el=document.createElementNS(svgNS,name); for (const [k,v] of Object.entries(attrs)) el.setAttribute(k,v); return el; }

/* Bounded, inert visual source for Safari. */
function installGlassMirror(glass, prefix) {
  const source=document.querySelector(glass.dataset.lgSource);
  if (!source || source.contains(glass)) throw new Error('Glass source must exist outside its pane');
  const clip=document.createElement('div');clip.className='lg-mirror';
  clip.setAttribute('aria-hidden','true');clip.inert=true;
  const surface=document.createElement('div');surface.className='lg-mirror-surface';
  surface.style.filter='var(--lg-filter)';
  const input=document.createElement('div');input.className='lg-mirror-input';
  surface.append(input);
  clip.append(surface);glass.prepend(clip);
  const backdrop=document.querySelector('.lg-backdrop');
  const backing=document.createElement('div');
  Object.assign(backing.style,{position:'absolute',pointerEvents:'none'});
  let copy;
  function sync(){
    const a=source.getBoundingClientRect(), b=input.getBoundingClientRect();
    copy.style.left=(a.left-b.left)+'px';
    copy.style.top=(a.top-b.top)+'px';
    if(backdrop){
      const r=backdrop.getBoundingClientRect();
      Object.assign(backing.style,{left:(r.left-b.left)+'px',top:(r.top-b.top)+'px',width:r.width+'px',height:r.height+'px'});
    }
  }
  function refresh(){
    copy=source.cloneNode(true);
    const original=[source,...source.querySelectorAll('*')];
    const clones=[copy,...copy.querySelectorAll('*')];
    const ids=new Map();
    for(let i=0;i<clones.length;i++){
      const element=clones[i],style=getComputedStyle(original[i]);
      for(const property of style)element.style.setProperty(property,style.getPropertyValue(property));
      element.style.animation='none';element.style.transition='none';
      if(element.id){const next=prefix+'-copy-'+element.id;ids.set(element.id,next);element.id=next;}
      for(const attribute of [...element.attributes])if(attribute.name.startsWith('on'))element.removeAttribute(attribute.name);
      element.removeAttribute('autofocus');
    }
    for(const element of clones)for(const attribute of [...element.attributes]){
      let value=attribute.value;
      for(const [oldId,newId] of ids){
        value=value.replaceAll('url(#'+oldId+')','url(#'+newId+')');
        if(['href','xlink:href'].includes(attribute.name)&&value==='#'+oldId)value='#'+newId;
      }
      if(value!==attribute.value)element.setAttribute(attribute.name,value);
    }
    for(const property of [...copy.style])if(property.startsWith('inset')||['top','right','bottom','left'].includes(property))copy.style.removeProperty(property);
    Object.assign(copy.style,{position:'absolute',left:'0',top:'0',margin:'0',boxSizing:'border-box',width:source.getBoundingClientRect().width+'px',height:source.getBoundingClientRect().height+'px',transition:'none',animation:'none',pointerEvents:'none'});
    // Paint the page backdrop only inside the clipped Safari optical input.
    // Transparent source wrappers keep their original appearance on the page.
    backing.style.background=backdrop?getComputedStyle(backdrop).background:getComputedStyle(document.body).backgroundColor;
    if(!backdrop)Object.assign(backing.style,{inset:'0'});
    input.replaceChildren(backing,copy);sync();
  }
  refresh();
  new ResizeObserver(refresh).observe(source);
  const withoutSpotlight=value=>(value||'').replace(/--(?:mx|my|spot-a)\s*:[^;]*;?/g,'').trim();
  new MutationObserver(records=>{
    if(records.some(r=>r.type!=='attributes'||r.attributeName!=='style'||withoutSpotlight(r.oldValue)!==withoutSpotlight(r.target.getAttribute('style'))))refresh();
  }).observe(source,{subtree:true,childList:true,characterData:true,attributes:true,attributeOldValue:true});
  source.addEventListener('lg:refresh',refresh);
  source.addEventListener('load',refresh,true);
  let themeRefresh;
  document.addEventListener('lg:theme',()=>{
    refresh();clearTimeout(themeRefresh);
    // Capture settled computed colors after the canonical 300ms theme fade.
    themeRefresh=setTimeout(refresh,350);
  });
  return sync;
}

const root=document.documentElement;
const ua=navigator.userAgent;
const ios=/iPhone|iPad|iPod/.test(ua)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1);
const nativePath=!ios&&'userAgentData' in navigator&&CSS.supports('backdrop-filter','url(#lg-probe)');
const safariPath=/AppleWebKit/.test(ua)&&(/Version\/.*Safari/.test(ua)||ios)&&!nativePath;
root.dataset.lgPath=nativePath?'native':safariPath?'mirror':'basic';
if(!nativePath&&!safariPath)return;
const syncs=[];let frame=0;
function queueSync(){if(!frame)frame=requestAnimationFrame(()=>{frame=0;syncs.forEach(fn=>fn());root.dataset.mirrorSyncs=String(Number(root.dataset.mirrorSyncs||0)+1);});}
if(safariPath){document.addEventListener('scroll',queueSync,{capture:true,passive:true});document.addEventListener('lg:move',queueSync);window.addEventListener('resize',queueSync);}
const svg=svgNode('svg',{width:0,height:0,'aria-hidden':'true',focusable:'false'});
svg.style.position='absolute';
const defs=svgNode('defs',{});svg.append(defs);document.body.append(svg);
if(nativePath)root.classList.add('refract');
document.querySelectorAll('.lg:not(.lg--lite)').forEach((glass,index)=>{
 if(safariPath&&!glass.dataset.lgSource)return;
 if(safariPath){glass.classList.add('lg-mirrored');syncs.push(installGlassMirror(glass, 'lg-dist-'+index));}
 const filterId='lg-dist-'+index;
const filter = svgNode('filter',{id:filterId,filterUnits:'userSpaceOnUse',primitiveUnits:'userSpaceOnUse',x:0,y:0,'color-interpolation-filters':'sRGB'});
const mapImage = svgNode('feImage',{x:0,y:0,preserveAspectRatio:'none',result:'edgeMap'});
const edgeMaskImage=svgNode('feImage',{x:0,y:0,preserveAspectRatio:'none',result:'edgeMask'});
const edgeFadeImage=svgNode('feImage',{x:0,y:0,preserveAspectRatio:'none',result:'edgeFadeMask'});
// Convert 8-bit midpoint 128 to exactly 0.5, avoiding a center offset.
const normalize = svgNode('feComponentTransfer',{in:'edgeMap',result:'map'});
for (const channel of ['R','G']) normalize.append(svgNode('feFunc'+channel,{type:'linear',slope:255/254,intercept:-1/254}));
const displacementScale=64;
const displace = svgNode('feDisplacementMap',{in:'SourceGraphic',in2:'map',scale:displacementScale,xChannelSelector:'R',yChannelSelector:'G',result:'bent'});
const reflectionBlur=svgNode('feGaussianBlur',{in:'ghostBundle',stdDeviation:'1.15',result:'softReflection'});
const diffuseBlur=svgNode('feGaussianBlur',{in:'bent',stdDeviation:'2.8',result:'diffuseReflection'});
// Narrow symmetric samples model a small spread of ray directions; no broad
// low-frequency layer is mixed across the fold, so it cannot form a gray band.
filter.append(mapImage,normalize,displace,
 svgNode('feDisplacementMap',{in:'SourceGraphic',in2:'map',scale:62.8,xChannelSelector:'R',yChannelSelector:'G',result:'ghostNear'}),
 svgNode('feDisplacementMap',{in:'SourceGraphic',in2:'map',scale:65.2,xChannelSelector:'R',yChannelSelector:'G',result:'ghostFar'}),
 svgNode('feComposite',{in:'ghostNear',in2:'ghostFar',operator:'arithmetic',k1:0,k2:.5,k3:.5,k4:0,result:'ghostPair'}),
 svgNode('feComposite',{in:'bent',in2:'ghostPair',operator:'arithmetic',k1:0,k2:.76,k3:.24,k4:0,result:'ghostBundle'}),
 reflectionBlur,diffuseBlur,
 svgNode('feColorMatrix',{in:'edgeMap',type:'matrix',values:'0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  0 0 1 0 0',result:'reflectionMask'}),
 svgNode('feComposite',{in:'softReflection',in2:'reflectionMask',operator:'in',result:'fadedReflection'}),
 svgNode('feComposite',{in:'bent',in2:'reflectionMask',operator:'out',result:'transmission'}),
 svgNode('feComposite',{in:'fadedReflection',in2:'transmission',operator:'arithmetic',k1:0,k2:1,k3:1,k4:0,result:'axisSoftened'}));
// Tiny wavelength-dependent sample offsets along the SAME displacement map.
// Channel summation (not screen blending) preserves neutral flat colors.
for(const [name,scale,channel] of [['red',60,0],['green',64,1],['blue',68,2]]) {
 const values=new Array(20).fill(0); values[channel*5+channel]=1; values[18]=1;
 filter.append(svgNode('feDisplacementMap',{in:'SourceGraphic',in2:'map',scale,xChannelSelector:'R',yChannelSelector:'G',result:name+'Sample'}),
  svgNode('feColorMatrix',{in:name+'Sample',type:'matrix',values:values.join(' '),result:name}));
}
filter.append(
 svgNode('feComposite',{in:'red',in2:'green',operator:'arithmetic',k1:0,k2:1,k3:1,k4:0,result:'rg'}),
 svgNode('feComposite',{in:'rg',in2:'blue',operator:'arithmetic',k1:0,k2:1,k3:1,k4:0,result:'dispersion'}),
 svgNode('feGaussianBlur',{in:'dispersion',stdDeviation:'1.6',result:'softDispersion'}),
 svgNode('feGaussianBlur',{in:'bent',stdDeviation:'18',result:'edgeWash'}),
 svgNode('feComposite',{in:'softDispersion',in2:'diffuseReflection',operator:'arithmetic',k1:0,k2:.85,k3:.15,k4:0,result:'edgeFaded'}),
 edgeMaskImage,
 svgNode('feComposite',{in:'edgeFaded',in2:'edgeMask',operator:'in',result:'edgeDetail'}),
 svgNode('feComposite',{in:'axisSoftened',in2:'edgeMask',operator:'out',result:'interior'}),
 svgNode('feComposite',{in:'edgeDetail',in2:'interior',operator:'arithmetic',k1:0,k2:1,k3:1,k4:0,result:'chromaticEdge'}),
 edgeFadeImage,
 svgNode('feComposite',{in:'edgeWash',in2:'edgeFadeMask',operator:'in',result:'washedEdge'}),
 svgNode('feComposite',{in:'chromaticEdge',in2:'edgeFadeMask',operator:'out',result:'remainingEdge'}),
 svgNode('feComposite',{in:'washedEdge',in2:'remainingEdge',operator:'arithmetic',k1:0,k2:1,k3:1,k4:0,result:'opticalResult'}));
defs.append(filter);
// All blur radii share the optical band's size adaptation, including edge wash.
const blurRadii=Array.from(filter.querySelectorAll('feGaussianBlur'),el=>[el,Number(el.getAttribute('stdDeviation'))]);
glass.style.setProperty('--lg-filter','url(#'+filterId+')');

let mapSize='';
const mapDensity=Number(glass.dataset.lgMapScale||1);
function updateMap() {
 const w=glass.clientWidth,h=glass.clientHeight;
 if(safariPath)Object.assign(glass.querySelector('.lg-mirror-surface').style,{width:w+'px',height:h+'px'});
 if (!w || !h) return; // Closed dialogs are initialized when they become visible.
 const radius=Math.min(parseFloat(getComputedStyle(glass,'::before').borderTopLeftRadius),w/2,h/2);
 const nextSize=`${w}:${h}:${radius}`;
 if(nextSize===mapSize)return;
 mapSize=nextSize;
 root.dataset.mapBuilds=String(Number(root.dataset.mapBuilds||0)+1);
 // Each edge owns at most 22% of the shortest dimension. Opposite bands
 // stay separated by an unaffected center; large surfaces retain 39.2px.
 const opticalScale=Math.min(1,.22*Math.min(w,h)/39.2);
 const unit=.35*opticalScale;
 const sheet=false;
 const mapWidth=w*mapDensity,mapHeight=h*mapDensity;
 const canvas=document.createElement('canvas'); canvas.width=mapWidth; canvas.height=mapHeight;
 const context=canvas.getContext('2d'); const pixels=context.createImageData(mapWidth,mapHeight);
 const edgePixels=context.createImageData(mapWidth,mapHeight);
 const fadePixels=context.createImageData(mapWidth,mapHeight);
 for(let y=0;y<mapHeight;y++) for(let x=0;x<mapWidth;x++) {
  const sampleX=(x+.5)/mapDensity,sampleY=(y+.5)/mapDensity;
  const px=sampleX-w/2, py=sampleY-h/2;
  const qx=Math.abs(px)-(w/2-radius), qy=Math.abs(py)-(h/2-radius);
  const ox=Math.max(qx,0),oy=Math.max(qy,0), len=Math.hypot(ox,oy);
  const distance=sheet ? h-sampleY : -(len+Math.min(Math.max(qx,qy),0)-radius);
  let nx=0,ny=0;
  // A notification sheet has one visible horizontal optical edge.
  // Its offscreen top and viewport sides must not act as a second lens.
  if(sheet) ny=-1;
  else if(len>0) { nx=-Math.sign(px)*ox/len; ny=-Math.sign(py)*oy/len; }
  else if(qx>qy) nx=-Math.sign(px); else ny=-Math.sign(py);
  const d=Math.max(0,distance)/unit;
  const shift=(sourceDistance(d)-d)*unit;
  const index=(y*mapWidth+x)*4;
  pixels.data[index]=Math.round(128+nx*shift/displacementScale*254);
  pixels.data[index+1]=Math.round(128+ny*shift/displacementScale*254);
  pixels.data[index+2]=Math.round(255*reflectionWeight(d)); pixels.data[index+3]=255;
  edgePixels.data[index]=255; edgePixels.data[index+1]=255; edgePixels.data[index+2]=255;
  edgePixels.data[index+3]=Math.round(255*edgeWeight(d));
  // The colored fringe develops first; only the last few pixels lose detail.
  fadePixels.data[index]=255; fadePixels.data[index+1]=255; fadePixels.data[index+2]=255;
  fadePixels.data[index+3]=Math.round(255*.95*Math.pow(edgeWeight(d),3));
 }
 context.putImageData(pixels,0,0);
 for (const el of [filter,mapImage,edgeMaskImage,edgeFadeImage]) { el.setAttribute('width',w); el.setAttribute('height',h); }
 if(safariPath){
  // Relative bounds keep Safari's CSS filter region and feImage subregions
  // aligned with the painted pane when page zoom changes.
  filter.setAttribute('filterUnits','objectBoundingBox');
  filter.setAttribute('width','1');filter.setAttribute('height','1');
  for(const image of [mapImage,edgeMaskImage,edgeFadeImage]){image.setAttribute('width','100%');image.setAttribute('height','100%');}
 }
 mapImage.setAttribute('href',canvas.toDataURL());
 context.putImageData(edgePixels,0,0);
 edgeMaskImage.setAttribute('href',canvas.toDataURL());
 context.putImageData(fadePixels,0,0);
 edgeFadeImage.setAttribute('href',canvas.toDataURL());
 for(const [el,radius] of blurRadii) el.setAttribute('stdDeviation',String(radius*opticalScale));
 if(safariPath){
  glass.querySelector('.lg-mirror-surface').style.filter='url(#'+filterId+')';
  queueSync();
 }

}

 new ResizeObserver(updateMap).observe(glass);
});
})();
/* Part 3: cursor spotlight (1:1, direct manipulation) */
(function () {
  var fine = matchMedia("(hover: hover) and (pointer: fine)").matches;
  var still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (!fine || still) return;

  document.querySelectorAll(".lg").forEach(function (el) {
    el.addEventListener("pointermove", function (e) {
      var r = el.getBoundingClientRect();
      el.style.setProperty("--mx", (e.clientX - r.left) + "px");
      el.style.setProperty("--my", (e.clientY - r.top) + "px");
    });
    // No reset on pointerleave: the spotlight fades out in place
    // via the --spot-a hover transition instead of snapping away.
  });
})();



/* Optional appearance menu. Omit #themeToggle to omit the entire component. */
(function () {
 const root=document.documentElement, button=document.getElementById('themeToggle');
 if(!button) return;
 const zh=document.documentElement.lang.startsWith('zh');
 const title=zh?'外观设置':'Appearance', light=zh?'浅色':'Light', dark=zh?'深色':'Dark';
 const label=zh?'玻璃透明度':'Glass transparency';
 button.setAttribute('aria-label',title);
 button.setAttribute('aria-controls','lgAppearance');
 button.setAttribute('aria-expanded','false');
 const panel=document.createElement('section');
 panel.id='lgAppearance'; panel.className='lg-appearance'; panel.setAttribute('popover','auto');
 panel.setAttribute('aria-label',title);
 panel.innerHTML='<h2>'+title+'</h2><div class="lg-theme-options"><button type="button" class="lg-chip" data-lg-theme="light">'+light+'</button><button type="button" class="lg-chip" data-lg-theme="dark">'+dark+'</button></div><label for="lgTransparency">'+label+'</label><input id="lgTransparency" type="range" min="5" max="95" value="40">';
 document.body.append(panel);
 const slider=panel.querySelector('input');
 let customized=false;
 function syncTheme(){
   const theme=root.dataset.theme || (matchMedia('(prefers-color-scheme:dark)').matches?'dark':'light');
   panel.querySelectorAll('[data-lg-theme]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.lgTheme===theme)));
   if(!customized) slider.value=Math.round((1-parseFloat(getComputedStyle(root).getPropertyValue('--lg-tint-a')))*100);
 }
 syncTheme();
 function place(){
   const r=button.getBoundingClientRect();
   panel.style.left=Math.max(12,Math.min(innerWidth-panel.offsetWidth-12,r.right-panel.offsetWidth))+'px';
   panel.style.top=Math.max(12,Math.min(innerHeight-panel.offsetHeight-12,r.bottom+10))+'px';
 }
 button.addEventListener('click',()=>{panel.togglePopover();if(panel.matches(':popover-open'))place();});
 panel.addEventListener('toggle',()=>button.setAttribute('aria-expanded',String(panel.matches(':popover-open'))));
 panel.querySelectorAll('[data-lg-theme]').forEach(b=>b.addEventListener('click',()=>{root.dataset.theme=b.dataset.lgTheme;syncTheme();document.dispatchEvent(new Event('lg:theme'));}));
 slider.addEventListener('input',()=>{customized=true;root.style.setProperty('--lg-tint-a',String(1-Number(slider.value)/100));});
 document.addEventListener('keydown',e=>{if(e.key==='Escape' && panel.matches(':popover-open')){panel.hidePopover();button.focus();e.preventDefault();}});
 panel.addEventListener('focusout',e=>{if(e.relatedTarget && !panel.contains(e.relatedTarget) && e.relatedTarget!==button)panel.hidePopover();});
 window.addEventListener('resize',()=>{if(panel.matches(':popover-open'))place();});
 document.addEventListener('scroll',()=>{if(panel.matches(':popover-open'))place();},true);
 matchMedia('(prefers-color-scheme:dark)').addEventListener('change',()=>{syncTheme();document.dispatchEvent(new Event('lg:theme'));});
})();

/* Optional shared selection; links keep keyboard and navigation semantics. */
(function () {
 const reduced=matchMedia('(prefers-reduced-motion: reduce)');
 document.querySelectorAll('[data-lg-nav]').forEach(nav=>{
  const source=nav.querySelector(':scope > .lg-nav-items'), lens=nav.querySelector(':scope > .lg-selection');
  const links=[...source.querySelectorAll('a[href^="#"]')];
  const targets=links.map(a=>document.querySelector(a.getAttribute('href')));
  let selected=0,drag=null,scrollFrame=0,scrolling=false;
  function moved(){document.dispatchEvent(new Event('lg:move'));}
  function box(i){const a=links[i].getBoundingClientRect(),n=nav.getBoundingClientRect();return{x:a.left-n.left-nav.clientLeft-3,y:a.top-n.top-nav.clientTop-3,w:a.width+6,h:a.height+6};}
  function axis(){const first=box(0),last=box(links.length-1);return Math.abs(last.y-first.y)>Math.abs(last.x-first.x)?'y':'x';}
  function destination(i){
   const margin=parseFloat(getComputedStyle(targets[i]).scrollMarginTop);
   const offset=margin || (axis()==='y'?24:nav.offsetHeight+24);
   return Math.max(0,Math.min(document.documentElement.scrollHeight-innerHeight,targets[i].getBoundingClientRect().top+scrollY-offset));
  }
  function place(i){const b=box(i);Object.assign(lens.style,{width:b.w+'px',height:b.h+'px',transform:`translate(${b.x}px,${b.y}px)`});moved();}
  function mark(i){selected=i;links.forEach((a,j)=>j===i?a.setAttribute('aria-current','location'):a.removeAttribute('aria-current'));place(i);}
  function stopScroll(){cancelAnimationFrame(scrollFrame);scrollFrame=0;scrolling=false;}
  function go(i){
   stopScroll();mark(i);
   const start=scrollY,top=destination(i);
   if(reduced.matches){window.scrollTo({top,behavior:'instant'});return;}
   scrolling=true;const began=performance.now();
   function step(now){const t=Math.min(1,(now-began)/350);window.scrollTo({top:start+(top-start)*(1-Math.pow(1-t,3)),behavior:'instant'});if(t<1)scrollFrame=requestAnimationFrame(step);else{scrolling=false;scrollFrame=0;}}
   scrollFrame=requestAnimationFrame(step);
  }
  links.forEach((a,i)=>a.addEventListener('click',e=>{e.preventDefault();go(i);}));
  lens.addEventListener('pointerdown',e=>{
   if(!e.isPrimary||e.button!==0)return;
   stopScroll();const direction=axis();
   drag={id:e.pointerId,axis:direction,start:direction==='x'?e.clientX:e.clientY,box:box(selected),target:selected};lens.setPointerCapture(e.pointerId);
  });
  lens.addEventListener('pointermove',e=>{
   if(!drag||drag.id!==e.pointerId)return;
   e.preventDefault();const a=drag.axis,d=(a==='x'?e.clientX:e.clientY)-drag.start;
   const position=Math.max(box(0)[a],Math.min(box(links.length-1)[a],drag.box[a]+d));
   drag.target=links.map((_,i)=>i).reduce((x,y)=>Math.abs(box(x)[a]-position)<Math.abs(box(y)[a]-position)?x:y);
   lens.style.transform=`translate(${a==='x'?position:drag.box.x}px,${a==='y'?position:drag.box.y}px)`;moved();
  });
  function end(commit){if(!drag)return;const state=drag;drag=null;if(lens.hasPointerCapture(state.id))lens.releasePointerCapture(state.id);if(commit)go(state.target);else place(selected);}
  lens.addEventListener('pointerup',()=>end(true));lens.addEventListener('pointercancel',()=>end(false));lens.addEventListener('lostpointercapture',()=>end(false));
  document.addEventListener('keydown',e=>{if(e.key==='Escape'){end(false);stopScroll();}else if(['ArrowDown','ArrowUp','PageDown','PageUp','Home','End',' '].includes(e.key))stopScroll();});
  window.addEventListener('wheel',stopScroll,{passive:true});window.addEventListener('touchstart',stopScroll,{passive:true});
  window.addEventListener('scroll',()=>{if(scrolling||drag)return;let i=0;targets.forEach((_,j)=>{if(destination(j)<=scrollY+2)i=j;});if(i!==selected)mark(i);},{passive:true});
  new ResizeObserver(()=>{end(false);place(selected);}).observe(source);
  mark(0);
 });
})();
