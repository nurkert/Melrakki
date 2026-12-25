// SPDX-License-Identifier: AGPL-3.0-or-later

/* Connect a service. Screens over a simulated bridge: nothing here talks to anybody.
   A service is data (SVC), a page is a function that returns its parts (PG), a step of a sign-in is a page.
   Screens never ask which service it is; they ask for its ways, its next step and its texts. */
{
Object.assign(I,{next:I.next||'<path d="M9.5 5l7 7-7 7"/>',copy:I.copy||'<rect x="8.500" y="8.500" width="11.500" height="11.500" rx="3"/><path d="M15.500 8.500V7a3 3 0 0 0-3-3H7a3 3 0 0 0-3 3v5.500a3 3 0 0 0 3 3h1.500"/>',bell:I.bell||'<path d="M6.5 16V11a5.5 5.5 0 0 1 11 0v5l1.5 2.5h-14zM10.5 21h3"/>',laptop:'<rect x="5" y="5" width="14" height="10" rx="2"/><path d="M2.800 18.500h18.400"/>',spark:'<path d="M12 5v14M5 12h14"/>',qr:'<rect x="4.500" y="4.500" width="6" height="6" rx="1.500"/><rect x="13.500" y="4.500" width="6" height="6" rx="1.500"/><rect x="4.500" y="13.500" width="6" height="6" rx="1.500"/><path d="M13.500 13.500h2.500v2.500M19.500 13.500v.01M19.500 17v2.500h-3M13.500 19.500v.01"/>',globe:I.globe||'<circle cx="12" cy="12" r="8.500"/><path d="M3.500 12h17M12 3.500c5 5 5 12 0 17M12 3.500c-5 5-5 12 0 17"/>',key:'<circle cx="8.500" cy="14.500" r="4"/><path d="M11.500 11.500L19 4M16 7l2.500 2.500"/>'});
// Own simple symbols: what the service is for, never its logo.
for(const [k,x] of Object.entries({
 Instagram:'<rect x="4.5" y="4.5" width="15" height="15" rx="4.6"/><circle cx="12" cy="12" r="3.3" stroke="var(--gi,#fff)" stroke-width="2" fill="none"/><circle cx="16" cy="8" r="1.1" fill="var(--gi,#fff)"/>',
 Discord:'<path d="M5.200 13.500V12a6.800 6.800 0 0 1 13.600 0v1.500" fill="none" stroke="currentColor" stroke-width="2.200"/><rect x="3.800" y="12.500" width="5" height="7.200" rx="2.300"/><rect x="15.200" y="12.500" width="5" height="7.200" rx="2.300"/>',
 LinkedIn:'<path d="M9 8V6.600A1.600 1.600 0 0 1 10.600 5h2.800A1.600 1.600 0 0 1 15 6.600V8" fill="none" stroke="currentColor" stroke-width="2"/><rect x="3.800" y="7.800" width="16.400" height="11.600" rx="2.800"/><path d="M4 12.800h16" stroke="var(--gi,#fff)" stroke-width="1.700"/>',
 Messenger:'<rect x="3.800" y="5" width="16.400" height="11.500" rx="5"/><path d="M8 15v4.500l5-4z"/>',
 Matrix:'<rect x="4.500" y="4.500" width="15" height="15" rx="4"/>'}))G[k]=G[k]||x;
Object.assign(LC,{Instagram:'var(--ig)',Discord:'var(--dc)',LinkedIn:'var(--li)',Matrix:'var(--l2)',Messenger:'var(--mut)',...LC});

const HOST='heim.example',num='+49 171 3920012';
// ways: easiest first; phone: easiest on a phone. next: the step after each step, everything else goes on to "wait".
const SVC=[
{id:'WhatsApp',bot:'whatsappbot',prog:'mautrix-whatsapp v26.12',ways:['qr','phone'],phone:'phone',next:{phone:'pair'},renew:20,risk:'Low',reserved:1,account:num,n:42},
{id:'Telegram',bot:'telegrambot',prog:'mautrix-telegram v26.12',ways:['phone','qr'],next:{phone:'code',code:'pass',qr:'pass'},renew:30,risk:'Low',reserved:1,account:num,n:23},
{id:'Signal',bot:'signalbot',prog:'mautrix-signal v26.12',ways:['qr'],next:{},renew:45,risk:'Low',reserved:1,account:num,n:17},
{id:'Instagram',bot:'instagrambot',prog:'mautrix-meta v26.07',ways:['web'],next:{},domain:'www.instagram.com',risk:'Mid',account:'mia.unterwegs',n:12},
{id:'LinkedIn',bot:'linkedinbot',prog:'mautrix-linkedin v26.11',ways:['login','web'],next:{login:'approve'},digits:6,domain:'www.linkedin.com',risk:'High',account:'Mia Falk',n:9},
{id:'Discord',bot:'discordbot',prog:'mautrix-discord 0.7.7',ways:['qr','web'],next:{},after:'servers',domain:'discord.com',renew:120,noCancel:1,phone:'web',risk:'High',account:'mia_f',n:8},
{id:'Messenger',ways:['web'],next:{},missing:1,risk:'Mid',account:'Mia Falk',n:5}];
const by=id=>SVC.find(x=>x.id===id),COL=Object.values(D).map(x=>x.c);
const EXTRA={
 papa:['Papa','P','WhatsApp','17:20','Bringst du den Bohrer mit?',5],klettern:['Klettern am Mittwoch','KM','WhatsApp','16:41','Ben: Um sieben an der Halle?',4],
 ruth:['Oma Ruth','OR','Signal','08:30','Das Foto ist wunderschön',0],haus:['Nachbarschaft','NB','Telegram','Gestern','Wer hat noch Streusalz?',3],
 emil:['Emil Sander','ES','Instagram','15:12','Wo ist das Bild denn entstanden?',6],cafe:['Café Morgenrot','CM','Instagram','Montag','Der Tisch ist reserviert',1],
 aylin:['Aylin Kaya','AK','LinkedIn','14:05','Passt dir Dienstag für ein Gespräch?',2],spiele:['Brettspielrunde','BR','Discord','20:47','Tom: Ich bringe Kekse mit',4],tom:['Tom','T','Discord','Gestern','Bis Freitag dann',7]};
const ALL={};for(const [k,x] of Object.entries(EXTRA))ALL[k]={name:x[0],ini:x[1],g:1,nets:[x[2]],time:x[3],last:x[4],c:COL[x[5]],m:[{day:/\d/.test(x[3])?'Heute':x[3]},{text:x[4].replace(/^\w+: /,''),t:/\d/.test(x[3])?x[3]:'18:22',net:x[2]}],xt:1};
Object.assign(ALL,D);
const PEOPLE=[...P];

/* ---- state ---- */
const sv=document.createElement('dialog');sv.id='sv';sv.className='svd';sv.setAttribute('aria-labelledby','svt');
const veil=document.createElement('div');veil.id='svb';veil.hidden=true;root.append(veil,sv);
let lang='de',at={page:'list'},stack=[],flash='',timers=[],hold=false,bar=null,from=null;
const acc={};// service id -> [{name, out}]
const bots={};// service id -> bot of the connected accounts; while signing in it is at.bot
const rem={};// service id -> 'pc' or 'time', a reminder
const FREE='19:10';// when a service that said "too many attempts" can be asked again
const T=(k,o={})=>{let x=SVT[lang][k];const S=at.svc&&by(at.svc);return String(x).replace(/\{(\w)\}/g,(_,c)=>c in o?o[c]:c==='s'?S?.id||'':c==='h'?HOST:c==='m'?(phone()?'deinen':'dein'):c==='d'?(phone()?'Mac':'iPhone'):'')};
const cls=id=>'n-'+slug(id),mark=(id,z=44)=>`<i class="sv-m ${by(id)?.unknown?'plain':cls(id)}" style="--z:${z}px" aria-hidden="true">${by(id)?.unknown?ic('link',Math.round(z*.5)):gl(id,Math.round(z*(z<30?.64:.52)))}</i>`;
let pace=1;const later=(f,ms)=>timers.push(setTimeout(f,ms*pace)),still=()=>{timers.forEach(clearTimeout);timers=[]};
const S=()=>by(at.svc),usual=x=>`@${x.bot}:${HOST}`,botId=x=>x.id===at.svc&&at.bot||bots[x.id]||usual(x);
// An address breaks before the server, not in the middle of a name.
const idh=i=>esc(i).replace(':','<wbr>:');
// The connections found for a service: the usual one, and a second one nobody has used.
const found=x=>[{i:usual(x),used:1},{i:`@${x.bot}2:${HOST}`}];
const people=x=>chatsOf(x.id).slice(0,2).map(([,y])=>esc(y.name)).join(T('and_'));
// An address of a service Melrakki does not know: a neutral mark and the name from the address, never the look of another service.
const unknown=v=>{const l=v.slice(1).split(':')[0].replace(/[^a-z]/gi,'').replace(/bot$/i,'').toLowerCase()||'x',id=l[0].toUpperCase()+l.slice(1);if(!by(id)){SVC.push({id,bot:v.slice(1).split(':')[0],ways:['login'],next:{},risk:'New',account:'mia',n:4,unknown:1});LC[id]??='var(--mut)';G[id]??='<circle cx="12" cy="12" r="6"/>'}return id};
// Phone numbers as people write them. The app takes the country from the region of the device; here it is Germany.
const LANDS=[['DE',49],['AT',43],['CH',41],['BE',32],['ES',34],['FR',33],['GB',44],['IT',39],['NL',31],['PL',48],['TR',90],['US',1]];
function tel(v,cc=49){let t=v.replace(/\(0\)/g,' ').replace(/[()\/.-]/g,' ').replace(/\s+/g,' ').trim().replace(/^00 ?/,'+');if(!/^\+?\d[\d ]*$/.test(t))return null;
 if(t[0]==='+'){const d=t.slice(1).replace(/ /g,'');cc=LANDS.map(l=>l[1]).sort((a,b)=>b-a).find(c=>d.startsWith(c))||0}else t=`+${cc} ${cc===39?t:t.replace(/^0/,'')}`.replace(/ +/g,' ');
 const n=t.replace(/\D/g,'').length;return n<9||n>15?null:{n:t,cc}}
const same=(a,b)=>String(a).replace(/ /g,'')===String(b).replace(/ /g,'');
const KEEP=new Set(['list','confirm','bots','address','service','ways','phone','login','photo','same','none','qr','tech','re']);
const SIGN=new Set(['load','ways','phone','login','pair','code','pass','approve','qr','same','photo','snap','web','webout','wait','servers','re','ask']);

/* ---- parts ---- */
const btn=(k,t,a,x='')=>`<button class="${k}" data-s="${a}" ${x}>${t}</button>`;
const pri=(t,a,x)=>btn('pri',t,a,x),sec=(t,a,x)=>btn('sec',t,a,x),lnk=(t,a,x)=>btn('sv-l',t,a,x);
const way=k=>({qr:T('wQr'),phone:T('wPhone'),web:T('wWeb'),login:T('wLogin')})[k];
const others=k=>{const o=S().ways.filter(x=>x!==k);return o.length>1?lnk(T('wAll'),'to:ways'):o.length?lnk(way(o[0]),'way:'+o[0]):''};
const note=(kind,icon,t)=>`<p class="sv-n ${kind}">${ic(icon,18)}<span>${t}</span></p>`;
const sealed=()=>at.plain?note('bad','unlocked',T('open')):note('','lock',T('sealed'));
const row=(m,t,p,a,end=ic('next',18),x='')=>`<button class="sv-r" data-s="${a}" ${x}>${m}<span><b>${t}</b>${p?`<small>${p}</small>`:''}</span>${end}</button>`;
const group=(t,rows)=>rows?`<section class="sv-g">${t?`<h3>${t}</h3>`:''}<div>${rows}</div></section>`:'';
const steps=(l,tip)=>`<ol class="sv-s">${l.map((x,i)=>`<li><i>${i+1}</i><span>${x}</span></li>`).join('')}</ol>${tip?note('','info',tip):''}`;
const field=(id,label,o={})=>`<div class="sv-f ${o.big?'big':''}"><label for="${id}">${label}</label><div><input id="${id}" name="${id}" type="${o.type||'text'}" ${o.mode?`inputmode="${o.mode}"`:''} autocomplete="${o.auto||'off'}" autocapitalize="off" spellcheck="false" ${o.ph?`placeholder="${o.ph}"`:''} ${o.max?`maxlength="${o.max}"`:''} value="${esc(o.val||'')}" ${o.af?'data-af':''} ${o.err?'aria-invalid="true"':''} aria-describedby="sve">${o.type==='password'?`<button type="button" class="ib" data-s="eye" aria-label="${T('showPass')}" aria-pressed="false">${ic('eye',20)}</button>`:''}</div></div>`;
const phoneField=()=>{const v=at.val??at.num??'',cc=at.cc||tel(v)?.cc||49,nm=new Intl.DisplayNames([lang],{type:'region'});return`<div class="sv-f"><label for="svn">${T('phoneL')}</label><div><span class="sv-cc"><b aria-hidden="true">+${cc}</b><select id="svcc" aria-label="${T('land')}">${LANDS.map(([k,c])=>`<option value="${c}" ${c===cc?'selected':''}>${nm.of(k)} +${c}</option>`).join('')}</select></span><input id="svn" name="svn" type="tel" autocomplete="tel" placeholder="${cc===49?'0171 3920012':''}" value="${esc(v)}" data-af ${at.err?'aria-invalid="true"':''} aria-describedby="sve svas"></div></div><p id="svas" class="sv-as" role="status">${asLine(v,cc)}</p>`};
const asLine=(v,cc)=>{const t=tel(v,cc);return t?T('phoneAs',{n:`<b>${t.n}</b>`}):''};
const told=()=>flash?`<p class="sv-flash" role="status">${ic('info',18)}<span>${flash}</span></p>`:'';
const err=()=>`<p id="sve" class="sv-e" role="alert">${at.err?ic('warning',16)+`<span>${at.err}</span>`:''}</p>`;
// The picture: the lanes that are already there, and the service whose lane joins them.
const map=(st,x='')=>`<div class="sv-map ${x}" data-st="${st}" aria-hidden="true"><svg></svg>${mark(at.svc,44)}</div>`;
const spin='<i class="sv-spin" aria-hidden="true"></i>';

/* Two real codes with an invented address, so that size and rest can be judged. 29 modules. */
const CODES=['8tzvjz 4je62p 6gii59 6h895p 6givz1 4ignr5 8tz2pr wm4g 6d3qkr 73yfsh 26j1fq 3qum41 3qh2q4 upxdz 5jj1yf 1o98ya 4tyk6y 1onajy 6cdhck f656c 3f7njw qrdr 8u4pcq 4jblll 6ga0om 6h53ix 6h709x 4ina7u 8u84le','8tvnun 4jfkn5 6gcvvh 6h6ul9 6geo9p 4iw401 8tz2pr 13myo 6clh6z 2e9jzl tbrba 4goi29 35u0b0 3i8jlz 8eozhj 4vpnde 1hl67u 4bb0a6 5jjcic 1jabas 3jdybg tkin 8tz32y 4jimft 6gjunq 6ha0ih 6h8279 4ic1oa 8u3ww2'];
const code=k=>`<svg viewBox="-3 -3 35 35" shape-rendering="crispEdges" role="img" aria-label="${T('nQr')}"><path fill="currentColor" d="${CODES[k%2].split(' ').map((r,y)=>[...parseInt(r,36).toString(2).padStart(29,'0')].map((b,x)=>b==='1'?`M${x} ${y}h1v1h-1z`:'').join('')).join('')}"/></svg>`;
const ring='<svg class="sv-ring" viewBox="0 0 20 20" aria-hidden="true"><circle cx="10" cy="10" r="8"/><circle cx="10" cy="10" r="8" pathLength="1" class="r"/></svg>';
const qr=(big)=>`<div class="sv-q ${big?'big':''}"><div class="sv-c">${code(at.k||0)}</div><p>${ring}<span>${big===2?`<b>${T('secs',{n:S().renew})}</b>`:T('renews')}</span></p></div>`;

/* Small drawings for "another screen". */
const mini=(x,y,s)=>{const c='1110111 1010101 1110111 0001000 1110101 1010010 1110101'.split(' ');return`<g transform="translate(${x} ${y}) scale(${s/7})" fill="currentColor">${c.map((r,j)=>[...r].map((b,i)=>b==='1'?`<rect x="${i}" y="${j}" width="1.050" height="1.050"/>`:'').join('')).join('')}</g>`};
const finder=(x,y,s)=>`<path class="fi" d="M${x} ${y+6}V${y+3}a3 3 0 0 1 3-3h3M${x+s-6} ${y}h3a3 3 0 0 1 3 3v3M${x+s} ${y+s-6}v3a3 3 0 0 1-3 3h-3M${x+6} ${y+s}h-3a3 3 0 0 1-3-3v-3"/>`;
const mob=(x,y,w,h,on)=>`<rect class="${on?'me':'it'}" x="${x}" y="${y}" width="${w}" height="${h}" rx="7"/><path class="${on?'me':'it'} ln" d="M${x+w/2-4} ${y+h-5}h8"/>`;
const art=(k)=>`<svg class="sv-a ${cls(at.svc)}" viewBox="0 0 132 92" aria-hidden="true">${[
 mob(20,18,36,62,1)+`<g class="dim">${mob(74,10,42,72)}</g><path class="ok" d="M88 46l5 5 10-11"/>`,
 mob(16,18,36,62,1)+mini(23,34,22)+mob(74,10,42,72)+mini(85,32,20)+finder(81,28,28),
 mob(74,10,42,72)+mini(84,31,22)+mob(16,18,36,62,1)+finder(22,31,24)+`<path class="ray" d="M29 43h10"/>`][k]}</svg>`;
const desk=()=>`<div class="sv-d" aria-hidden="true"><svg viewBox="0 0 320 168"><rect class="it" x="66" y="12" width="188" height="122" rx="12"/><path class="it" d="M40 146h240"/><g class="paper"><rect x="117" y="30" width="86" height="86" rx="8"/></g></svg><div>${code(0)}</div></div>`;

/* ---- pages ---- */
const chatsOf=id=>Object.entries(ALL).filter(([,x])=>x.nets[0]===id).sort((a,b)=>(a[1].xt||0)-(b[1].xt||0));
const stop=(k,o={})=>({map:'stop',t:T(k+'T'),p:T(k+'P'),...o});
const again=()=>'way:'+(at.way||first());
const PG={
list(){const con=SVC.filter(x=>acc[x.id]?.length),bad=con.filter(x=>acc[x.id].some(a=>a.out)),good=con.filter(x=>!bad.includes(x)),ready=SVC.filter(x=>!con.includes(x)&&!x.missing&&!x.unknown),R=(x,p,c='',end)=>row(mark(x.id),x.id,p,c||'svc:'+x.id,end);
 const names=x=>{const a=acc[x.id];return a.length>1?T('accounts',{n:a.length}):a[0].name};
 return{t:con.length?T('services'):T('listT'),p:con.length?'':T('listP'),wide:1,
 b:told()+(at.search?`<p class="sv-flash" role="status">${spin}<span>${T('searching')}</span></p>`:'')
 +group(T('gNeeds'),bad.map(x=>R(x,`<em class="bad">${T('out')}</em>`,'relogin:'+x.id+':'+acc[x.id].findIndex(a=>a.out))).join(''))
 +group(T('gCon'),good.map(x=>R(x,`${ic('check',14)}${esc(names(x))}`,'service:'+x.id)).join(''))
 +group(con.length||at.search?T('gReady'):'',ready.map(x=>at.search?`<div class="sv-r sv-no">${mark(x.id)}<span><b>${x.id}</b><small>&nbsp;</small></span></div>`:rem[x.id]?R(x,`${ic('bell',14)}${T(rem[x.id]==='pc'?'remPc':'remTime',{z:FREE})}`,'later:'+x.id):R(x,SVT[lang].subs[x.id])).join(''))
 +(at.search?'':group(T('gMore'),SVC.filter(x=>x.missing&&!con.includes(x)).map(x=>`<button class="sv-r sv-no" data-s="none:${x.id}">${mark(x.id)}<span><b>${x.id}</b><small>${T('notThere')}</small></span>${ic('next',18)}</button>`).join('')+row(`<i class="sv-m plain" style="--z:44px" aria-hidden="true">${ic('plus',22)}</i>`,T('elsewhere'),T('elsewhereP'),'address')))}},
confirm(){const x=S(),hi=x.risk==='High',k=!x.unknown&&found(x).find(b=>b.i===botId(x));return{map:'rest',t:T('confirmT'),top:told()+(hi?note('bad top','warning',T('riskHigh')):''),p:T('confirmP',{h:`<b>${HOST}</b>`}),
 b:`<div class="sv-card">${k?note('ok','check',T('evOwn')):note('','info',T('evTyped'))}${k&&at.many?(k.used?note('ok','check',T('evUsed',{p:people(x)})):note('','info',T('evNew'))):''}${k&&!at.many?'':`<code>${idh(botId(x))}</code>`}</div>${note('','eye',T('canRead'))}${hi?'':note('','info',T('risk'+x.risk))}`,
 f:pri(hi?T('understood'):T('next'),'start')+(at.many||x.unknown?'':lnk(T('otherBot'),'bots'))}},
bots(){const x=S(),ch=at.change,B=found(x),on=!!acc[x.id]?.length,now=bots[x.id]||usual(x);if(!B.some(b=>b.i===now))B.unshift({i:now,used:1});return{t:ch?T('changeT'):T('botsT'),p:ch?T('changeP'):T('botsP'),
 b:`<div class="sv-g" role="radiogroup" aria-labelledby="svt"><div>${B.map((b,i)=>`<label class="sv-r"><input type="radio" name="bot" value="${b.i}" ${at.pick===b.i?'checked':''}><i class="sv-o" aria-hidden="true"></i><span><b>${b.used?on&&b.i===now?esc(acc[x.id][0].name):T('usedBefore'):T('botNew')}</b>${b.used?`<small>${T(on&&b.i===now?'botUsed':'withP',{n:x.n,p:people(x)})}</small>`:''}<small><code>${idh(b.i)}</code></small>${ch&&b.i===now?`<em class="chipx">${T('botNow')}</em>`:''}</span></label>`).join('')}</div></div>`,
 f:pri(T('take'),'pick',at.pick?'':'disabled')+lnk(T('typeId'),'address')}},
address(){return{t:T('addrT'),p:T('addrP'),form:'address',b:field('sva',T('addrL'),{ph:`@name:${HOST}`,val:at.val,af:1,err:at.err})+err(),f:pri(T('next'),'submit')}},
foreign(){const f=at.host||'anderswo.example';return stop('foreign',{map:null,icon:'warning',p:T('foreignP',{f:`<b>${esc(f)}</b>`}),f:pri(T('foreignNo'),'back','data-af')+sec(T('foreignYes',{f:esc(f)}),'start')})},
person(){return{icon:'warning',t:T('personT'),p:T('personP',{i:`<b>${esc(at.id||'@lena:'+HOST)}</b>`}),f:pri(T('foreignNo'),'back','data-af')+sec(T('personYes'),'start')}},
none(){return{map:'stop',t:T('noneT'),p:T('noneP'),b:at.shared?note('ok','check',T('shared')):'',f:pri(T('share'),'share')+sec(T('again'),'search')+lnk(T('haveId'),'address')}},
load(){return{map:'wait',t:T('loadT'),p:T(at.slow?'loadSlow':'loadP'),busy:1,f:sec(cancelWord(),'cancel')}},
already(){return{map:'join',t:T('alreadyT'),p:T('alreadyP'),b:`<div class="sv-card one">${mark(at.svc,36)}<b>${esc(S().account)}</b></div>`,f:pri(T('showChats'),'chats')+sec(T('another'),'start:new')}},
phone(){return{t:T('phoneT'),p:T(S().next.phone==='pair'?'phonePair':'phoneCode'),form:'phone',b:phoneField()+err()+(at.again&&at.who?note('','info',T('reSwap',{a:`<b>${esc(at.who)}</b>`})):'')+sealed(),f:pri(T('next'),'submit')+others('phone')}},
re(){return{map:'rest',t:T('reT'),p:T('reP'),b:`<div class="sv-card one">${mark(at.svc,36)}<b>${esc(at.who)}</b></div>`,f:pri(T('signIn'),'re')+sec(T('otherNum'),'to:phone')+others('phone')}},
ask(){return{t:T('askT'),p:T('askP',{h:`<b>${HOST}</b>`}),form:'ask',b:field('svk','Security answer',{type:'password',af:1,err:at.err})+err()+note('','info',T('askNote')),f:pri(T('next'),'submit')+others(at.way||first())}},
pair(){const c='K7QM 4XRD'.split(' ');return{t:T('pairT'),b:`<div class="sv-k" role="img" aria-label="${c.join(' ').split('').join(' ')}">${c.map(g=>`<span>${[...g].map(x=>`<b>${x}</b>`).join('')}</span>`).join('')}</div>${steps([T('pair1'),T('pair2')])}<p class="sv-w" role="status">${spin}<span>${T('waiting')}</span></p>`,f:pri(phone()?T('copyOpen'):T('copy'),'copy')+others('phone')}},
code(){return{t:T('codeT'),p:T(at.sms>1?'codeNew':at.sms?'codeSent':S().next.code?'codeApp':'codeAny'),form:'code',b:field('svc',T('codeL'),{mode:'numeric',auto:'one-time-code',max:S().digits||5,big:1,val:at.val,af:1,err:at.err})+err(),f:pri(T('next'),'submit')+(!S().next.code?'':!at.sms?lnk(T('codeSms'),'sms'):at.late?lnk(T('codeAgain'),'sms'):'')}},
pass(){return{t:T('passT'),p:T('passP'),form:'pass',b:field('svp',T('passL'),{type:'password',af:1,err:at.err})+err()+sealed(),f:pri(T('signIn'),'submit')+others('phone')}},
login(){return{t:T('loginT'),form:'login',b:field('svu',T('loginL'),{val:at.val,af:!at.err||at.bad==='svu',err:at.err&&at.bad==='svu'})+field('svp',T('passL'),{type:'password',err:at.err&&at.bad!=='svu',af:at.err&&at.bad!=='svu'})+err()+sealed(),f:pri(T('signIn'),'submit')+others('login')}},
approve(){return phone()?{map:'wait',t:T('approvePT'),p:T('approvePP'),busy:1,f:pri(T('openApp'),'open')+lnk(T('approveCode'),'to:code')+lnk(cancelWord(),'cancel')}:{map:'wait',t:T('approveT'),p:T('approveP'),busy:1,f:sec(T('approveCode'),'to:code')+lnk(cancelWord(),'cancel')}},
ways(){const n={qr:['nQr','pQr','qr'],phone:['nPhone','pPhone','phone'],web:['nWeb','pWeb','globe'],login:['nLogin','pLogin','key']};return{t:T('waysT'),b:group('',S().ways.map(k=>[k,k===first()]).sort((a,b)=>b[1]-a[1]).map(([k,b])=>row(`<i class="sv-m plain" style="--z:44px" aria-hidden="true">${ic(n[k][2],22)}</i>`,T(n[k][0]),T(n[k][1]),'way:'+k,(b?`<em class="chipx">${T('best')}</em>`:'')+ic('next',18))).join(''))}},
qr(){return{t:T('qrT'),p:at.again&&at.who?T('reQr',{a:`<b>${esc(at.who)}</b>`}):'',xl:1,b:`<div class="sv-two">${qr()}<div>${steps(SVT[lang].steps[at.svc]||SVT[lang].steps.WhatsApp,SVT[lang].tips[at.svc])}</div></div>`,f:others('qr')||sec(cancelWord(),'cancel')}},
mirror(){return{t:T('mirrorT'),p:T('mirrorP'),b:qr(1),f:sec(T('notMe'),'cancel')}},
same(){return{pic:desk(),t:T('sameT'),p:T('sameP')+(at.again&&at.who?' '+T('reQr',{a:`<b>${esc(at.who)}</b>`}):''),b:steps((SVT[lang].steps[at.svc]||[]).slice(1),SVT[lang].tips[at.svc]),f:pri(T('openApp'),'open')+sec(T('sameNo'),'to:photo')+others('qr')}},
photo(){return{t:T('photoT'),p:T('photoP'),b:`<ol class="sv-p">${[1,2,3].map(i=>`<li>${art(i-1)}<span>${T('photo'+i)}</span></li>`).join('')}</ol>`,f:pri(T('photoGo'),'to:snap')+sec(T('photoLater'),'remind:pc')+others('qr')}},
snap(){return{t:T('snapT'),p:T('snapP'),b:qr(2)+note('','info',T('snapNext')),f:pri(T('openApp'),'open')}},
later(){return{icon:'bell',t:T('laterT'),p:T('laterP'),f:pri(T('ok'),'home')+sec(T('now'),'start')+lnk(T('undo'),'unremind')}},
web(){const x=S();return{web:1,t:T('nWeb'),b:`<div class="sv-web"><div class="sv-url">${ic('lock',16)}<b>${x.domain}</b>${at.busy?spin:''}</div><div class="sv-page" ${at.busy?`aria-busy="true"`:''}>${at.busy?`<p role="status">${T('webLoad')}</p>`:`<small>${T('webDraft')}</small><p>${T('webHere')}</p><u></u><u></u>${sec(T('webDo'),'adv')}`}</div></div>${note('','eye',T('webNote'))}`,f:others('web')||sec(cancelWord(),'cancel')}},
webout(){return stop('webOut',{icon:'warning',map:null,p:T('webOutP',{f:'<b>seite.example</b>'}),f:pri(T('webBack'),'way:web')+sec(cancelWord(),'cancel')})},
wait(){return{map:'wait',t:T('waitT'),p:T(at.slow?'waitSlow':'waitP'),busy:1,f:at.slow?pri(T('bg'),'bg')+lnk(cancelWord(),'cancel'):''}},
servers(){const L=[['Brettspielrunde',6],['Kletterhalle',14],['Foto-Treff',31],['Linux-Stammtisch',87]],n=(at.on||[]).length;return{t:T('serversT'),p:T('serversP'),b:`<div class="sv-g"><div>${L.map(([k,c],i)=>`<label class="sv-r"><span class="av sq" style="--z:40px;--a:${COL[i].at(0)};--b:${COL[i].at(1)}" aria-hidden="true">${k[0]}</span><span><b>${k}</b><small>${T('members',{n:c})}</small></span><input type="checkbox" role="switch" value="${i}" ${(at.on||[]).includes(i)?'checked':''}><i class="sv-sw" aria-hidden="true"></i></label>`).join('')}</div></div>`,f:serversFoot(n)}},
arrive(){const x=S(),c=chatsOf(x.id).slice(0,3),open=SVC.some(y=>!acc[y.id]?.length&&!y.missing);return{t:at.swap?T('swapT',{a:esc(at.num)}):T(at.again?'backT':'arriveT'),p:`<span role="status">${at.swap?T('swapP',{b:esc(at.swap)}):T(at.again?'backP':at.full?'arrived':'arriveP',{n:x.n})}</span>`,
 b:`<div class="sv-map in" data-st="join"><svg aria-hidden="true"></svg>${mark(x.id,44)}<ul>${c.map(([,y],i)=>`<li>${av({...y,scene:0,ini:y.ini||y.name[0]},40,0)}<span><b>${esc(y.name)}</b><small>${esc(y.last)}</small></span><time>${y.time}</time></li>`).join('')}<li class="mo"><span>${c.length?T('more',{n:x.n-c.length}):`${x.n} Chats`}</span></li></ul></div>`,f:pri(T('showChats'),'chats')+(open&&!at.again?sec(T('nextOne'),'home'):'')}},
service(){const x=S(),A=acc[x.id]||[],now=A.findIndex(a=>a.now);return{t:x.id,mk:1,
 b:group(T('yours'),A.map((a,i)=>`<div class="sv-r"><i class="sv-dot ${a.out?'bad':''}">${ic(a.out?'warning':'check',16)}</i><span><b>${esc(a.name)}</b><small>${a.out?`<em class="bad">${T('isOut')}</em>`:T('connected')}</small></span>${a.out?sec(T('relogin'),`relogin:${x.id}:${i}`):sec(T('logout'),'out:'+i)}</div>`).join('')+row(`<i class="sv-dot plain">${ic('plus',16)}</i>`,T('addAcc'),'','start:new',''))
 +(A.length>1?`<div class="sv-g" role="radiogroup" aria-label="${T('forNew')}"><h3>${T('forNew')}</h3><div>${A.map((a,i)=>`<label class="sv-r low"><input type="radio" name="now" value="${i}" ${i===Math.max(0,now)?'checked':''}><i class="sv-o" aria-hidden="true"></i><span><b>${esc(a.name)}</b></span></label>`).join('')}</div></div>`:'')
 +group(T('via'),row(`<i class="sv-dot plain">${ic('link',16)}</i>`,T('viaP'),`<code>${idh(botId(x))}</code>`,'change',`<em class="sv-go">${T('change')}</em>`))}},
logout(){const a=acc[at.svc]?.[at.i||0]?.name||S().account;return{map:'join',still:1,t:T('logoutT',{a:esc(a)}),p:T('logoutP'),f:sec(T('keep'),'back','data-af')+btn('pri dgr',T('logout'),'loggedout')}},
expired(){const pair=at.way==='phone'&&at.num&&S().next.phone==='pair';return stop('expired',{f:pri(T(pair||at.way==='qr'?'newCode':'restart'),pair?'to:pair':again())+others(at.way||first())})},
refused(){return stop('refused',{p:T('refusedP',{z:FREE}),f:pri(T('ok'),'home')+(rem[at.svc]?lnk(T('undo'),'unremind'):sec(T('remind'),'remind:time'))})},
why(){return stop('refused',{p:T('whyP'),b:'<blockquote lang="en">Login failed: this account has to confirm its email address first.</blockquote>',f:pri(T('tryAgain'),again())+others(at.way||first())})},
lost(){return stop('lost',{f:pri(T('restart'),again())+sec(T('close'),'close')})},
silent(){return stop('silent',{f:pri(T('tryAgain'),'start')+lnk(T('plain'),'to:plain')})},
plain(){return{icon:'unlocked',t:T('plainT'),p:T('plainP'),f:pri(T('foreignNo'),'back','data-af')+sec(T('plainYes'),'start:plain')}},
unknown(){return stop('unknown',{b:`<p class="sv-lb">${T('said')}</p><blockquote lang="en">This account needs an additional check. See the documentation.</blockquote>`,f:pri(T('tryAgain'),again())+(others(at.way||first())||sec(T('techT'),'tech'))+lnk(T('openBot'),'bot')})},
other(){return stop('other',{f:pri(T('otherKeep'),'close')+sec(T('otherEnd'),again())})},
denied(){return stop('denied',{b:at.shared?note('ok','check',T('askAdminOk')):'',f:pri(T('askAdmin'),'askAdmin')+sec(T('tryAgain'),'start')+lnk(T('ok'),'home')})},
tech(){const x=S(),on=at.log;return{t:T('techT'),b:`<dl class="sv-dl"><div><dt>${T('techProg')}</dt><dd>${x.prog||'-'}</dd></div><div><dt>${T('techBot')}</dt><dd><code>${x.bot?idh(botId(x)):'-'}</code></dd></div><div><dt>${T('techWay')}</dt><dd>${T('techWayV')}</dd></div></dl>${x.reserved&&botId(x)===usual(x)?note('ok','check',T('evReserved')):''}${note('','lock',T('techLeft'))}${note('','eye',T('techRead'))}${sec(on?T('techHide'):T('techSaid'),'log',`aria-expanded="${!!on}"`)}${on?`<ol class="sv-log" aria-label="${T('techLog')}" lang="en">${talk(x).map(([w,t])=>`<li class="${w}"><small>${w==='me'?T('you'):esc(x.bot)}</small><span>${t}</span></li>`).join('')}</ol>`:''}`,f:lnk(T('openBot'),'bot')}}
};
const serversFoot=n=>n?pri(T(n===1?'serversGo1':'serversGo',{n}),'arrive')+sec(T('later'),'arrive'):pri(T('serversNo'),'arrive');
const cancelWord=()=>lang==='de'?'Abbrechen':'Cancel';
const first=()=>phone()&&S().phone||S().ways[0];
// What the simulated bridge was told, in the words of the real program. Entries are never shown.
function talk(x){const p={WhatsApp:'!wa',Telegram:'!tg',Signal:'!signal',Instagram:'!meta',LinkedIn:'!linkedin',Discord:'!discord'}[x.id]||'!x',g=`<i>${T('gone')}</i>`,w=at.way||first(),L=[['me',p+' version'],['bot',x.prog]];
 if(x.id!=='Discord')L.push(['me',p+' list-logins'],['bot','You\'re not logged in']);L.push(['me',`${p} login${x.id==='Discord'?'-qr':' '+({phone:'phone',qr:'qr',web:'instagram',login:'password'})[w]}`]);
 return L.concat({phone:[['bot','Please enter your Phone number'],['me',g]],qr:[['bot','Scan the QR code'],['bot',g]],web:[['bot','Login URL'],['me',g]],login:[['bot','Please enter your Email'],['me',g],['bot','Please enter your Password'],['me',g]]}[w])}

/* ---- showing pages ---- */
function show(dir=1){
 still();sv.querySelectorAll('.sv-pg.gone').forEach(e=>e.remove());const p=PG[at.page](),old=sv.querySelector('.sv-pg'),h0=sv.offsetHeight,back=stack.length>0,inFlow=!!at.svc&&!['list','service'].includes(at.page);
 const g=dir&&old&&!calm.matches?old:null;if(g){g.inert=true;g.classList.add('gone')}else old?.remove();
 sv.lang=lang;sv.dataset.page=at.page;sv.classList.toggle('xl',!!p.xl);
 const lead=p.map?map(p.map,p.still?'still':''):p.pic||(p.icon?`<i class="sv-ic ${p.icon==='warning'||p.icon==='unlocked'?'bad':''}" aria-hidden="true">${ic(p.icon,26)}</i>`:'');
 const el=document.createElement(p.form?'form':'div');el.className='sv-pg';el.noValidate=true;
 el.innerHTML=`<div class="sv-h">${back?`<button type="button" class="ib" data-s="back" aria-label="${T('back')}">${ic('back',20)}</button>`:''}<span>${inFlow&&!p.map?`${mark(at.svc,24)}<b>${at.svc}</b>`:''}</span>${at.svc&&S().bot&&at.page!=='tech'?`<button type="button" class="ib" data-s="tech" aria-label="${T('tech')}" title="${T('tech')}">${ic('info',20)}</button>`:''}<button type="button" class="ib" data-s="close" aria-label="${T('close')}">${ic('x',20)}</button></div><div class="sv-b" ${p.busy?'aria-busy="true"':''}>${lead}<h2 id="svt" tabindex="-1">${p.mk?mark(at.svc,36):''}${p.t}</h2>${p.top||''}${p.p?`<p class="sv-t">${p.p}</p>`:''}${p.b||''}</div>${p.f?`<div class="sv-ft">${p.f}</div>`:''}`;
 // On a low phone only the main button stays in place; the others follow the text, so that they never hide it. A dangerous button never stays alone.
 {const ft=el.querySelector('.sv-ft'),m=ft?.querySelector('.pri:not(.dgr)');if(m&&phone()&&innerHeight<=700&&ft.children.length>1){const d=document.createElement('div');d.className='sv-more';d.append(...[...ft.children].filter(b=>b!==m));el.querySelector('.sv-b').append(d)}}
 el.querySelectorAll('.sv-ft button,.sv-b button').forEach(b=>{b.type=b.dataset.s==='submit'?'submit':'button'});
 if(p.form)el.addEventListener('submit',e=>{e.preventDefault();SUB[p.form]()});
 old&&g?old.after(el):sv.append(el);el.querySelector('#svt').id='svt';if(g)g.querySelectorAll('[id]').forEach(e=>e.removeAttribute('id'));
 paint();edges();
 if(g){const P=phone();const x=P?sv.clientWidth:28,Q=d=>`translateX(${d}px)`;
  const a=an(g,P?[{transform:'none'},{transform:Q(dir>0?-x*.28:x)}]:[{opacity:1,transform:'none'},{opacity:0,transform:Q(-dir*x)}],P?{fill:'both'}:{duration:Z('fast'),fill:'both'});g.style.zIndex=P&&dir<0?2:0;a.onfinish=a.oncancel=()=>g.remove();
  an(el,P?[{transform:Q(dir>0?x:-x*.28)},{transform:'none'}]:[{opacity:0,transform:Q(dir*x)},{opacity:1,transform:'none'}],P?{}:{duration:Z('base-t')});
  if(!P&&h0){const h1=sv.offsetHeight;if(Math.abs(h1-h0)>2)an(sv,[{height:h0+'px'},{height:h1+'px'}])}}
 const f=el.querySelector('[data-af]')||(dir?el.querySelector('#svt'):null);if(f){f.focus({preventScroll:true});if(at.err&&f.select)f.select()}
 run();demo()}
const edges=()=>{const b=sv.querySelector('.sv-pg:not(.gone) .sv-b');if(!b)return;const f=()=>{b.classList.toggle('up',b.scrollTop>2);b.classList.toggle('dn',b.scrollHeight-b.clientHeight-b.scrollTop>2)};b.addEventListener('scroll',f,{passive:true});f()};
// Draws the lanes that run through the picture and the one that joins them, without a crossing.
function paint(){sv.querySelectorAll('.sv-pg:not(.gone) .sv-map').forEach(m=>{const v=m.querySelector('svg'),W=m.clientWidth,H=m.clientHeight,P=phone(),x0=P?22:28,gap=P?18:24,y=m.querySelector('.sv-m').offsetTop+22,st=m.dataset.st;
 const have=['E-Mail',...SVC.filter(x=>acc[x.id]?.length&&x.id!==at.svc).map(x=>x.id)].slice(0,3),xn=x0+have.length*gap,k=LC[at.svc],end=W-(P?64:70);
 m.style.setProperty('--tx',xn+(P?18:26)+'px');v.setAttribute('viewBox',`0 0 ${W} ${H}`);
 const path=`M${end} ${y}H${xn+11}A11 11 0 0 0 ${xn} ${y+11}V${H}`,cut=end-(end-xn)*.42;
 let o=have.map((n,i)=>`<path d="M${x0+i*gap} 0V${H}" stroke="${LC[n]}" stroke-width="2"/><circle class="bud" cx="${x0+i*gap}" cy="${[H*.72,H*.2,H*.52][i]}" r="5" fill="${LC[n]}"/>`).join('');
 if(st==='stop')o+=`<path d="M${end} ${y}H${cut+7}" stroke="${k}" stroke-width="4"/><circle cx="${cut}" cy="${y}" r="6" stroke="${k}" stroke-width="3"/><path class="ghost" d="M${cut-18} ${y}H${xn+11}A11 11 0 0 0 ${xn} ${y+11}V${H}"/>`;
 else if(st==='join'){const len=end-xn+H-y,nodes=[...m.querySelectorAll('li')].map(l=>l.offsetTop+l.offsetHeight/2),ys=nodes.length?nodes:[H*.78],G=TOKENS.durations.grow*1000*(nodes.length?2:1),when=d=>Math.round(G*(1-Math.sqrt(1-Math.min(1,d/len))));
  o+=`<path class="stem" d="${path}" stroke="${k}" stroke-width="4" style="stroke-dasharray:${len+20};--len:${len+20}px;animation-duration:${G}ms"/>`+ys.map((q,i)=>i===ys.length-1&&nodes.length?'':`<circle class="bud pop" cx="${xn}" cy="${q}" r="6" fill="${k}" style="animation-delay:${when(end-xn+q-y)}ms"/>`).join('');
  m.querySelectorAll('li').forEach((l,i)=>l.style.animationDelay=when(end-xn+ys[i]-y)+'ms')}
 else o+=`<path class="${st==='wait'?'flow':'ghost'}" d="${path}" ${st==='wait'?`stroke="${k}"`:''}/>`;
 v.innerHTML=o})}
function to(page,o={},dir=1){const prev=at,sameSvc=prev.svc&&!('svc' in o);if(dir>0&&KEEP.has(prev.page)&&prev.page!==page){const {err,...r}=prev;stack.push(r)}at={...(sameSvc?{svc:prev.svc,way:prev.way,plain:prev.plain,again:prev.again,extra:prev.extra,bot:prev.bot,host:prev.host,id:prev.id,who:prev.who,num:prev.num,cc:prev.cc}:{}),...o,page};if(page!=='list')flash='';show(dir)}
const set=o=>{Object.assign(at,o);show(0)};
function back(){const was=at;if(!stack.length)return close();const p=stack.pop();flash=SIGN.has(was.page)&&['list','confirm'].includes(p.page)?T(S().noCancel?'cancelledSelf':'cancelled'):'';at=p;show(-1)}
const adv=()=>{const x=S(),n=x.next[at.page==='same'||at.page==='snap'||at.page==='mirror'?'qr':at.page];to(n||'wait')};
// The list of accounts decides: a new one was added, or the one that is meant came back. Another number replaces it, and that is said.
const connect=(o=at)=>{const x=by(o.svc),L=acc[x.id]||(acc[x.id]=[]),nm=o.num||x.account;delete rem[x.id];if(o.bot)bots[x.id]=o.bot;if(o.again&&L.length){const a=L.find(a=>a.name===o.who)||L.find(a=>a.out)||L[0];delete a.out;if(o.num&&!same(o.num,a.name)){o.swap=a.name;a.name=o.num}}else if(!L.some(a=>same(a.name,nm)))L.push({name:nm});else if(o.extra)L.push({name:x.id==='WhatsApp'||x.id==='Signal'||x.id==='Telegram'?'+49 171 3920047':x.account+' 2'});world(1)};
// Time in the simulation. While a state is only looked at, nothing goes on by itself.
function run(){const x=at.svc&&S(),go=(f,ms)=>{if(!hold)later(f,ms)},ask=!!bar;
 if(at.page==='list'&&at.search)go(()=>set({search:0}),1100);
 if(at.page==='load')go(()=>startWay(first()),1300);
 if(at.page==='wait'&&!at.slow)later(()=>set({slow:1}),10000);if(at.page==='load'&&!at.slow)later(()=>set({slow:1}),6000);
 if(at.page==='code'&&at.sms&&!at.late)later(()=>{at.late=1;const g=sv.querySelector('.sv-pg:not(.gone)');(g.querySelector('.sv-more')||g.querySelector('.sv-ft')).insertAdjacentHTML('beforeend',lnk(T('codeAgain'),'sms','type="button"'))},20000);
 if(at.page==='web'&&at.busy)go(()=>set({busy:0}),900);
 if(at.page==='wait')go(()=>{if(x.after&&!at.again&&!at.extra){stack=[];to(x.after)}else arriveNow()},1700);
 // What is said about signing in again stays: it may name an account that is signed out now.
 if(at.page==='arrive'&&!at.full&&!at.again)go(()=>{at.full=1;const e=sv.querySelector('.sv-pg:not(.gone) [role=status]');if(e)e.textContent=T('arrived',{n:x.n})},2600);
 if(!ask&&['qr','same','snap','mirror'].includes(at.page))go(adv,14000);
 if(!ask&&['pair','approve'].includes(at.page))go(adv,7000);
 const c=sv.querySelector('.sv-pg:not(.gone) .sv-c');if(c&&x){const s=x.renew||30,r=sv.querySelector('.sv-pg:not(.gone) .sv-ring .r'),b=sv.querySelector('.sv-pg:not(.gone) .sv-q b');let n=s;
  r.animate([{strokeDashoffset:0},{strokeDashoffset:1}],{duration:s*1000,iterations:Infinity});if(hold&&!bar)return;
  const tick=()=>{n--;if(!n){n=s;at.k=(at.k||0)+1;const o=c.firstElementChild;c.insertAdjacentHTML('beforeend',code(at.k));if(calm.matches)o.remove();else{an(c.lastElementChild,[{opacity:0},{opacity:1}],{duration:Z('base-t')}).onfinish=()=>o.remove()}}if(b)b.textContent=T('secs',{n});later(tick,1000)};later(tick,1000)}}
function startWay(k){at.way=k;const o={way:k};if(k==='qr'&&phone())to(at.alone?'photo':'same',o);else if(k==='phone'&&at.again&&at.page==='load'&&/^\+/.test(at.who||''))to('re',o);else to(k,k==='web'?{...o,busy:1}:o)}
function arriveNow(){connect();stack=[];to('arrive',{swap:at.swap})}

// Words the bridge would run as a command instead of taking them as a password.
// All commands and aliases of the framework (mautrix-go v0.34.0). The bot compares the first word without regard to case.
const CMD=new Set('help cancel version login relogin logout list-logins set-preferred-login prefer login-matrix ping-matrix logout-matrix search resolve-identifier start-chat pm create-group create create-portal join bridge unbridge id sync sync-portal mute unmute delete-chat delete-portal delete-all-portals block-user unblock-user filter accept upgrade set-relay unset-relay set-profile set-management-room set-pl set-power-level import-image-pack discard-megolm-session discard-session debug-register-push debug-account-data debug-reset-network sudo doas do-as runas run-as doin do-in runin run-in'.split(' ')),isCmd=v=>CMD.has(v.trim().split(/\s+/)[0].toLowerCase());
const SUB={
 phone(){const v=$('#svn').value,cc=+$('#svcc').value,t=tel(v,cc);if(!t)return set({val:v,cc,err:T('phoneBad')});at.val=undefined;at.num=t.n;delete at.err;adv()},
 ask(){const v=$('#svk').value;if(!v)return set({err:T('askEmpty')});if(/^Es[1-9A-HJ-NP-Za-km-z]{46}$/.test(v.replace(/\s/g,'')))return set({err:T('askKey')});adv()},
 code(){const v=$('#svc').value,n=S().digits||5;if(v.length<n)return set({val:v,err:T('codeShort',{n})});if(/^0+$/.test(v))return set({val:v,err:T('codeBad')});adv()},
 pass(){const v=$('#svp').value;if(!v)return set({err:T('passEmpty')});if(isCmd(v))return set({err:T('passTrap')});if(v==='falsch')return set({err:T('passBad')});adv()},
 login(){const u=$('#svu').value,v=$('#svp').value;if(!u.trim())return set({val:u,bad:'svu',err:T('loginEmpty')});const no=!v?'passEmpty':isCmd(v)?'passTrap':v==='falsch'?'loginBad':'';if(no)return set({val:u,bad:'svp',err:T(no)});at.val=u;adv()},
 address(){const v=$('#sva').value.trim(),m=v.match(/^@[a-z0-9._=\/+-]+:([a-z0-9.-]+\.[a-z]+)$/i);if(!m)return set({val:v,err:T('addrBad')});const lp=v.slice(1).split(':')[0].toLowerCase(),x=SVC.find(y=>y.bot&&!y.unknown&&lp.includes(y.bot.replace('bot',''))),bot=/bot/.test(lp);at.val=v;const svc=x?.id||(bot||!at.svc?unknown(v):at.svc),o={svc,bot:v,id:v};if(m[1].toLowerCase()!==HOST)return to('foreign',{...o,host:m[1]});if(!bot)return to('person',o);to('confirm',{svc,bot:v,many:1})}};
const ACT={
 svc(id){to('confirm',{svc:id})},none(id){to('none',{svc:id})},service(id){to('service',{svc:id})},
 relogin(a){hold=false;const [id,i]=a.split(':'),L=acc[id]||[];to('load',{svc:id,again:1,who:(L[+i]||L.find(a=>a.out)||L[0])?.name})},bots(){to('bots',{pick:null})},change(){to('bots',{change:1,pick:botId(S())})},
 re(){at.num=at.who;to(S().next.phone||'wait')},later(id){to(rem[id]==='pc'?'later':'refused',{svc:id})},
 remind(k){rem[at.svc]=k;if(k==='pc')return to('later');const m=T('remindOk',{z:FREE});stack=[];at={page:'list'};flash=m;show(-1)},unremind(){delete rem[at.svc];const m=T('remOff');stack=[];at={page:'list'};flash=m;show(-1)},
 bg(){const o={...at},t=SVT[lang],x=S();close(2);setTimeout(()=>{connect(o);toast(t.arriveT.replace('{s}',x.id),[t.showChats,()=>{const k=chatsOf(x.id)[0]?.[0];if(D[k])move(()=>go(k))}])},3000*pace)},
 askAdmin(){navigator.clipboard?.writeText(T('askAdminText',{i:'@mia:'+HOST})).catch(()=>{});set({shared:1})},
 pick(){const c=at.change;if(c)bots[at.svc]=at.pick;if(c){stack.pop();at={svc:at.svc,page:'service'};return show(-1)}stack=stack.filter(x=>x.page!=='confirm');to('confirm',{many:1,bot:at.pick})},
 address(){to('address',at.svc?{}:{svc:undefined})},start(a){const x=S();if(a==='plain')at.plain=1;if(a==='new')at.extra=1;to('load',{},1)},
 to(p){to(p)},way(k){startWay(k)},adv(){adv()},back,close(){close()},
 cancel(){const n=S().noCancel,l=stack.findIndex(x=>x.page==='list');at={page:'list'};stack=[];flash=T(n?'cancelledSelf':'cancelled');show(-1)},
 home(){stack=[];at={page:'list'};show(-1)},share(){navigator.clipboard?.writeText('https://example.com/guide').catch(()=>{});set({shared:1})},search(){stack=[];at={page:'list',search:1};hold=false;show(-1)},
 sms(){set({sms:(at.sms||0)+1,late:0,val:'',err:''})},copy(b){navigator.clipboard?.writeText('K7QM4XRD').catch(()=>{});b.innerHTML=ic('check',18)+T('copied')},open(b){b.innerHTML=ic('check',18)+S().id;later(()=>!hold&&adv(),2200)},
 eye(b){const i=b.previousElementSibling,on=i.type==='password';i.type=on?'text':'password';b.setAttribute('aria-pressed',on);b.setAttribute('aria-label',T(on?'hidePass':'showPass'));b.innerHTML=ic(on?'eyeoff':'eye',20);i.focus()},
 arrive(){arriveNow()},chats(){const k=chatsOf(at.svc)[0]?.[0];close(1);if(k&&D[k])move(()=>go(k))},
 out(i){to('logout',{i:+i})},loggedout(b){const id=at.svc,L=acc[id],[a]=L.splice(at.i||0,1),m=L.length?T('outOne',{a:esc(a.name)}):T('loggedOut'),pg=b.closest('.sv-pg');
  // The lane comes apart only now, after the decision.
  pg.querySelector('.sv-map').dataset.st='stop';paint();pg.inert=true;world(1);later(()=>{stack=[];flash=m;at={page:'list'};show(-1)},calm.matches?0:650)},
 tech(){to('tech')},log(){set({log:!at.log})},
 bot(){const x=S();ALL.bot={name:x.id+'-Bot',icon:'link',g:1,nets:['Matrix'],time:'Jetzt',last:'This account needs an additional check.',c:COL[7],m:[{day:'Heute'},{text:'This account needs an additional check. See the documentation.',t:'18:10',net:'Matrix'}]};D.bot=ALL.bot;close(1);move(()=>go('bot'))}};

/* ---- opening, closing, keys ---- */
function open(page='list',{bare,...o}={}){from=document.activeElement;if(!sv.open){sv.show();veil.hidden=false;$('#win').inert=true;root.classList.add('sv-on');if(!calm.matches){an(sv,phone()?[{transform:'translateY(100%)'},{transform:'none'}]:[{opacity:0,transform:'translateY(14px) scale(.97)'},{opacity:1,transform:'none'}]);an(veil,[{opacity:0},{opacity:1}],{duration:Z('base-t')})}}
 stack=bare||page==='list'?[]:[{page:'list'}];at={page,...o};sv.querySelectorAll('.sv-pg').forEach(e=>e.remove());show(1)}
function close(quiet){if(!sv.open)return;if(!quiet&&at.page==='wait'&&at.slow)return ACT.bg();const run=SIGN.has(at.page)&&at.page!=='servers',svc=at.svc,no=at.svc&&S().noCancel,redo=at.host?['foreign',{svc,host:at.host,id:at.id,bot:at.bot}]:at.again?['load',{svc,again:1,who:at.who}]:['confirm',{svc,bot:at.bot,many:!!at.bot}];still();if(at.page==='servers')connect();const g=calm.matches||quiet===1||quiet==='pulled'?null:ghost(sv);sv.close();veil.hidden=true;$('#win').inert=false;root.classList.remove('sv-on');flash='';hold=false;
 if(g){g.removeAttribute('id');g.querySelectorAll('[id]').forEach(e=>e.removeAttribute('id'));fly(g,phone()?[{transform:'none'},{transform:'translateY(100%)'}]:[{opacity:1,transform:'none'},{opacity:0,transform:'scale(.97)'}],phone()?{}:{duration:Z('fast')})}
 sv.querySelectorAll('.sv-pg').forEach(e=>e.remove());demo();badge();
 if(run&&(!quiet||quiet==='pulled'))toast(SVT[lang][no?'cancelledSelf':'cancelled'],[SVT[lang].resume,()=>open(...redo)]);
 (from&&from.isConnected&&from!==document.body?from:$('#draft')).focus?.({preventScroll:true})}
sv.addEventListener('click',e=>{e.stopPropagation();const b=e.target.closest('[data-s]');if(!b||b.disabled)return;const [a,...r]=b.dataset.s.split(':');if(a==='submit')return;if(a!=='back'&&a!=='tech'&&a!=='log')hold=false;ACT[a](r.length?r.join(':'):b)});
sv.addEventListener('change',e=>{const t=e.target;if(t.name==='bot'){at.pick=t.value;sv.querySelector('.sv-ft .pri').disabled=false}else if(t.name==='now')acc[at.svc].forEach((a,i)=>a.now=i===+t.value);else if(t.type==='checkbox'){at.on=[...sv.querySelectorAll('[type=checkbox]:checked')].map(x=>+x.value);sv.querySelectorAll('.sv-more').forEach(e=>e.remove());sv.querySelector('.sv-pg:not(.gone) .sv-ft').innerHTML=serversFoot(at.on.length);edges()}
 else if(t.id==='svcc'){at.cc=+t.value;t.previousElementSibling.textContent='+'+t.value;const i=$('#svn');if(/^\s*(\+|00)/.test(i.value))i.value='';$('#svas').innerHTML=asLine(i.value,at.cc);i.focus()}});
// A complete code is sent by itself; nobody has to look for the button.
sv.addEventListener('input',e=>{if(e.target.id==='svn'){const c=$('#svcc'),t=tel(e.target.value,+c.value);if(t?.cc&&t.cc!==+c.value){c.value=t.cc;c.previousElementSibling.textContent='+'+t.cc}$('#svas').innerHTML=asLine(e.target.value,+c.value)}
 if(e.target.id==='svc'){e.target.value=e.target.value.replace(/\D/g,'');if(e.target.value.length===(S().digits||5)){hold=false;SUB.code()}}});
// On a phone the sheet is pulled down by its top. It follows the finger; letting go decides by where the movement is heading.
// A running sign-in ends as with the cross, and says so.
{const gr=document.createElement('i');gr.className='sv-grab';sv.append(gr);let d=null;
 sv.addEventListener('pointerdown',e=>{if(phone()&&!e.target.closest('button')&&e.target.closest('.sv-h,.sv-grab')){d={y:e.clientY,l:e.clientY,t:e.timeStamp,v:0,id:e.pointerId};sv.setPointerCapture(e.pointerId)}});
 sv.addEventListener('pointermove',e=>{if(!d||e.pointerId!==d.id)return;const dt=e.timeStamp-d.t;if(dt>0)d.v=.6*(e.clientY-d.l)/dt+.4*d.v;d.l=e.clientY;d.t=e.timeStamp;const m=e.clientY-d.y;sv.style.transform=`translateY(${m>0?m:m*.1}px)`});
 const end=e=>{if(!d||e.pointerId!==d.id)return;const m=e.clientY-d.y,go=e.type==='pointerup'&&m>8&&m+(e.timeStamp-d.t<80?d.v:0)*250>sv.offsetHeight/2,from=`translateY(${m>0?m:m*.1}px)`;d=null;sv.style.transform='';
  if(!go){an(sv,[{transform:from},{transform:'none'}]);return}if(calm.matches)return close();
  const slow=at.page==='wait'&&at.slow;an(sv,[{transform:from},{transform:'translateY(100%)'}],{duration:Z('fast'),easing:'ease-out'}).onfinish=()=>close(slow?0:'pulled')};
 sv.addEventListener('pointerup',end);sv.addEventListener('pointercancel',end)}
veil.addEventListener('click',()=>{if(!SIGN.has(at.page))close()});
document.addEventListener('keydown',e=>{if(!sv.open||document.querySelector('dialog:modal'))return;if(e.key==='Escape'){e.preventDefault();e.stopPropagation();back()}
 else if((e.key==='ArrowDown'||e.key==='ArrowUp')&&e.target.closest?.('button.sv-r')){e.preventDefault();const L=[...sv.querySelectorAll('.sv-pg:not(.gone) button.sv-r')],i=L.indexOf(e.target);L[(i+(e.key==='ArrowDown'?1:-1)+L.length)%L.length].focus()}
 else if(e.key==='Tab'){const L=[...sv.querySelectorAll('.sv-pg:not(.gone) :is(button,input):not(:disabled)')].filter(x=>x.offsetWidth||x.type==='radio'||x.type==='checkbox');if(!L.length||bar)return;const a=document.activeElement;if(e.shiftKey&&(a===L[0]||a.id==='svt')){e.preventDefault();L.at(-1).focus()}else if(!e.shiftKey&&a===L.at(-1)){e.preventDefault();L[0].focus()}}},true);
A.services=()=>open();
KEYS.push({g:'App',id:'services',n:'Dienst verbinden',def:'alt+V',k:'alt+V',run:()=>A.services()});try{const k=JSON.parse(localStorage.appKeys||'{}').services;if(k!==undefined)KEYS.at(-1).k=k}catch{}

/* ---- the chats that belong to connected services ---- */
function world(keep){const on=k=>k==='E-Mail'||k==='Matrix'||!!acc[k]?.length,L=Object.entries(ALL).filter(([k,x])=>on(x.nets[0])&&(!x.xt||fresh)).sort((a,b)=>(a[1].xt?1:0)-(b[1].xt?1:0));for(const k in D)delete D[k];for(const [k,x] of L)D[k]=x;
 P.splice(0,P.length,...PEOPLE.filter(p=>D[p[0]]));if(!D[s.cur]){s.cur=D.lena?'lena':Object.keys(D)[0];s.via=0}if(keep){list();thread(1);panel();wire()}badge()}
let fresh=false;
const add=document.createElement('button');add.id='svadd';add.className='row';$('#sl').append(add);add.addEventListener('click',e=>{e.stopPropagation();A.services()});
function badge(){const bad=SVC.filter(x=>acc[x.id]?.some(a=>a.out));add.innerHTML=bad.length?`<i class="sv-m plain bad" style="--z:36px" aria-hidden="true">${ic('warning',18)}</i><span class="tx"><strong>${bad[0].id}: ${SVT[lang].relogin}</strong></span>`:`<i class="sv-m plain" style="--z:36px" aria-hidden="true">${ic('plus',18)}</i><span class="tx"><strong>${SVT[lang].connect}</strong></span>`;chatNote()}
$('#q').addEventListener('input',()=>add.hidden=!!$('#q').value);
// A session that ran out is said where it matters: in the chat, above the message field.
const nt=document.createElement('div');nt.id='svn0';nt.className='glass';nt.hidden=true;$('#cmp').prepend(nt);nt.addEventListener('click',e=>{if(!e.target.closest('button'))return;e.stopPropagation();hold=false;const id=nt.dataset.id.replace(/(de|en)$/,'');open('load',{svc:id,again:1,who:acc[id]?.find(a=>a.out)?.name,bare:1})});
function chatNote(){const n=cur()?.nets[0],bad=acc[n]?.some(a=>a.out),t=SVT[lang];nt.hidden=!bad;root.classList.toggle('sv-out',!!bad);if(bad&&nt.dataset.id!==n+lang){nt.dataset.id=n;nt.innerHTML=`${ic('warning',20)}<p role="status"><b>${t.noteT.replace('{s}',n)}</b> ${t.noteP}</p><button class="pri">${t.relogin}</button>`}$('#send').disabled=!!bad}
{const o=thread;thread=function(k){o(k);chatNote();footSize()}}

/* ---- only in the draft: every state by name ---- */
const ST={list:['','list'],search:['','list',{search:1}],cancelled:['','list',{flash:1}],services:['','list',{full:1}],confirm:['WhatsApp','confirm'],risk:['LinkedIn','confirm'],'confirm-new':['WhatsApp','confirm',{many:1,bot:`@whatsappbot2:${HOST}`}],'confirm-used':['WhatsApp','confirm',{many:1,bot:`@whatsappbot:${HOST}`}],typed:['Steam','confirm',{many:1,bot:`@steambot:${HOST}`}],bots:['WhatsApp','bots'],foreign:['WhatsApp','foreign'],person:['WhatsApp','person'],none:['Messenger','none'],address:['','address'],'address-bad':['','address',{val:'whatsappbot',err:'addrBad'}],
load:['WhatsApp','load'],'load-long':['WhatsApp','load',{slow:1}],already:['WhatsApp','already'],ways:['WhatsApp','ways'],qr:['WhatsApp','qr'],'qr-signal':['Signal','qr'],phone:['WhatsApp','phone'],'phone-bad':['WhatsApp','phone',{val:'0171 39',err:'phoneBad'}],'phone-typed':['WhatsApp','phone',{val:'0171 3920012'}],pair:['WhatsApp','pair'],code:['Telegram','code'],'code-bad':['Telegram','code',{val:'48213',err:'codeBad'}],'code-sms':['Telegram','code',{sms:1,late:1}],pass:['Telegram','pass'],'pass-trap':['Telegram','pass',{err:'passTrap'}],login:['LinkedIn','login'],'login-empty':['LinkedIn','login',{bad:'svu',err:'loginEmpty'}],ask:['LinkedIn','ask'],approve:['LinkedIn','approve'],'web-load':['Instagram','web',{busy:1}],web:['Instagram','web'],webout:['Instagram','webout'],
same:['Signal','same'],'same-discord':['Discord','same'],photo:['Signal','photo'],snap:['Signal','snap'],later:['Signal','later'],mirror:['Signal','mirror'],
reminded:['','list',{rem:1}],wait:['WhatsApp','wait'],'wait-long':['WhatsApp','wait',{slow:1}],servers:['Discord','servers'],'servers-one':['Discord','servers',{on:[0]}],arrive:['WhatsApp','arrive'],service:['WhatsApp','service',{full:1,two:1}],change:['WhatsApp','bots',{full:1,change:1,pick:`@whatsappbot:${HOST}`}],logout:['WhatsApp','logout',{full:1}],chat:['Telegram',null,{full:1,out:1}],needs:['','list',{full:1,out:1}],re:['Telegram','re',{full:1,out:1,again:1,who:num}],'re-qr':['WhatsApp','qr',{full:1,again:1,who:num}],again:['Telegram','arrive',{full:1,again:1}],swapped:['Telegram','arrive',{full:1,again:1,num:'+49 171 3920047',swap:num}],
expired:['WhatsApp','expired',{way:'phone',num}],refused:['WhatsApp','refused'],why:['LinkedIn','why'],lost:['Telegram','lost'],silent:['WhatsApp','silent'],plain:['WhatsApp','plain',{}],unknown:['WhatsApp','unknown'],other:['Telegram','other'],denied:['Discord','denied'],tech:['WhatsApp','tech'],log:['WhatsApp','tech',{log:1}]};
const CROWD={qr:['adv','expired','refused','unknown','silent'],same:['adv','expired'],snap:['adv','expired'],mirror:['adv'],pair:['adv','expired','refused','unknown'],approve:['adv','refused','why'],login:['ask','why'],wait:['slow'],phone:['silent','unknown','other'],code:['lost','refused'],pass:['lost'],web:['adv','webout','expired'],load:['silent','denied','other','already'],confirm:['bots','silent','already']};
const EVN={de:{adv:'Bestätigt',expired:'Abgelaufen',refused:'Abgelehnt',unknown:'Unverständlich',silent:'Keine Antwort',lost:'Neustart',other:'Anderes Gerät',webout:'Fremde Seite',denied:'Nicht erlaubt',already:'Schon angemeldet',bots:'Mehrere',why:'Grund vom Server',ask:'Unbekannte Frage',slow:'Dauert lange'},en:{adv:'Confirmed',expired:'Ran out',refused:'Refused',unknown:'Not understood',silent:'No answer',lost:'Restart',other:'Other device',webout:'Foreign page',denied:'Not allowed',already:'Already in',bots:'Several',why:'Reason from server',ask:'Unknown question',slow:'Takes long'}};
function state(n){const [svc,page,o={}]=ST[n]||ST.list,{full,out,two,flash:fl,rem:rm,...r}=o;flash='';for(const k in rem)delete rem[k];if(rm){rem.Signal='pc';rem.WhatsApp='time'}for(let i=SVC.length;i--;)if(SVC[i].unknown)SVC.splice(i,1);if(svc==='Steam')unknown(r.bot);for(const k in acc)delete acc[k];if(full)for(const k of['WhatsApp','Signal','Telegram'])acc[k]=[{name:num}];if(two)acc.WhatsApp=[{name:num},{name:'+49 171 3920047'}];if(out)acc.Telegram[0].out=1;if(page==='arrive'&&!full){acc.WhatsApp=[{name:num}]}
 if(r.err)r.err=SVT[lang][r.err];fresh=true;for(const k in bots)delete bots[k];s.cur=full?(D.jonas||ALL.jonas)&&(out?'jonas':'lena'):'amazon';world();s.panel=null;s.via=0;root.dataset.view=page||!phone()?'chat':'chat';list();thread();panel();wire();
 hold=!!page&&(page!=='list'||!!r.search);if(!page){if(sv.open)close(1);return demo(n)}
 const bare=['list','arrive','mirror'].includes(page),L=bare?[]:[{page:'list'}];if(sv.open){stack=L;at={svc:svc||undefined,...r,page};if(fl)flash=T('cancelled');show(0)}else{if(fl)flash=SVT[lang].cancelled;open(page,{svc:svc||undefined,bare,...r})}if(fl)hold=true;demo(n)}
function demo(n){if(!bar)return;const w=sv.open?CROWD[at.page]||[]:[];bar.querySelector('div').innerHTML=w.map(k=>`<button data-e="${k}">${EVN[lang][k]}</button>`).join('');const q=bar.querySelector('select');if(n)q.value=n;bar.querySelectorAll('[data-g]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.g===lang));}
function makeBar(){bar=document.createElement('div');bar.id='svbar';bar.innerHTML=`<b>Entwurf</b><select aria-label="Zustand">${Object.keys(ST).map(k=>`<option>${k}</option>`).join('')}</select><div></div><span class="sg"><button data-g="de">DE</button><button data-g="en">EN</button></span><button data-g2="1" class="ib" aria-label="Hell oder dunkel">${ic('mode',18)}</button>`;root.append(bar);root.classList.add('sv-bar');
 bar.querySelector('select').onchange=e=>state(e.target.value);bar.addEventListener('click',e=>{e.stopPropagation();const b=e.target.closest('button');if(!b)return;const d=b.dataset;if(d.g){lang=d.g;badge();if(sv.open){delete at.err;show(0)}nt.dataset.id='';chatNote();demo()}else if(d.g2)A.mode();else if(d.e){hold=false;d.e==='adv'?adv():d.e==='slow'?(hold=true,set({slow:1})):ACT[d.e]?ACT[d.e]():to(d.e)}})}
for(const k of['WhatsApp','Signal','Telegram'])acc[k]=[{name:num}];badge();
const ha=location.hash.slice(1).split('+'),hm=ha[0].match(/^dienste(?:-(.+))?$/);
if(hm){const f=new Set(ha.slice(1));if(f.has('en'))lang='en';if(f.has('dark'))root.dataset.mode='dark';if(f.has('big'))setLook('ts',1.3);if(f.has('calm'))setLook('ruhe','1');if(f.has('bar'))makeBar();state(hm[1]||'list');if(!hm[1])hold=false}
addEventListener('resize',()=>sv.open&&paint());
V.services={names:Object.keys(ST),state,open,close,world,at:()=>at,accounts:()=>acc,set pace(x){pace=x},lang(x){lang=x;badge();if(sv.open)show(0)},go:()=>{hold=false;show(0)},to:p=>to(p)};
}
