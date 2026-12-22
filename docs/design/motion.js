// SPDX-License-Identifier: AGPL-3.0-or-later

/* Motion: springs that start from the visible state and never block input. */
const spring=(z,resp)=>{const w=2*Math.PI/resp,T=z<1?resp*2.1:resp*1.5,p=[];for(let i=0;i<=40;i++){const t=T*i/40,d=w*Math.sqrt(1-z*z);p.push((i===40?1:z<1?1-Math.exp(-z*w*t)*(Math.cos(d*t)+z*w/d*Math.sin(d*t)):1-(1+w*t)*Math.exp(-w*t)).toFixed(4))}return{duration:T*1000,easing:`linear(${p.join(',')})`}};
const Z=k=>TOKENS.durations[k]*1000,SOFT=spring(TOKENS.springs.soft.damping,TOKENS.springs.soft.response),POP=spring(TOKENS.springs.pop.damping,TOKENS.springs.pop.response);
const an=(el,kf,o={})=>el&&el.animate(kf,{...SOFT,fill:'backwards',...o});
const phone=()=>innerWidth<=760;
const fx=document.createElement('div');fx.id='fx';root.append(fx);
function ghost(el,r=el.getBoundingClientRect()){const g=el.cloneNode(true);g.hidden=false;g.inert=true;Object.assign(g.style,{position:'fixed',inset:'auto',width:r.width+'px',height:r.height+'px',margin:0,left:r.left+'px',top:r.top+'px',translate:'none'});return g}
const fly=(g,kf,o)=>{fx.append(g);const a=an(g,kf,{...o,fill:'both'});a.onfinish=a.oncancel=()=>g.remove();return a};
const body=l=>l.querySelector('.mail,.order,.alb,.b')||l;
function snap(){const m=new Map(),L=[...document.querySelectorAll('#msgs>.ln')],ms=shown.filter(x=>!x.day);L.forEach((l,i)=>m.set(ms[i],{l,el:body(l),r:body(l).getBoundingClientRect()}));
 const act={};for(const [k,q] of [['seg','#seg [aria-pressed=true]'],['grp','.grp [aria-pressed=true]'],['row','#sl [aria-current]']]){const e=$(q);if(e&&e.offsetWidth)act[k]={e,r:e.getBoundingClientRect()}}
 return{m,act,cur:s.cur,grp:s.grp,ruled:s.ruled,view:root.dataset.view,panel:s.panel}}
let liveT=0;function live(ms,sent){const t0=performance.now(),RISE=300;cancelAnimationFrame(liveT);const f=()=>{const t=performance.now()-t0,c=cur();
 if(sent&&!c.ro){const p=Math.min(1,t/RISE),e=1-(1-p)**3;V.bead=p<1?{id:lid(sent),p:e,v:(1-p)**2,y:0}:null;if(p<1)V.ox=null;else{const k=(t-RISE)/1000,L=[...document.querySelectorAll('#msgs>.ln')].pop(),R=$('#msgs').getBoundingClientRect(),b=body(L).getBoundingClientRect(),t0y=b.top-R.top,h=b.height,amp=4*Math.exp(-9*k)*Math.sin(30*k);V.ox=y=>amp*Math.sin(Math.PI*Math.max(0,Math.min(1,(y-t0y)/h)));Object.assign(V.ox,{id:lid(sent),t:t0y,b:t0y+h})}}
 const end=t>=ms;if(end){V.ox=null;V.bead=null}draw(false);if(!end)liveT=requestAnimationFrame(f)};f()}
function glide(a,b){if(!a||!b||a.e===b.e&&a.r.top===b.r.top&&a.r.left===b.r.left)return;const A0=a.r,B=b.r;if(Math.abs(A0.left-B.left)+Math.abs(A0.top-B.top)<2)return;const P=b.e.parentNode,R=P.getBoundingClientRect(),cs=getComputedStyle(b.e),t=document.createElement('i');t.className='thumb';t.setAttribute('aria-hidden','true');Object.assign(t.style,{left:B.left-R.left+P.scrollLeft+'px',top:B.top-R.top+P.scrollTop+'px',width:B.width+'px',height:B.height+'px',background:cs.backgroundColor,borderRadius:cs.borderRadius,boxShadow:cs.boxShadow});P.append(t);b.e.classList.add('gl');
 const x=an(t,[{transform:`translate(${A0.left-B.left}px,${A0.top-B.top}px)`,width:A0.width+'px',height:A0.height+'px'},{transform:'none',width:B.width+'px',height:B.height+'px'}]);x.onfinish=x.oncancel=()=>{t.remove();b.e.classList.remove('gl')}}
function move(fn){cancelAnimationFrame(liveT);V.ox=V.bead=null;
 const S=snap(),side=$('#side'),main=$('#main'),pn=$('#panel');
 if(calm.matches){fn();wire();if(S.cur!==s.cur||S.grp!==s.grp||S.ruled!==s.ruled)$('#msgs').animate([{opacity:0},{opacity:1}],Z('fast'));return}
 const pg=S.panel&&!pn.hidden?ghost(pn):null,sg=phone()&&S.view==='list'?ghost(side):null,mg=phone()&&S.view==='chat'?ghost(main):null;
 fn();const N=snap();
 if(phone()&&S.view!==N.view){
  if(N.view==='chat'&&sg){fly(sg,[{transform:'none'},{transform:'translateX(-28%)',opacity:.4}]);main.style.zIndex=9;main.style.position='relative';const a=an(main,[{transform:'translateX(100%)'},{transform:'none'}]);a.onfinish=()=>{main.style.zIndex=main.style.position=''}}
  else if(mg){an(side,[{transform:'translateX(-28%)'},{transform:'none'}]);fly(mg,[{transform:'none'},{transform:'translateX(100%)'}])}
  wire();return}
 for(const k in N.act)if(k!=='grp'||S.ruled===N.ruled)glide(S.act[k],N.act[k]);
 if(S.cur!==N.cur||S.grp!==N.grp){wire();const d=S.cur===N.cur?0:10;an($('#msgs'),[{opacity:0,transform:`translateY(${d}px)`},{opacity:1,transform:'none'}],{duration:Z('base-t')});if(S.cur!==N.cur)[...$('#who').children].forEach(e=>an(e,[{opacity:0,transform:'translateY(5px)'},{opacity:1,transform:'none'}],{duration:Z('base-t')}))}
 else if(S.ruled!==N.ruled){if(N.ruled)wire();else{document.querySelectorAll('#msgs>.graph').forEach(g=>g.remove());V.hold=true;setTimeout(()=>{V.hold=false;seen=null;wire()},430)}
  const big=N.ruled?S:N,sm=N.ruled?N:S,cards=[...sm.m.values()],box=$('#scroll').getBoundingClientRect();let i=0;
  for(const [m,o] of big.m){const c=cards[m.br==='cup'?1:0];if(!m.br||!c)continue;const a=o.r,b=c.r,art={x:b.left+b.width*.2,y:b.top+Math.min(b.height/2,100)},to=`translate(${art.x-a.left-a.width/2}px,${Math.max(box.top,art.y)-a.top-a.height/2}px) scale(.22)`;
   if(N.ruled){if(a.top<box.bottom)fly(ghost(o.el,a),[{transform:'none',opacity:1},{opacity:1,offset:.45},{transform:to,opacity:0}],{delay:i++*45})}
   else an(o.el,[{transform:to,opacity:0},{transform:'none',opacity:1}],{delay:i++*30})}
  if(N.ruled){cards.forEach((c,k)=>{an(c.el,[{transform:'scale(.94)',opacity:0},{transform:'none',opacity:1}],{...POP,delay:110+k*70});c.el.querySelectorAll('li').forEach((l,j)=>an(l,[{opacity:0,transform:'scaleX(0)',transformOrigin:'left'},{opacity:1,transform:'none',transformOrigin:'left'}],{delay:330+k*80+j*60,duration:Z('base-t')}))})}}
 else{let moved=false;for(const [m,o] of N.m){const p=S.m.get(m);if(p){const dx=(m.me?p.r.right-o.r.right:p.r.left-o.r.left),dy=p.r.top-o.r.top;if(Math.abs(dx)+Math.abs(dy)>1){moved=true;an(o.l,[{transform:`translate(${dx}px,${dy}px)`},{transform:'none'}])}}
   else if(m.me){moved=true;const c=$('#draft').getBoundingClientRect();an(o.l,[{transform:`translate(${c.left-o.r.left}px,${c.top-o.r.top}px)`},{transform:'none'}],POP);an(o.el,[{opacity:.2},{opacity:1}],{duration:Z('fast')})}
   else an(o.l,[{opacity:0},{opacity:1}],{duration:Z('fast')})}
  wire();const last=shown[shown.length-1],sent=last&&last.me&&!S.m.has(last)&&S.m.size<N.m.size;if(moved)live(sent?900:640,sent&&last)}
 if(!S.panel&&s.panel){const c=[...N.m.values()].find(o=>o.el.dataset.m!==undefined&&shown[o.el.dataset.m]===s.panel),y=c?c.r.top+c.r.height/2-innerHeight/2:0;an(pn,[{transform:phone()?'translateY(100%)':`translate(-70px,${y*.35}px) scale(.94)`,opacity:phone()?1:0},{transform:'none',opacity:1}])}
 else if(pg&&!s.panel)fly(pg,[{transform:'none',opacity:1},{transform:phone()?'translateY(100%)':'translateX(60px) scale(.97)',opacity:phone()?1:0}],{duration:Z('base-t')});
 else if(S.panel!==s.panel)an($('#pb'),[{opacity:0},{opacity:1}],{duration:Z('fast')})}
{const o=A.new,c=A.close,l=A.lock,u=A.unlock,m=A.mode;
A.new=b=>{o(b);if(calm.matches)return;const d=$('#dnew'),r=d.getBoundingClientRect(),e=document.querySelector('[data-a=new]').getBoundingClientRect();an(d,[{transform:`translate(${e.left+e.width/2-r.left-r.width/2}px,${e.top+e.height/2-r.top-r.height/2}px) scale(.08)`,opacity:0},{opacity:1,offset:.35},{transform:'none',opacity:1}])};
A.lock=b=>{l(b);if(calm.matches)return;an($('#lock'),[{opacity:0},{opacity:1}],{duration:Z('base-t')});an($('#lock svg'),[{transform:'scale(1.5)'},{transform:'none'}],POP)};
A.unlock=b=>{const g=calm.matches?null:ghost($('#lock'));u(b);if(!g)return;fly(g,[{opacity:1},{opacity:0}],{duration:Z('base-t')});an(g.querySelector('svg'),[{transform:'none'},{transform:'scale(2.6)'}]);an($('#main'),[{transform:'scale(.985)'},{transform:'none'}])};
A.mode=b=>{if(calm.matches||!document.startViewTransition)return m(b);const v=document.startViewTransition(()=>m(b));v.ready.catch(()=>{});v.finished.catch(()=>{})};}
