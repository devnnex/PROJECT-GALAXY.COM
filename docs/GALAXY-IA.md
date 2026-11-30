# Galaxy IA

## Activación verificada el 29 de noviembre de 2026

El proyecto Supabase `xdsqtuubsptpzwadecha` ya tiene aplicada la migración `20261129090000_galaxy_assistant.sql`, configurados los secretos `OPENROUTER_API_KEY`, `OPENROUTER_MODEL` y `ASSISTANT_GLOBAL_DAILY_LIMIT`, y desplegada la función `galaxy-assistant`. No hace falta volver a ejecutar SQL para esta instalación.

Se verificaron la validez de la clave, una respuesta real del modelo con destino `pnl`, el preflight CORS del endpoint desplegado y el rechazo de peticiones sin autenticación. Los contadores solo son accesibles desde el servidor. La clave no se guarda en este documento ni en los archivos del sitio.

En el momento de esta comprobación, la web pública de GitHub Pages todavía no incluía el paquete `GalaxyAssistant`; falta publicar el frontend compilado en `dist/` para mostrar el chat. Después de publicarlo, comprobar una consulta desde una cuenta Galaxy activa para validar también la sesión y la cuota del usuario de principio a fin.

Asistente disponible desde cualquier sección para cuentas activas registradas. Todas las consultas del usuario pasan por OpenRouter, incluidas las de navegación. Solo el saludo inicial y las sugerencias son texto de interfaz. La respuesta se transmite en streaming: indicador de escritura, texto progresivo, detener, reintentar, copiar, ampliar y nueva conversación. Los destinos se validan y aparecen como botones que abren secciones reales de la cuenta.

## Activación

Ejecuta `ACTIVAR-ASISTENTE-IA.ps1` desde PowerShell. Solicita, con entrada oculta, un [Access Token de Supabase](https://supabase.com/dashboard/account/tokens) y una [API key de OpenRouter](https://openrouter.ai/settings/keys). Valida la clave, aplica la migración de cuotas, guarda secretos y despliega la Edge Function. El proyecto predeterminado es `xdsqtuubsptpzwadecha`, igual que la configuración actual de Galaxy. Las claves viajan al proceso por stdin; no se escriben en el repositorio ni se pasan como argumentos.

Alternativa manual:

1. Ejecuta `supabase/migrations/20261129090000_galaxy_assistant.sql` en SQL Editor, también para instalaciones nuevas después de `supabase/schema.sql`.
2. En Edge Functions → Secrets configura `OPENROUTER_API_KEY`. Nunca uses el prefijo `VITE_` para esta clave.
3. Despliega `supabase functions deploy galaxy-assistant --no-verify-jwt`. El handler valida el JWT con Supabase Auth y obtiene rol y estado desde el servidor.
4. Compila y publica el frontend con `npm ci` y `npm run build`; el artefacto está en `dist/`.
5. Inicia sesión con una cuenta activa, abre Galaxy IA y prueba «¿Dónde veo mis resultados?», una pregunta de riesgo y una continuación. Comprueba escritura progresiva y el botón PNL / Profit.

Sin credenciales configuradas o sin función desplegada, el chat muestra un error y permite reintentar. No genera respuestas simuladas.

## Modelos, razonamiento y uso gratuito

`OPENROUTER_MODEL` usa `baidu/ernie-5.5-flash-preview:free` por defecto, verificado en el catálogo de OpenRouter el 29 de noviembre de 2026 con soporte de razonamiento, esfuerzo bajo y salida JSON estructurada. [Ficha oficial del modelo](https://openrouter.ai/baidu/ernie-5.5-flash-preview:free). Se activa razonamiento en cada consulta, se exige soporte de los parámetros y se restringe el precio del proveedor a cero. La respuesta útil se muestra al usuario; los tokens de razonamiento interno no se exponen. Solo se aceptan IDs terminados en `:free` o, como alternativa configurable, `openrouter/free`. No hay cambio automático a modelos de pago. Si el modelo gratuito deja de estar disponible, cambia el secreto a otro modelo gratuito compatible y comprueba la calidad.

El nivel gratuito tiene cuotas compartidas y disponibilidad variable; no equivale a un servicio de producción ilimitado. Consulta los [límites oficiales](https://openrouter.ai/docs/api_reference/limits) y el [router gratuito](https://openrouter.ai/docs/guides/routing/routers/free-router). La cuenta de OpenRouter comparte cuota con otros usos de la misma cuenta.

Controles actuales de Galaxy: 4 solicitudes por minuto y 15 por día por usuario; 15 por minuto y 45 por día para todo el proyecto. El administrador puede ajustar `ASSISTANT_GLOBAL_DAILY_LIMIT` entre 1 y 900 según la cuota real de OpenRouter. Los días se reinician a las 00:00 UTC. Los intentos que llegan al proveedor consumen cupo aunque fallen o se cancelen. La base de datos aplica contadores atómicos entre instancias; la tabla no tiene acceso desde clientes.

Para optimizar se realiza una sola llamada al modelo por consulta, se envían hasta 12 mensajes recientes con un máximo total de 12.000 caracteres y 2.400 por mensaje, se limita la salida a 2.200 tokens (incluido razonamiento) y se carga el chat por separado del paquete principal. No hay respuestas de navegación predeterminadas, caché de respuestas ni llamadas adicionales de clasificación.

## Alcance y privacidad

El modelo recibe el catálogo autorizado, la sección actual, idioma e historial acotado de esta conversación. No recibe automáticamente email, nombre, saldos, mensajes privados ni historial de operaciones. El texto que el usuario escribe sí se transmite a OpenRouter y al proveedor seleccionado; no debe incluir claves ni datos sensibles. El historial existe solo en memoria, desaparece al recargar o cerrar sesión y puede borrarse con «Nueva conversación». Cerrar el panel conserva la conversación y permite terminar una respuesta en curso.

El asistente explica trading y guía dentro de Galaxy. No dispone de precios ni noticias en vivo, no ejecuta órdenes, no confirma pagos ni modifica cuentas. Los cálculos exactos de lotaje requieren los datos del contrato del broker. Los módulos originales siguen validando sus permisos al abrirlos. El texto se renderiza como texto de React, sin HTML del modelo ni enlaces externos ejecutables.

## Validación

`npm test` comprueba protocolo incremental, autorización, entrada acotada, navegación permitida, errores de proveedor, cancelación y cuotas PostgreSQL. `npm run build` y `npm run security:check` validan el artefacto. La comprobación de calidad real del modelo requiere activar OpenRouter y enviar consultas con una cuenta Galaxy.
