# Galaxy Labs Analytics

Analytics es una pestaña privada de Galaxy Labs. Tanto la interfaz como PostgreSQL comprueban la identidad registrada y activa `elkin56ty@gmail.com`, sin distinguir mayúsculas. Ser administrador general no concede acceso. El historial no contiene contraseñas, ciphertext ni tokens y no permite acceso directo a tablas desde el cliente.

Los miembros también pueden ver **sus propias estadísticas** debajo de su conexión mediante una API independiente, `my-analytics`. PostgreSQL toma el usuario del JWT y filtra los datos antes de devolverlos; ningún miembro puede elegir otra identidad o consultar el panel general de Elkin. [Arte animado y vista personal](./GALAXY-LABS-ART.md).

## Conexiones y avisos

La reserva transaccional ocupa un cupo inmediatamente. El total y la disponibilidad usan la capacidad configurada por el servidor, hasta siete; con capacidad siete y dos reservas quedan cinco cupos disponibles. Una solicitud en preparación todavía no es una conexión operativa. El primer informe MT5 activo, con identidad, modo, permisos, versión y lease válidos, crea una notificación `GALAXY_LABS_CONNECTED` exclusivamente para Elkin. Incluye miembro, cuenta, tipo y cupos disponibles en ese momento.

El indicador `first_verified_at` se conserva separado del buzón, por lo que actualizar MT5 o borrar el aviso después de leerlo no vuelve a notificar la misma conexión. Una nueva incorporación tiene su propio identificador. La notificación aparece en el centro Galaxy y, cuando el dispositivo tiene una suscripción push habilitada, se encola también para ese dispositivo. Al pulsarla se abre Galaxy Labs; no se envía correo electrónico.

## Cálculos financieros

Desde el 10 de diciembre de 2026, el wrapper publica Analytics v2 de la cuenta completa: incluye todas las ejecuciones BUY/SELL, automáticas y manuales, sin filtrar por magic ni símbolo. Recupera el historial completo y suma los importes realizados desde el corte persistido de esta incorporación, incluso si la posición se abrió antes. Los depósitos, retiros y otros movimientos no comerciales no se confunden con rendimiento. Captura cada 30 segundos y al cambiar la versión de control. Las lecturas v1 archivadas mantienen su cobertura anterior, solo del bot, y se rotulan expresamente. Una cuenta que ya publicó v2 no puede volver a v1.

- **Neto realizado:** profit + comisión + swap + fee de las ejecuciones de trading dentro del período. Incluye realizaciones parciales y costes de entrada.
- **Ganancias/pérdidas brutas:** componentes positivos/negativos de profit, antes de costes. El factor bruto divide ambos importes positivos.
- **Cierres y acierto:** posiciones completamente cerradas en el período, clasificadas por el neto de su ciclo completo con la precisión de la moneda. Los costes anteriores al corte se conservan para clasificar el ciclo, pero no se vuelven a sumar al neto realizado del período. Un cierre parcial no aumenta el conteo. Las reversiones netting y ciclos con historial incompleto no se clasifican como cierres completos; sus importes sí se suman al resultado financiero.
- **Flotante de la cuenta:** profit y swap de todas las posiciones abiertas, separado del neto realizado. El campo de transporte histórico `floatingBot` conserva su nombre por compatibilidad; su alcance depende de `schemaVersion`. Balance y equity son lecturas nativas de toda la cuenta.
- **Caída máxima diaria realizada:** descenso desde el máximo del acumulado diario del período. No representa drawdown intradía de equity.

Los importes globales cubren los movimientos realizados durante esta incorporación; el historial previo permite identificar ciclos y evita contar dos veces cierres parciales. Los rangos 7/30/90 días se calculan desde los datos diarios de ese período. «Todo» usa los totales de la conexión. Cada cuenta conserva su moneda; no se suman ni convierten divisas.

MT5 aporta fechas del bróker sin un huso histórico completo. Por eso los resultados diarios se rotulan **día del bróker**. El corte inicial se guarda localmente para no desplazarlo con un cambio posterior de horario. Los snapshots aportan hasta 92 fechas recientes y se guardan por cuenta y fecha; las filas ya recibidas permanecen. Una interrupción superior a esa ventana puede dejar días históricos sin detalle, aunque el total de la conexión vuelva a recuperarse. La curva describe únicamente los días recibidos.

## Actividad y conservación

Los intervalos activo/pausado usan pruebas operativas y UTC del servidor. Una observación se extiende como máximo 30 segundos sin renovación. Los huecos se presentan como tiempo sin observación y no se inventa actividad durante una caída. Los eventos distinguen solicitudes de sus confirmaciones; una pausa por vencimiento conserva el manejo de stops.

La pestaña ofrece duración activa, pausas, calendario de hasta 42 días y cronología. Limita la respuesta a 500 intervalos y 200 eventos recientes por conexión, con avisos de recorte; los totales se calculan sobre todos los intervalos del período.

Antes de retirar un terminal observado, el controlador solicita una última lectura aceptada y sin posiciones/órdenes. Luego el borrado físico libera el cupo, mientras las estadísticas quedan archivadas. Los intentos fallidos que nunca habilitaron entradas pueden cancelarse sin inventar estadísticas financieras.

## Diseño y validación

El panel usa tarjetas de cristal, acentos lila/cian y resultados verdes/rojos, con transición de entrada por capas y soporte de movimiento/transparencia reducidos. Referencias: [Apple Motion](https://developer.apple.com/design/human-interface-guidelines/motion), [Apple Materials](https://developer.apple.com/design/human-interface-guidelines/materials) y [Material Motion](https://m3.material.io/styles/motion/overview/how-it-works).

Migraciones: `20261203030000_galaxy_labs_analytics.sql` y `20261210010000_galaxy_labs_account_analytics.sql`. La API separa `admin-analytics` (JWT del usuario) de `worker-analytics` (token privado del controlador, lease, versión y prueba de identidad). Los importes y conteos se validan, se proyectan campos explícitos y los reintentos son idempotentes. Las pruebas cubren permisos, cupos, notificaciones sin duplicación, conservación del historial, muestras inválidas/antiguas, cortes de conexión, métricas y visualización móvil. El ensayo con cuentas comunitarias reales requiere credenciales válidas; los escenarios de prueba no colocan operaciones.

El saldo figura en verde frente al nombre, en la esquina superior derecha de la tarjeta de la cuenta. Cambia con la cuenta seleccionada y conserva su moneda. Una lectura vencida o fallida se rotula «Último saldo»; una conexión archivada, «Saldo al cierre». Sin lectura confirmada se muestra un guion, nunca cero inventado.

Validación v2: el EA compila con cero errores y advertencias; TestAccountAnalytics.mq5 ejecuta 17 comprobaciones con APIs de historial/posiciones simuladas y sin acceso a APIs de trading. Cubre manuales, costes, depósitos/retiros excluidos, cierres parciales y anteriores al corte, reversiones e importes diarios. Las pruebas de permisos comprueban v1/v2 y rechazo de versiones desconocidas o retrocesos de cobertura. El diseño se verificó a 1360, 390 y 320 px, sin desbordamientos.

## Cambio de cuenta y actualización en segundo plano

El selector separa las cuentas conectadas de las conexiones anteriores y comienza por una cuenta conectada. Cambiar de cuenta usa la lectura ya recibida: no solicita otra lectura a MT5 ni hace una petición de red. Los gráficos aparecen inmediatamente al seleccionar; la animación de entrada se conserva al abrir Analytics. Una conexión finalizada sin métricas muestra un estado definitivo, sin prometer una primera lectura futura.

Durante una actualización se mantienen visibles las últimas métricas con su fecha. Al volver a Analytics se reutiliza en memoria la última respuesta verificada durante un máximo de cinco minutos, separada por identidad, permisos y período, mientras se consulta en segundo plano. No se guarda en disco. Un cambio de usuario, una denegación de acceso o una respuesta inválida impiden reutilizar esos datos. La antigüedad de la lectura incluye el tiempo transcurrido desde que se recibió; una caché antigua no se presenta como saldo actual.

La consulta completa de Analytics tiene un límite de diez segundos, incluyendo sesión, respuesta y lectura de errores, para salir de un bloqueo y permitir reintentar. El controlador sigue enviando métricas válidas mientras una cuenta espera a quedar sin posiciones para actualizar su EA. Mantiene las validaciones de identidad, versión y caducidad, sin habilitar operaciones por el hecho de enviar estadísticas.
