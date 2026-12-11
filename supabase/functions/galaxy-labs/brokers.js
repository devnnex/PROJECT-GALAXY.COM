export const BROKERS = Object.freeze([
 {id:'deriv',label:'Deriv'}, {id:'eightcap',label:'Eightcap'}, {id:'ftmo',label:'FTMO'},
 {id:'fundingpips',label:'FundingPips'}, {id:'vantage',label:'Vantage'}, {id:'other',label:'Otro bróker MT5'}
]);
export const LOT_PRESETS=Object.freeze([0.01,0.02,0.03,0.05,0.1,0.2,0.5,1]);
export function brokerConnection(input){
 const broker=input.broker??'deriv',accountType=input.accountType??'demo';
 const purpose=input.accountPurpose??(accountType==='real'?'live':'demo');
 if(!BROKERS.some(value=>value.id===broker)||!['demo','real'].includes(accountType)||!['demo','live','funded'].includes(purpose))throw Error('INVALID_REQUEST');
 const server=typeof input.server==='string'?input.server.trim():broker==='deriv'?(accountType==='real'?'DerivSVG-Server':'Deriv-Demo'):'';
 const symbol=input.symbol??'XAUUSD';
 if(!/^[A-Za-z][A-Za-z0-9 ._-]{2,79}$/.test(server)||! /^(XAUUSD|GOLD)[A-Za-z0-9._-]{0,12}$/i.test(symbol))throw Error('INVALID_SERVER');
 if(broker==='deriv'&&server!==(accountType==='real'?'DerivSVG-Server':'Deriv-Demo'))throw Error('INVALID_REQUEST');
 return {broker,server,symbol,accountType,accountPurpose:purpose};
}
