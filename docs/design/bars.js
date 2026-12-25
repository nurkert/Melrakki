// SPDX-License-Identifier: AGPL-3.0-or-later
// Around the field: of what stands above it only the first is shown, a button says what waits behind it, and Esc lets go of one thing at a time.
const bx=document.createElement('div');bx.id='bars';$('#cmp').prepend(bx);
const bmore=document.createElement('button');bmore.id='bmore';bmore.className='glass';bmore.dataset.a='bars';
let bopen=false,bseen=null;const notes={};// what a chat has to say, by name: changed identity, not everyone reads along
// In the order of BarRank in the app. The rest of its ranks is only there.
const BR=[['svn0',()=>'Der Dienst ist getrennt'],['nid',()=>`${cur().name} hat eine neue Identität`],['qt',()=>$('#qt b').textContent],['recu',()=>'Sprachnachricht, noch nicht gesendet'],['nre',()=>'Nicht alle können mitlesen']];
const noteOf=(id,h)=>`<div id="${id}" class="glass bnote">${ic(id==='nid'?'warning':'lock',20)}<p role="status">${h}</p><button class="sec" data-a="bok" data-v="${id}">${id==='nid'?'Prüfen':'Verstanden'}</button></div>`;
function bars(){
 for(const id of['nid','nre'])if(!notes[s.cur]?.includes(id))$('#'+id)?.remove();else if(!$('#'+id))bx.insertAdjacentHTML('beforeend',noteOf(id,id==='nid'?`<b>${esc(cur().name)} hat eine neue Identität</b> Bis du das geprüft hast, wird nichts gesendet.`:'<b>Nicht alle können mitlesen</b> Mira hat noch kein Gerät mit Schlüsseln.'));
 for(const id of['svn0','qt','recu']){const e=$('#'+id);if(e&&e.parentNode!==bx)bx.append(e)}
 const L=BR.map(([id,n])=>({id,n,e:$('#'+id)})).filter(x=>x.e&&!x.e.hidden),ids=L.map(x=>x.id);
 // Nobody looks for what they have just begun.
 if(bseen&&['qt','recu'].some(id=>ids.indexOf(id)>0&&!bseen.includes(id)))bopen=true;if(L.length<2)bopen=false;bseen=ids;
 const want=L.map(x=>x.e).reverse();if(L.length>1)want.push(bmore);else bmore.remove();
 const now=[...bx.children].filter(e=>want.includes(e));if(now.length!==want.length||now.some((e,i)=>e!==want[i]))want.forEach(e=>bx.append(e));
 L.forEach((x,i)=>{x.e.classList.toggle('bwait',i>0&&!bopen);x.e.classList.toggle('bfirst',i===0)});
 const n=L.length-1,say=`Noch ${n} über dem Feld: ${L.slice(1).map(x=>x.n()).join('; ')}`;
 if(n>0){const h=`<span>${L.slice(1).some(x=>['svn0','nid','recu'].includes(x.id))?ic('warning',16):''}+${n}</span><span>${ic('down',18)}</span>`;if(bmore.dataset.h!==h){bmore.innerHTML=h;bmore.dataset.h=h}bmore.setAttribute('aria-expanded',bopen);bmore.setAttribute('aria-label',bopen?'Weniger':say);bmore.title=bopen?'Weniger':say}
 // A warning stops sending, and the answer keeps its place behind it.
 $('#send').disabled=ids.includes('nid')||ids.includes('svn0');
 const sc=$('#scroll'),end=sc.scrollHeight-sc.scrollTop-sc.clientHeight<40;footSize();if(end)sc.scrollTop=1e6;
}
new MutationObserver(bars).observe($('#cmp'),{childList:true,subtree:true,attributes:true,attributeFilter:['hidden']});
A.bars=()=>{const old=[...bx.children].filter(e=>e.offsetParent);bopen=!bopen;bars();if(bopen&&!calm.matches)[...bx.children].filter(e=>!old.includes(e)).forEach(e=>an(e,[{opacity:0,transform:'translateY(14px)'},{opacity:1,transform:'none'}]))};
A.bok=b=>{notes[s.cur]=notes[s.cur].filter(id=>id!==b.dataset.v);bars();$('#draft').focus()};
{const plain=go;go=k=>{bopen=false;bseen=null;plain(k);bseen=null;bars()}}
document.addEventListener('keydown',e=>{if(e.key!=='Escape'||s.panel||document.querySelector('dialog[open]')||!rm.hidden||!vw.hidden||!$('#lock').hidden||e.target.closest('#q,#fb'))return;
 if(bopen)A.bars();else if($('#qt').classList.contains('bfirst')&&!$('#qt').hidden)A.qx();else if(!fb.hidden)return;else if(s.solo){s.solo=null;thread(1);wire()}else return;
 e.preventDefault();e.stopPropagation();$('#draft').focus()},true);
KEYS.push(...[['bars','Alles über dem Feld zeigen','alt+shift+H',()=>bx.contains(bmore)&&A.bars()]].map(([id,n,k,run])=>({g:'Nachricht',id,n,def:k,k,run})));
if(location.hash.slice(1)==='hinweise'){notes[s.cur]=['nid','nre'];bars();quote(cur().m.find(m=>!m.me&&m.text));bseen=null}
