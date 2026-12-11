// Build-only adapter. Never publish the private strategy or compiled EX5.
import { readFile, writeFile, mkdir, realpath } from 'node:fs/promises';
import { resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

export function prepareLabsStrategy(source) {
  const pattern = /^\s*input\s+double\s+LoteDeseado\s*=\s*[^;]+;/gm;
  const matches = [...source.matchAll(pattern)];
  if (matches.length !== 1 || source.includes('LabsRequestedLot')) throw new Error('Unsupported private strategy shape');
  const declaration = matches[0], end = declaration.index + declaration[0].length;
  const tail = source.slice(end);
  if ((tail.match(/\bLoteDeseado\b/g) || []).length < 2 || !tail.includes('LoteAceptable')) throw new Error('Strategy risk sizing unavailable');
  const riskCall = /\bLoteAceptable\s*\(\s*tipo\s*,\s*lot\s*,\s*precio\s*,\s*sl\s*\)/g;
  if ([...tail.matchAll(riskCall)].length !== 1) throw new Error('Unsupported private risk call shape');
  const finalGuard = /if\s*\(\s*lot\s*<=\s*0\.0\s*\)/g;
  if ([...tail.matchAll(finalGuard)].length !== 1) throw new Error('Unsupported private final entry guard');
  const adapted = tail.replace(/\bLoteDeseado\b/g, 'LabsRequestedLot').replace(riskCall, 'LabsAcceptLot(tipo,lot,precio,sl)')
    .replace(finalGuard, 'if(lot<=0.0 || !LabsFinalEntryCheck(tipo,lot,precio,sl))')
    .replace(/StringFind\(s,"XAUUSD"\)<0/g,'!GalaxyTradingSymbolAllowed()');
  return source.slice(0, end) + '\ndouble LabsRequestedLot=0.0;' + adapted;
}

export function prepareOwnerStrategy(source) {
  return prepareLabsStrategy(source).replace(/\bLabsRequestedLot\b/g,'OwnerRequestedLot')
    .replace(/\bLabsAcceptLot\b/g,'OwnerAcceptLot').replace(/\bLabsFinalEntryCheck\b/g,'OwnerFinalEntryCheck');
}

export function prepareTradeStops(source) {
  const pattern=/double teorico=compra\s*\?\s*MathMax\(entrada,cierre-DistanciaTrailingUSD\)\s*:\s*MathMin\(entrada,cierre\+DistanciaTrailingUSD\);/g;
  if([...source.matchAll(pattern)].length!==1) throw new Error('Unsupported private stop policy shape');
  return source.replace(pattern,'double teorico=GalaxyStopPrice(compra,entrada,cierre,avance);');
}
export function prepareManualStops(source) {
  const start=source.indexOf('void GestionarStops('),end=source.indexOf('\n}',start);
  if(start<0||end<0)throw new Error('Unsupported stop-management boundary');
  const before=source.slice(start,end),guard='if((ulong)PositionGetInteger(POSITION_MAGIC)!=magicEA) continue;';
  if(before.split(guard).length!==2)throw new Error('Unsupported stop ownership guard');
  return source.slice(0,start)+before.replace(guard,'if(!GalaxyManagedStopPosition()) continue;')+source.slice(end);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [sourcePath, outputPath] = process.argv.slice(2);
  if (!sourcePath || !outputPath) throw new Error('Supply private original source and private build directory');
  const repo = await realpath(fileURLToPath(new URL('../..', import.meta.url)));
  await mkdir(resolve(outputPath), { recursive: true });
  const output = await realpath(resolve(outputPath));
  if (output === repo || output.startsWith(repo + sep)) throw new Error('Private build must stay outside the repository');
  const source = await readFile(resolve(sourcePath), 'utf8');
  await writeFile(resolve(output, 'DevnexOriginal.mqh'), prepareManualStops(prepareTradeStops(prepareLabsStrategy(source))));
  await writeFile(resolve(output, 'GalaxyLabs.mq5'), await readFile(new URL('./GalaxyLabs.mq5', import.meta.url)));
  await writeFile(resolve(output, 'RealRiskPolicy.mqh'), await readFile(new URL('./RealRiskPolicy.mqh', import.meta.url)));
  await writeFile(resolve(output, 'RealRiskBroker.mqh'), await readFile(new URL('./RealRiskBroker.mqh', import.meta.url)));
  for(const file of ['TradeControl.mqh','TradeStopPolicy.mqh','ManualTrade.mqh','ManualIntent.mqh','StrategyExitPolicy.mqh','AccountAnalytics.mqh','FleetPolicy.mqh','FleetTrade.mqh','StrategyPolicy.mqh','StrategyLearning.mqh','StrategyEngine.mqh'])
    await writeFile(resolve(output,file),await readFile(new URL('./'+file,import.meta.url)));
  for (const file of ['NewsEngine.mqh','NewsPolicy.mqh','NewsStraddle.mqh'])
    await writeFile(resolve(output, file), await readFile(new URL(`../macro-news/${file}`, import.meta.url)));
  console.log('Private community build prepared; original source unchanged.');
}
