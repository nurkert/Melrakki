// SPDX-License-Identifier: AGPL-3.0-or-later
// Voice messages: one is played and goes on when the chat changes, with a bar in the list. Recording is simulated.
const vt=n=>`${Math.floor(n/60)}:${String(Math.floor(n%60)).padStart(2,'0')}`;
let now=null;// what plays: its chat, how long it is, and the place in it
const voices=()=>[...document.querySelectorAll('#msgs .vo')],barOf=()=>$('#plb');
function paint(){
 const el=now&&now.k===s.cur?voices().find(e=>+e.dataset.n===now.n):null;
 voices().forEach(e=>{const on=e===el;e.classList.toggle('now',on);const u=[...e.querySelectorAll('u')],at=on?now.at/now.len:0;u.forEach((x,i)=>x.classList.toggle('d',on&&i/u.length<at));e.querySelector('.du').textContent=on?`${vt(now.at)} / ${vt(now.len)}`:vt(+e.dataset.len);const b=e.querySelector('.pl'),p=on&&now.on;if(b.dataset.p!==String(p)){b.dataset.p=p;b.innerHTML=ic(p?'pause':'play',18);b.setAttribute('aria-label',p?'Pause':'Abspielen')}});
 if(now&&!el){if(!barOf())$('#ex').insertAdjacentHTML('beforebegin',`<div id="plb" class="glass" role="group" aria-label="Sprachnachricht von ${D[now.k].name}"><button class="ib" data-a="pbp"></button><button data-a="pbo"><strong>${D[now.k].name}</strong><span></span></button><button class="ib" data-a="pbx" aria-label="Schließen">${ic('x',16)}</button></div>`);const b=barOf(),p=b.querySelector('[data-a=pbp]');if(p.dataset.p!==String(now.on)){p.dataset.p=now.on;p.innerHTML=ic(now.on?'pause':'play',18);p.setAttribute('aria-label',now.on?'Pause':'Abspielen')}b.querySelector('span').textContent=`${vt(now.at)} / ${vt(now.len)}`}else barOf()?.remove();
}
let vtick=setInterval(()=>{if(!now?.on)return;now.at+=.1*now.sp;if(now.at>=now.len)now=null;paint()},100);
new MutationObserver(()=>voices().some(e=>!e.querySelector('.pl').dataset.p)&&paint()).observe($('#msgs'),{childList:true,subtree:true});
const goC=go;go=k=>{goC(k);paint()};
A.play=b=>{const e=b.closest('.vo'),n=+e.dataset.n;if(now&&now.k===s.cur&&now.n===n)now.on=!now.on;else now={k:s.cur,n,at:0,len:+e.dataset.len,on:true,sp:{'1x':1,'1,5x':1.5,'2x':2}[e.querySelector('.sp').textContent]};if(shown[n])shown[n].heard=1;e.querySelector('.un')?.remove();paint()};
const speedC=A.speed;A.speed=b=>{speedC(b);if(now)now.sp={'1x':1,'1,5x':1.5,'2x':2}[b.textContent]};
A.pbp=()=>{now.on=!now.on;paint()};A.pbx=()=>{now=null;paint()};A.pbo=()=>go(now.k);
document.addEventListener('pointerdown',e=>{const w=e.target.closest('.wv');if(!w)return;const v=w.closest('.vo');if(!now||now.k!==s.cur||now.n!==+v.dataset.n){A.play(v.querySelector('.pl'));now.on=false}const to=x=>{if(!now)return;const r=w.getBoundingClientRect();now.at=Math.max(0,Math.min(.999,(x-r.left)/r.width))*now.len;paint()};to(e.clientX);const mv=m=>to(m.clientX),up=()=>{removeEventListener('pointermove',mv);removeEventListener('pointerup',up)};addEventListener('pointermove',mv);addEventListener('pointerup',up)});
// Recording: the panel takes the place of the field, and stands above it once it only waits. Nothing of it is sent by leaving.
let take=null;const kept={};
function panelR(){const c=$('#cw');($('#recu')||$('#recp'))?.remove();const up=!!take?.kept;c.classList.toggle('rec',!!take&&!up);c.classList.toggle('wait',up);if(!take)return;const on=take.on,h=`<div id="recp" role="group" aria-label="Sprachnachricht aufnehmen"><button class="ib" data-a="rcx" aria-label="Verwerfen">${ic('trash')}</button><i class="${on?'on':''}"></i><div class="wv" aria-hidden="true"></div><span class="du"></span>${up?'':`<button class="ib" data-a="rcp" aria-label="${on?'Pause':'Weiter aufnehmen'}">${ic(on?'pause':'mic')}</button>`}<button class="ib go" data-a="rcs" aria-label="Sprachnachricht senden">${ic('up')}</button></div>`;up?c.insertAdjacentHTML('beforebegin',`<div id="recu" class="glass"><strong>Sprachnachricht, noch nicht gesendet</strong>${h}</div>`):c.insertAdjacentHTML('beforeend',h);meter()}
function meter(){if(!take)return;$('#recp .du').textContent=vt(take.at);const all=take.on?take.w.slice(-38):take.w.filter((_,i)=>i%Math.ceil(take.w.length/38)===0);$('#recp .wv').innerHTML=all.map(h=>`<u class="d" style="height:${h}%"></u>`).join('')}
setInterval(()=>{if(!take?.on)return;take.at+=.1;take.w.push(Math.round(18+Math.abs(Math.sin(take.at*17)*Math.cos(take.at*4.3))*82));meter()},100);
A.rec=()=>{if(now){now.on=false;paint()}take={at:0,w:[],on:true};panelR();$('#recp [data-a=rcp]').focus()};
A.rcp=()=>{take.on=!take.on;panelR();$('#recp [data-a=rcp]').focus()};
A.rcx=()=>{const t=take;take=null;panelR();toast('Sprachnachricht verworfen',['Rückgängig',()=>{take={...t,on:false,kept:1};panelR()}])};
A.rcs=()=>{cur().m.push({me:1,voice:Math.max(1,Math.round(take.at)),t:'Jetzt',net:tgt().net});cur().last='Sprachnachricht';cur().time='Jetzt';take=null;panelR();list();thread()};
const goR=go;go=k=>{if(take)kept[s.cur]={...take,on:false,kept:1};take=null;goR(k);take=kept[k]||null;delete kept[k];panelR()};
const lockR=A.lock;A.lock=()=>{now=null;if(take)take={...take,on:false,kept:1};panelR();paint();lockR()};
KEYS.push(...[['rec','Sprachnachricht aufnehmen','mod+shift+R',()=>take||A.rec()],['spd','Wiedergabetempo','alt+shift+S',()=>{const b=document.querySelector('.sp');b&&A.speed(b)}],['pgo','Zur laufenden Nachricht','alt+shift+O',()=>now&&go(now.k)],['pno','Wiedergabe beenden','alt+shift+X',()=>now&&A.pbx()]].map(([id,n,k,run])=>({g:'Nachricht',id,n,def:k,k,run})));
