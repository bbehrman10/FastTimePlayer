import { mkdirSync } from 'node:fs';
import { root, pageURL } from './browser.mjs';

export async function demoFrames(browser){
  const folder=root+'Tests/output/demo-frames/';
  mkdirSync(folder,{recursive:true});
  const page=await browser.newPage({viewport:{width:500,height:500},deviceScaleFactor:3});
  await page.goto(pageURL+'?skin=rewind&still');
  await page.evaluate(()=>document.fonts.ready);
  for(const [i,update] of [
    {system:false},
    {system:true},
    {mic:true},
    {camera:true},
    {clickZoom:true},
    {skin:'pocket'},
    {skin:'signal'},
    {skin:'lagoon'}
  ].entries()){
    await page.evaluate(u=>window.FastTime.receive(u), update);
    await page.screenshot({path:folder+i+'.png',omitBackground:true,animations:'disabled'});
  }
  await page.close();
}
