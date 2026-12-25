// SPDX-License-Identifier: AGPL-3.0-or-later
// A voice message plays, goes on in a bar when the chat changes, and a recording is kept for its chat
const run=(name,w,h,file)=>tab=>tab(name,w,h,file,async t=>{const must=(n,x)=>{if(!x)throw Error(name+': '+n)},has=q=>t.ev(`!!document.querySelector('${q}')`);
await t.W(900);await t.click('.vo .pl');await t.W(700);must('plays',(await t.ev("document.querySelectorAll('.vo .d').length"))>0);must('is heard',!await has('.vo .un'));await t.shot(name+'1');
await t.ev("[...document.querySelectorAll('#list [data-k]')][2].click()");await t.W(700);must('has a bar',await has('#plb'));await t.shot(name+'2');
await t.ev("document.querySelector('[data-a=pbo]').click()");await t.W(700);must('leads back',!await has('#plb')&&await has('.vo .d'));
await t.click('[data-a=rec]');await t.W(900);must('records',await has('#recp .d'));await t.shot(name+'3');
await t.ev("[...document.querySelectorAll('#list [data-k]')][2].click()");await t.W(400);must('is not here',!await has('#recp'));
await t.ev("document.querySelectorAll('#pins [data-k],#list [data-k]')[0].click()");await t.W(400);must('is kept',await has('#recu #recp i:not(.on)')&&!await has('#cw.rec'));
await t.click('[data-a=rcx]');await t.W(300);must('is gone',!await has('#recp'));await t.ev("document.querySelector('#toast button').click()");await t.W(300);must('is back',await has('#recp'));
const n=await t.ev("document.querySelectorAll('.vo').length");await t.click('[data-a=rcs]');await t.W(700);must('is sent',(await t.ev("document.querySelectorAll('.vo').length"))===n+1);await t.shot(name+'4')});
export default async tab=>{await run('stimme',1100,720,'t-fluss-light-.html')(tab);await run('stimme-dunkel',390,760,'t-fluss-dark-.html')(tab)};
