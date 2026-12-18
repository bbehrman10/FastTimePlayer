import {root,pageURL} from './browser.mjs';
export async function drawIcon(browser) {
 const page=await browser.newPage({viewport:{width:1024,height:1024}});
 await page.goto(pageURL);
 const deck=await page.evaluate(()=>tape().replace('class="tape"','x="137" y="270" width="750" height="471"'));
 await page.setContent(`<!doctype html><style>*{margin:0}</style>
 <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
   <defs>
     <linearGradient id="plastic" x1=".35" y1="0" x2=".65" y2="1">
       <stop stop-color="#fffef5"/><stop offset="1" stop-color="#d4ccbc"/>
     </linearGradient>
     <linearGradient id="button" x1=".3" y1="0" x2=".6" y2="1">
       <stop stop-color="#ff8351"/><stop offset=".55" stop-color="#ff4921"/><stop offset="1" stop-color="#d52f0b"/>
     </linearGradient>
     <filter id="baseShadow" x="-20%" y="-20%" width="140%" height="150%"><feDropShadow dx="0" dy="18" stdDeviation="20" flood-color="#281409" flood-opacity=".22"/></filter>
     <filter id="deep" x="-30%" y="-30%" width="160%" height="170%"><feDropShadow dx="0" dy="22" stdDeviation="18" flood-color="#2a1811" flood-opacity=".42"/></filter>
     <filter id="pressed" x="-30%" y="-40%" width="160%" height="200%"><feDropShadow dx="1" dy="5" stdDeviation="4" flood-color="#7b1c01" flood-opacity=".54"/></filter>
   </defs>
   <rect x="100" y="100" width="824" height="824" rx="184" fill="#a19a8e" filter="url(#baseShadow)"/>
   <rect x="100" y="100" width="824" height="812" rx="184" fill="#ebe4d8"/>
   <rect x="104" y="102" width="816" height="796" rx="180" fill="url(#plastic)" stroke="#fff" stroke-width="4"/>
   <g transform="rotate(-9 512 512)" filter="url(#deep)">${deck}</g>
   <g filter="url(#deep)">
     <circle cx="740" cy="741" r="156" fill="#9e260a"/>
     <circle cx="740" cy="730" r="153" fill="url(#button)" stroke="#ff9363" stroke-width="6"/>
     <path d="M658 660 Q658 651 667 657 L741 706 L741 660 Q741 651 750 657 L851 724 Q859 730 851 736 L750 803 Q741 809 741 800 L741 754 L667 803 Q658 809 658 800Z" fill="#fffdf2" filter="url(#pressed)"/>
   </g>
 </svg>`);
 await page.screenshot({path:root+'Assets/AppIcon.png',omitBackground:true});
 await page.close();
}
