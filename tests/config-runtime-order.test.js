import {expect,it,vi} from 'vitest';
it('initializes public connection configuration without relying on the app entry script order',async()=>{
 const previous=globalThis.GALAXY_RUNTIME_CONFIG;
 try{
  delete globalThis.GALAXY_RUNTIME_CONFIG;vi.resetModules();
  const {CONFIG}=await import('../src/config');
  expect(CONFIG.SUPABASE_URL).toBe('https://xdsqtuubsptpzwadecha.supabase.co');
  expect(CONFIG.SUPABASE_ANON_KEY.length).toBeGreaterThan(30);
 }finally{globalThis.GALAXY_RUNTIME_CONFIG=previous;}
});
