# Galaxy Labs

Laboratorio de dos conexiones comunitarias **Deriv-Demo / XAUUSD / M5**, disponible debajo de Black Galaxy Trade para miembros registrados y activos. Cada miembro puede vincular una cuenta; los dos terminales del propietario son independientes y no consumen estos cupos.

## Experiencia del miembro

El formulario solicita login MT5, contraseña de trading y consentimiento para operaciones automáticas en demo. No admite servidor real ni parámetros de estrategia arbitrarios. La contraseña se elimina del formulario al enviar y nunca se guarda en Web Storage.

Una solicitud reserva un cupo y muestra preparación, no éxito. **Bot operativo** exige una confirmación reciente de MT5: cuenta y servidor correctos, tipo demo, XAUUSD M5, EA inicializado y permisos de trading. La estrategia usa sus parámetros originales; no se promete rentabilidad ni operaciones inmediatas.

- **Pausar entradas:** solicita detener entradas nuevas manteniendo la gestión del stop, break-even y trailing del EA. La interfaz espera la confirmación del servidor.
- **Reanudar:** solicita volver a evaluar señales nuevas; no recupera una señal anterior a la pausa.
- **Desconectar:** solicita pausar y drenar la conexión. Si hay posiciones u órdenes, mantiene el cupo y la protección mientras el terminal está conectado. No liquida operaciones automáticamente. Solo libera el cupo después de detener MT5 y retirar los datos de la cuenta.

Las posiciones manuales o de otros robots no pasan a ser gestionadas por este EA. Su existencia también impide finalizar la desconexión; el miembro debe cerrarlas o cancelarlas desde su bróker cuando corresponda. Una cuenta sin inicialización observada y sin permisos de entrada concedidos puede cancelar un intento fallido sin quedar bloqueada permanentemente.

La página oculta un éxito antiguo si la confirmación expira. Desconexiones de red, cierres del mercado o errores del bróker no deben interpretarse como ejecución garantizada.

## Arquitectura y aislamiento

1. El cliente invoca `galaxy-labs` con su sesión Supabase.
2. La Edge Function valida identidad, perfil activo y consentimiento. Cifra la contraseña con RSA-OAEP/SHA-256 antes de reservar en PostgreSQL; únicamente el VPS conserva la clave privada.
3. Una transacción y restricciones únicas limitan la capacidad global a dos slots, una cuenta por miembro y un único login vinculado. Los estados pausados, de error o desconexión siguen ocupando cupo hasta la confirmación de retirada.
4. El controlador consulta trabajo por HTTPS saliente con un token exclusivo. No recibe claves `service_role` ni abre puertos públicos.
5. Cada slot utiliza un usuario Unix, directorio, Wine y terminal independientes. El wrapper incorpora la estrategia original como dependencia privada y añade controles y heartbeat sin cambiar sus reglas de entrada o stops.
6. Las órdenes del controlador llevan versión y lease. Un resultado atrasado no puede declarar activa una solicitud ya cancelada o pausada. La autorización local para entradas caduca tras 60 segundos sin renovación; la gestión de stops continúa.

El heartbeat se escribe cada segundo y el controlador exige una antigüedad menor de 15 segundos. El backend oculta estados activos/pausados tras 30 segundos sin prueba válida y marca al controlador fuera de línea después de 45 segundos. Los campos de otros miembros, ciphertext, contraseñas y leases no se devuelven al navegador.

Los identificadores de cuentas protegidas se guardan en configuración privada y en una tabla sin permisos públicos. No se incluyen valores reales en el repositorio. El fuente original, los EX5, tokens y claves privadas tampoco se publican.

## Despliegue

- Migración: `supabase/migrations/20261203010000_galaxy_labs.sql`; también está incluida al final de `schema.sql`.
- Edge Function: `supabase/functions/galaxy-labs`.
- Controlador y wrapper: `runtime/galaxy-labs`.
- Activación: `node scripts/deploy-galaxy-labs.mjs`, con el perfil Supabase existente y SSH `nod-vps` disponibles.

En el VPS, `runtime/galaxy-labs/provision.sh` prepara el runtime desde una entrega privada que contenga `GalaxyLabs.ex5`, `worker.py` y `reset.py`. Genera una clave RSA de 3072 bits y un token privado, lee los identificadores protegidos de las cuentas existentes y no reinicia los terminales del propietario. Para recompilar el wrapper, el operador aporta `DevnexOriginal.mqh` de forma privada junto a `GalaxyLabs.mq5`.

La activación aplica exclusivamente la migración Labs, registra la protección de las cuentas del operador, guarda el token y la clave pública en secretos de Edge, despliega la función y habilita `galaxy-labs-worker.service`. No hay que cambiar CORS ni publicar HTTP/VNC en el VPS: el navegador continúa usando Supabase.

## Operación

```sh
sudo systemctl status galaxy-labs-worker.service
sudo journalctl -u galaxy-labs-worker.service -n 30 --no-pager
sudo systemctl status galaxy-labs-terminal@1.service galaxy-labs-terminal@2.service
```

Los slots vacíos permanecen detenidos. El controlador vuelve a iniciar slots ocupados tras un reinicio y espera una nueva prueba antes de conceder entradas. Antes de parar el terminal para retirar datos, persiste una autorización de limpieza; si el proceso se interrumpe, reintenta la retirada sin reactivar el bot.

No borres manualmente una fila de conexión para liberar espacio: el runtime podría seguir operando. Usa la desconexión desde la cuenta correspondiente y verifica la confirmación del controlador. La interrupción del VPS afecta a todos los robots alojados; los stops aceptados por el bróker permanecen allí, pero el trailing necesita el terminal.

No están incluidos un servicio externo de alertas, nuevas suscripciones ni un cambio del plan del VPS. Dos slots adicionales constituyen el límite de esta fase; aumentar capacidad exige revisar recursos y aislamiento.

## Validación

Las pruebas cubren capacidad, aislamiento de usuarios, autenticación, cifrado, permisos, estados antiguos, versiones/leases, pausa, retirada y recuperación. El navegador se probó en escritorio y móvil con respuestas controladas; el wrapper se compiló con MetaEditor y el enlace real VPS–Supabase se comprobó con la cola vacía.

La primera vinculación completa de una cuenta demo comunitaria requiere credenciales válidas de un miembro invitado. No se eludió el sistema de invitaciones ni se crearon operaciones de prueba en cuentas ajenas. La publicación de la sección no equivale a un forward test de rentabilidad.
