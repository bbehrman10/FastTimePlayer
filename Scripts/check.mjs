import {root, browser, pageURL} from './browser.mjs';
import {mkdirSync} from 'node:fs';
const images=root+'Mockups/';
const output=root+'Tests/output/';
mkdirSync(output,{recursive:true});
const errors=[];
const page=await browser.newPage({viewport:{width:1200,height:1212},deviceScaleFactor:1.5});
page.on('pageerror', e => errors.push(e));
page.on('console',message=> {if (message.type()==='error') errors.push(message.text())});
await page.goto(new URL('../Mockups/index.html?sheet',pageURL).href);
await Promise.all(page.frames().map(frame=>frame.evaluate(()=>document.fonts.ready)));
await page.screenshot({path:images+'Skins.png',animations:'disabled'});
await page.screenshot({path:output+'sheet.png',animations:'disabled',scale:'css'});
for(const [i,f] of page.frames().slice(1).entries()){
  const skin=new URL(f.url()).searchParams.get('skin');
  console.log(skin,await f.locator('#status').textContent());
}
await page.close();
if(process.argv.includes('--frames')) {
  const {demoFrames}=await import('./demo-frames.mjs');
  await demoFrames(browser);
}
if(process.argv.includes('--test')) {
  const {run}=await import('../Tests/ui.mjs');
  await run(browser, pageURL, errors);
}
if(process.argv.includes('--icon')) {
  const {drawIcon}=await import('./icon.mjs');
  await drawIcon(browser);
}
await browser.close();
if(errors.length) throw Error(errors.join('\n'));
