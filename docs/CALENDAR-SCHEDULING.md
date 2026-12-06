# Programación del calendario

La migración `20261206010000_calendar_month_scheduling.sql` corrige las bases antiguas que tenían `calendar_events.series_id NOT NULL`. Ese campo admite `NULL` para un evento único; una serie semanal o mensual utiliza un UUID compartido, con una sala independiente por sesión.

`create_calendar_event` mantiene los siete argumentos originales y añade dos argumentos opcionales: `p_month` (primer día del mes) y `p_timezone` (zona IANA del usuario). Hay una sola firma en PostgREST. La autorización continúa en `require_admin()` y el lote completo se guarda dentro de una transacción.

- `NONE`: una sola sesión, sin identificador de serie.
- `WEEKLY`: cada siete días hasta `p_repeat_until`, con un máximo de 12 meses.
- `MONTH_WEEKDAYS`: todas las fechas futuras de lunes a viernes del mes seleccionado.
- `MONTH_SATURDAYS`: todos los sábados futuros del mes seleccionado.

Las series mensuales usan las horas del formulario, conservan la duración y respetan la zona horaria al generar cada fecha, incluyendo los cambios de horario de verano. Se omiten las sesiones que ya comenzaron; los meses sin sesiones futuras muestran un error sin insertar datos. Los eventos informativos no crean salas. El acceso directo y los controles para entrar o eliminar reuniones se conservan.

Para aplicar exclusivamente este cambio con el perfil de Supabase ya autenticado:

```powershell
node scripts/deploy-calendar-scheduling.mjs
```

También está incorporado en `supabase/schema.sql`. La migración debe aplicarse antes de publicar el cliente que envía los argumentos nuevos.

La PWA incorpora el video local `public/galaxy-launch.mp4` en blanco sobre negro antes de cargar React. Espera la finalización real del video y la señal `galaxy:app-ready`, en cualquier orden: cargar rápido la cuenta no acorta la presentación. El video y su poster se guardan en la caché de la aplicación. Un rechazo de autoplay ofrece Reproducir presentación; un problema de medios ofrece reintento y Continuar, sin declarar automáticamente que el video terminó. Movimiento reducido permite omitirlo expresamente. El tono se sintetiza al finalizar, con Activar sonido si el navegador exige un gesto.

Solo aparece en modo instalado. Se reproduce de nuevo al restaurar una página desde bfcache o regresar tras al menos un minuto en segundo plano, siempre que no haya una reunión activa ni un diálogo abierto. El actualizador automático no recarga mientras está visible la presentación.
