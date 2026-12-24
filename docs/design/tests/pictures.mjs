// SPDX-License-Identifier: AGPL-3.0-or-later
// A picture of an album in large: opened by mouse and key, moved through, answered, and gone with the lock
const MOD=process.platform==='darwin'?4:2;
const run=(name,w,h,file,media)=>tab=>tab(name,w,h,file,async t=>{const open=()=>t.ev("!document.querySelector('#vw').hidden"),must=(n,x)=>{if(!x)throw Error(name+': '+n)};
const key=async(k,mod=0,code=k)=>{for(const type of['rawKeyDown','keyUp'])await t.S('Input.dispatchKeyEvent',{type,key:k,code,modifiers:mod,windowsVirtualKeyCode:{Escape:27,ArrowLeft:37,ArrowRight:39,y:89}[k]});await t.W(600)};
await t.W(900);await t.click('.alb>.scene:nth-child(2)');await t.W(110);await t.shot(name+'1');await t.W(700);must('opens',await open());await t.shot(name+'2');
await key('ArrowRight');must('last one',await t.ev("document.querySelector('#vw .vn').disabled"));await key('Escape');must('closes',!await open());
await key('y',MOD,'KeyY');must('by key',await open());await t.click('#vw [data-v=q]');await t.W(700);must('answers',!await open()&&!await t.ev("document.querySelector('#qt').hidden"));
await key('y',MOD,'KeyY');await t.ev("document.querySelector('[data-a=lock]').click()");await t.W(300);must('locks',!await open())},media);
export default async tab=>{await run('bild',1000,700,'t-fluss-light-gruppe.html')(tab);await run('bild-dunkel',390,760,'t-fluss-dark-gruppe.html')(tab);await run('bild-ruhig',1000,700,'t-fluss-dark-gruppe.html',[{name:'prefers-reduced-motion',value:'reduce'}])(tab)};
