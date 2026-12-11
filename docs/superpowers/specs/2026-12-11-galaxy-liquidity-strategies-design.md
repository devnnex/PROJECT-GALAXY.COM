# Galaxy Labs: Liquidity Sweep y Runner adaptativo

Estado: diseño aprobado por el usuario el 11 de diciembre de 2026 e implementado. La instalación del EA en cuentas existentes espera a que terminen sus posiciones y órdenes.

## Intención y decisiones del usuario

Añadir estrategias automáticas de oro a Galaxy Labs con selección por cuenta y la misma autorización que sus operaciones actuales: cada miembro administra hasta tres cuentas propias; Elkin administra cualquier cuenta o una selección. Mantener Ruptura de rangos como opción y selección inicial de las conexiones existentes.

Liquidity Sweep debe comprar tras barrer mínimos y recuperarlos con una mecha inferior fuerte cerca del cambio de vela; vender en el caso inverso. Su objetivo es **10 unidades de precio** desde el precio de ejecución. El SL estará detrás de la mecha. En su última respuesta, el usuario limitó la distancia a **10 unidades de movimiento**, y delegó la elección del aprendizaje. Las estrategias estarán disponibles para selección expresa tanto en demo como en real desde la primera versión. Cada EA mantiene sus señales automáticas independientes.

El máximo de 10 se interpreta como distancia adversa de precio, aplicable a ambas estrategias nuevas. No se interpreta como una pérdida máxima de USD10 de la cuenta. El importe estimado depende del lotaje, contrato, moneda y costes del bróker. Se mostrará en la moneda de la cuenta y se conservarán los filtros de riesgo/margen existentes. El código real actual calcula capital suficiente a partir de la pérdida estimada y margen; no contiene un tope monetario fijo de USD10. Este trabajo no cambia esa política para las estrategias existentes.

## Enfoques considerados

1. **Modelos por versiones validadas, elegido por el implementador a petición del usuario.** Recoger datos, entrenar automáticamente candidatos fuera de la ruta de ejecución, contrastarlos temporalmente y promover únicamente candidatos que cumplan los criterios. Permite comparar, auditar y volver a una versión anterior.
2. Aprendizaje incremental tras cada resultado. Se adapta más rápido, pero una racha reciente afecta antes al comportamiento y complica comparar versiones estables. No se elige para esta entrega.

El sistema aprende a filtrar configuraciones reconocibles; no genera código ni inventa estrategias en cuentas reales. Las reglas y límites duros permanecen constantes. No hay garantía de rentabilidad.

## Alcance y funcionamiento común

- Tres identificadores: `ranges`, `liquidity_sweep`, `adaptive_runner`.
- M5 para la señal; M15 cerrado para contexto. Los nombres exactos de símbolo admitidos por Galaxy Labs se conservan.
- Una sola exposición automática por cuenta, con el bloqueo actual frente a posiciones/órdenes manuales y solicitudes inciertas. No ejecutar simultáneamente las tres estrategias.
- Respetar pausas, vencimientos, identidad servidor/login/símbolo, permisos, sesión, cotización reciente y protecciones de noticias.
- Para los nuevos modos, mantener el análisis y las protecciones de noticias, sin iniciar también la estrategia de pendientes de noticias. `ranges` conserva su comportamiento actual.
- Un intento persistente por estrategia/cuenta/vela/lado, reclamado antes del envío. Un timeout o reinicio no autoriza reenviar una entrada incierta.
- Registrar la estrategia, versión de política, modelo y gestión de salida de cada posición. Su gestión sobrevive al reinicio y no depende de la estrategia seleccionada después.
- El límite de precio se comprueba contra el lado ejecutable y la desviación admitida antes del envío. Si no cabe un SL válido detrás del extremo dentro de 10 unidades, omitir la entrada. No desplazarlo dentro de la mecha para forzarla.
- Un fill fuera de la tolerancia no puede garantizarse imposible: comprobarlo, publicar la incidencia y no aumentar después el riesgo colocando un SL más lejano. Mostrar distancia efectiva y pérdida estimada verificadas.
- Elegir volumen mediante el motor existente usando el SL calculado. Con un lotaje explícito, rechazar si ese volumen no es admisible; no cambiarlo silenciosamente. Sin lotaje explícito, conservar el dimensionamiento automático y sus límites.
- Redondear niveles al tick del bróker y comprobar stops, freeze level, margen, volumen y `OrderCheck`. El SL nunca retrocede para ampliar una pérdida.

## Liquidity Sweep: reglas iniciales propuestas por el implementador

Parámetros de primera versión, visibles en la ficha de estrategia y versionados como política, no presentados como optimizados ni rentables:

1. Construir niveles inferior y superior con el mínimo/máximo de las **24 velas M5 cerradas anteriores**. El nivel se congela durante la vela de señal. ATR14 utiliza únicamente velas cerradas.
2. Barrido mínimo: `max(2*tick, 0.05*ATR14_M5)`. Compra: mínimo actual por debajo del nivel inferior en esa profundidad. Venta: máximo por encima del nivel superior.
3. Recuperación del nivel al menos `max(2*tick, 0.05*ATR14_M5)`. La mecha de rechazo ocupará al menos 60% del rango actual y la ubicación del precio estará en el 30% favorable del rango. Rechazar rango cero, datos incompletos y señales simultáneas contradictorias.
4. Buscar entrada únicamente cuando falten de **5 a 1 segundos** para terminar la vela M5, con comprobación continua por tick/temporizador. La señal usa los datos disponibles en ese instante. No completar retrospectivamente la vela ni ejecutar la señal anterior al empezar una nueva.
5. Buffer del SL: `max(2*tick, 0.05*ATR14_M5)` detrás del mínimo para compra; detrás del máximo más el spread observado para venta. Distancia total admisible desde la entrada ejecutable: positiva y no superior a 10.
6. TP a +10 de movimiento desde el fill medio real, inverso para venta. Colocar protección inicial en la solicitud y reconciliarla con la posición real, también tras fills parciales.
7. **Propuesta de protección nueva:** al avanzar +5, armar SL +1 favorable si el bróker lo permite. Si no lo permite todavía, conservar el SL existente y esperar. No heredar el escalón clásico de +12: este modo tiene TP10.

La mecha y el rango son los observados antes de enviar, no los valores finales históricos de esa vela. El barrido se refiere a los extremos definidos arriba; no se anuncia que el sistema observa liquidez real del libro del bróker.

## Runner adaptativo: reglas iniciales propuestas por el implementador

Objetivo: identificar continuación con contexto favorable y dejar mayor recorrido que el Sweep. Dos configuraciones iniciales: ruptura con retesteo y retroceso a tendencia. No añadir nuevas familias automáticamente.

- Contexto: EMA20 por encima/debajo de EMA50 y ADX14 >=20 en M15 cerrado. Disponer de todas las observaciones necesarias antes de evaluar.
- Ruptura/retesteo: ruptura confirmada al cierre de M5 del extremo de las 24 velas anteriores; en las siguientes tres velas cerradas, recuperar el nivel en el sentido de la tendencia después de tocarlo con tolerancia `0.15*ATR14_M5`. Entrada en el primer tick válido de la vela siguiente a la confirmación.
- Retroceso: tocar EMA20 M5 con tolerancia `0.15*ATR14_M5` y cerrar nuevamente a favor de la tendencia M15, con cuerpo favorable >=50% del rango de la vela. Entrada en el primer tick válido siguiente. Si coinciden las dos configuraciones, un único intento y prioridad ruptura/retesteo.
- SL detrás del extremo adverso de la vela de confirmación y las dos anteriores, con el mismo buffer del Sweep y máximo 10 de distancia de precio. Omitir si supera el límite.
- **Propuesta de objetivo largo:** TP inicial +30 de movimiento desde el fill medio. Si avanza al menos +20 y el contexto M15 sigue válido, permitir una única ampliación a +60. El modelo no puede ampliar este máximo ni retirar el SL. Nunca ampliar el TP por una pérdida o después de que el precio ya cruce el objetivo vigente.
- Gestión: al avanzar `max(R, 2)` armar SL +1, donde R es la distancia inicial al SL. A partir de 2R, asegurar al menos R y aplicar trailing de 2 ATR14 M5 calculado con velas cerradas. Cualquier actualización debe mejorar el SL y cumplir el bróker. R queda fijado al fill; no se recalcula para justificar más riesgo.
- Usar salidas propias; no aplicar automáticamente TP15/escalones de Ruptura de rangos a estas posiciones. Una modificación manual tiene prioridad y queda indicada en la ficha de la posición.

Las distancias y umbrales anteriores son propuestas de implementación para revisar, no decisiones expresadas por el usuario ni resultados de un backtest.

## Calidad y aprendizaje verificable

Mostrar `Calidad técnica: 82%`, su instante y sus componentes. No llamarlo probabilidad de ganar ni confundirlo con el porcentaje histórico de acierto. Señal bloqueada conserva un motivo legible y nunca se presenta como una entrada ejecutada.

Calidad inicial de Sweep: rechazo 35 puntos, recuperación 25, fuerza del nivel 15, contexto 15 y ejecución/spread 10. Runner: tendencia 30, confirmación/retesteo 25, impulso 20, espacio para recorrido 15 y ejecución 10. Las normalizaciones y saturaciones exactas quedan al implementador, deben quedar documentadas y probarse con datos límite. Ninguna puntuación puede compensar el incumplimiento de una regla dura. Umbral técnico inicial propuesto: 75/100.

Aprendizaje real y ligero: regresión logística regularizada con variables normalizadas y coeficientes acotados. Datos de entrada: únicamente información que existía al generar cada candidato. Recoger también candidatos en observación, con identidad determinista y sin ejecutar órdenes adicionales para producir muestras. No entrenar con las operaciones manuales del usuario ni con la estrategia antigua como si fueran señales nuevas.

Etiquetas: Sweep alcanza el TP10 antes del SL inicial dentro de 12 velas M5; Runner alcanza 3R antes del SL inicial dentro de 48 velas. Usar trayectoria bid/ask por ticks, costes de ejecución para evaluación económica y marcar sin etiqueta los casos con huecos, ambigüedad o final de horizonte sin resolución. No inferir el orden de TP/SL a partir de OHLC cuando ambos niveles aparezcan en una vela.

Por cada familia, exigir al menos 200 ejemplos etiquetados de entrenamiento y 100 posteriores de validación, con al menos 30 de cada clase en entrenamiento y 10 en validación. Agrupar señales de la misma ventana UTC entre brókers/cuentas para impedir que entren en ambos períodos. Mantener un registro de etiquetas ya consumidas y ventanas de evaluación: no reusar continuamente el mismo conjunto de validación para promover versiones.

El candidato debe mejorar log-loss fuera de muestra sobre la predicción constante de la clase base y sobre el modelo vigente cuando exista. También debe conservar o mejorar el resultado neto medio de la política fija evaluada y no empeorar su caída máxima en la misma ventana. Datos insuficientes, clases insuficientes, deterioro o artefacto inválido implican no promover. Estos mínimos son filtros operativos iniciales, no una demostración de una ventaja estadística.

El modelo validado actúa como filtro adicional: probabilidad interna del evento definido >=0.55 además de calidad técnica >=75 y todas las reglas duras. No mostrar ese valor como probabilidad de beneficio final, ya que BE, trailing y modificaciones alteran la salida real. El módulo Runner y el Sweep usan políticas técnicas mientras no exista un modelo validado; la UI lo identifica como `Aprendizaje: recopilando datos`, no como IA entrenada. La misma condición se aplica a real y demo al seleccionarlas.

Entrenamiento en un proceso separado de baja prioridad, una tarea a la vez, con presupuesto de CPU/memoria y admisión por recursos. Inferencia numérica local en el EA, sin llamadas a LLM ni a la red durante la decisión. Artefactos versionados con esquema, coeficientes finitos, informe, hash y autenticación del controlador. Una posición abierta conserva la versión que la originó. Si un artefacto activo resulta inválido, pausar entradas de ese modo y publicar el motivo; no ejecutar silenciosamente otro modelo.

No existe hoy un conjunto de muestras con estas variables y etiquetas. Los acumulados diarios de Analytics no bastan para entrenarlo. La primera publicación podrá ejecutar las políticas técnicas elegidas por el titular y comenzar la recopilación; no afirmará disponer de un modelo entrenado si todavía no lo tiene.

## Selector, permisos y transición de estrategia

Ubicación: **Galaxy Labs → Operar → cada tarjeta de cuenta → Estrategia**. Tres opciones con objetivo, gestión y estado de aprendizaje, usando el estilo glassmorphism actual, acentos verdes para estados confirmados y animaciones discretas con soporte de movimiento reducido. Selector visible también junto a los detalles de la cuenta conectada para que sea fácil de encontrar; ambos comparten el mismo servicio y estado.

Alcance de Elkin: una cuenta, cuentas de un usuario, ordinal 1/2/3 o todas. Miembros: únicamente propias. Aplicación de selección con revisión CAS e idempotencia; el servidor vuelve a comprobar propiedad/rol. Solicitud guardada y aplicación nativa son estados distintos. Mostrar `Activa`, `Cambio pendiente`, `Esperando posiciones/órdenes`, `EA pendiente de actualización` o `Sin confirmación reciente`.

El EA aplica el cambio cuando no hay posiciones, órdenes ni entradas inciertas y no hay un envío en curso. En cuanto se solicita un cambio distinto, deja de crear nuevas entradas con la estrategia anterior; las posiciones y pendientes anteriores conservan su gestión hasta terminar. No cerrar operaciones ni cancelar pendientes por el simple hecho de cambiar el selector. Las solicitudes más nuevas sustituyen las pendientes anteriores por revisión; un mensaje retrasado no puede deshacer un cambio reciente.

Datos nativos: estrategia solicitada/aplicada, revisiones, capacidad del motor, calidad y desglose, último candidato/entrada con motivos, distancias y pérdida estimada, política de salida y modelo. Publicar `En espera de señal` si no hay datos; no inventar un porcentaje. Los lectores antiguos siguen funcionando con la estrategia clásica. Si el EA no confirma capacidad, no mostrar un cambio como aplicado ni permitir nuevas estrategias en ese terminal.

Mantener las órdenes manuales de la mesa independientes de la selección automática. No cambiar silenciosamente los campos SL/TP del formulario manual al seleccionar una estrategia. Las posiciones generadas por las nuevas estrategias deben verse y poder cerrarse/modificarse con los controles existentes y las mismas garantías de identidad, aunque cambie la selección.

## Arquitectura y restricciones de implementación

Componentes: políticas MQL puras para señales/salidas/calidad; motor de ejecución con intento y estado persistentes; configuración por cuenta en PostgreSQL con RLS; transporte autenticado a EA y confirmaciones; servicio de muestras/modelos; selector y ficha de explicación en React. Usar las tecnologías existentes. No publicar estrategia privada original, credenciales, EX5 ni datos personales en el repositorio o artefactos web.

La selección no debe descansar en preferencias del navegador ni en los controles OPUS/RANGE777 del escáner: esos controles no son el motor de este EA. Integrar con las cuentas MT5 comunitarias y sus leases. Los terminales independientes del propietario quedan fuera de la ampliación inicial; no cambiar sus gráficos, accesos o estrategia activa.

Los IDs de posición, símbolo y cuenta gobiernan la propiedad de salidas. El motor clásico, el de noticias y los overrides manuales no pueden sobrescribir el TP/SL de una nueva estrategia. Si una modificación manual toma la gestión, conservar su prioridad tras reiniciar. El modelo no puede variar lotaje, distancia máxima de SL, pausas ni límite de exposición. Logs y eventos técnicos no incluirán contraseñas.

Mantener la capacidad configurada del VPS; no aumentar cupos ni ejecutar optimizaciones que saturen los terminales para esta entrega. Los detalles de tablas, nombres de RPC, estructura exacta del transporte, algoritmo numérico, retención acotada de muestras y parámetros de recursos son decisiones del implementador, sujetos a las invariantes de este documento.

## Validación y entrega

- Probar reglas simétricas compra/venta, frontera de cierre de vela, datos incompletos, spreads/ticks de distintos brókers, máximo SL10 y ausencia de información futura.
- Probar autorización, aislamiento, revisiones, idempotencia, solicitudes pendientes y confirmación por cuenta.
- Probar restart/timeout/fill parcial, precio medio real, no reenvío incierto, herencia de gestión por posición y prioridad de Modify/BE/Close.
- Verificar entrenamiento con datos cronológicos, deduplicación, etiquetas sin futuro en características, modelos inválidos, clases insuficientes, no promoción de candidatos peores y recuperación de versión.
- Compilar el EA y ejecutar fixtures nativos con APIs de órdenes sustituidas. Validar el flujo visual de selector, estados y explicación en escritorio/móvil.
- Usar backtest de ticks reales y períodos posteriores separados para evaluar rendimiento; pruebas funcionales verdes por sí solas no prueban rentabilidad ni calibración.
- Desplegar migraciones compatibles, API/controlador y EA con el procedimiento actual de esperar posición plana. Mantener selección `ranges` en cuentas existentes. No abrir operaciones reales de prueba para verificar la entrega.
- Publicar a `main` después de la implementación, pruebas y revisión; confirmar sitio y VPS. Informar honestamente datos/modelos pendientes y cualquier terminal que deba esperar a quedar plano para actualizar.

Referencias técnicas: [CopyRates y vela actual](https://www.mql5.com/en/docs/series/copyrates), [pruebas con ticks reales](https://www.metatrader5.com/en/terminal/help/algotrading/testing), [validación forward](https://www.metatrader5.com/en/terminal/help/algotrading/strategy_optimization).
