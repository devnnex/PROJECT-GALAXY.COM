import {it,expect} from 'vitest';
import {renderToStaticMarkup} from 'react-dom/server';
import LabsGlobalAutomation from '../src/components/LabsGlobalAutomation';
const control={paused:false,revision:0,total:3,confirmed:3,pending:0,excluded:0};
it('shows a single bulk action only for an authorized administrator',()=>{
 expect(renderToStaticMarkup(<LabsGlobalAutomation control={control}/>)).toBe('');
 const html=renderToStaticMarkup(<LabsGlobalAutomation allowed control={control}/>);
 expect(html).toContain('Pausar todos');expect(html).not.toContain('Reanudar todos');expect(html).toContain('Todas las cuentas de Galaxy Labs');
});
it('distinguishes a persisted pause, native confirmation and stale or busy states',()=>{
 const html=renderToStaticMarkup(<LabsGlobalAutomation allowed control={{...control,paused:true,revision:1,confirmed:1,pending:2}}/>);
 expect(html).toContain('Reanudar todos');expect(html).toContain('Aplicando pausa');expect(html).toContain('1 / 3 confirmadas por MT5');expect(html).toContain('también para nuevas conexiones');
 const complete=renderToStaticMarkup(<LabsGlobalAutomation allowed control={{...control,paused:true,revision:1}}/>);expect(complete).toContain('Pausa global activa');
 for(const props of [{stale:true},{busy:true},{control:null}])expect(renderToStaticMarkup(<LabsGlobalAutomation allowed control={control} {...props}/>)).toContain('disabled=""');
});
