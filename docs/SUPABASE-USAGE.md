# Consumo operativo de Supabase

Diagnóstico de producción del 12 de diciembre de 2026: la base ocupaba 453 MB;
431 MB correspondían a `cron.job_run_details`. Había 1.846.221 ejecuciones del
reintento de Telegram, 409.570 del scanner y 139.639 de reintentos push. Esos
contadores son ejecuciones SQL, no invocaciones Edge. Los despachadores ya
omitían algunas colas vacías: no se deben confundir ambas métricas.

## Cambios

- Retención de ejecuciones cron completadas: éxitos durante 24 horas y fallos
  durante 14 días. Cada diez minutos se eliminan hasta 20.000 registros técnicos
  vencidos. Se conservan ejecuciones en curso, registros de otros operadores y
  todos los datos de negocio, mensajes, usuarios y operaciones financieras.
- Las consultas de controles de trading y calendario macro utilizan sus RPC
  existentes con el JWT del usuario. PostgreSQL sigue validando membresía y
  acceso a cada cuenta. Los permisos `anon` permanecen revocados. Las órdenes
  siguen pasando por el gateway Edge. No cambia el intervalo de refresco.
- El controlador de cuentas agrupa reportes concurrentes durante 50 ms, con
  límites de 12 operaciones y 128 KiB por petición. El servidor autentica al
  worker, valida todo el lote antes de modificar datos, mantiene el orden por
  conexión y devuelve resultados individuales. No hay reenvío automático ante
  respuestas perdidas. Se conservan versiones, pruebas de identidad, leases,
  renovación local, vencimientos y el polling de cinco segundos.
- El envío Telegram reserva un despachador por hasta 35 segundos, cubriendo
  el drenaje de 20 segundos y su última petición de transporte. Su finalización
  libera únicamente el identificador correspondiente. Un proceso perdido se
  recupera al vencer la reserva. Se respetan `next_send_at`, backoff y las
  reservas por mensaje; continúa el primer envío inmediato. El reintento de un
  segundo se activa transaccionalmente al insertar trabajo y duerme cuando la
  cola termina o vence. Al reactivar Telegram, la cola pendiente vuelve a
  despertar. Los trabajos futuros y los envíos arrendados conservan su reintento.
  El orden de bloqueo coincide con el del claimant existente; no se añade un
  trigger a las actualizaciones que confirman entregas.

## Aplicación y verificación

1. Ejecutar las pruebas, build y auditoría de seguridad.
2. Aplicar `20261212010000_operational_usage_bounds.sql` y
   `20261212020000_demand_driven_telegram_retry.sql`, y desplegar
   `scanner-telegram` y `galaxy-labs`. El endpoint anterior del worker continúa
   disponible durante la actualización.
3. Instalar `worker_batch.py` junto a `strategy_transport.py` y al controlador
   Python. Actualizar únicamente el servicio controlador; no reiniciar
   terminales MT5 ni cambiar binarios, lotaje o estrategias.
4. Publicar el frontend para activar las consultas directas.
5. `node scripts/optimize-supabase-usage.mjs` muestra métricas sin cambios.
   `--apply` instala la migración idempotente, limpia el exceso en transacciones
   de hasta 20.000 filas, ejecuta VACUUM ordinario y configura
   `cron.log_statement=false` con `--no-restart`.

La configuración `cron.log_statement` requiere reiniciar PostgreSQL. El script
no lo hace: el cambio permanece pendiente hasta una ventana de mantenimiento.
Se conserva `cron.log_run=on` para diagnóstico de éxitos y fallos recientes.
VACUUM ordinario deja espacio reutilizable dentro de la tabla y no garantiza
que baje `pg_database_size`. Una compactación física requiere mantenimiento
independiente; no se debe automatizar VACUUM FULL sobre tablas de negocio.

Comparar invocaciones por función y GB nuevos de registros antes/después con
ventanas de tráfico equivalentes. El acumulado del período no se restablece
por desplegar estos cambios. El ahorro del batching depende de la concurrencia;
no garantiza que el uso total quede dentro de 500.000 invocaciones mensuales.
Los workers de trading mantienen su actividad necesaria incluso sin visitas.

Referencias: [cron y registros](https://supabase.com/docs/guides/database/postgres/postgres-log-config),
[ingestión](https://supabase.com/docs/guides/platform/manage-your-usage/logs-ingest),
[invocaciones Edge](https://supabase.com/docs/guides/platform/manage-your-usage/edge-function-invocations).

## Resultado verificado en producción

- Más de 2,36 millones de ejecuciones técnicas vencidas eliminadas; quedaron
  aproximadamente 108.000 registros recientes. No hubo errores cron en la
  ventana de comprobación de treinta minutos.
- Con cero trabajos Telegram pendientes, su cron figura `active=false` y
  conserva `schedule='1 second'`. Esto evita hasta 86.400 ejecuciones SQL
  vacías por día. Las pruebas verifican despertar por inserción, reactivación
  después de habilitar Telegram y conservación de reintentos futuros/arrendados.
- Ambas Edge Functions y el controlador Python están actualizados. Los cuatro
  terminales observados mantuvieron su hora de arranque anterior al despliegue;
  sus heartbeats continuaron llegando. No se actualizaron binarios MT5.
- El frontend publicado contiene las lecturas RPC directas. Las tres RPC
  rechazaron peticiones anónimas reales con HTTP 401.
- 743 pruebas JavaScript, 120 Python y 349 comprobaciones nativas de políticas
  verificadas; build, auditoría del artefacto público y pipeline de publicación
  completados correctamente.

El VACUUM ordinario terminó. La asignación física continúa cerca de 453 MiB
(la tabla cron conserva aproximadamente 431 MiB); el espacio interior liberado
puede reutilizarlo esa tabla. **La limpieza no equivale a devolver esa asignación
al resto de la base ni a reducir inmediatamente el indicador del dashboard.**
No se ejecutó VACUUM FULL ni se reinició PostgreSQL. La compactación física y
la activación de `cron.log_statement=false` quedan para mantenimiento, ya que
requieren respectivamente un bloqueo exclusivo de la bitácora y un reinicio.
