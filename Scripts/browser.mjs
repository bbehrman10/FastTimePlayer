import {chromium} from 'playwright';
import {fileURLToPath} from 'node:url';
export const root=fileURLToPath(new URL('../',import.meta.url));
export const pageURL=new URL('../UI/index.html',import.meta.url).href;
export const browser=await chromium.launch({headless:true});
