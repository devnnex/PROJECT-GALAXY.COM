import { lazy, Suspense, useEffect, useRef, useState } from 'react';
import { galaxyLabs } from '../services/galaxy-labs';
import { watchVisibleResource } from '../services/visible-refresh';

const GalaxyLabsAnalytics = lazy(() => import('./GalaxyLabsAnalytics'));

export default function GalaxyLabsAnalyticsWorkspace({ user, scope = 'admin' }) {
  const [periodDays, setPeriodDays] = useState(30);
  const [resource, setResource] = useState({ userId: user.id, data: null, loading: true, error: '' });
  const watcher = useRef(null);
  useEffect(() => {
    let current = true;
    setResource({ userId: user.id, data: null, loading: true, error: '' });
    const subscription = watchVisibleResource({ interval: 30_000,
      load: () => scope === 'member' ? galaxyLabs.myAnalytics(periodDays) : galaxyLabs.adminAnalytics(periodDays),
      onData: (data) => { if (current) setResource({ userId: user.id, data, loading: false, error: '' }); },
      onError: () => { if (current) setResource({ userId: user.id, data: null, loading: false, error: 'No pudimos verificar Analytics. Actualiza para recuperar las estadísticas privadas.' }); },
    });
    watcher.current = subscription;
    return () => { current = false; subscription.stop(); };
  }, [user.id, user.email, periodDays, scope]);
  const own = resource.userId === user.id;
  return <Suspense fallback={<p role="status" className="gl-sync-note">Preparando Analytics…</p>}><GalaxyLabsAnalytics
    user={user} scope={scope} data={own ? resource.data : null} loading={!own || resource.loading} error={own ? resource.error : ''}
    periodDays={periodDays} onPeriodChange={setPeriodDays} onRefresh={() => watcher.current?.refresh()} />
  </Suspense>;
}
