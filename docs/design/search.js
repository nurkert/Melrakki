// SPDX-License-Identifier: AGPL-3.0-or-later

/* Search in the messages: below the chats while something is typed above the list, and in the open chat with a bar in the place of its title. */
const textOf=m=>m.day?'':[m.text,m.subject,m.snip].filter(Boolean).join(' '),marks=(t,q)=>{const i=t.toLowerCase().indexOf(q);return i<0?esc(t):esc(t.slice(0,i))+'<mark>'+esc(t.slice(i,i+q.length))+'</mark>'+esc(t.slice(i+q.length))};
const around=(t,q)=>{const i=t.toLowerCase().indexOf(q),a=i>40?t.indexOf(' ',i-40)+1:0;return(a?'…':'')+t.slice(a)};
/* The line of each message. The graph and days lie between them. */
const lines=()=>{const e=[...document.querySelectorAll('#msgs .ln')];let i=0;return shown.map(m=>m.day?null:e[i++])};
let HT=[];
function hits(){const q=s.q.trim(),box=$('#list');if(!q)return;box.querySelector('.empty')?.remove();const C=box.innerHTML;
 HT=q.length<2?[]:Object.entries(D).flatMap(([k,x])=>(x.m||[]).map((m,i)=>({k,x,m,i})).filter(h=>textOf(h.m).toLowerCase().includes(q)).reverse()).slice(0,30);
 box.innerHTML=(C?`<h3>Unterhaltungen</h3>${C}`:'')+(HT.length?`<h3>Nachrichten</h3>${HT.map(({k,x,m},i)=>`<button class="row hit" data-h="${i}">${av(x,40)}<span class="tx"><span><strong>${x.name}</strong><time>${m.t||''}</time></span><span class="hx">${m.me?'Du: ':''}${marks(around(textOf(m),q),q)}</span></span></button>`).join('')}`:'')+(C||HT.length?'':`<p class="empty" role="status">${q.length<2?'Nachrichten werden ab zwei Buchstaben durchsucht.':'Auf diesem Gerät passt nichts dazu.'}</p>`)+(q.length<2?'':'<p class="hn">Durchsucht werden die Nachrichten auf diesem Gerät. Weiter zurück geht es in der Suche einer Unterhaltung.</p>')}
{const plain=list;list=()=>{plain();hits()}}
const glow=l=>{if(!l)return;l.scrollIntoView({block:'center',behavior:calm.matches?'auto':'smooth'});an(l.querySelector('.b')||l,[{filter:'brightness(.82)'},{filter:'none'}],{duration:Z('glow')})};
$('#list').addEventListener('click',e=>{const b=e.target.closest('[data-h]');if(!b)return;e.stopPropagation();const h=HT[b.dataset.h];move(()=>go(h.k));requestAnimationFrame(()=>glow(lines()[shown.indexOf(h.m)]))});
/* The bar. The newest hit comes first, and the arrows point the way the view moves. */
const fb=document.createElement('div');fb.id='fb';fb.className='glass';fb.hidden=true;fb.innerHTML=`<button class="ib" data-x="shut" aria-label="Suche schließen">${ic('x')}</button><input aria-label="Unterhaltung durchsuchen" placeholder="Unterhaltung durchsuchen"><span role="status"></span><button class="ib" data-x="up" aria-label="Älterer Treffer">${ic('above')}</button><button class="ib" data-x="down" aria-label="Neuerer Treffer">${ic('below')}</button>`;$('#who').after(fb);
const fi=fb.querySelector('input'),fn=document.createElement('p');fn.id='fn';fn.hidden=true;fn.setAttribute('role','status');fb.append(fn);let FH=[],fa=0;
function seek(d=0){const q=fi.value.toLowerCase().trim(),L=lines();L.forEach(l=>{l?.classList.remove('now');const b=l?.querySelector('.b:not(.vo):not(.poll)');if(b)b.querySelectorAll('mark').forEach(m=>m.replaceWith(m.textContent))});
 if(!d){FH=q.length<2?[]:shown.map((m,i)=>i).filter(i=>textOf(shown[i]).toLowerCase().includes(q)).reverse();fa=0}else fa=Math.max(0,Math.min(FH.length-1,fa+d));
 for(const i of FH){const b=L[i]?.querySelector('.b:not(.vo):not(.poll)');if(b){const w=document.createTreeWalker(b,4);let n;while(n=w.nextNode())if(n.data.toLowerCase().includes(q)){const x=document.createElement('span');x.innerHTML=marks(n.data,q);n.replaceWith(...x.childNodes);break}}}
 fb.querySelector('span').textContent=q.length<2?'':FH.length?`${fa+1} von ${FH.length}`:'Keine Treffer';fb.querySelector('[data-x=up]').disabled=fa+1>=FH.length;fb.querySelector('[data-x=down]').disabled=!fa;
 fn.hidden=q.length<2||fa+1<FH.length;fn.textContent='Von Anfang an durchsucht.';if(FH.length){L[FH[fa]].classList.add('now');glow(L[FH[fa]])}}
const openF=()=>{$('#who').hidden=true;fb.hidden=false;root.classList.add('fnd');seek();fi.focus();fi.select()},shutF=focus=>{if(fb.hidden)return;fi.value='';seek();fb.hidden=fn.hidden=true;$('#who').hidden=false;root.classList.remove('fnd');if(focus)$('#draft').focus()};
fi.addEventListener('input',()=>seek());fi.addEventListener('keydown',e=>{if(e.key==='Enter'){e.preventDefault();seek(e.shiftKey?-1:1)}});fb.addEventListener('keydown',e=>{if(e.key==='Escape'){e.stopPropagation();shutF(1)}});
fb.addEventListener('click',e=>{const b=e.target.closest('[data-x]');if(b)b.dataset.x==='shut'?shutF(1):seek(b.dataset.x==='up'?1:-1)});
{const plain=go;go=k=>{shutF();plain(k)}}A.find=()=>openF();
