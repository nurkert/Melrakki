// SPDX-License-Identifier: AGPL-3.0-or-later

/* Keyboard: one registry of actions feeds shortcuts, palette, tooltips and settings. Every binding can be changed. */
const MAC=/Mac|iP/.test(navigator.platform),lastMsg=f=>[...shown].reverse().find(m=>!m.day&&can(m)&&(!f||f(m)));
const order=()=>[...document.querySelectorAll('#pins:not([hidden]) [data-k],#list [data-k]')].map(b=>b.dataset.k),step=d=>{const o=order(),i=o.indexOf(s.cur);move(()=>go(o[(i+d+o.length)%o.length]))};
const focused=()=>{const l=document.activeElement?.closest?.('.ln[data-n]');return l?shown[l.dataset.n]:null},hop=d=>{const L=[...document.querySelectorAll('.ln[data-n]')],i=L.indexOf(document.activeElement);const t=L[i<0?L.length-1:Math.max(0,Math.min(L.length-1,i+d))];t&&(t.focus({preventScroll:true}),t.scrollIntoView({block:'center',behavior:calm.matches?'auto':'smooth'}))};
const lane=d=>{const T=targets();if(T.length<2)return;move(()=>pick(((s.via||0)+d+T.length)%T.length))};
const KEYS=[
['Navigation','palette','Alles finden und ausführen','mod+K',()=>palette()],
['Navigation','next','Nächste Unterhaltung','alt+ArrowDown',()=>step(1)],
['Navigation','prev','Vorherige Unterhaltung','alt+ArrowUp',()=>step(-1)],
['Navigation','find','Liste durchsuchen','mod+shift+F',()=>{root.dataset.view='list';$('#q').focus();$('#q').select()}],
['Navigation','write','Ins Eingabefeld','alt+I',()=>$('#draft').focus()],
['Unterhaltung','new','Neue Unterhaltung','mod+E',()=>A.new()],
['Unterhaltung','seek','In dieser Unterhaltung suchen','mod+F',()=>A.find()],
['Unterhaltung','hitn','Älterer Treffer','mod+G',()=>fb.hidden||seek(1)],
['Unterhaltung','hitp','Neuerer Treffer','mod+shift+G',()=>fb.hidden||seek(-1)],
['Unterhaltung','lanen','Nächste Spur','alt+ArrowRight',()=>lane(1)],
['Unterhaltung','lanep','Vorherige Spur','alt+ArrowLeft',()=>lane(-1)],
['Unterhaltung','solo','Nur diese Spur hervorheben','alt+S',()=>targets().length>1&&pick(s.via||0)],
['Unterhaltung','done','Spur abschließen','alt+Enter',()=>finish()],
['Nachricht','up','Nachricht davor','alt+K',()=>hop(-1)],
['Nachricht','down','Nachricht danach','alt+J',()=>hop(1)],
['Nachricht','react','Reagieren','alt+R',()=>{const m=focused()||lastMsg();m&&openRx(m)}],
['Nachricht','reply','Antworten','alt+A',()=>{const m=focused()||lastMsg();m&&quote(m)}],
['Nachricht','edit','Letzte eigene bearbeiten','alt+B',()=>{const m=lastMsg(m=>m.me&&m.text);m&&edit(m)}],
['Nachricht','play','Sprachnachricht abspielen','alt+P',()=>{const b=[...document.querySelectorAll('.pl')].pop();b&&A.play(b)}],
['Nachricht','pic','Bild groß zeigen','alt+V',()=>view(tiles().length-1)],
['Nachricht','mail','Letzte Mail öffnen','alt+M',()=>{const m=[...shown].reverse().find(m=>m.subject);if(m)move(()=>{s.panel=m;panel()})}],
['App','look','Aussehen','mod+,',()=>A.look()],
['App','mode','Hell oder dunkel','alt+D',()=>A.mode()],
['App','lock','Sperren','mod+shift+L',()=>A.lock()],
['App','keys','Tastenkürzel','mod+/',()=>keysUI()]].map(([g,id,n,k,run])=>({g,id,n,def:k,k,run}));
try{const S=JSON.parse(localStorage.appKeys||'{}');KEYS.forEach(x=>{if(x.id in S)x.k=S[x.id]})}catch{}
const SYM=MAC?{mod:'⌘',alt:'⌥',shift:'⇧'}:{mod:'Strg',alt:'Alt',shift:'Umschalt'},NAME={ArrowUp:'↑',ArrowDown:'↓',ArrowLeft:'←',ArrowRight:'→',' ':'Leer',Enter:'↵'};
const show=k=>k?k.split('+').map(p=>`<kbd>${SYM[p]||NAME[p]||p}</kbd>`).join(''):'<span class="nk">keine</span>',plain=k=>k?k.split('+').map(p=>SYM[p]||NAME[p]||p).join(MAC?'':'+'):'';
const combo=e=>{const c=e.code,k=/^Key/.test(c)?c.slice(3):/^Digit/.test(c)?c.slice(5):e.key;if(['Shift','Control','Alt','Meta','Dead'].includes(k))return null;return[(MAC?e.metaKey:e.ctrlKey)&&'mod',e.altKey&&'alt',e.shiftKey&&k!=='/'&&'shift',e.shiftKey&&c==='Digit7'?'/':k].filter(Boolean).join('+')};
const hint=()=>{for(const [q,id] of [['[data-a=look]','look'],['[data-a=lock]','lock'],['[data-a=new]','new']]){const b=document.querySelector(q),x=KEYS.find(k=>k.id===id);if(b)b.title=x.n+(x.k?'  '+plain(x.k):'')}$('#kb').textContent=plain(KEYS[0].k)};
const save=()=>{try{localStorage.appKeys=JSON.stringify(Object.fromEntries(KEYS.filter(x=>x.k!==x.def).map(x=>[x.id,x.k])))}catch{}hint()};
const pd=document.createElement('dialog');pd.id='pal';pd.setAttribute('aria-label','Alles finden und ausführen');pd.innerHTML='<input id="pq" role="combobox" aria-expanded="true" aria-controls="pr" placeholder="Unterhaltung oder Befehl"><div id="pr" role="listbox"></div>';
const kd=document.createElement('dialog');kd.id='kys';kd.setAttribute('aria-label','Tastenkürzel');root.append(pd,kd);
let pi=0,PR=[];
function palette(){if(kd.open)kd.close();$('#pq').value='';pal();pd.showModal();if(!calm.matches)an(pd,[{opacity:0,transform:'translateY(-14px) scale(.96)'},{opacity:1,transform:'none'}],POP)}
function pal(){const q=$('#pq').value.toLowerCase().trim(),hit=t=>q.split(' ').every(p=>t.toLowerCase().includes(p));pi=0;PR=[...Object.entries(D).filter(([k,x])=>hit(x.name+' '+x.nets.join(' '))).slice(0,q?6:4).map(([k,x])=>({h:av(x,30,0),n:x.name,r:x.nets.join(', '),run:()=>move(()=>go(k))})),...KEYS.filter(x=>x.id!=='palette'&&hit(x.n+' '+x.g)).map(x=>({h:'',n:x.n,r:show(x.k),run:x.run}))];
 $('#pr').innerHTML=PR.map((x,i)=>`<button role="option" id="po${i}" data-x="${i}" aria-selected="${!i}" tabindex="-1">${x.h}<span>${x.n}</span><i>${x.r}</i></button>`).join('')||'<p class="mut">Nichts gefunden.</p>';mark(0)}
function mark(i){pi=(i+PR.length)%(PR.length||1);[...$('#pr').children].forEach((b,j)=>b.setAttribute&&b.setAttribute('aria-selected',j===pi));$('#pq').setAttribute('aria-activedescendant','po'+pi);$('#pr').children[pi]?.scrollIntoView({block:'nearest'})}
const runP=i=>{const x=PR[i];if(!x)return;pd.close();x.run()};
pd.addEventListener('input',pal);pd.addEventListener('keydown',e=>{if(e.key==='ArrowDown'||e.key==='ArrowUp'){e.preventDefault();mark(pi+(e.key==='ArrowDown'?1:-1))}else if(e.key==='Enter'){e.preventDefault();runP(pi)}});
pd.addEventListener('click',e=>{e.stopPropagation();const b=e.target.closest('[data-x]');if(b)runP(+b.dataset.x);else if(e.target===pd)pd.close()});
let rec=null,note='';
function keysUI(){if(pd.open)pd.close();rec=null;note='';kUI();if(!kd.open){kd.showModal();if(!calm.matches)an(kd,[{opacity:0,transform:'scale(.94)'},{opacity:1,transform:'none'}],POP)}}
function kUI(){const top=kd.querySelector('.kl')?.scrollTop||0;kd.innerHTML=`<div class="dh"><h2>Tastenkürzel</h2><button class="ib" data-x="close" aria-label="Schließen">${ic('x')}</button></div><p class="mut" role="status">${note||'Klick auf ein Kürzel und drück die neue Kombination. Rücktaste entfernt es.'}</p><div class="kl">${[...new Set(KEYS.map(k=>k.g))].map(g=>`<h3>${g}</h3>${KEYS.filter(k=>k.g===g).map(k=>`<div class="kr"><span>${k.n}</span><button data-id="${k.id}" aria-label="${k.n}, ${plain(k.k)||'kein Kürzel'}, ändern" class="${rec===k.id?'rec':''}">${rec===k.id?'Taste drücken':show(k.k)}</button></div>`).join('')}`).join('')}</div><button class="sec" data-x="reset">Alle zurücksetzen</button>`;kd.querySelector('.kl').scrollTop=top;if(rec)kd.querySelector('.rec').focus({preventScroll:true})}
kd.addEventListener('click',e=>{e.stopPropagation();const b=e.target.closest('button');if(!b){if(e.target===kd)kd.close();return}if(b.dataset.x==='close')kd.close();else if(b.dataset.x==='reset'){KEYS.forEach(k=>k.k=k.def);rec=null;note='Alle Kürzel sind zurückgesetzt.';save();kUI()}else{rec=rec===b.dataset.id?null:b.dataset.id;kUI()}});
kd.addEventListener('keydown',e=>{if(!rec)return;e.preventDefault();e.stopPropagation();const x=KEYS.find(k=>k.id===rec),done=t=>{const id=rec;rec=null;note=t;save();kUI();kd.querySelector(`[data-id="${id}"]`).focus({preventScroll:true})};
 if(e.key==='Escape')return done('Nichts geändert.');if(e.key==='Backspace'||e.key==='Delete'){x.k='';return done(`„${x.n}“ hat kein Kürzel mehr.`)}
 const c=combo(e);if(!c)return;if(!/mod|alt/.test(c)&&!/^F\d/.test(c)){note=`Bitte mit ${plain(MAC?'mod':'mod')} oder ${plain('alt')}, sonst kollidiert es mit dem Tippen.`;return kUI()}
 const o=KEYS.find(k=>k!==x&&k.k===c);if(o)o.k=x.k;x.k=c;done(o?`Getauscht: „${o.n}“ hat jetzt ${plain(o.k)||'kein Kürzel'}.`:`„${x.n}“ liegt jetzt auf ${plain(c)}.`)});
document.addEventListener('keydown',e=>{if(e.defaultPrevented||!$('#lock').hidden||rec)return;const c=combo(e);if(!c||!/mod|alt|^F\d/.test(c))return;const x=KEYS.find(k=>k.k===c);if(!x)return;const o=document.querySelector('dialog[open]');if(o&&!['palette','keys'].includes(x.id))return;e.preventDefault();e.stopPropagation();if(!rm.hidden)shutRx();x.run()},true);
A.keys=()=>keysUI();hint();
