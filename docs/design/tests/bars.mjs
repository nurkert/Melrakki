// SPDX-License-Identifier: AGPL-3.0-or-later
// One bar above the field, the others behind a button, and Esc lets go of one thing at a time
const run=(name,w,h,file,media)=>tab=>tab(name,w,h,file,async t=>{const must=(n,x)=>{if(!x)throw Error(name+': '+n)},at=q=>t.ev(`document.querySelector('${q}')?.getBoundingClientRect().top`),
shown=()=>t.ev("[...document.querySelectorAll('#bars>*')].filter(e=>e.offsetParent).map(e=>e.id).join()"),key=async k=>{for(const type of['keyDown','keyUp'])await t.S('Input.dispatchKeyEvent',{type,key:k,code:k});await t.W(500)};
await t.W(1000);must('shows one: '+await shown(),await shown()==='nid,bmore');must('says what waits',(await t.ev("document.querySelector('#bmore').getAttribute('aria-label')")).startsWith('Noch 2 über dem Feld: Antwort an '));await t.shot(name+'1');
const field=await at('#cw'),first=await at('#nid'),more=await at('#bmore');await t.click('#bmore');await t.W(600);must('opens',await shown()==='nre,qt,nid,bmore');
must('nothing moves',await at('#cw')===field&&await at('#nid')===first&&await at('#bmore')===more);must('is said',await t.ev("document.querySelector('#bmore').getAttribute('aria-expanded')")==='true');await t.shot(name+'2');
const last=()=>t.ev("(()=>{const s=document.querySelector('#scroll'),m=[...document.querySelectorAll('#msgs .ln')].pop().getBoundingClientRect();return m.bottom<=document.querySelector('#cmp').getBoundingClientRect().top})()");must('the last message can be read',await last());
await key('Escape');must('Esc closes the list',await shown()==='nid,bmore');await key('Escape');must('and keeps the answer behind the warning',await shown()==='nid,bmore');
must('nothing is sent',await t.ev("document.querySelector('#send').disabled"));await t.click('#nid [data-a=bok]');await t.W(500);must('the answer is back',await shown()==='qt,bmore');await t.shot(name+'3');
await key('Escape');must('Esc drops the answer',await shown()==='nre');await t.click('[data-a=rec]');await t.W(500);await t.ev("document.querySelectorAll('#list [data-k]')[2].click()");await t.W(500);must('another chat has nothing',await shown()==='');
await t.ev("document.querySelectorAll('#pins [data-k],#list [data-k]')[0].click()");await t.W(500);must('the recording comes before: '+await shown(),await shown()==='recu,bmore');
await t.ev("document.querySelector('#msgs .ln:not(.me)[data-n]').focus()");await t.S('Input.dispatchKeyEvent',{type:'keyDown',key:'a',code:'KeyA',modifiers:1});await t.W(500);must('an answer: '+await shown(),(await shown()).startsWith('qt'));await t.shot(name+'4')},media);
export default async tab=>{await run('leisten',1100,720,'t-fluss-light-hinweise.html')(tab);await run('leisten-dunkel',390,760,'t-fluss-dark-hinweise.html',[{name:'prefers-reduced-motion',value:'reduce'}])(tab)};
