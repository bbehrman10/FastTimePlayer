import assert from 'node:assert/strict';
import {root} from '../Scripts/browser.mjs';

export async function run(browser,pageURL,errors) {
  const page=await browser.newPage({viewport:{width:500,height:500},deviceScaleFactor:1});
  page.setDefaultTimeout(3500);
  page.on('pageerror',e=>errors.push(e));
  const attr=(key,attribute='aria-checked')=>page.locator('#'+key).getAttribute(attribute);
  const click=selector=>page.locator(selector).click();
  const read=key=>page.locator('#'+key).innerText();
  for(const skin of ['rewind','pocket','signal','lagoon']) {
    await page.goto(pageURL+'?skin='+skin);
    await page.evaluate(()=>document.fonts.ready);
    assert.equal(await attr('deck','data-skin'),skin);
    assert.equal(await attr('system'),'true');
    assert.equal(await attr('mic'),'false');
    assert.equal(await attr('clickZoom'),'false');
    assert.equal(await attr('camera'),'false');
    await click('#settings');
    const hiddenOptions=await page.locator('#panel').evaluate(p=>p.scrollHeight-p.clientHeight);
    assert(hiddenOptions <= 2, 'All recording settings should fit without scrolling');
    await page.selectOption('[data-setting=countdown]','0');
    await page.selectOption('[data-setting=resolution]','4K');
    await page.selectOption('[data-setting=fps]','30');
    await page.selectOption('[data-setting=codec]','HEVC');
    await click('[data-setting=clicks]');
    await click('[data-setting=showsCursor]');
    assert.equal(await page.locator('[data-setting=clicks]').isEnabled(),false);
    assert.equal(await page.locator('[data-setting=clicks]').isChecked(),false);
    await page.screenshot({path:root+'Tests/output/'+skin+'-settings.png'});
    await page.keyboard.press('Escape');
    assert.equal(await read('fps'),'30 FPS');
    assert.equal(await read('resolution'),'4K');
    await click('#window');
    await click('[data-window="11"]');
    assert.equal(await read('systemLabel'),'App audio');
    assert.equal(await attr('window','aria-pressed'),'true');
    await click('#area');
    assert.equal(await read('systemLabel'),'System audio');
    assert.equal(await attr('area','aria-pressed'),'true');
    await click('#display');
    await click('[data-display=ext]');
    assert.equal(await attr('display','aria-pressed'),'true');
    for (const key of ['mic','clickZoom','camera']) {
      await click('#'+key); assert.equal(await attr(key),'true');
    }
    await click('#record');
    assert.equal(await attr('deck','data-phase'),'recording');
    assert.equal(await page.locator('#mic').isDisabled(),false);
    assert.equal(await page.locator('#window').isDisabled(),true);
    assert.equal(await page.locator('#camera').isDisabled(),true);
    await click('#system');
    assert.equal(await attr('system'),'false');
    await click('#secondary');
    assert.equal(await attr('deck','data-phase'),'paused');
    await click('#skin');
    assert.equal(await page.locator('#panel button[data-skin=signal]').evaluate(x=>getComputedStyle(x).backgroundImage),'none');
    await page.screenshot({path:root+'Tests/output/'+skin+'-styles.png'});
    await click('button[data-skin=signal]');
    assert.equal(await attr('deck','data-skin'),'signal');
    assert.equal(await attr('deck','data-phase'),'paused');
    await click('#zoom');
    assert.equal((await page.locator('#deck').boundingBox()).height,146);
    await click('#secondary');
    await click('#record');
    assert.equal(await attr('deck','data-phase'),'idle');
    assert.equal(await attr('system'),'true');
    await click('#zoom');
    await click('#secondary');
    assert.match(await read('panelTitle'),/Recordings/);
    await click('#dismiss');
    console.log('Controls passed',skin);
  }
  await page.goto(pageURL);
  await click('#record');
  assert.equal(await attr('deck','data-phase'),'countdown');
  await click('#record');
  assert.equal(await attr('deck','data-phase'),'idle');
  for (const width of [375,768,1440]) {
    await page.setViewportSize({width,height:900});
    await page.goto(new URL('../Mockups/index.html',pageURL).href);
    assert.equal(page.frames().length,5);
    for(const frame of page.frames().slice(1)){
      const el=await frame.frameElement();
      const rect=await el.boundingBox();
      assert(rect.width>=300 && rect.x>=0 && rect.x+rect.width<=width);
    }
    await click('#rewind button');
    assert.equal(await page.locator('iframe:visible').count(),1);
    await click('#reset');
    assert.equal(await page.locator('iframe:visible').count(),4);
    await click('#watch');
    await page.waitForFunction(()=>document.querySelector('#example video').readyState>=2);
    assert.equal(await page.locator('video').evaluate(v=>v.duration),12);
    await click('#close');
    assert.equal(await page.locator('video').evaluate(v=>v.paused),true);
  }
  console.log('Gallery layout passed on phone, tablet, desktop');
  await page.close();
}
