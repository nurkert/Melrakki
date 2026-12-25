// SPDX-License-Identifier: AGPL-3.0-or-later
// Connecting a service: what the pages promise, and every way out of a sign-in.
const need=(ok,what)=>{if(!ok)throw new Error(what)};
export default async tab=>{
const until=async(t,x,what)=>{for(let i=0;i<60;i++){if(await t.ev(x))return;await t.W(100)}throw new Error('waited for '+what+', on '+await t.ev("document.querySelector('#sv')?.dataset.page"))},
 page=(t,p)=>until(t,`document.querySelector('#sv').open&&document.querySelector('#sv').dataset.page==='${p}'&&!document.querySelector('.sv-pg.gone')`,p),
 press=async(t,a)=>{await t.W(450);await t.click(`.sv-pg:not(.gone) [data-s="${a}"]`)},
 type=async(t,q,x)=>{await t.W(350);await t.ev(`(()=>{const i=document.querySelector('${q}');i.focus();i.select()})()`);await t.S('Input.insertText',{text:x})};
const text="document.querySelector('.sv-pg:not(.gone)').textContent",start=async(t,s)=>{await t.W(700);await t.ev('V.services.pace=.12');await press(t,'svc:'+s);await page(t,'confirm')};
await tab('evidence',390,844,'fluss.html#dienste',async t=>{await start(t,'WhatsApp');await press(t,'bots');await page(t,'bots');await t.W(400);await t.ev("document.querySelectorAll('.sv-pg:not(.gone) [name=bot]')[1].click()");await press(t,'pick');await page(t,'confirm');
 need(await t.ev(text+".includes('Noch nie benutzt')&&!"+text+".includes('Schon benutzt')&&"+text+".includes('@whatsappbot2:')"),'the page shows the evidence of another connection');
 await press(t,'back');await press(t,'address');await page(t,'address');await type(t,'#sva','@steambot:heim.example');await press(t,'submit');await page(t,'confirm');
 need(await t.ev("document.querySelector('#svt').textContent.includes('Steam')&&!document.querySelector('.sv-pg:not(.gone) .n-whatsapp')&&!document.querySelector('.sv-pg:not(.gone) .sv-n.ok')&&"+text+".includes('Von dir eingegeben')"),'an unknown service passes for a known one')});
await tab('expired, later, discord',390,844,'fluss.html#dienste',async t=>{await start(t,'WhatsApp');await press(t,'start');await page(t,'phone');await type(t,'#svn','0171 3920012');await press(t,'submit');await page(t,'pair');await t.ev("V.services.pace=9;V.services.to('expired')");await page(t,'expired');await press(t,'to:pair');await page(t,'pair');
 await t.click('.sv-h [data-s=close]');await until(t,"(()=>{const r=document.querySelector('#toast')?.getBoundingClientRect();return r&&r.left>=0&&r.right<=innerWidth})()",'the whole message after closing');
 await t.ev("V.services.pace=.12;V.services.state('photo')");await press(t,'remind:pc');await page(t,'later');await press(t,'home');await page(t,'list');need(await t.ev("document.querySelector('[data-s=\"later:Signal\"]').textContent.includes('Computer')"),'a reminder leaves no trace');
 await press(t,'later:Signal');await press(t,'unremind');await page(t,'list');need(await t.ev("!!document.querySelector('[data-s=\"svc:Signal\"]')"),'a reminder cannot be taken back');
 await press(t,'svc:Discord');await press(t,'start');await page(t,'web');await press(t,'way:qr');await page(t,'same');need(await t.ev("!!document.querySelector('[data-s=\"way:web\"]')"),'no way out without another screen');
 await t.ev("V.services.go()");await page(t,'servers');need(await t.ev("!document.querySelector('.sv-ft .pri').disabled&&document.querySelectorAll('.sv-ft button').length===1"),'going on without a server is not offered');await press(t,'arrive');await page(t,'arrive')});
await tab('sign out, replace, leave',1100,800,'fluss.html#dienste',async t=>{await t.W(500);await t.ev("V.services.pace=.12;V.services.state('service')");await press(t,'out:0');await page(t,'logout');need(await t.ev("document.querySelector('.sv-map').dataset.st==='join'"),'the lane is cut before the decision');await press(t,'loggedout');await page(t,'list');
 need(await t.ev("document.querySelector('.sv-flash').textContent.includes('+49 171 3920012')&&V.services.accounts().WhatsApp.length===1"),'signing out one account sounds like the whole service');
 await t.ev("V.services.state('chat')");await until(t,"!document.querySelector('#svn0').hidden",'the notice in the chat');await t.click('#svn0 button');await page(t,'re');await press(t,'to:phone');await page(t,'phone');await type(t,'#svn','0171 3920047');await press(t,'submit');await page(t,'code');await type(t,'#svc','48213');await page(t,'pass');await type(t,'#svp','geheim');await press(t,'submit');await page(t,'arrive');
 // By now a new service would say how many chats have arrived, in the same place.
 await t.W(800);
 need(await t.ev(text+".includes('+49 171 3920012')&&"+text+".includes('+49 171 3920047')&&V.services.accounts().Telegram.length===1"),'a replaced account is not named');
 await t.ev("V.services.state('ask')");await type(t,'#svk','EsT'+'a'.repeat(45));await press(t,'submit');await until(t,"V.services.at().page==='ask'&&document.querySelector('#sve').textContent.length>20",'a refusal of something like a recovery key');
 await t.ev("V.services.state('login')");await press(t,'submit');await until(t,"document.querySelector('#svu').getAttribute('aria-invalid')==='true'&&!document.querySelector('#svp').hasAttribute('aria-invalid')",'an empty name to be the only mistake');
 await t.ev("V.services.state('list')");await press(t,'svc:Telegram');await press(t,'start');await page(t,'phone');await press(t,'back');await page(t,'confirm');need(await t.ev("!!document.querySelector('.sv-flash')"),'going back from a sign-in says nothing');
 await t.ev("V.services.state('wait-long')");await press(t,'bg');await until(t,"V.services.accounts().WhatsApp.length===1&&!!document.querySelector('#toast')",'a sign-in in the background to report back')});
await tab('pull down',390,844,'fluss.html#dienste-qr-signal',async t=>{await t.W(500);const pull=async(to,steps)=>{const M=(type,y)=>t.S('Input.dispatchMouseEvent',{type,x:195,y,button:'left',buttons:1,clickCount:1});await M('mousePressed',20);for(let i=1;i<=steps;i++){await M('mouseMoved',20+(to-20)*i/steps);await t.W(16)}await t.W(120);await M('mouseReleased',to);await t.W(700)};
 await pull(140,6);need(await t.ev("document.querySelector('#sv').open"),'a short pull closes the sheet');await pull(700,10);await until(t,"!document.querySelector('#sv').open&&!!document.querySelector('#toast')",'pulling down to close and to say so')});
};
