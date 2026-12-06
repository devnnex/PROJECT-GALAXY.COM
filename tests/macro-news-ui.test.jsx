import { expect,it,vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
vi.mock('../src/services/supabase',()=>({supabase:{}}));
import MacroNewsDashboard from '../src/components/MacroNewsDashboard';
import { macroCountdown,macroTime,macroQuote,freshMacroReport,macroTargetDistance } from '../src/services/macro-news';
import { loadAssistantContext } from '../supabase/functions/galaxy-assistant/context';
const now=Date.parse('2027-11-05T12:29:00Z');
it('shows Colombia clocks across EST/EDT and never presents stale quote as live',()=>{
 expect(macroTime('2027-11-05T12:30:00Z')).toBe('07:30:00');
 expect(macroTime('2027-11-10T13:30:00Z')).toBe('08:30:00');
 expect(macroCountdown('2027-11-05T12:30:00Z',now)).toBe('00:01:00');
 expect(macroCountdown('2027-11-05T12:28:00Z',now)).toBe('00:00:00');
 const report={fresh:true,asOf:now/1000,quoteTime:now/1000,ask:4250};
 expect(macroQuote(report,now)).toBe(4250);expect(macroQuote(report,now+4000)).toBeNull();
 expect(freshMacroReport(report,now+31000)).toBe(false);
 const html=renderToStaticMarkup(<MacroNewsDashboard/>);
 expect(html).toContain('Sin verificar');expect(html).not.toContain('4250');expect(html).toContain('1 hora después');
 expect(html).toContain('NFP +30 USD');expect(html).toContain('Sin SL');expect(html).toContain('120 segundos');
 expect(macroTargetDistance('US_NFP')).toBe(30);expect(macroTargetDistance('US_CPI')).toBe(15);expect(macroTargetDistance('US_PPI')).toBe(15);
 expect(macroTargetDistance('US_FOMC')).toBeNull();
});
it('loads economic evidence with caller RPC and labels stale EA/quote evidence',async()=>{
 const rpc=vi.fn(async name=>name==='get_macro_news'?{data:{strategy:{entryDistanceUSD:10},events:[{event_id:'US_NFP:2027-10',scheduled_at_utc:'2027-11-05T12:30:00Z'}],reports:[{fresh:true,asOf:now/1000-31,quoteTime:now/1000-31,ask:4250}]}}:{data:{events:[]}});
 const data=await loadAssistantContext({input:{messages:[{role:'user',content:'¿Cuál es la próxima noticia NFP y el estado del EA?'}]},rpc,now:new Date(now)});
 expect(rpc).toHaveBeenCalledWith('get_macro_news',{});expect(data.macroNews.events).toHaveLength(1);
 expect(data.macroNews.reports[0].fresh).toBe(false);expect(data.macroNews.reports[0].quoteFresh).toBe(false);
 const offline=await loadAssistantContext({input:{messages:[{role:'user',content:'¿Cuándo es CPI?'}]},rpc:async()=>{throw Error('offline');},now:new Date(now)});
 expect(offline.macroNews.state).toBe('unavailable');
});
