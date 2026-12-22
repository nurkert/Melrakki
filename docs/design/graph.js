// SPDX-License-Identifier: AGPL-3.0-or-later
// One graph for the whole timeline. Every parallel thing owns a lane that runs through time and never moves sideways.
// Threads fork at the message they answer and merge back. Mails, services and orders start on their own and end with a check.
// Bends stay inside one row, so the app can paint each row on its own.
window.V={mode:MODE,ox:null,bead:null,w:{},check:'<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.500 4.500L19 7.500"/></svg>',
cols(L,ms){const col={},busy=[];const id=m=>m.br||m.ln||m.net,span=l=>{const p=ms.map((m,i)=>id(m)===l.id?i:-1).filter(i=>i>=0),r=ms.findIndex(m=>m.root===l.id);return[r>=0?r:p[0],l.done?p[p.length-1]:1e9]};
 L.map(l=>[l,...span(l)]).sort((a,b)=>(b[0].main?1:0)-(a[0].main?1:0)||a[1]-b[1]).forEach(([l,a,b])=>{let c=0;while(busy[c]!==undefined&&busy[c]>=a)c++;busy[c]=b;col[l.id]=c});return col},
// x: first column, exactly above the first tab's symbol. r: corner radius, step: distance between nested bends, lead: last straight piece above a tab
width:(l,one,sel=V.sel)=>one?3:sel===l.id?4:2,
geo(){const P=innerWidth<=760;return{...(P?{x:15,gap:18,pad:16}:{x:17,gap:24,pad:27}),r:11,step:10,lead:6}},
// height the bends need above the tabs
turn(L,ms){const E=V.geo(),C=V.cols(L,ms),n=L.filter(l=>!l.done).filter((l,i)=>i||C[l.id]).length;return n?2*E.r+E.lead+(n-1)*E.step:12},
graph(shown,L,anim,sel){
 const box=document.querySelector('#msgs');box.querySelectorAll('.graph').forEach(k=>k.remove());V.st=null;if(box.classList.contains('nog')||!L.length){V.edge();return}
 const R=box.getBoundingClientRect(),els=[...box.querySelectorAll('.ln')],ms=shown.filter(m=>!m.day),one=L.length<2,P=innerWidth<=760,E=V.geo(),X0=one?(P?25:27):E.x,sc=box.parentNode,y0=sc.scrollTop-90,yh=sc.clientHeight,H=box.scrollHeight,G=TOKENS.durations.grow*1000,C=V.cols(L,ms),hr=P?10:11;
 const when=y=>{const p=Math.max(0,Math.min(1,(y-y0)/yh));return Math.round(G*(1-Math.cbrt(1-p)))},on=l=>anim===true||anim===l.id,dl=(l,y,e=0)=>on(l)?` style="animation-delay:${(anim===true?when(y):0)+e}ms"`:'';
 let ties='',br='',trunk='',up='',html='';const st=[];
 const N=ms.map((m,i)=>{const e=els[i],q=(e.querySelector('.mail,.alb,.b')||e).getBoundingClientRect(),h=q.height;return{m,id:m.br||m.ln||m.net,l:q.left-R.left,y:q.top-R.top+Math.min(h/2,m.subject?28:22),t:q.top-R.top,b:q.bottom-R.top,fi:e.classList.contains('fi')||!!m.subject}});
 const gaps=[...box.querySelectorAll('.gap')].map(e=>{const q=e.getBoundingClientRect();return[q.top-R.top-3,q.bottom-R.top+3]});
 const mainL=L.find(k=>k.main),mx=mainL?X0+C[mainL.id]*E.gap:X0;
 L.forEach(l=>{const c=C[l.id],x=X0+c*E.gap,p=N.filter(n=>n.id===l.id);if(!p.length)return;const root=N.find(n=>n.m.root===l.id),f=p[0].y,z=p[p.length-1].y,wd=V.width(l,one,sel),old=V.w[l.id]||wd,k=l.color,own=!root&&!l.main;V.w[l.id]=wd;
  const s=root?root.y:l.main?Math.max(y0-40,-120):f,end=l.done?z:H;
  let d=root?`M${mx} ${s}C${mx} ${s+20} ${x} ${s+18} ${x} ${s+38}`:`M${x} ${s}`;
  const run=(a,b)=>{let o='';if(V.ox&&V.ox.id===l.id&&V.ox.b>a){o+=`V${V.ox.t}`;for(let y=V.ox.t;y<=V.ox.b;y+=4)o+=`L${(x+V.ox(y)).toFixed(2)} ${y}`}return o+`V${b}`};
  let from=root?s+38:s;gaps.filter(q=>q[0]>from&&q[1]<end).forEach(q=>{d+=run(from,q[0])+`M${x} ${q[1]}`;from=q[1]});d+=run(from,end);
  if(l.done&&root)d+=`C${x} ${z+20} ${mx} ${z+18} ${mx} ${z+38}`;
  const len=end-s+80,A=on(l)?` class="stem" style="stroke-dasharray:${len};--len:${len};animation-delay:${anim===true?when(s):0}ms"`:'';
  const line=`<g data-ln="${l.id}">${root&&c>1?`<path d="M${mx} ${s}C${mx} ${s+20} ${x} ${s+18} ${x} ${s+38}" stroke="var(--dotb)" stroke-width="9"/>`:''}${gaps.map(q=>q[0]>s&&q[1]<end?`<path d="M${x} ${q[0]}V${q[1]}" stroke="${k}" stroke-width="${wd}" stroke-dasharray="1 7"/>`:'').join('')}<path d="${d}" stroke="${k}" stroke-width="${wd}" data-w="${old}"${A}/></g>`;
  if(l.main)trunk+=line;else br+=line;
  const flying=V.bead&&V.bead.id===l.id;
  p.forEach((n,i)=>{if(flying&&i===p.length-1)return;if(!one&&n.fi)ties+=`<path data-ln="${l.id}" class="tie" d="M${x} ${n.y}H${n.l}" stroke="${k}"${dl(l,n.y,120)}/>`;
   const head=!i&&!one&&own,fin=l.done&&!root&&i===p.length-1;
   if(head||fin)html+=`<i class="hd" data-ln="${l.id}" style="--n:${k};left:${x-hr}px;top:${n.y-hr}px;${on(l)?`animation-delay:${anim===true?when(n.y):0}ms`:'animation:none'}">${fin?V.check:V.icon(l)}</i>`;
   else if(n.fi)up+=`<circle data-ln="${l.id}" class="bud" cx="${x+(V.ox&&V.ox.id===l.id&&n.y>V.ox.t&&n.y<V.ox.b?V.ox(n.y):0)}" cy="${n.y}" r="6" fill="${k}"${dl(l,n.y)}/>`});
  if(flying){const B=V.bead,sy=y0+90+yh-V.foot()-20,y=sy+(z-sy)*B.p,q=1+B.v*2.4;up+=`<ellipse cx="${x}" cy="${y}" rx="${6/Math.sqrt(q)}" ry="${6*q}" fill="${k}"/>`}
  st.push({l,x,s:f,z:l.done?z:1e9,root})});
 box.insertAdjacentHTML('afterbegin',`<svg class="graph${anim?' draw':''}" aria-hidden="true" fill="none">${ties}${br}${trunk}</svg>`);box.insertAdjacentHTML('beforeend',`<svg class="graph up${anim?' draw':''}" aria-hidden="true">${up}</svg><div class="graph hds${anim?' draw':''}" aria-hidden="true">${html}</div>`);
 V.st=st;V.R=R;V.sel=sel;V.edge();return[...box.querySelectorAll('path[data-w]')]},
foot:()=>parseFloat(document.querySelector('#app').style.getPropertyValue('--foot'))||0,
// What stays on screen while scrolling: lane symbols at the top, the ends of the open lanes at the bottom.
// Lanes end like a metro map: straight down or with two round corners. The outermost bends first, so nothing crosses.
edge(){const fan=document.querySelector('#fan'),pin=document.querySelector('#lpin'),box=document.querySelector('#msgs'),sc=box.parentNode;if(!V.st||!V.st.length){fan.innerHTML=pin.innerHTML='';return}
 const {r,step,lead}=V.geo(),F=fan.getBoundingClientRect(),B=box.getBoundingClientRect(),S=sc.getBoundingClientRect(),topY=S.top-B.top+84,one=V.st.length<2,css=k=>parseFloat(document.querySelector('#app').style.getPropertyValue(k))||0;
 pin.innerHTML=one?'':V.st.filter(q=>q.s<topY-8&&q.z>topY+16).map(q=>`<i class="hd" data-ln="${q.l.id}" style="--n:${q.l.color};left:${q.x+B.left-S.left-(innerWidth<=760?8:11)}px;top:73px">${V.icon(q.l)}</i>`).join('');
 if(F.height){const ends=V.st.filter(q=>!q.l.done).map(q=>{const t=document.querySelector(`#tabs:not([hidden]) [data-ln="${q.l.id}"] i`)||document.querySelector('#via'),k=t.getBoundingClientRect(),x=B.left+q.x-F.left,tx=k.left+k.width/2-F.left;return{q,x,tx,ty:(t.closest('#tabs button')||t).getBoundingClientRect().top-F.top,d:Math.abs(tx-x)<1?0:Math.sign(tx-x)}}),top=F.height-css('--foot')-css('--turn');
  const nest=[...ends.filter(e=>e.d<0).reverse(),...ends.filter(e=>e.d>0)];
  fan.innerHTML=ends.map(e=>{const{q,x,tx,ty,d}=e,s=Math.max(top-34,q.s+B.top-F.top),w=V.width(q.l,one);if(s>top)return'';let p=`M${x} ${s}`;
   if(d){const c=Math.min(r,Math.abs(tx-x)/2),y=ty-lead-r-nest.indexOf(e)*step;p+=`V${y-c}A${c} ${c} 0 0 ${d>0?0:1} ${x+d*c} ${y}H${tx-d*c}A${c} ${c} 0 0 ${d>0?1:0} ${tx} ${y+c}`}
   return`<path data-ln="${q.l.id}" d="${p}V${ty+2}" stroke="${q.l.color}" stroke-width="${w}"/>`}).join('')}
 V.dim&&V.dim()}};
// Liquid glass: the rim refracts the background like a lens. Falls back to frosted glass.
window.glass=(()=>{const ok=/Chrome\//.test(navigator.userAgent),NSV='http://www.w3.org/2000/svg';let svg,n=0;
const make=el=>{const w=Math.round(el.offsetWidth),h=Math.round(el.offsetHeight);if(!w||!h||el._g===w+'x'+h)return;el._g=w+'x'+h;
 const r=Math.min(parseFloat(getComputedStyle(el).borderTopLeftRadius)||0,h/2,w/2),c=document.createElement('canvas');c.width=w;c.height=h;const g=c.getContext('2d'),I=g.createImageData(w,h),B=Math.min(16,h*.36);
 for(let y=0;y<h;y++)for(let x=0;x<w;x++){const px=x+.5-w/2,py=y+.5-h/2,qx=Math.abs(px)-(w/2-r),qy=Math.abs(py)-(h/2-r);let nx=0,ny=0,d;if(qx>0&&qy>0){const L=Math.hypot(qx,qy);d=r-L;nx=qx/L;ny=qy/L}else if(qx>qy){d=r-qx;nx=1}else{d=r-qy;ny=1}const t=Math.max(0,Math.min(1,1-d/B)),m=t*t,i=(y*w+x)*4;I.data[i]=128-Math.sign(px)*nx*m*127;I.data[i+1]=128-Math.sign(py)*ny*m*127;I.data[i+2]=128;I.data[i+3]=255}
 g.putImageData(I,0,0);if(!svg){svg=document.createElementNS(NSV,'svg');svg.setAttribute('width',0);svg.setAttribute('height',0);svg.style.position='absolute';document.body.append(svg)}
 const id=el._id||(el._id='lens'+n++),old=svg.querySelector('#'+id);old&&old.remove();
 svg.insertAdjacentHTML('beforeend',`<filter id="${id}" x="0" y="0" width="${w}" height="${h}" filterUnits="userSpaceOnUse" primitiveUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feImage href="${c.toDataURL()}" x="0" y="0" width="${w}" height="${h}" preserveAspectRatio="none" result="m"/><feGaussianBlur in="SourceGraphic" stdDeviation="2.5" result="b"/><feDisplacementMap in="b" in2="m" scale="44" xChannelSelector="R" yChannelSelector="G"/></filter>`);
 el.style.backdropFilter=`url(#${id}) saturate(1.5)`};
return()=>{if(!ok||matchMedia('(prefers-reduced-transparency:reduce)').matches)return;document.querySelectorAll('.glass').forEach(make)}})();