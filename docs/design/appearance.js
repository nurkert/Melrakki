// SPDX-License-Identifier: AGPL-3.0-or-later

/* Appearance: each control changes one token, the whole app follows. */
const LOOK={modus:[['light','Hell'],['dark','Dunkel']],dichte:[['.72','Kompakt'],['1','Normal'],['1.35','Luftig']],glas:[['klar','Klar'],['milch','Milchig'],['voll','Deckend']],ruhe:[['','Voll'],['1','Ruhig']]};
const look=document.createElement('div');look.id='look';look.className='glass';look.hidden=true;look.setAttribute('role','dialog');look.setAttribute('aria-label','Aussehen');$('#win').append(look);
const lk={dichte:'1',glas:'klar',ruhe:'',ts:1,rs:1};
const seg=(k,n)=>`<div class="gp"><span>${n}</span><div class="sg" role="group" aria-label="${n}">${LOOK[k].map(o=>`<button data-l="${k}" data-v="${o[0]}" aria-pressed="${(k==='modus'?root.dataset.mode:lk[k])===o[0]}">${o[1]}</button>`).join('')}</div></div>`,
rng=(k,n,a,b)=>`<div class="gp"><label for="l${k}">${n}<b>${Math.round(lk[k]*100)} %</b></label><input id="l${k}" type="range" min="${a}" max="${b}" step=".05" value="${lk[k]}" data-l="${k}"></div>`;
function lookUI(){look.innerHTML='<h3>Aussehen</h3>'+seg('modus','Modus')+rng('ts','Schriftgröße',.85,1.3)+rng('rs','Rundung',.2,1.3)+seg('dichte','Dichte')+seg('glas','Glas')+seg('ruhe','Bewegung')+'<div class="fx2"><button class="sec" data-l="reset">Zurücksetzen</button><button class="sec" data-l="keys">Tastenkürzel</button></div>'}
function setLook(k,v){if(k==='modus'){if(root.dataset.mode!==v)A.mode()}else{lk[k]=v;const S=root.style;if(k==='ts')S.setProperty('--ts',v);if(k==='rs')S.setProperty('--rs',v);if(k==='dichte')S.setProperty('--dn',v);if(k==='glas')root.dataset.glas=v;if(k==='ruhe')v?root.dataset.ruhe=1:delete root.dataset.ruhe}requestAnimationFrame(()=>{document.querySelectorAll('.glass').forEach(e=>e._g=0);wire()})}
A.look=()=>{const o=look.hidden;look.hidden=!o;if(!o)return;lookUI();glass();if(!calm.matches)an(look,[{opacity:0,transform:'scale(.6)'},{opacity:1,transform:'none'}],POP);look.querySelector('button').focus({preventScroll:true})};
look.addEventListener('click',e=>{e.stopPropagation();const b=e.target.closest('button');if(!b)return;const d=b.dataset;if(d.l==='keys'){look.hidden=true;keysUI();return}if(d.l==='reset'){for(const [k,v] of Object.entries({dichte:'1',glas:'klar',ruhe:'',ts:1,rs:1}))setLook(k,v)}else setLook(d.l,d.v);const q=d.l==='reset'?'[data-l=reset]':`[data-l="${d.l}"][data-v="${d.v}"]`;setTimeout(()=>{if(!look.hidden){lookUI();look.querySelector(q).focus({preventScroll:true})}},30)});
look.addEventListener('input',e=>{const k=e.target.dataset.l;setLook(k,+e.target.value);e.target.previousElementSibling.lastElementChild.textContent=Math.round(e.target.value*100)+' %'});
document.addEventListener('pointerdown',e=>{if(!look.hidden&&!look.contains(e.target)&&!e.target.closest('[data-a=look]'))look.hidden=true});
look.addEventListener('keydown',e=>{if(e.key==='Escape'){e.stopPropagation();look.hidden=true;$('[data-a=look]').focus()}});
