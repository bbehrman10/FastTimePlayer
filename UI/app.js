'use strict';

const $ = id => document.getElementById(id);
const bridge = window.webkit?.messageHandlers?.fastTime;
const params = new URLSearchParams(location.search);
const demo = !bridge;
const held = demo && params.has('still');
const deck = $('deck');
const panel = $('panel');
const state = {
  skin: 'rewind', phase: 'idle', elapsed: 0, remaining: 0, compact: false, camera:false, clickZoom:false, cameras:[],
  source: {mode:'display', id:'main', title:'Main display'},
  system:true, mic:false, armed:{system:true, mic:false},
  displays:[], devices:[], recordings:[], folder:'FastTime', offerOtherWindows:false, webcamPreview:false,
  config:{resolution:'1080p',fps:60,codec:'H.264',countdown:3,showsCursor:true,
          clicks:false,micDevice:'',cameraDevice:'',openAfter:true,includeFastTime:false,
          systemVolume:100,micVolume:100,keepSeparateAudio:false}
};
const active = () => ['recording','paused'].includes(state.phase);
const idle = () => state.phase==='idle';
const send = (action, data = {}) => {
  if (demo) simulate(action, data);
  else bridge.postMessage({action,...data});
};
const escapeHTML = text => String(text).replace(/[&<>"']/g,ch =>
  ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]));
const timeText = t => [Math.floor(t/3600),Math.floor(t/60)%60,Math.floor(t)%60].map(i=>String(i).padStart(2,'0')).join(':');
let currentTime, toastTimer, statusTimer;
let lastLevels = {system:0,mic:0,wave:[0,0]};

document.querySelectorAll('[data-icon]').forEach(node=>node.innerHTML=icon(node.dataset.icon));
document.querySelectorAll('.level').forEach(node=>node.innerHTML='<i></i>'.repeat(24));
$('miniMeter').innerHTML=[.4,.65,1,.55,.78,.42,.66,.84,.32].map(h=>`<i style="height:${h*100}%"></i>`).join('');

function showTime() {
  const clock = timeText(state.elapsed);
  if (clock !== currentTime) {
    currentTime=clock;
    $('clock').innerHTML=counter(clock,state.skin);
    $('clock').setAttribute('aria-label',clock);
  }
  const badge=({countdown:'Starts in '+state.remaining, preparing:'Preparing', saving:'Saving'})[state.phase];
  const brand=deck.querySelector('.brand span');
  const text=state.compact?(badge||clock):'FastTime';
  if(brand.textContent!==text) brand.textContent=text;
}

function showLevels(levels) {
  lastLevels=levels;
  ['mic','system'].forEach(key=>{
    const count=state[key] && state.config[key+'Volume']>0?Math.round(levels[key]*24):0;
    $(key).querySelectorAll('.level i').forEach((node,i)=>node.classList.toggle('lit',i<count));
  });
  const peak = Math.max(levels.system,levels.mic);
  Array.from($('miniMeter').children).forEach((node,i)=>node.classList.toggle('lit',i<Math.round(peak*10)));
  if(state.skin==='signal') scope(document.querySelector('.scope'),levels.wave);
}

function showVolume(key) {
  const slider=$(key+'Volume');
  const percent=state.config[key+'Volume'];
  slider.value=percent;
  slider.style.setProperty('--volume',percent+'%');
  slider.setAttribute('aria-valuetext',percent+'%');
  $(key+'Percent').textContent=percent+'%';
}
for(const key of ['system','mic']) {
  const slider=$(key+'Volume');
  slider.oninput=()=>{
    const percent=slider.valueAsNumber;
    state.config[key+'Volume']=percent;
    showVolume(key);
    send('volume',{key,percent});
  };
  slider.ondblclick=()=>{
    if(slider.disabled) return;
    slider.value=100;
    slider.oninput();
  };
}

function render() {
  if(deck.dataset.skin!==state.skin || !$('illustration').childElementCount) {
    deck.dataset.skin=state.skin;
    $('illustration').innerHTML=scene(state.skin);
    currentTime=null;
    if(demo && parent!==window) parent.postMessage({skin:state.skin},'*');
  }
  deck.dataset.phase=state.phase;
  $('illustration').hidden=Boolean(!demo && state.webcamPreview && state.phase==='recording');
  $('camera').title=(!demo && state.camera && !state.webcamPreview)?
    'Webcam saves separately. Its live preview is hidden while recording the FastTime controls.':
    'Save a separate camera track and add a bubble in the player';
  deck.classList.toggle('compact',state.compact);
  $('zoom').ariaPressed=String(state.compact);
  const {phase,source,config}=state;
  const waiting=phase==='countdown';
  const paused=phase==='paused';
  showTime();
  $('status').textContent=({idle:'Ready',preparing:'Preparing',countdown:'Starts in '+state.remaining,
    recording:'Recording',paused:'Paused',saving:'Saving'})[phase];
  $('resolution').textContent=config.resolution;
  $('fps').textContent=config.fps+' FPS';
  $('format').disabled=!idle();
  for(const mode of ['display','window','area']) {
    const selected=source.mode===mode;
    $(mode).setAttribute('aria-pressed',selected);
    $(mode).disabled=!idle();
    const caption=({display:'Display',window:'Window',area:'Area'})[mode];
    $(mode).querySelector('span').textContent=selected && source.label?source.label:caption;
    $(mode).title=selected?source.title:'Choose '+caption.toLowerCase();
    if(selected && mode!=='window') $(mode).title+=config.includeFastTime?' · Includes FastTime':' · Hides FastTime';
  }
  $('systemLabel').textContent=source.mode==='window'?'App audio':'System audio';
  for (const key of ['system','mic']) {
    const armed=state.armed[key];
    const label=key==='mic'?'Microphone':$('systemLabel').textContent;
    $(key).setAttribute('aria-checked',state[key]);
    $(key).setAttribute('aria-label',label);
    $(key).disabled=!idle() && (!active()||!armed);
    const slider=$(key+'Volume');
    slider.disabled=$(key).disabled;
    slider.setAttribute('aria-label',label+' recording volume');
    slider.title=slider.disabled?'Enable '+label.toLowerCase()+' before recording':
      'Recording volume · Double-click to reset to 100%';
    showVolume(key);
    const detail=key==='mic'?'Voice from the selected input':source.mode==='window'?
        'Sound from all windows of this app':'Sound playing on this Mac';
    $(key).title=!idle()&&!armed?'Enable '+label.toLowerCase()+' before recording':detail;
  }
  for (const key of ['camera','clickZoom']) {
    $(key).setAttribute('aria-checked',state[key]);
    $(key).disabled=!idle();
  }
  $('secondary').disabled=!(idle()||active());
  $('secondary').innerHTML=active()?(paused?icon('play')+'Resume':icon('pause')+'Pause'):icon('folder')+'Recordings';
  $('secondary').title=active()?'Pause or resume  ⌘P':'Recent recordings and open file';
  $('record').disabled=!(idle()||active()||waiting);
  $('record').classList.toggle('stop',!idle());
  const recordLabel=idle()?'Record':active()?'Stop & save':waiting?'Cancel':phase==='saving'?'Saving…':'Preparing…';
  $('record').innerHTML='<i class="shape"></i>'+recordLabel+
    (idle()?'<kbd aria-hidden="true">⌘R</kbd>':'');
  $('record').title=recordLabel+'  ⌘R';
  if(!active()) lastLevels={system:0,mic:0,wave:[0,0]};
  showLevels(lastLevels);
}

function receive(message) {
  const {levels, error, windows, notice, show, ...update} = message;
  const changedPhase=update.phase && update.phase!==state.phase;
  if(changedPhase && panel.open) panel.close();
  Object.assign(state,update);
  if(Object.keys(update).some(k=>k!=='elapsed')) render();
  else if('elapsed' in update) showTime();
  if(levels) showLevels(levels);
  if(windows) sourceList('window',windows);
  if(notice) toast(notice);
  if(show) openPanel(show);
  if(error) problem(error);
}
window.FastTime={receive};

function toast(text) {
  $('toast').textContent=text;
  $('toast').hidden=false;
  clearTimeout(toastTimer);
  toastTimer=setTimeout(()=>$('toast').hidden=true,3200);
}
function dialog(kind,title,html) {
  panel.dataset.kind=kind;
  $('panelTitle').textContent=title;
  $('panelBody').innerHTML=html;
  if(!panel.open) {
    $('toast').hidden=true;
    if(!demo) send('overlay',{value:true});
    panel.showModal();
  }
  panel.scrollTop=0;
}
function problem(error) {
  dialog('error',error.title,
    '<p>'+escapeHTML(error.detail)+'</p>'+(error.permission?
      '<button class="item primary" data-permission="'+escapeHTML(error.permission)+'">Open System Settings</button>':''));
}
function item(key,id,graphic,title,detail,selected) {
  return `<button class="item" data-${key}="${escapeHTML(id)}">${graphic}
    <span><strong>${escapeHTML(title)}</strong>${detail?'<small>'+escapeHTML(detail)+'</small>':''}</span>
    ${selected?'<i class="check">'+icon('check')+'</i>':''}</button>`;
}
function checkbox(label,key) {
  return `<label class="row">${label}<input type="checkbox" data-setting="${key}" ${state.config[key]?'checked':''}></label>`;
}
function sourceList(mode,items) {
  const title=mode==='display'?'Choose a display':'Choose a window';
  const rows=items.map(target=>item(mode,target.id,icon(mode),target.name,target.detail,
    mode===state.source.mode && (String(target.id)===String(state.source.id)))).join('');
  if(mode==='display') {
    dialog(mode,title,rows+'<hr>'+checkbox('Include FastTime','includeFastTime')+
      '<p>Show FastTime windows in Display and Area recordings. With System audio on, you’ll also hear FastTime playback.</p>');
  } else {
    const otherApps=state.offerOtherWindows?
      item('action','otherWindows',icon('window'),'Choose other apps…','Requires screen recording access',false):'';
    dialog(mode,title,'<p>App audio includes all windows of the selected app.</p>'+
      (rows||'<p>No windows available. Make sure the window is on screen and try again.</p>')+otherApps);
  }
}
function recordings() {
  const files=state.recordings.map(file=>
    `<div class="row file">${icon('video')}<button class="stretch" data-file="${escapeHTML(file.id)}"
      title="${escapeHTML(file.name)}">${escapeHTML(file.name)}<small>${escapeHTML(file.detail)}</small></button>
      <button class="smallIcon" data-reveal="${escapeHTML(file.id)}" title="Show in Finder" aria-label="Show in Finder">${icon('folder')}</button>
    </div>`).join('');
  dialog('recordings','Recordings',
    '<button class="item" data-action="openFile">'+icon('open')+'<span>Open a media file…</span><small>⌘O</small></button>'+
    item('action','folder',icon('folder'),'Show recording folder',state.folder,false)+
    item("action","example",icon("play"),"Try the demo","Mix audio, move the webcam and edit click zooms",false)+
    '<hr>'+(files||'<p>Your recordings will appear here.</p>'));
}
function settings() {
  const c=state.config;
  const select=(label,key,options)=>`<label class="row">${label}<select data-setting="${key}">
    ${options.map(o=>{
      const [value,text]=Array.isArray(o)?o:[o,o];
      return '<option value="'+escapeHTML(value)+'" '+(c[key]===value?'selected':'')+'>'+escapeHTML(text)+'</option>';
    }).join('')}</select></label>`;
  const micOptions=[['','System default'],...state.devices.map(d=>[d.id,d.name])];
  dialog('settings','Recording settings',
    select('Maximum resolution','resolution',['720p','1080p','1440p','4K','Native'])+
    select('Frame rate','fps',[[24,'24 fps'],[30,'30 fps'],[60,'60 fps']])+
    select('MP4 codec','codec',['H.264','HEVC'])+
    select('Countdown','countdown',[[0,'Off'],[3,'3 seconds'],[5,'5 seconds'],[10,'10 seconds']])+
    select('Microphone','micDevice',micOptions)+
    select('Webcam','cameraDevice',[['','System default'],...state.cameras.map(d=>[d.id,d.name])])+
    checkbox('Keep separate audio for editing','keepSeparateAudio')+
    checkbox('Include FastTime in Display & Area','includeFastTime')+
    '<div class="cursorOptions">'+checkbox('Show cursor','showsCursor')+checkbox('Highlight clicks','clicks')+'</div>'+
    checkbox('Open player after saving','openAfter')+
    '<div class="row"><span>Save to</span><button class="option" data-action="chooseFolder" title="'+escapeHTML(state.folder)+'">'+
      escapeHTML(state.folder.split('/').filter(Boolean).pop()||'/')+'…</button></div>');
  const clicks=panel.querySelector('[data-setting=clicks]');
  clicks.disabled=!c.showsCursor;
  panel.querySelector('[data-setting=keepSeparateAudio]').parentElement.title=
    'When both inputs are on, save separate system and microphone files alongside the mixed MP4.';
}
function openPanel(kind) {
  if(state.compact) send('compact',{value:false});
  switch(kind) {
    case 'skin':
      dialog(kind,'Choose a skin',Object.entries(Skins).map(([key,[name,detail,swatch]])=>
        item('skin',key,'<i class="swatch" style="background:'+swatch+'"></i>',name,detail,key===state.skin)).join(''));
      break;
    case 'settings': if(idle()) settings(); else toast('Settings unlock after saving.'); break;
    case 'recordings': recordings();break;
    case 'display': sourceList('display',state.displays);break;
  }
}

$('panelBody').addEventListener('click',event=>{
  const button=event.target.closest('button');
  if(!button) return;
  const data=button.dataset;
  panel.close();
  if(data.action) send(data.action);
  else if(data.skin) send('skin',{value:data.skin});
  else if(data.file) send('play',{id:data.file});
  else if(data.reveal) send('reveal',{id:data.reveal});
  else if(data.permission) send('permission',{value:data.permission});
  else for(const mode of ['display','window']) {
    if(data[mode]) send('source',{mode,id:data[mode]});
  }
});
$('panelBody').addEventListener('change',e=>{
  const input=e.target;
  const key=input.dataset.setting;
  if(!key) return;
  const value=input.type==='checkbox'?input.checked:['fps','countdown'].includes(key)?Number(input.value):input.value;
  state.config[key]=value;
  if(key==='showsCursor') {
    const clicks=panel.querySelector('[data-setting=clicks]');
    clicks.disabled=!value;
    if(!value) state.config.clicks=clicks.checked=false;
  }
  send('configure',{config:state.config});
});
$('dismiss').onclick=()=>panel.close();
panel.addEventListener('close',()=>{ if(!demo&&!panel.open) send('overlay',{value:false}); });
panel.addEventListener('click',e=>{
  if(e.target===panel) {
    const rect=panel.getBoundingClientRect();
    if(e.clientX<rect.left || e.clientX>rect.right || e.clientY<rect.top || e.clientY>rect.bottom) panel.close();
  }
});
$('display').onclick=()=>send('displays');
$('window').onclick=()=>send('windows');
$('area').onclick=()=>send('area');
$('settings').onclick=$('format').onclick=()=>send('settings');
$('skin').onclick=()=>openPanel('skin');
$('record').onclick=()=>send('record');
$('secondary').onclick=()=>send(active()?'pause':'recordings');
for(const key of ['system','mic','camera','clickZoom']) $(key).onclick=()=>send('input',{key,value:!state[key]});
for(const key of ['close','minimize']) $(key).onclick=()=>send(key);
$('zoom').onclick=()=>send('compact',{value:!state.compact});
$('titlebar').addEventListener('mousedown',event=>{
  if(event.button===0&&!event.target.closest('button')) send('drag');
});
document.addEventListener('keydown',e=>{
  if(e.key==='Escape'&&!panel.open&&state.phase==='countdown') send('record');
  if(!demo||!(e.metaKey||e.ctrlKey)||e.repeat) return;
  const command=({r:'record',p:'pause',',':'settings',o:'openFile'})[e.key.toLowerCase()];
  if(command) { e.preventDefault();send(command); }
});

// The browser preview is local and never requests media permissions.
const exampleWindows = [
  {id:'recorder',name:'FastTime Recorder',label:'Recorder',detail:'This window'},
  {id:'player',name:'FastTime Player',label:'Player',detail:'FastTime Demo.mp4'},
  {id:'11',name:'Safari',detail:'Weekend plans'},
  {id:'12',name:'Keynote',detail:'Product walkthrough'},
  {id:'13',name:'Music',detail:'Now playing'}
];
function sampleLevels(t) {
  const system=state.system ? (.64+.14*Math.cos(t*3)+.10*Math.sin(t*7))*state.config.systemVolume/100:0;
  const mic=state.mic ? (.38+.14*Math.sin(t*4))*state.config.micVolume/100:0;
  const wave=Array.from({length:400},(_,i)=>{
    const x=i/400;
    const envelope=.03+.95*Math.exp(-160*(x-.27)**2)+.64*Math.exp(-85*(x-.65)**2)+.27*Math.exp(-300*(x-.92)**2);
    return Math.min(1,system+mic)*envelope*(.6*Math.sin(i*.48+t*8)+.26*Math.cos(i*2.7+t)+.33*Math.sin(i*1.3+t*11));
  });
  return {system,mic,wave};
}
function fakeRun() {
  const start=performance.now()-state.elapsed*1000;
  receive({phase:'recording',levels:sampleLevels(state.elapsed)});
  if(!held) statusTimer=setInterval(()=>{
    const elapsed=(performance.now()-start)/1000;
    receive({elapsed,levels:sampleLevels(elapsed)});
  },90);
}
function simulate(action, args) {
  switch(action) {
    case 'ready': {
      const skin=Object.hasOwn(Skins,params.get('skin'))?params.get('skin'):'rewind';
      const mic=params.has('mic');
      receive({skin,mic,camera:params.has('camera'),clickZoom:params.has('zoom'),armed:{system:true,mic},
        displays:[{id:'main',name:'Built-in display',detail:'3024 × 1964'},{id:'ext',name:'Studio Display',detail:'5120 × 2880'}],
        devices:[{id:'builtIn',name:'MacBook Pro Microphone'}]});
      if(params.has('live')) {
        for(const key of ['systemVolume','micVolume']) {
          const value=Number(params.get(key));
          if(params.has(key) && Number.isInteger(value) && value>=0 && value<=100) state.config[key]=value;
        }
        state.elapsed=Number(params.get('live'))||83;
        fakeRun();
      } else if(held && skin==='signal') showLevels(sampleLevels(0));
      break;
    }
    case 'drag':case 'volume':break;
    case 'example':
      if(parent!==window) parent.postMessage({example:true},'*');
      else window.open('../Mockups/Click-Zoom.mp4','_blank','noopener');
      break;
    case 'close':case 'minimize':toast('Preview only · Close or minimize in the Mac app.');break;
    case 'settings':case 'recordings':openPanel(action);break;
    case 'displays':openPanel('display');break;
    case 'windows':sourceList('window',exampleWindows);break;
    case 'source': {
      const target=(args.mode==='display'?state.displays:exampleWindows).find(entry=>entry.id===args.id);
      receive({source:{...args,title:target.name,label:args.mode==='window'?(target.label||target.name):args.id==='main'?'Display':'Display 2'}});
      break;
    }
    case 'area':receive({source:{mode:'area',title:'1280 × 720 preview',label:'1280 × 720'},notice:'The Mac app lets you drag to select any area.'});break;
    case 'skin':case 'compact':receive({[action]:args.value});break;
    case 'configure':receive(args);break;
    case 'input':receive({[args.key]:args.value});break;
    case 'record':{
      clearInterval(statusTimer);
      if(idle()) {
        state.armed={system:state.system,mic:state.mic};
        if(!state.config.countdown) {fakeRun();break;}
        receive({phase:'countdown',remaining:state.config.countdown});
        statusTimer=setInterval(()=>{
          if(state.remaining>1) receive({remaining:state.remaining-1});
          else {clearInterval(statusTimer);fakeRun();}
        },1000);
      } else {
        const ended=active();
        receive({phase:'idle',...state.armed,elapsed:0,notice:ended?'Preview ended · No video was captured.':'Countdown cancelled.'});
      }
      break;
    }
    case 'pause':
      if(state.phase==='recording') {
        clearInterval(statusTimer);
        receive({phase:'paused',levels:{system:0,mic:0,wave:[0,0]}});
      } else if(state.phase==='paused') fakeRun();
      break;
    default:toast('Open FastTime on your Mac to use files and folders.');
  }
}
send('ready');
