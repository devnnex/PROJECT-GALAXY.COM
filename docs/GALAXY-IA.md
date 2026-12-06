# Galaxy IA

## Activación verificada el 29 de noviembre de 2026

El proyecto Supabase `xdsqtuubsptpzwadecha` ya tiene aplicada la migración `20261129090000_galaxy_assistant.sql`, configurados los secretos `OPENROUTER_API_KEY`, `OPENROUTER_MODEL` y `ASSISTANT_GLOBAL_DAILY_LIMIT`, y desplegada la función `galaxy-assistant`. No hace falta volver a ejecutar SQL para esta instalación.

Se verificaron la validez de la clave, una respuesta real del modelo con destino `pnl`, el preflight CORS del endpoint desplegado y el rechazo de peticiones sin autenticación. Los contadores solo son accesibles desde el servidor. La clave no se guarda en este documento ni en los archivos del sitio.

El frontend se publica con el workflow de GitHub Pages al hacer push a `main`. Las actualizaciones del backend se despliegan con `supabase functions deploy galaxy-assistant --no-verify-jwt` y conservan los secretos configurados.

Asistente disponible desde cualquier sección para cuentas activas registradas. Todas las consultas del usuario pasan por OpenRouter, incluidas las de navegación. Solo el saludo inicial y las sugerencias son texto de interfaz. La respuesta se transmite en streaming y se presenta en fragmentos breves y rápidos, incluso si el proveedor devuelve todo de golpe. El indicador de escritura y el botón Detener permanecen activos hasta terminar la presentación del texto.

## Base de conocimiento por sección · diciembre de 2026

`sections.js` contiene el catálogo público de las 15 secciones reales, incluyendo Galaxy Labs y Árbol Binario. `knowledge-base.js` contiene guías revisadas de recorridos, controles, permisos y problemas frecuentes, además de educación sobre XAUUSD, lotaje, riesgo, expectativa, drawdown, estructura, sesiones, ejecución, protección de stops y backtesting. Cada guía identifica su fuente de producto o su carácter educativo. Los ejemplos monetarios son hipotéticos y explicitan unidades y supuestos.

El servidor selecciona hasta cuatro guías pertinentes y, cuando cabe, la guía de la sección actual. La selección usa la pregunta más reciente y las últimas consultas del usuario, normaliza acentos y reconoce términos en español e inglés. El contenido se limita a 12.000 caracteres; no se envía toda la biblioteca en cada consulta ni se realiza otra llamada al modelo para clasificar. Los documentos administrativos se filtran por permisos de la identidad autenticada. La navegación pública se separa de la biblioteca para que el navegador no descargue toda la base de conocimiento.

Es información recuperada durante la respuesta, no un reentrenamiento de los pesos del proveedor. Las pruebas verifican cobertura, recuperación pertinente, límites y permisos; la calidad de una respuesta del proveedor también requiere evaluación con consultas reales. La respuesta combina las guías de producto con el contexto de agenda permitido y no debe inventar datos actuales de cuenta, cotizaciones ni confirmaciones de pago.

Las peticiones sencillas de abrir una sección utilizan un máximo de 900 tokens y razonamiento bajo. Las explicaciones conservan hasta 2.200 tokens; las consultas de cálculo o lotaje utilizan razonamiento medio. Se mantiene una sola llamada al modelo gratuito por consulta y los mismos controles de cuota, origen y autenticación.

## Navegación y agenda

Ante una solicitud como «llévame a ver la reunión de mañana», el servidor consulta `get_calendar_events` con el JWT del usuario. Envía al modelo un resumen acotado de los eventos autorizados, la hora actual y la zona horaria del navegador. «Mañana» se resuelve con la fecha local, también cuando UTC ya está en el día siguiente.

El modelo devuelve una respuesta amable y los IDs de los destinos. El servidor valida cada sección y evento contra los datos consultados. Una solicitud explícita y sin ambigüedad abre automáticamente la sección o el detalle del evento al terminar de mostrar la respuesta. Si hay varias sesiones coincidentes, el asistente ofrece opciones y espera la elección. Las preguntas informativas muestran accesos sin cambiar de pantalla. Abrir un evento no activa cámara, micrófono ni ingreso a una sala: el usuario puede consultar la ficha y utilizar el botón de ingreso cuando corresponda.

El calendario vuelve a consultar sus propios datos antes de mostrar el evento. Los destinos desconocidos o ajenos a los permisos de la cuenta no se ejecutan. Si la consulta de agenda falla, se ofrece abrir Calendario; el asistente no afirma que una reunión no existe basándose en una consulta fallida.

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

`OPENROUTER_MODEL` usa `baidu/ernie-5.5-flash-preview:free` por defecto, verificado en el catálogo de OpenRouter el 29 de noviembre de 2026 con soporte de razonamiento, esfuerzo bajo y salida JSON estructurada. [Ficha oficial del modelo](https://openrouter.ai/baidu/ernie-5.5-flash-preview:free). Se activa razonamiento en cada consulta, con esfuerzo medio en cálculos y lotaje; se exige soporte de los parámetros y se restringe el precio del proveedor a cero. La respuesta útil se muestra al usuario; los tokens de razonamiento interno no se exponen. Solo se aceptan IDs terminados en `:free` o, como alternativa configurable, `openrouter/free`. No hay cambio automático a modelos de pago. Si el modelo gratuito deja de estar disponible, cambia el secreto a otro modelo gratuito compatible y comprueba la calidad.

El nivel gratuito tiene cuotas compartidas y disponibilidad variable; no equivale a un servicio de producción ilimitado. Consulta los [límites oficiales](https://openrouter.ai/docs/api_reference/limits) y el [router gratuito](https://openrouter.ai/docs/guides/routing/routers/free-router). La cuenta de OpenRouter comparte cuota con otros usos de la misma cuenta.

Controles actuales de Galaxy: 4 solicitudes por minuto y 15 por día por usuario; 15 por minuto y 45 por día para todo el proyecto. El administrador puede ajustar `ASSISTANT_GLOBAL_DAILY_LIMIT` entre 1 y 900 según la cuota real de OpenRouter. Los días se reinician a las 00:00 UTC. Los intentos que llegan al proveedor consumen cupo aunque fallen o se cancelen. La base de datos aplica contadores atómicos entre instancias; la tabla no tiene acceso desde clientes.

Para optimizar se realiza una sola llamada al modelo por consulta, se envían hasta 12 mensajes recientes con un máximo total de 12.000 caracteres y 2.400 por mensaje, se limita la salida a 900 o 2.200 tokens según la consulta (incluido razonamiento) y se carga el chat por separado del paquete principal. Solo las consultas relacionadas con agenda requieren una lectura adicional de calendario, con hasta 32 eventos próximos y cuatro recientes. No hay respuestas de navegación predeterminadas, caché de respuestas ni llamadas adicionales al modelo para clasificación. El texto progresivo se presenta en el navegador y no añade consumo de IA.

## Alcance y privacidad

El modelo recibe el catálogo autorizado, la sección actual, idioma e historial acotado de esta conversación. En consultas de agenda también recibe IDs, títulos, tipos, fechas y horas de los eventos que el usuario tiene permiso para consultar. No recibe códigos de sala, contraseñas, descripciones completas de eventos, email, nombre personal, saldos, mensajes privados ni historial de operaciones. El texto que el usuario escribe sí se transmite a OpenRouter y al proveedor seleccionado; no debe incluir claves ni datos sensibles. El historial existe solo en memoria, desaparece al recargar o cerrar sesión y puede borrarse con «Nueva conversación». Cerrar el panel conserva la conversación y permite terminar una respuesta en curso.

El asistente explica trading y guía dentro de Galaxy. No dispone de precios ni noticias en vivo, no ejecuta órdenes, no confirma pagos ni modifica cuentas. Los cálculos exactos de lotaje requieren los datos del contrato del broker. Los módulos originales siguen validando sus permisos al abrirlos. El texto se renderiza como texto de React, sin HTML del modelo ni enlaces externos ejecutables.

## Validación

`npm test` comprueba protocolo incremental, presentación progresiva de respuestas recibidas de golpe, autorización, zona horaria, selección de eventos, navegación sin ambigüedades, entrada acotada, errores de proveedor, cancelación y cuotas PostgreSQL. `npm run build` y `npm run security:check` validan el artefacto. La comprobación de calidad real del modelo requiere OpenRouter y una consulta con una cuenta Galaxy.
