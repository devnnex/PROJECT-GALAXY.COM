import {expect,it} from 'vitest';
import {validateMacroSync} from '../supabase/functions/macro-news/handler.js';
const now=Date.parse('2026-12-11T18:00:00Z');
const position={ticket:'4001',positionId:'4001',side:'BUY',volume:.01,entry:2500,sl:2490,tp:2510,net:null,breakEvenArmed:false,
 strategyId:'liquidity_sweep',exitPolicy:'sweep_v1',modelVersion:null,initialR:10,manualManagement:false};
function sync(p){return validateMacroSync({asOf:new Date(now).toISOString(),events:[],reports:[{target:'slot-1',connectionId:'00000000-0000-4000-8000-000000000001',identityKey:'a'.repeat(64),server:'Deriv-Demo',symbol:'XAUUSD',asOf:now/1000,mode:0,state:'SCHEDULED',reason:'TRADITIONAL_STRATEGY_AVAILABLE',brokerOffset:0,traditionalBlocked:false,simulation:false,ticket:'0',ask:null,bid:null,entry:null,
 tradeControl:{version:3,ready:true,holdBreakEven:false,preferenceRevision:0,position:null,lastRequest:'',lastResult:'',autoPaused:false,accountEnabled:true,manualExposure:false,uncertain:false,exposure:true,automationState:'AUTO',canBuy:false,canSell:false,requestedLot:.01,stopDistanceUSD:10,lastVolume:0,lastTicket:'0',positions:[p],exitMode:'fixed'}}]},now).reports[0].tradeControl.positions[0];}
it('preserves originating strategy and manual ownership while stripping extra private fields',()=>{
 expect(sync({...position,password:'never-publish'})).toEqual(position);
 expect(sync({...position,strategyId:'adaptive_runner',exitPolicy:'runner_v1',modelVersion:2,manualManagement:true})).toMatchObject({strategyId:'adaptive_runner',modelVersion:2,manualManagement:true});
});
it('rejects forged policy metadata instead of displaying invented originating exits',()=>{
 for(const patch of [{strategyId:'unknown'},{exitPolicy:'runner_v1'},{modelVersion:true},{modelVersion:0},{initialR:NaN},{initialR:-1},{manualManagement:'true'}])expect(()=>sync({...position,...patch})).toThrow('INVALID_REQUEST');
});
