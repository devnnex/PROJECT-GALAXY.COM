import { lazy, Suspense, useEffect, useRef, useState } from 'react';
import { galaxyLabs } from '../services/galaxy-labs';
import { watchVisibleResource } from '../services/visible-refresh';
import {readCachedLabsAnalytics,cacheLabsAnalytics,clearCachedLabsAnalytics,analyticsAccessLost} from '../services/labs-analytics-cache';

const GalaxyLabsAnalytics = lazy(() => import('./GalaxyLabsAnalytics'));

export default function GalaxyLabsAnalyticsWorkspace({ user, scope = 'admin' }) {
  const [periodDays, setPeriodDays] = useState(30);
  const identity=`${user.id}:${String(user.email||'').trim().toLowerCase()}:${scope}`;
  const [resource, setResource] = useState(()=>({identity,data:readCachedLabsAnalytics(user,scope,30),loading:true,error:''}));
  const watcher = useRef(null);
  useEffect(() => {
    let current = true;
    const cached=readCachedLabsAnalytics(user,scope,periodDays);
    setResource(previous=>({identity,data:cached||(previous.identity===identity?previous.data:null),loading:true,error:''}));
    const subscription = watchVisibleResource({ interval: 30_000,
      load: () => {
        if(current)setResource(previous=>previous.identity===identity?{...previous,loading:true}:previous);
        return scope === 'member' ? galaxyLabs.myAnalytics(periodDays) : galaxyLabs.adminAnalytics(periodDays);
      },
      onData: (data) => { if (current) {cacheLabsAnalytics(user,scope,data);setResource({identity,data,loading:false,error:''});} },
      onError: (error) => { if (current) {
        const revoked=analyticsAccessLost(error);if(revoked)clearCachedLabsAnalytics(user);
        setResource(previous=>({identity,data:!revoked&&previous.identity===identity?previous.data:null,loading:false,error:'No pudimos verificar Analytics. Actualiza para recuperar las estadísticas privadas.'}));
      } },
    });
    watcher.current = subscription;
    return () => { current = false; subscription.stop(); };
  }, [user.id, user.email, periodDays, scope]);
  const own = resource.identity === identity;
  return <Suspense fallback={<p role="status" className="gl-sync-note">Preparando Analytics…</p>}><GalaxyLabsAnalytics
    user={user} scope={scope} data={own ? resource.data : null} loading={!own || resource.loading} error={own ? resource.error : ''}
    periodDays={periodDays} onPeriodChange={setPeriodDays} onRefresh={() => watcher.current?.refresh()} />
  </Suspense>;
}
