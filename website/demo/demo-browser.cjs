'use strict';
// Optional real browser check: npm install --no-save playwright && npx playwright install chromium.
const assert=require('node:assert/strict');
const path=require('node:path');
const {pathToFileURL}=require('node:url');
const {chromium}=require('playwright');
(async()=>{
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM||undefined});
  try{
    const page=await browser.newPage({viewport:{width:1366,height:900}});
    const requests=[],errors=[];
    page.on('request',r=>{if(/^https?:\/\//.test(r.url())||r.resourceType()==='media')requests.push(r.url());});
    page.on('pageerror',e=>errors.push(String(e)));
    const url=pathToFileURL(path.join(__dirname,'index.html')).href;
    await page.goto(url);
    await page.getByRole('heading',{name:'Your daily mixes.'}).waitFor();
    const noHomeDj=async()=>{
      assert.equal(await page.locator('#view [data-action="start-dj"]').count(),0);
      assert.equal(await page.locator('#view').getByText('Yam DJ',{exact:true}).count(),0);
    };
    await noHomeDj();
    const compare=async()=>{
      await page.getByRole('button',{name:'Smart transitions'}).click();
      assert.equal(await page.evaluate(()=>document.activeElement.id),'transition-title');
      const group=page.getByRole('group',{name:'Compare sample transitions'});
      for(const [mode,values] of [['Off',['No overlap','No overlap']],['Fade',['4 s overlap','4 s overlap']],['Auto',['2.5 s overlap','1 s overlap']]]){
        const button=group.getByRole('button',{name:mode});
        await button.focus();
        await page.keyboard.press('Enter');
        assert.equal(await button.getAttribute('aria-pressed'),'true');
        assert.deepEqual(await page.locator('#join-chart b').allTextContents(),values);
      }
    };
    await compare();
    await page.getByRole('searchbox',{name:'Search demo music'}).fill('North Atlas');
    await page.getByText('2 of 16 tracks',{exact:true}).waitFor();
    await page.getByRole('button',{name:'Like Blue Hour',exact:true}).click();
    await page.getByRole('button',{name:'Unlike Blue Hour',exact:true}).waitFor();
    await page.getByRole('button',{name:'Simulate Blue Hour',exact:true}).click();
    await page.getByRole('button',{name:'Pause simulation'}).waitFor();
    await page.getByRole('button',{name:'Open queue'}).click();
    await page.locator('#queue-panel').waitFor({state:'visible'});
    await page.keyboard.press('Escape');
    await page.locator('#queue-panel').waitFor({state:'hidden'});
    await page.locator('#desktop-nav').getByRole('button',{name:'Mixes',exact:true}).click();
    await page.getByRole('heading',{name:'Yam DJ',exact:true}).waitFor();
    await page.getByRole('button',{name:'Workout',exact:true}).click();
    await page.getByRole('button',{name:'Discover more',exact:true}).click();
    assert.equal(await page.getByRole('button',{name:'Discover more',exact:true}).getAttribute('aria-pressed'),'true');
    await page.getByRole('button',{name:'Start DJ mix'}).click();
    await page.getByRole('button',{name:'Pause simulation'}).waitFor();
    await page.locator('#desktop-nav').getByRole('button',{name:'Replay',exact:true}).click();
    await page.getByRole('button',{name:'Month',exact:true}).click();
    await page.getByText('298',{exact:true}).waitFor();
    await page.setViewportSize({width:390,height:844});
    await page.locator('#mobile-nav').getByRole('button',{name:'Home',exact:true}).click();
    await page.getByRole('heading',{name:'Your daily mixes.'}).waitFor();
    await noHomeDj();
    assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
    await compare();
    await page.locator('#mobile-nav').getByRole('button',{name:'Mixes',exact:true}).click();
    await page.getByRole('heading',{name:'Yam DJ',exact:true}).waitFor();
    await page.getByRole('button',{name:'Start new DJ mix'}).waitFor();
    await page.locator('#mobile-nav').getByRole('button',{name:'Home',exact:true}).click();
    if(process.env.YAM_DEMO_SCREENSHOTS){
      const dir=process.env.YAM_DEMO_SCREENSHOTS;
      await page.screenshot({path:path.join(dir,'yam-demo-mobile.png')});
      await page.setViewportSize({width:1366,height:900});
      await page.screenshot({path:path.join(dir,'yam-demo-desktop.png')});
    }
    assert.deepEqual(errors,[]);assert.deepEqual(requests,[]);
    console.log('Yam demo browser smoke check passed');
  }finally{await browser.close();}
})().catch(err=>{console.error(err);process.exitCode=1;});
