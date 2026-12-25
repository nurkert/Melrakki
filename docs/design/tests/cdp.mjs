// SPDX-License-Identifier: AGPL-3.0-or-later
import {spawn} from 'child_process';import {writeFileSync,rmSync} from 'fs';
const dir=process.cwd(),port=20000+process.pid%20000,ch=spawn(process.env.CHROME||(process.platform==='darwin'?'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome':'google-chrome'),['--headless=new','--remote-debugging-port='+port,'--user-data-dir='+dir+'/prof'+process.pid,'--no-first-run','--use-mock-keychain','--password-store=basic','--hide-scrollbars','about:blank'],{stdio:'ignore'});
const W=ms=>new Promise(r=>setTimeout(r,ms));setTimeout(()=>{console.log('TIMEOUT');ch.kill();process.exit(1)},+(process.env.T||50000));
// A cold start on a CI runner can take far longer than on a desk.
let ok,gone;ch.on('exit',c=>gone=c??'signal');ch.on('error',e=>gone=e.message);for(const end=Date.now()+45000;!ok&&gone===undefined&&Date.now()<end;){await W(200);ok=await fetch(`http://127.0.0.1:${port}/json/version`).then(r=>r.ok,()=>0)}
if(!ok){console.log('Chrome did not start'+(gone===undefined?' in time':': '+gone));ch.kill();process.exit(1)}
const errs=[];
async function tab(name,w,h,file,steps,media){const t=await fetch(`http://127.0.0.1:${port}/json/new?about:blank`,{method:'PUT'}).then(r=>r.json()),ws=new WebSocket(t.webSocketDebuggerUrl);await new Promise(r=>ws.onopen=r);let id=0;const P={};let loaded;const L=new Promise(r=>loaded=r);
 ws.onmessage=e=>{const m=JSON.parse(e.data);if(m.id)P[m.id](m.result||m);else if(m.method==='Page.loadEventFired')loaded();else if(m.method==='Runtime.exceptionThrown')errs.push(name+': '+(m.params.exceptionDetails.exception?.description||m.params.exceptionDetails.text).slice(0,200))};
 const S=(method,params={})=>new Promise(r=>{if(process.env.D)console.log(Date.now()%100000,name,method,(params.expression||'').slice(0,50));P[++id]=r;ws.send(JSON.stringify({id,method,params}))});
 await S('Page.enable');await S('Page.bringToFront');await S('Runtime.enable');await S('Network.enable');await S('Network.setBlockedURLs',{urls:['*fonts.googleapis.com*','*fonts.gstatic.com*']});await S('Emulation.setDeviceMetricsOverride',{width:w,height:h,deviceScaleFactor:1,mobile:false});if(media)await S('Emulation.setEmulatedMedia',{features:media});
 await S('Page.navigate',{url:'file://'+dir+'/'+file});await L;
 const ev=x=>S('Runtime.evaluate',{expression:x,returnByValue:true}).then(r=>r.result?.value),
 // On a slow machine a dialog may still be opening: look again before saying that something is missing or covered.
 click=async q=>{let b;for(const end=Date.now()+3000;;await W(50)){b=await ev(`(()=>{const e=document.querySelector(${JSON.stringify(q)});if(!e)return null;e.closest('dialog,#msgs')&&e.scrollIntoView({block:'nearest'});const r=e.getBoundingClientRect(),x=r.left+r.width/2,y=r.top+Math.min(r.height/2,60),t=document.elementFromPoint(x,y);return{x,y,hit:!!t&&(e===t||e.contains(t))}})()`);if(b?.hit||Date.now()>end)break}if(!b){errs.push(name+': missing '+q);return}if(!b.hit)errs.push(name+': covered '+q);for(const type of['mousePressed','mouseReleased'])await S('Input.dispatchMouseEvent',{type,x:b.x,y:b.y,button:'left',clickCount:1})},
 shot=async n=>{const r=await S('Page.captureScreenshot',{format:'png'});writeFileSync(n+'.png',Buffer.from(r.data,'base64'))};
 await steps({ev,click,shot,W,S});
 const rest=await ev(`JSON.stringify({fx:document.querySelector('#fx').children.length,thumbs:document.querySelectorAll('.thumb').length,ui:document.querySelector('#name').textContent})`);console.log(name,rest);ws.close()}
const m=await import('./'+(process.env.ST||'tour')+'.mjs');await m.default(tab).catch(e=>errs.push(String(e)));console.log('Errors:',errs.length?errs:'none');ch.kill();await W(300);rmSync(dir+'/prof'+process.pid,{recursive:true,force:true});process.exit(errs.length?1:0)
