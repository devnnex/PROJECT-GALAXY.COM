# Galaxy Labs: varias cuentas y operaciones coordinadas

Cada miembro puede reservar hasta tres cuentas MT5, con servidores diferentes. La capacidad del VPS sigue siendo compartida; tres cuentas por miembro no implican tres cupos adicionales. La identidad de una cuenta incluye su servidor y login. Los terminales independientes del propietario permanecen fuera de esta agrupación.

Deriv, Eightcap, FTMO, FundingPips, Vantage y «Otro bróker MT5» permiten indicar el servidor y el símbolo de oro exactos. El uso declarado —práctica, real o fondeo— se conserva separado del modo técnico demo/real de MT5. Algunos proveedores de fondeo utilizan cuentas técnicamente demo. Los accesos de MT4, cTrader, DXtrade o TradeLocker requieren otro adaptador.

La interfaz muestra una cuenta operativa únicamente después de verificar en MT5 su login, servidor, modo, símbolo, período y permisos. El catálogo nativo del VPS se preparó buscando los proveedores principales, sin registrar nuevas cuentas ni cambiar el acceso del propietario. Un servidor nuevo que no figure en ese catálogo puede requerir su incorporación nativa antes de conectar. Las contraseñas se cifran para el trabajador y no forman parte de los modelos visuales ni de los recibos.

En **Galaxy Labs → Operar**, los miembros administran sus cuentas. Elkin puede seleccionar todas, las de una persona, una específica o las cuentas número 1, 2 o 3 de todos los miembros. El lotaje común y sus excepciones individuales tienen botones rápidos. Cambiar el lotaje define próximas entradas; no cambia el volumen de una posición abierta. «Aplicar lotajes al bot» guarda la configuración para el EA; comprar o vender usa los lotajes indicados en esa solicitud.

Las compras y ventas comprueban primero que todas las cuentas elegidas estén disponibles, sin exposición y con volumen válido. Después, cada terminal vuelve a validar precio, permisos, riesgo, margen y stops. El volumen solicitado no se reduce silenciosamente. La ejecución entre servidores no es atómica: puede haber precios diferentes, rechazos o resultados sin confirmar. Los recibos corresponden a cada cuenta y un envío incierto no se repite automáticamente.

**Modify** aplica distancias desde la entrada propia de cada posición. Un SL existente nunca retrocede para aumentar una pérdida. TP 0 elimina el objetivo. El trailing se configura para las posiciones seleccionadas y persiste al reiniciar. El break even manual arma un SL a US$1 de movimiento más allá de la entrada, en el sentido favorable, y espera si el bróker aún no permite ese stop. Conserva una protección que ya sea más favorable.

El cierre exige confirmación y permite elegir compras, ventas o ambas, incluso en pérdida. Las acciones de protección continúan sobre las cuentas disponibles aunque otra esté sin conexión o sin posiciones; los recibos explican esas omisiones. Cada orden identifica la posición exacta para evitar que una solicitud atrasada actúe sobre otra. Al cerrar manualmente, el EA evita reentrar automáticamente en la misma vela M5.

Las acciones enviadas desde Galaxy se coordinan. **Cada EA conserva sus señales automáticas**; no se copian entradas automáticas desde una cuenta principal. Las reglas normales de la estrategia permanecen vigentes y los ajustes por posición prevalecen únicamente donde se solicitaron. La pausa global conserva su alcance automático anterior.

Las reglas de cada proveedor siguen aplicando. Por ejemplo, FTMO publica límites de asignación y condiciones relativas a estrategias iguales en varias cuentas en su [documentación de cuentas](https://ftmo.com/faq/how-many-accounts-can-i-have/). La compatibilidad técnica no confirma que cualquier uso de copia esté permitido por el proveedor.

## Capacidad y validación de esta publicación

Se retiraron los seis contenedores de NOD y sus imágenes sin uso, conservando configuración y volúmenes para recuperación privada. Los procesos Node.js de NOD dejaron de consumir memoria. No se eliminó el ejecutable Node.js utilizado por herramientas del sistema.

El límite configurado pasó de 7 a **9 cuentas comunitarias**. El código prepara hasta 12 entornos aislados para ampliaciones posteriores, pero los cupos visibles dependen de la configuración autorizada. El arranque es gradual y exige al menos 1280 MiB disponibles y carga razonable antes de iniciar otra cuenta. Esto no equivale a una prueba de nueve EAs operando simultáneamente bajo noticias; se mantiene la admisión por recursos.

Validación: integración PostgreSQL con aislamiento de usuarios, tres cuentas, identidad servidor/login, idempotencia, vencimientos, preflight de entradas, cierres por lado y recibos; pruebas Python del trabajador y canal de control; compilación MQL sin errores ni advertencias; 31 comprobaciones dentro de MT5 sustituyendo las APIs de cuenta, posiciones y CTrade por fixtures locales, incluidas recuperaciones tras reinicio y confirmaciones retrasadas. No se enviaron operaciones de prueba a los brókers. Los accesos de fondeo aún requieren credenciales válidas del titular para verificar su primera conexión completa.
