'use strict';

const Skins = {
  rewind: ['Rewind', 'Cassette deck · warm amber', 'linear-gradient(#f8f0dd 35%,#ee4324 35% 45%,#ff9c29 45% 55%,#f3c657 55% 65%,#3c3933 65%)'],
  pocket: ['Pocket', 'Handheld · four-tone LCD', 'linear-gradient(125deg,#ba94ee 28%,#423770 28% 38%,#bbf39d 38% 65%,#423770 65% 75%,#bd97f0 75%)'],
  signal: ['Signal', 'Field recorder · live scope', 'linear-gradient(50deg,#1e2321 38%,#ccff43 38% 48%,#111 48% 55%,#ccff43 55% 65%,#2a2a2a 65%)'],
  lagoon: ['Lagoon', 'Aqua glass · deep blue', 'linear-gradient(#bbfbff,#13bcff 35%,#0066ce 65%,#e0faff)']
};

const shapes = {
  camera:'<rect x="2" y="6" width="14" height="12" rx="2.4"/><path d="m16 10 6-3v10l-6-3"/>',
  focus:'<circle cx="10.5" cy="10.5" r="7.5"/><path d="m16 16 5 5m-14-10.5h7M10.5 7v7"/>',
  skins:'<path d="M13 3a9.7 9.7 0 0 0-10.5 9.6C2.5 18 6.9 21 11 21c2.9 0 3.7-1.2 2.7-3.5C12.8 15 14.2 14 16 14h1.3c6.3 0 5-9.7-4.3-11Z"/><g fill="currentColor" stroke="none"><circle cx="7" cy="13" r="1.5"/><circle cx="9" cy="8.5" r="1.5"/><circle cx="14" cy="7.5" r="1.5"/><circle cx="17.5" cy="10.5" r="1.4"/></g>',
  settings:'<path d="M9.5 3.6 10 2h4l.5 1.6a2.6 2.6 0 0 0 3.3 1.9l1.5-.4 2 3.5-1.1 1.1a3.3 3.3 0 0 0 0 4.6l1.1 1.1-2 3.5-1.5-.4a2.6 2.6 0 0 0-3.3 1.9L14 22h-4l-.5-1.6a2.6 2.6 0 0 0-3.3-1.9l-1.5.4-2-3.5 1.1-1.1a3.3 3.3 0 0 0 0-4.6L2.7 8.6l2-3.5 1.5.4a2.6 2.6 0 0 0 3.3-1.9Z"/><circle cx="12" cy="12" r="3.5"/>',
  display:'<rect x="2" y="3.5" width="20" height="14" rx="2.5"/><path d="M12 18v3m-4 0h8"/>',
  window:'<rect x="2" y="3.5" width="20" height="17" rx="2.5"/><path d="M2 9h20M5.5 6.3h.1M9 6.3h.1"/>',
  area:'<path d="M3 8V5a2 2 0 0 1 2-2h3m8 0h3a2 2 0 0 1 2 2v3m0 8v3a2 2 0 0 1-2 2h-3m-8 0H5a2 2 0 0 1-2-2v-3M12 3h.1M12 21h.1M3 12v.1M21 12v.1"/>',
  speaker:'<path d="M3 8.5h4L12.5 4v16L7 15.5H3Z"/><path d="M16 8.5c2 2 2 5 0 7M19 5.5c3.6 3.5 3.6 9.5 0 13"/>',
  mic:'<rect x="8.5" y="2" width="7" height="13" rx="3.5"/><path d="M5 11a7 7 0 0 0 14 0m-7 7v4m-3 0h6"/>',
  folder:'<path d="M2 18V6c0-1.1.9-2 2-2h5l2 2h9c1.1 0 2 .9 2 2v10c0 1.1-.9 2-2 2H4c-1.1 0-2-.9-2-2Zm0-8h20"/>',
  down:'<path d="m5 9 7 7 7-7" stroke-width="2.6"/>',
  close:'<path d="m6 6 12 12m0-12L6 18"/>',
  check:'<path d="m4 12 5 5L20 6" stroke-width="2.5"/>',
  pause:'<rect fill="currentColor" stroke="none" x="5" y="3" width="5" height="18" rx="1.5"/><rect fill="currentColor" stroke="none" x="14" y="3" width="5" height="18" rx="1.5"/>',
  play:'<path fill="currentColor" d="M6 4 20 12 6 20Z"/>',
  open:'<path d="M13 4H5a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2h13a2 2 0 0 0 2-2v-8M10 14 21 3M15 3h6v6"/>',
  video:'<rect x="2" y="4" width="20" height="16" rx="3"/><path d="m10 9 5 3-5 3Z" fill="currentColor"/>'
};

function icon(name) {
  return '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true">' + shapes[name] + '</svg>';
}

function tape() {
  const spindle = x => `<g transform="translate(${x},70)">
    <circle r="25" fill="#101011" stroke="#343231"/>
    <circle r="21" fill="#443f3c" stroke="#060607" stroke-width="3"/>
    <g class="reel">
      <circle r="17.2" fill="url(#hub)" stroke="#232020"/>
      <circle r="12.1" fill="#171515" stroke="#fff1d6" stroke-width="2"/>
      ${Array.from({length:6}, (_,i) => `<path d="M-2.6-13 L-2.1-8.7 2.1-8.7 2.6-13Z" transform="rotate(${i*60})" fill="#fff4da"/><circle cx="0" cy="-15" r="1" fill="#877b6a" transform="rotate(${i*60+30})"/>`).join('')}
      <circle r="6.3" fill="#292929" stroke="#080808"/><circle r="3" fill="#171717"/>
    </g>
  </g>`;
  const screw = (x,y,angle) => `<g transform="translate(${x},${y}) rotate(${angle})"><circle r="3.4" fill="#141414" stroke="#686762" stroke-width=".65"/><circle r="2.1" fill="#898782"/><path d="M-1.7 0H1.7M0-1.7V1.7" stroke="#252424" stroke-width="1.3"/></g>`;
  return `<svg class="tape" viewBox="0 0 258 162" xmlns="http://www.w3.org/2000/svg">
    <defs>
      <linearGradient id="shell" x2="0" y2="1"><stop stop-color="#595954"/><stop offset=".13" stop-color="#343331"/><stop offset=".8" stop-color="#201f1f"/><stop offset="1" stop-color="#393837"/></linearGradient>
      <linearGradient id="hub" x2=".5" y2="1"><stop stop-color="#fffce5"/><stop offset="1" stop-color="#b4aca2"/></linearGradient>
      <linearGradient id="label"><stop stop-color="#efd9b0"/><stop offset=".56" stop-color="#fff3d7"/><stop offset="1" stop-color="#efdfbc"/></linearGradient>
      <clipPath id="sticker"><rect x="14" y="11" width="230" height="106" rx="9"/></clipPath>
    </defs>
    <rect x="2" y="2" rx="10" width="254" height="158" fill="url(#shell)" stroke="#73706a" stroke-width="1.5"/>
    <rect x="12" y="9" width="234" height="110" rx="10" stroke="#100f10" stroke-width="2.5" fill="#635f58"/>
    <g clip-path="url(#sticker)">
      <rect x="14" y="11" width="230" height="106" fill="url(#label)"/>
      <path fill="#ed4321" d="M14 46h230v13H14Z"/><path fill="#ff8028" d="M14 59h230v12H14Z"/>
      <path fill="#ffc023" d="M14 71h230v12H14Z"/><path fill="#1b8882" d="M14 83h230v12H14Z"/>
      <path stroke="#736853" stroke-width="1.2" d="M54 27h135M54 37h135"/>
      <rect x="24" y="17" width="24" height="23" rx="3" fill="#232120"/>
      <g font-family="Helvetica Neue, Arial" font-weight="900" fill="#252423">
        <text x="29" y="35" font-size="18" fill="#ffefcf">A</text>
        <text x="196" y="37" font-style="italic" font-size="22" letter-spacing="-1.7">C60</text>
        <text x="24" y="110" font-size="11.5" letter-spacing=".6">STEREO</text>
        <text x="194" y="110" font-size="10.5" letter-spacing=".7">TYPE I</text>
      </g>
      <path d="M91 106h76" stroke="#423c32" stroke-width="4" stroke-dasharray="1 3"/>
    </g>
    <rect x="35" y="41" width="188" height="58" rx="29" fill="#2b2825" stroke="#151412" stroke-width="3"/>
    <rect x="39" y="45" width="180" height="50" rx="25" fill="#0b0b0b"/>
    <rect x="95" y="53" width="68" height="34" rx="4" fill="#928a7e" stroke="#3d3832"/>
    <path fill="#34221a" d="M96 54h28q5 15 0 32H96Zm66 0h-15q-5 15 0 32h15Z"/>
    <path d="M100 62h59M100 78h59" stroke="#fff9e1" stroke-width="5" stroke-dasharray="1.2 5.3" opacity=".75"/>
    ${spindle(64)}${spindle(194)}
    <path d="M39 157l10-30q1-4 6-4h148q5 0 6 4l10 30Z" fill="url(#shell)" stroke="#090a0b" stroke-width="2"/>
    <path d="M51 129h155" stroke="#767571" stroke-width=".8"/>
    <path d="M12 127h27m-27 4h26m-26 4h25m182-8h27m-26 4h26m-25 4h25" stroke="#55524e" stroke-width="2"/>
    ${[64,194].map(x => `<circle cx="${x}" cy="146" r="7.2" fill="#090909" stroke="#635e57" stroke-width="1.5"/>`).join('')}
    ${[89,156].map(x => `<rect x="${x}" y="135" width="13" height="16" rx="4" fill="#111010" stroke="#62605a"/>`).join('')}
    ${screw(9,9,11)}${screw(249,9,42)}${screw(9,152,23)}${screw(249,152,35)}${screw(129,135,35)}
  </svg>`;
}

function pocketArt() {
  const cat = [
    '          ******          ',
    '       ***++++++***       ',
    '      *++********++*      ',
    '     *+**        **+*     ',
    '    *+*            *+*    ',
    '   *+***          ***+*   ',
    '   *+**.**      **.**+*   ',
    '  *+**....******....**+*  ',
    '  *+**.++..........+**+*  ',
    '  *+**.+....+..+...+**+*  ',
    '  *+*.................+*  ',
    '  ***................***  ',
    ' ****.....**....**...**** ',
    '*##+*.....**....**...*+##*',
    '*#+#*.....**....**...*#+#*',
    '*#+#*..++..........++*#+#*',
    '*#+#*.......*..*.....*#+#*',
    '*##+*........**......*+##*',
    ' ****...............+**** ',
    '     **+..........+**     ',
    '       ***++++++***       ',
    '       *++******++*       ',
    '      *++..++++..++*      ',
    '      *+*..+..+..*+*      ',
    '     *++*........*++*     ',
    '     *++*........*++*     ',
    '     *+*...*..*...*+*     ',
    '     *+*...*..*...*+*     ',
    '      **************      '
  ];
  const palette = {'*':'#183c43','+':'#76b578','.':'#d5f6a6','#':'#457d60'};
  let sprite = '';
  cat.forEach((row,y) => {
    for(let x=0; x<row.length; x++) {
      if(row[x] !== ' ') sprite += `<rect x="${x}" y="${y}" width="1" height="1" fill="${palette[row[x]]}"/>`;
    }
  });
  const star = '<path d="M0 1h1V0h1v1h1v1H2v1H1V2H0Z"/>';
  const note = '<path d="M0 6V4h2V0h1v1h2v2H4V2H3v4Z"/>';
  return `<svg class="pixels" viewBox="0 0 146 43" preserveAspectRatio="none" shape-rendering="crispEdges" fill="#183c43">
    <path fill="#ddffb3" d="M-1 14h4v-2h2v-2h5v2h3v2h4v2H0Zm45-4h3V8h2V6h5v2h3v2h4v2H44Z"/>
    <path fill="#89c187" d="M0 28h5v-3h5v-2h5v2h3v3h5v2h19v-3h5v-2h3v-2h7v3h4v3h4v2h4v6h-69Z"/>
    <path fill="#609d6e" d="M0 30h7v2h13v1h16v-2h9v-3h5v2h7v2h4v2h3v3H0Z"/>
    <path d="M0 34h4v-2h2v2h3v-1h2v2h8v-1h6v1h14v-2h2v2h5v-2h2v2h9v-1h2v2h3v1H0Z"/>
    <path fill="#447858" d="M0 37h62v1h3v2h2v3H0Z"/>
    <path d="M0 39h5v2H0Zm9-1h4v1H9Zm5 3h9v2h-9Zm12-3h6v2h-6Zm10 3h6v1h-6Zm9-3h4v2h-4Zm7 2h4v1h-4Zm7-1h2v1h-2Z"/>
    <g class="pixelCat">
      <path d="M39 33h4v-1h2v-6h1v-2h4v1h1v6h-1v2h-2v2h-2v1h-7Z"/>
      <path fill="#bde990" d="M39 34h5v-1h2v-6h1v-2h2v1h1v4h-1v2h-2v2h-2v1h-6Z"/>
      <g transform="translate(19 7)">${sprite}</g>
    </g>
    <g class="pixelStar" transform="translate(11 5)">${star}</g>
    <g transform="translate(54 17)">${star}</g><g transform="translate(6 20)">${star}</g>
    <g transform="translate(14 17)">${note}</g><g transform="translate(47 14)">${note}</g>
    <path fill="#325e53" d="M59 6h2v2h-2ZM16 10h1v1h-1ZM8 29h1v2H8ZM54 27h2v1h-2Z"/>
  </svg>`;
}

function scene(name) {
  switch (name) {
    case 'rewind': return tape();
    case 'pocket': return pocketArt();
    case 'signal': return '<canvas width="609" height="336" class="scope"></canvas>';
    case 'lagoon': return [10,7,5,13,5,8].map((size,i) =>
      `<i class="bubble" style="width:${size}px;height:${size}px;left:${160+Math.sin(i*2)*30}px;animation-delay:${-i*1.3}s"></i>`).join('');
  }
}

function scope(canvas, samples) {
  if (!canvas) return;
  const ctx = canvas.getContext('2d');
  ctx.setTransform(3,0,0,3,0,0);
  ctx.clearRect(0,0,203,112);
  ctx.lineWidth=.6;
  ctx.strokeStyle='#30402c';
  ctx.beginPath();
  for (let x=1;x<203;x+=20) {ctx.moveTo(x,6); ctx.lineTo(x,106)}
  for (let y=6;y<111;y+=20) {ctx.moveTo(1,y); ctx.lineTo(201,y)}
  ctx.stroke();
  ctx.fillStyle='#718166';
  for (let x=1;x<203;x+=4) ctx.fillRect(x,54.5,.7,3);
  for (let y=6;y<=106;y+=4) ctx.fillRect(99.5,y,3,.7);
  ctx.strokeStyle='#77826b';
  ctx.strokeRect(1,6,200,100);
  ctx.font='bold 8px Menlo,monospace';
  ctx.fillStyle='#afc996';
  ctx.fillText('AUDIO',7,18);
  ctx.fillText('48 kHz',164,100);
  ctx.shadowBlur=10;ctx.shadowColor='#b9ff3d';
  ctx.strokeStyle='#c3ff4f';
  ctx.lineWidth=1.1;ctx.lineJoin='round';
  ctx.beginPath();
  samples.forEach((sample,i) => {
    let x=1+200*i/(samples.length-1), y=56-sample*41;
    if(i===0) ctx.moveTo(x,y);
    else ctx.lineTo(x,y);
  });
  ctx.stroke();
  ctx.shadowBlur=0;
}

// Numerals are paths so the tape counter and the LCD have independent faces.
function counter(text, skin) {
  if (skin!=='rewind' && skin!=='pocket') return text;
  const digitMap = ['abcdef','bc','abdeg','abcdg','bcfg','acdfg','acdefg','abc','abcdefg','abcdfg'];
  const pix = ['7555557','2622227','7117447','7117117','5557111','7447117','7447557','7111111','7557557','7557117'];
  const bars = {
    a:'M2 0h18l-4 4H6Z', b:'M21 1v16l-2 2-2-2V5Z',
    c:'M21 37V21l-2-2-2 2v12Z', d:'M2 38h18l-4-4H6Z',
    e:'M1 37V21l2-2 2 2v12Z',f:'M1 1v16l2 2 2-2V5Z',
    g:'M4 19l2-2h10l2 2-2 2H6Z'
  };
  let inner='',x=0;
  for(const ch of text){
    let digit='';
    if(ch===':') {
      digit = '<path d="M2 9h5v5H2ZM2 25h5v5H2Z"/>';
    } else if(skin==='rewind') {
      digit=Object.entries(bars).map(([key,path])=>
        `<path d="${path}" opacity="${digitMap[ch].includes(key)?1:.07}"/>`).join('');
    } else {
      [...pix[ch]].forEach((bits,row)=>{
        for(let col=0;col<3;col++){
          if(Number(bits)&(4>>col)) digit+=`<rect x="${2+col*6}" y="${1+row*5.25}" width="6.1" height="5.35"/>`;
        }
      });
    }
    inner+=`<g transform="translate(${x} 0)">${digit}</g>`;
    x+=ch===':'?12:25;
  }
  return `<svg viewBox="0 0 ${x-3} 38" preserveAspectRatio="none" fill="currentColor" aria-hidden="true">${inner}</svg>`;
}
