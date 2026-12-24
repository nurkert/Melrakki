// SPDX-License-Identifier: AGPL-3.0-or-later
// Connecting a service with the keyboard only, and with reduced motion.
const need=(ok,what)=>{if(!ok)throw new Error(what)};
export default async tab=>{for(const media of[undefined,[{name:'prefers-reduced-motion',value:'reduce'}]])await tab('keys '+(media?'reduced':'full'),1100,800,'fluss.html#dienste',async t=>{
 const key=async(k,code,mod=0)=>{for(const type of['rawKeyDown','char','keyUp']){if(type==='char'&&k!=='Enter')continue;await t.S('Input.dispatchKeyEvent',{type,key:k,code,modifiers:mod,text:type==='char'?'\r':undefined,windowsVirtualKeyCode:k.length===1?k.toUpperCase().charCodeAt(0):({Enter:13,Escape:27,ArrowDown:40,Tab:9})[k]})}await t.W(450)},at=()=>t.ev('V.services.at().page'),open=()=>t.ev("document.querySelector('#sv').open");
 await t.W(700);await t.ev('localStorage.clear();V.services.pace=.1');await key('Escape','Escape');need(!await open(),'Escape does not close the first page');
 await key('v','KeyV',1);need(await open(),'the shortcut does not open the services');
 for(let i=0;i<40;i++){await t.S('Input.dispatchKeyEvent',{type:'rawKeyDown',key:'Tab',code:'Tab',windowsVirtualKeyCode:9});if(!await t.ev("!!document.activeElement.closest('#sv')"))throw new Error('the focus leaves the dialog')}
 await t.ev("document.querySelector('.sv-pg:not(.gone) button.sv-r').focus()");await key('ArrowDown','ArrowDown');await key('Enter','Enter');need(await at()==='confirm','Enter does not choose a service');need(await t.ev("document.activeElement.id==='svt'"),'the new heading has no focus');
 await key('Escape','Escape');need(await at()==='list','Escape does not go back one step');
 await key('Escape','Escape');need(!await open()&&!await t.ev("document.querySelector('#win').inert"),'the app stays blocked');
 await key('ArrowDown','ArrowDown',1);need(await t.ev("document.querySelector('#name').textContent!=='Amazon'"),'shortcuts of the app do not come back')},media)};
