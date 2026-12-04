# Galaxy Labs Analytics

Analytics es una pestaña privada de Galaxy Labs. Tanto la interfaz como PostgreSQL comprueban la identidad registrada y activa `elkin56ty@gmail.com`, sin distinguir mayúsculas. Ser administrador general no concede acceso. El historial no contiene contraseñas, ciphertext ni tokens y no permite acceso directo a tablas desde el cliente.

Los miembros también pueden ver **sus propias estadísticas** debajo de su conexión mediante una API independiente, `my-analytics`. PostgreSQL toma el usuario del JWT y filtra los datos antes de devolverlos; ningún miembro puede elegir otra identidad o consultar el panel general de Elkin. [Arte animado y vista personal](./GALAXY-LABS-ART.md).

## Conexiones y avisos

La reserva transaccional ocupa un cupo inmediatamente. El total y la disponibilidad usan la capacidad configurada por el servidor, hasta siete; con capacidad siete y dos reservas quedan cinco cupos disponibles. Una solicitud en preparación todavía no es una conexión operativa. El primer informe MT5 activo, con identidad, modo, permisos, versión y lease válidos, crea una notificación `GALAXY_LABS_CONNECTED` exclusivamente para Elkin. Incluye miembro, cuenta, tipo y cupos disponibles en ese momento.

El indicador `first_verified_at` se conserva separado del buzón, por lo que actualizar MT5 o borrar el aviso después de leerlo no vuelve a notificar la misma conexión. Una nueva incorporación tiene su propio identificador. La notificación aparece en el centro Galaxy y, cuando el dispositivo tiene una suscripción push habilitada, se encola también para ese dispositivo. Al pulsarla se abre Galaxy Labs; no se envía correo electrónico.

## Cálculos financieros

El wrapper captura cada 30 segundos y después de un cambio de orden. Selecciona posiciones XAUUSD cuya apertura usó el magic de esta estrategia después de la incorporación. Incluye sus cierres manuales mediante el identificador de posición. Excluye depósitos, retiros, posiciones anteriores, otras estrategias y posiciones con entradas mezcladas o reversiones netting ambiguas. Estas últimas se advierten como cobertura excluida.

- **Neto realizado:** profit + comisión + swap + fee de los deals atribuidos. Incluye realizaciones parciales y costes de entrada.
- **Ganancias/pérdidas brutas:** componentes positivos/negativos de profit, antes de costes. El factor bruto divide ambos importes positivos.
- **Cierres y acierto:** posiciones completamente cerradas, clasificadas por su resultado neto con la precisión de la moneda. Un cierre parcial no aumenta el conteo.
- **Flotante del bot:** profit y swap de las posiciones abiertas atribuibles. Balance y equity se muestran aparte y abarcan la cuenta completa.
- **Caída máxima diaria realizada:** descenso desde el máximo del acumulado diario del período. No representa drawdown intradía de equity.

Las métricas globales cubren esta incorporación, no el historial previo de la cuenta. Los rangos 7/30/90 días se calculan desde los datos diarios de ese período. «Todo» usa los totales de la conexión. Cada cuenta conserva su moneda; no se suman ni convierten divisas.

MT5 aporta fechas del bróker sin un huso histórico completo. Por eso los resultados diarios se rotulan **día del bróker**. El corte inicial se guarda localmente para no desplazarlo con un cambio posterior de horario. Los snapshots aportan hasta 92 fechas recientes y se guardan por cuenta y fecha; las filas ya recibidas permanecen. Una interrupción superior a esa ventana puede dejar días históricos sin detalle, aunque el total de la conexión vuelva a recuperarse. La curva describe únicamente los días recibidos.

## Actividad y conservación

Los intervalos activo/pausado usan pruebas operativas y UTC del servidor. Una observación se extiende como máximo 30 segundos sin renovación. Los huecos se presentan como tiempo sin observación y no se inventa actividad durante una caída. Los eventos distinguen solicitudes de sus confirmaciones; una pausa por vencimiento conserva el manejo de stops.

La pestaña ofrece duración activa, pausas, calendario de hasta 42 días y cronología. Limita la respuesta a 500 intervalos y 200 eventos recientes por conexión, con avisos de recorte; los totales se calculan sobre todos los intervalos del período.

Antes de retirar un terminal observado, el controlador solicita una última lectura aceptada y sin posiciones/órdenes. Luego el borrado físico libera el cupo, mientras las estadísticas quedan archivadas. Los intentos fallidos que nunca habilitaron entradas pueden cancelarse sin inventar estadísticas financieras.

## Diseño y validación

El panel usa tarjetas de cristal, acentos lila/cian y resultados verdes/rojos, con transición de entrada por capas y soporte de movimiento/transparencia reducidos. Referencias: [Apple Motion](https://developer.apple.com/design/human-interface-guidelines/motion), [Apple Materials](https://developer.apple.com/design/human-interface-guidelines/materials) y [Material Motion](https://m3.material.io/styles/motion/overview/how-it-works).

Migración: `20261203030000_galaxy_labs_analytics.sql`. La API separa `admin-analytics` (JWT del usuario) de `worker-analytics` (token privado del controlador, lease, versión y prueba de identidad). Los importes y conteos se validan, se proyectan campos explícitos y los reintentos son idempotentes. Las pruebas cubren permisos, cupos, notificaciones sin duplicación, conservación del historial, muestras inválidas/antiguas, cortes de conexión, métricas y visualización móvil. El ensayo con cuentas comunitarias reales requiere credenciales válidas; los escenarios de prueba no colocan operaciones.
