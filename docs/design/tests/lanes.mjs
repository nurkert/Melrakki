// SPDX-License-Identifier: AGPL-3.0-or-later
// Lanes: send, isolate, finish and undo, orders in parallel
export default async tab=>{
await tab('lanes',1100,760,'t-fluss-light-gruppe.html',async t=>{const say=async(n,x)=>console.log(n+':',await t.ev(x)),fin="[...document.querySelectorAll('.stem,#msgs .graph path[data-w]')].length";
await t.W(1000);await t.click('#tabs button:nth-child(2)');await t.W(500);await say('placeholder',"document.querySelector('#draft').placeholder");await say('unread cleared',"!document.querySelector('#tabs em')");
await t.ev("document.querySelector('#draft').focus()");await t.S('Input.insertText',{text:'Bin dabei'});await t.ev("document.querySelector('#send,[data-a=send],#cmp [type=submit]').click()");
for(const n of [1,2,3,4]){await t.W(90);await t.shot('s'+n)}await t.W(1000);await say('new message lane',"[...document.querySelectorAll('.ln')].pop().dataset.ln");
await t.click('#tabs button:nth-child(2)');await t.W(500);await say('faded',"document.querySelectorAll('.ln.off').length+'/'+document.querySelectorAll('.ln').length");await t.shot('iso');await t.click('#tabs button:nth-child(2)');await t.W(300);
await t.ev("document.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',altKey:true,bubbles:true}))");await t.W(1200);await say('tabs after finish',"document.querySelectorAll('#tabs button').length");await t.shot('fin');
await t.ev("[...document.querySelectorAll('button')].find(b=>b.textContent==='Rückgängig').click()");await t.W(900);await say('tabs back',"document.querySelectorAll('#tabs button').length")});
await tab('orders',1100,760,'t-fluss-light-vorschlag.html',async t=>{await t.W(1000);await t.shot('ord')})}
