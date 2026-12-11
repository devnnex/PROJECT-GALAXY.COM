# Galaxy Labs

Laboratorio configurable de hasta siete conexiones comunitarias **demo o real / XAUUSD / M5**, disponible debajo de Black Galaxy Trade para miembros registrados y activos. Cada miembro puede vincular una cuenta; los dos terminales del propietario son independientes y no consumen estos cupos.

## Experiencia del miembro

El formulario solicita tipo de cuenta, login MT5, contraseña de trading y consentimiento para operaciones automáticas. La opción demo usa exclusivamente `Deriv-Demo`; real usa exclusivamente `DerivSVG-Server` y exige una confirmación adicional expresa sobre operaciones con dinero real. No admite direcciones de servidor ni parámetros de estrategia arbitrarios. La contraseña se elimina del formulario al enviar y nunca se guarda en Web Storage.

Una solicitud reserva un cupo y muestra preparación, no éxito. **Bot operativo** exige una confirmación reciente de MT5: cuenta y servidor correctos, tipo real o demo coincidente con la solicitud, XAUUSD M5, EA inicializado y permisos de trading. La estrategia usa sus parámetros originales; no se promete rentabilidad ni operaciones inmediatas. Demo y real comparten los cupos configurados; habilitar esta opción no activa el terminal real del propietario.

- **Pausar entradas:** solicita detener entradas nuevas manteniendo la gestión del stop, break-even y trailing del EA. La interfaz espera la confirmación del servidor.
- **Reanudar:** solicita volver a evaluar señales nuevas; no recupera una señal anterior a la pausa.
- **Desconectar:** solicita pausar y drenar la conexión. Si hay posiciones u órdenes, mantiene el cupo y la protección mientras el terminal está conectado. No liquida operaciones automáticamente. Solo libera el cupo después de detener MT5 y retirar los datos de la cuenta.

Las posiciones manuales o de otros robots no pasan a ser gestionadas por este EA. Su existencia también impide finalizar la desconexión; el miembro debe cerrarlas o cancelarlas desde su bróker cuando corresponda. Una cuenta sin inicialización observada y sin permisos de entrada concedidos puede cancelar un intento fallido sin quedar bloqueada permanentemente.

La página oculta un éxito antiguo si la confirmación expira. Desconexiones de red, cierres del mercado o errores del bróker no deben interpretarse como ejecución garantizada.

## Administración y tiempo de uso

La pestaña privada **Analytics** añade rendimiento por cuenta, actividad y archivo de conexiones. El primer inicio operativo confirmado notifica a Elkin en Galaxy; [detalles de Analytics y notificaciones](./GALAXY-LABS-ANALYTICS.md).

Solo la identidad activa y registrada `elkin56ty@gmail.com` puede consultar el panel de cuentas conectadas. PostgreSQL comprueba el correo real de Supabase Auth y el estado del perfil; un rol ADMIN o un campo enviado por el navegador no concede este acceso. La lista muestra nombre, usuario, correo, login MT5, tipo demo/real, estado y tiempo restante. Nunca muestra contraseñas, ciphertext ni tokens.

El propietario puede solicitar la desconexión de una cuenta específica, asignarle una duración desde ahora o quitarle el límite. El formulario permite entre un minuto y 30 días. El vencimiento se guarda en UTC en el servidor y el contador del navegador usa ese reloj como referencia.

Al llegar a cero se bloquean las entradas nuevas; **no se cierran posiciones ni se abandona su gestión de stops**. El controlador conserva la fecha límite localmente, incluso si temporalmente pierde la conexión con Supabase. La interfaz muestra pausa pendiente hasta recibir confirmación reciente. Una cuenta vencida no puede reanudarse hasta que el administrador amplíe o quite el límite. Cambiar el tiempo de una cuenta ya pausada no la reanuda por sí solo.

La asignación de tiempo es una orden asíncrona: el controlador debe recibirla. Si pierde comunicación antes de recibir una nueva orden, la interfaz no la presenta como confirmada. Al pausar o vencer, el cupo permanece ocupado; únicamente una retirada segura libera capacidad.

## Arquitectura y aislamiento

1. El cliente invoca `galaxy-labs` con su sesión Supabase.
2. La Edge Function valida identidad, perfil activo y consentimiento. Cifra la contraseña con RSA-OAEP/SHA-256 antes de reservar en PostgreSQL; únicamente el VPS conserva la clave privada.
3. Una transacción y restricciones únicas limitan la capacidad global al valor configurado entre dos y siete slots, una cuenta por miembro y un único login vinculado. Los estados pausados, de error o desconexión siguen ocupando cupo hasta la confirmación de retirada. Ampliar capacidad conserva las conexiones existentes.
4. El controlador consulta trabajo por HTTPS saliente con un token exclusivo. No recibe claves `service_role` ni abre puertos públicos.
5. Cada slot utiliza un usuario Unix, directorio, Wine y terminal independientes. El wrapper incorpora la estrategia original como dependencia privada y añade controles y heartbeat sin cambiar sus reglas de entrada o stops.
6. Las órdenes del controlador llevan versión y lease. Un resultado atrasado no puede declarar activa una solicitud ya cancelada o pausada. La autorización local para entradas caduca tras 60 segundos sin renovación; la gestión de stops continúa.

El controlador atiende cada slot de forma independiente y evita operaciones simultáneas sobre la misma cuenta. Un arranque de Wine lento no bloquea la renovación de las demás cuentas. Los arranques fríos se escalonan y mantienen una barrera persistente hasta un heartbeat válido o 120 segundos; la recuperación tras reiniciar el VPS también usa este control. La recuperación de cuentas existentes tiene prioridad sobre nuevas altas.

Antes de iniciar un terminal se requieren 1280 MiB de `MemAvailable` y una carga media de un minuto de hasta 1,25 por CPU. Si falta margen, el cupo queda reservado con `RESOURCE_BUSY`, sin escribir credenciales nuevas ni mostrar éxito. Esta admisión limita los arranques; no apaga ni pausa por carga las cuentas operativas. El consumo de siete estrategias activas debe observarse con cuentas válidas y puede exigir ampliar el VPS si aumenta.

El heartbeat se escribe cada segundo y el controlador exige una antigüedad menor de 15 segundos. El backend oculta estados activos/pausados tras 30 segundos sin prueba válida y marca al controlador fuera de línea después de 45 segundos. Los campos de otros miembros, ciphertext, contraseñas y leases no se devuelven al navegador.

Los identificadores de cuentas protegidas se guardan en configuración privada y en una tabla sin permisos públicos. No se incluyen valores reales en el repositorio. El fuente original, los EX5, tokens y claves privadas tampoco se publican.

## Despliegue

- Migraciones Labs: las cuatro entregas `20261203…` y `20261204010000_galaxy_labs_capacity.sql`; están incluidas al final de `schema.sql`.
- Edge Function: `supabase/functions/galaxy-labs`.
- Controlador y wrapper: `runtime/galaxy-labs`.
- Activación: `node scripts/deploy-galaxy-labs.mjs`, con el perfil Supabase existente y SSH `nod-vps` disponibles.

En el VPS, `runtime/galaxy-labs/provision.sh` prepara el runtime desde una entrega privada que contenga `GalaxyLabs.ex5`, `worker.py` y `reset.py`. Genera una clave RSA de 3072 bits y un token privado, lee los identificadores protegidos de las cuentas existentes y no reinicia los terminales del propietario. Para recompilar el wrapper, el operador aporta `DevnexOriginal.mqh` de forma privada junto a `GalaxyLabs.mq5`.

La activación aplica exclusivamente la migración Labs, registra la protección de las cuentas del operador, guarda el token y la clave pública en secretos de Edge, despliega la función y habilita `galaxy-labs-worker.service`. No hay que cambiar CORS ni publicar HTTP/VNC en el VPS: el navegador continúa usando Supabase.

El script de despliegue mantiene un historial privado `galaxy_labs_migrations` y aplica únicamente las migraciones pendientes. No se deben volver a ejecutar las migraciones históricas sobre slots ampliados: restaurarían límites y códigos de estado antiguos. La migración nueva conserva inicialmente la capacidad anterior; después de preparar y validar el VPS, el operador activa la ampliación con `select public.set_galaxy_labs_capacity(7);`. Ese RPC es exclusivo de servicio y rechaza reducir capacidad por debajo de un slot ocupado.

## Operación

### Salida principal de la estrategia tradicional (9 de diciembre de 2026)

El EA usa por defecto `UsarSeguimientoAnterior=false`: SL inicial a 10 USD de distancia del precio, TP a 15 USD; al alcanzar +10 USD a favor asegura +1 USD desde la entrada y, al alcanzar 12 USD a favor medidos con Bid en compras y Ask en ventas, SL fijo a entrada +10 USD en compras o entrada -10 USD en ventas. El SL no continúa siguiendo el precio después de ese punto ni retrocede si ya existe un stop más favorable. Los valores son movimiento de cotización de XAUUSD; el resultado monetario depende del volumen, ejecución y costes.

Los inputs `ObjetivoMovimientoUSD=15`, `ActivarPrimerSeguroUSD=10`, `PrimerSeguroUSD=1`, `ActivarProteccionUSD=12` y `AsegurarMovimientoUSD=10` describen el modo principal. `UsarSeguimientoAnterior=true` recupera el BE/trailing anterior y omite el TP fijo en nuevas entradas. La preferencia existente de mantener BE hasta +20 pertenece únicamente a ese modo anterior; no altera la protección fija del nuevo modo principal. El TP se envía con la orden y se alinea al precio real de entrada en la gestión posterior. Se respetan tick, stops/freeze, permisos del símbolo y códigos de respuesta del bróker.

La dependencia privada incorpora `StrategyExitPolicy.mqh` junto al EA original. El adaptador conserva las señales, filtro de spread, sizing, riesgo real, controles de cuenta y motor separado de noticias. El cambio del binario se aplica con el despliegue gradual existente: las posiciones anteriores conservan su gestión hasta quedar sin posiciones/órdenes, sin liquidarlas para actualizar. La cuenta real protegida del propietario no se activa ni se reinicia mediante esta entrega.

### Política de cuentas reales USD

Para cuentas **reales USD**, la política v2 sustituye el piso de US$40 y el presupuesto fijo de US$10 por la proporción del ejemplo aprobado: **capital requerido = 1.10 × pérdida estimada hasta el SL**, redondeado hacia arriba a la precisión monetaria de la cuenta. Si MT5 calcula US$10 de pérdida con 0.01 lotes y 10 USD de movimiento, se requieren US$11; si calcula US$20 para otro lotaje, se requieren US$22. No se supone un tamaño de contrato fijo ni que US$11 sean suficientes en todos los brókeres.

`LabsAcceptLot` obtiene margen y pérdida mediante [`OrderCalcMargin`](https://www.mql5.com/en/docs/trading/ordercalcmargin) y [`OrderCalcProfit`](https://www.mql5.com/en/docs/trading/ordercalcprofit). En real/USD no se impone la reserva de margen libre del 50%: se verifica el margen real y [`OrderCheck`](https://www.mql5.com/en/docs/trading/ordercheck). Se busca el mayor volumen legal que no supere el solicitado y pueda admitirse, hasta el mínimo del símbolo, y se comprueba de nuevo antes del envío. Se conservan señal, spread, SL, trailing y posición única. No se fuerza una orden ni se garantiza el precio del SL: costes, Stop Out o deslizamiento pueden afectar el resultado. Demo y reales en otras monedas conservan la función de riesgo original.

`RealRiskPolicy.mqh` contiene el cálculo portable y `RealRiskBroker.mqh` integra las comprobaciones nativas. `test-real-risk.ps1` ejecuta el mismo cuerpo en CLR sin enviar órdenes y comprueba 31 casos. MetaEditor compila los adaptadores completos. El mismo cálculo real se aplica al adaptador principal mediante `prepareOwnerStrategy`; el MQ5 privado original permanece intacto.

El heartbeat v2 informa política, moneda, capital mínimo de referencia, lote mínimo y movimiento usado en el cálculo. La interfaz distingue evidencia reciente de la versión anterior y no presenta US$11 como mínimo universal. El controlador comunitario no activa ni administra las cuentas protegidas del propietario. Para noticias reales/USD sin SL, los 10 USD de movimiento son solo una referencia de admisión del lote; el cierre de protección 44/49 y el resto del módulo de noticias permanecen vigentes.

El despliegue se limita a las conexiones reales existentes mediante el manifiesto privado `/var/lib/galaxy-labs/binary-release.json`, que vincula el SHA-256 del EX5 con `accountTypes: ["real"]`. Los demos ya conectados conservan su binario y no se pausan por esta entrega. El alcance solo aplica al hash indicado; una entrega posterior con otro hash sigue el despliegue general salvo que declare su propio manifiesto. Nuevas conexiones demo usan la misma estrategia y gestión originales, aunque reciban la plantilla nueva.

### Control dinámico del lotaje

El titular de cada conexión demo o real puede guardar un **lotaje solicitado** o dejar el campo vacío para conservar `LoteDeseado` y el cálculo original. El cambio afecta únicamente las próximas entradas de esa conexión. `ElegirLote` conserva sus validaciones de margen y riesgo y puede reducir el volumen; los stops y las posiciones existentes no cambian. El frontend admite coma decimal, muestra los límites que confirma el símbolo en MT5 y diferencia un valor guardado de uno confirmado por el bot.

`set_galaxy_lab_lot` usa el JWT del miembro, bloquea cambios sobre otras cuentas y valida mínimo, máximo y paso del bróker con una prueba reciente. Actualizar o restaurar el lote aumenta la versión, invalida el lease anterior y requiere confirmación del EA. Si cambian los límites del bróker, el bot bloquea nuevas entradas con `LOT_SIZE_INVALID` y permite al titular corregir el valor o restaurar la estrategia. Cambiar el lote no reanuda una cuenta pausada.

`node runtime/galaxy-labs/prepare-build.mjs <fuente-original-privado> <directorio-privado>` prepara el wrapper sin escribir sobre el original. Conserva el input `LoteDeseado` y adapta solo sus referencias internas a una variable controlada por el wrapper. El directorio de salida debe estar fuera del repositorio. Compilar con MetaEditor y mantener fuente y EX5 privados.

Al instalar un EX5 nuevo en la plantilla privada del VPS y actualizar el controlador, cada terminal comunitario recibe una actualización gradual. Primero se deshabilitan nuevas entradas; se esperan una prueba de cero posiciones/órdenes y la aceptación del último snapshot analítico, manteniendo los stops hasta entonces. Una autorización persistida permite recuperar una instalación interrumpida. Solo después se sustituye el EX5 y se vuelve a iniciar ese terminal. Los terminales del propietario quedan fuera de este mecanismo. Las actualizaciones de lotaje posteriores se aplican por el canal de control sin reiniciar MT5.

La sustitución de un terminal ya encendido es serial y conserva la reserva de memoria; la barrera de carga para arranques fríos continúa aplicándose a nuevas instancias. La unidad comunitaria usa [`ExitType=cgroup`](https://www.freedesktop.org/software/systemd/man/260/systemd.service.html) para conservar los procesos hijos durante Live Update de MT5. Esto permite terminar sus actualizaciones de plataforma aunque el proceso inicial salga antes que el instalador.

Los cupos publican su posición física y un estado anónimo; únicamente Elkin puede abrir sus detalles con nombre, correo, cuenta, tipo, temporizador y desconexión. El robot con engranaje y punto verde refleja actividad confirmada, con prueba reciente y controlador conectado. Un cupo reservado o fallido no se presenta como activo. El selector de Analytics muestra solo el nombre; los datos de cuenta permanecen en su contexto de detalle.

Un rechazo explícito del bróker (`INVALID ACCOUNT`, contraseña o login inválido) se clasifica como `AUTH_FAILED`, sin exponer el diario de MT5. El titular puede usar **Revalidar acceso** para corregir su contraseña de trading únicamente cuando la conexión nunca tuvo confirmación ni entradas habilitadas. La corrección conserva identidad y cupo, exige consentimiento (adicional para real), cifra el secreto, aumenta versión/revisión e invalida el lease anterior. El runtime vuelve a comprobar sus propios registros antes de limpiar exclusivamente ese entorno fallido; si alguna vez observó actividad, rechaza el reinicio con `CREDENTIALS_LOCKED`. No se corrigen números de cuenta, modos o servidores mediante este formulario: corresponde desconectar y registrar la cuenta correcta. No se garantiza conexión con credenciales rechazadas por Deriv.

```sh
sudo systemctl status galaxy-labs-worker.service
sudo journalctl -u galaxy-labs-worker.service -n 30 --no-pager
sudo systemctl status galaxy-labs-terminal@1.service galaxy-labs-terminal@2.service
```

Los slots vacíos permanecen detenidos. El controlador vuelve a iniciar slots ocupados tras un reinicio y espera una nueva prueba antes de conceder entradas. Antes de parar el terminal para retirar datos, persiste una autorización de limpieza; si el proceso se interrumpe, reintenta la retirada sin reactivar el bot.

No borres manualmente una fila de conexión para liberar espacio: el runtime podría seguir operando. Usa la desconexión desde la cuenta correspondiente y verifica la confirmación del controlador. La interrupción del VPS afecta a todos los robots alojados; los stops aceptados por el bróker permanecen allí, pero el trailing necesita el terminal.

No están incluidos un servicio externo de alertas, nuevas suscripciones ni un cambio del plan del VPS. Siete slots comunitarios constituyen el máximo de esta entrega. Aumentar ese máximo exige revisar recursos, aislamiento y la ejecución simultánea real.

## Protección opcional y cierre en ganancia

Cada miembro puede activar en **Mi cuenta → Protección de la operación** el check **Mantener break even hasta +20 USD**. Se guarda por conexión y viene desactivado. Conserva el disparador de BE de la estrategia (+5 USD de precio): después fija el SL en la entrada hasta +20 USD favorables; desde ese umbral usa el trailing existente a 5 USD, con su paso, redondeo, TP y validaciones nativas. No retrocede un SL que ya proteja más ganancia. Afecta las posiciones tradicionales y manuales propias; las noticias conservan su SL cero y protección específica. Un regreso al BE puede producir un resultado pequeño o negativo por costes/deslizamiento.

Solo la identidad activa y no invitada de `elkin56ty@gmail.com`, comprobada en `auth.users`, puede solicitar **Cerrar operación en profit** desde la administración de cuentas o desde Macro News para el principal. La orden se vincula al identificador y ticket actuales, conexión e identidad de cuenta. SQL exige evidencia reciente y neto estimado positivo; el EA comprueba otra vez posición, magia, símbolo, cotización y neto justo antes del envío. Incluye swap y costes de entrada conocidos, prorrateados al volumen restante. No incluye comisiones futuras ni garantiza el precio final. No cierra operaciones manuales o mezcladas, ni operaciones del bot que ya estén en pérdida.

Los comandos vencen a los 30 segundos, se reclaman en disco antes del envío y nunca se repiten automáticamente. Una solicitud aceptada se muestra pendiente; únicamente una confirmación nativa permite mostrar **Cierre confirmado**. Cada usuario solo modifica su propia preferencia. Los permisos se repiten en PostgreSQL, independientemente de los controles de la interfaz. Los ajustes guardados y su revisión observada en MT5 se muestran por separado.

El controlador comunitario instala el binario cuando el terminal confirma entradas deshabilitadas, cero posiciones/órdenes y analytics aceptados. El principal demo usa un indicador privado de solo lectura (`RuntimeProbe.mq5`) para confirmar exposición nula antes de reemplazar su binario. Una marca privada pausa únicamente sus entradas durante la espera; conserva stops y gestión de posiciones existentes. La autorización de actualización se persiste para recuperar un reinicio interrumpido. El principal real conserva su estado previo de trading deshabilitado. No se cierran posiciones para instalar la versión. El EA nuevo espera recibir su configuración de protección antes de permitir nuevas entradas tradicionales.

## Compra y venta manual para Elkin

Cada tarjeta administrativa ofrece **Comprar**, **Vender** y **Pausar/Reanudar bot**. Solo la identidad activa `elkin56ty@gmail.com` puede usar estos comandos; el backend verifica la cuenta de autenticación y vuelve a comprobar la conexión y su evidencia nativa. Una activación explícita también puede levantar una pausa de la cuenta comunitaria, con una nueva versión/lease; nunca activa una cuenta vencida, desconectándose ni el terminal real principal que conserva trading deshabilitado.

Las entradas son órdenes de mercado XAUUSD con el lotaje máximo configurado en esa cuenta. El adaptador reutiliza `ElegirLote`, el control de capital/margen y la reducción autorizada hasta el mínimo válido, el SL inicial de la estrategia (actualmente 10 USD de precio), filtro de spread, horario/permisos, redondeo y `OrderCheck`. La gestión BE/trailing elegida por el miembro también se aplica a estas posiciones. Las operaciones manuales usan una magia independiente. Analytics v2 incluye sus resultados junto con las operaciones automáticas de toda la cuenta; la actividad y las pausas siguen describiendo únicamente al bot.

Una entrada manual requiere que la cuenta esté libre de posiciones y órdenes; no aumenta exposición ni abre la contraria de una operación existente. Su comando dura 10 segundos y queda vinculado a cuenta, volumen y nonce idempotente. El EA reclama el comando y persiste la intención antes de enviar, comprueba de nuevo permisos, exposición, noticias, cotización, volumen y vencimiento, y no repite automáticamente un envío incierto. La confirmación exige retcode y evidencia de ejecución nativa; `Buy()` exitoso por sí solo no significa ejecución ([MQL5](https://www.mql5.com/en/docs/standardlibrary/tradeclasses/ctrade/ctradebuy)). Resultados tardíos se reconcilian por posición e historial con la magia/comentario propios y pueden actualizar un recibo sin confirmar.

Mientras exista exposición manual o una intención sin resolver, se suspenden las entradas automáticas tradicionales y de noticias, y se cancelan únicamente pendientes automáticas propias. Siguen funcionando SL, BE/trailing y la protección de noticias. Al terminar la manual se retira la suspensión temporal y se espera la siguiente señal/barra válida. Una pausa explícita permanece hasta **Reanudar**; el fin de una manual nunca levanta una pausa de cuenta, una fecha vencida o una protección de noticias.

El canal de control corre en un hilo separado de las descargas de calendarios. Hace una consulta agrupada cada segundo cuando hay controles visibles y cada tres segundos en reposo; el EA atiende controles cada 250 ms, manteniendo tareas pesadas a una vez por segundo. La interfaz usa una única consulta visible para todas las tarjetas, muestra inmediatamente el envío y solo muestra ejecución confirmada al recibir evidencia de MT5. El tiempo de red/bróker no se presenta como ejecución instantánea garantizada. No se enviaron órdenes de ensayo a cuentas conectadas.

## Validación general

Las pruebas incluyen acceso de miembros y Elkin, rechazo de cierres a cero/pérdida, evidencia caducada, posiciones e identidades cambiadas, aislamiento de conexiones, envío durable y caducidad de comandos, fórmulas de SL para compras y ventas y actualización del principal solo con evidencia nativa de exposición nula. Los dos adaptadores y el indicador compilan con cero errores y advertencias. No se envían órdenes de prueba a las cuentas conectadas.

Política real/USD v2, 6 de diciembre de 2026: ambos adaptadores compilaron con cero errores y advertencias. La cuenta real conectada confirmó mediante heartbeat fresco y Supabase la versión 2, volumen mínimo 0.01, movimiento de referencia 10 USD y capital calculado US$11. El controlador la actualizó con entradas deshabilitadas y evidencia de cero posiciones/órdenes; las cuentas demo no se reiniciaron. Esta comprobación confirma instalación y cálculo nativo, no una operación real con saldo de US$11. El terminal real del propietario conserva su configuración previa de trading deshabilitado, con el binario actualizado preparado.

Ampliación del 4 de diciembre de 2026: cinco terminales adicionales se arrancaron de forma gradual sin credenciales de cuenta y con el EA/trading deshabilitados. La prueba conservó al menos 2697 MiB de memoria disponible y midió 60,61 % de uso medio de CPU en las cinco muestras finales; el uso máximo de swap observado fue 1149 MiB. Los cinco terminales de ensayo se retiraron después. Los PID de los terminales comunitarios existentes y del propietario no cambiaron. Este ensayo valida la infraestructura de arranque, no la latencia de operaciones ni el consumo de nueve estrategias simultáneas.

Las pruebas cubren capacidad compartida demo/real, aislamiento de usuarios, autenticación, cifrado, permisos administrativos, estados antiguos, versiones/leases, pausa, vencimiento, bloqueo de reanudación, retirada y recuperación. El navegador se probó en escritorio y móvil con respuestas controladas, incluidos los controles administrativos; el wrapper se compiló con MetaEditor y el enlace real VPS–Supabase se comprobó con la cola vacía. Una transacción revertida en Supabase comprobó identidad administrativa, rechazo de otra identidad, tipo real, asignación y vencimiento de tiempo y desconexión, sin exponer ninguna cuenta de prueba al controlador.

La primera vinculación completa de una cuenta demo comunitaria requiere credenciales válidas de un miembro invitado. No se eludió el sistema de invitaciones ni se crearon operaciones de prueba en cuentas ajenas. La publicación de la sección no equivale a un forward test de rentabilidad.

## Pausa global de Elkin (10 de diciembre de 2026)

El control **Pausar todos / Reanudar todos** aparece exclusivamente para la identidad activa `elkin56ty@gmail.com`, encima de las vistas de Galaxy Labs. PostgreSQL vuelve a verificar esa identidad; el cliente nunca usa permisos de servicio. La pausa cubre todas las cuentas comunitarias demo y real, persiste al cerrar el navegador o reiniciar los servicios y se aplica también a nuevas conexiones. Los terminales independientes del propietario conservan sus controles propios.

Una única transacción guarda la decisión, actualiza las preferencias de todas las conexiones y deshabilita sus entradas. El canal de control rápido propaga la pausa y cancela las pendientes automáticas propias; la gestión de posiciones abiertas y sus stops continúa. El cambio queda pendiente hasta recibir evidencia nativa reciente, con la revisión de preferencias y la versión de cuenta correctas. El contador no considera que enviar la solicitud signifique aplicarla en MT5.

Reanudar libera el bloqueo conjunto y las pausas individuales de las cuentas vigentes. No reactiva cuentas vencidas o en desconexión, ni evita permisos, autenticación, pausas de noticias, exposición manual o filtros de la estrategia. Los valores de lotaje y protección de beneficios se conservan. Un identificador de revisión evita que reintentos o pestañas antiguas inviertan una decisión nueva; los reintentos idénticos son idempotentes. Si el canal pierde conexión, las autorizaciones existentes caducan con sus protecciones previas.

La migración `20261210020000_galaxy_labs_global_pause.sql` mantiene su tabla con RLS y sin acceso directo de miembros. Las pruebas verifican identidad, control de versiones, alcance demo/real, incorporación durante la pausa, bloqueo de reanudación individual, vencimientos y confirmación nativa. No se necesita cambiar ni recompilar el EA para usar el control.

Las conexiones múltiples y la mesa de operaciones se describen en [Galaxy Labs Fleet](GALAXY-LABS-FLEET.md).

El selector por cuenta, Liquidity Sweep y Runner adaptativo se describen en [Estrategias de Galaxy Labs](GALAXY-LABS-STRATEGIES.md).
