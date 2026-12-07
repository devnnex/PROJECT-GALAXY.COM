# Presentación automática de la PWA

La presentación instalada no tiene botones de reproducción, continuación ni sonido. Termina completa antes de mostrar la aplicación, incluso si el backend carga primero. Una reunión activa no se interrumpe al volver a la PWA.

El reproductor cuenta con una finalización de respaldo a los 8.8 segundos de `playing` para la secuencia de 7.6 segundos si el dispositivo pierde `ended`. Los cambios a la alternativa vectorial reinician solo su temporizador; un límite global de 20 segundos evita bloquear la navegación si fallan los eventos o la señal de readiness. Al regresar de segundo plano también se comprueba ese límite. La consulta inicial de sesión está acotada a 12 segundos: un fallo lleva a autenticación con un mensaje, sin inventar una sesión ni aplicar una respuesta tardía después de desmontar el componente. La animación y el arranque se prueban con relojes simulados y navegador.

`src/config.js` importa explícitamente la configuración pública antes de leerla. Esto evita que un módulo compartido de conexión se evalúe antes del efecto lateral del script de entrada tras dividir el bundle, situación que impedía montar React y emitir `galaxy:app-ready`. Se comprueba el arranque compilado, no solo el reproductor aislado.

Los fotogramas del archivo aportado se trazaron como curvas para reconstruir bordes limpios, conservando su movimiento. `assets/galaxy-intro/motion.json` contiene la secuencia revisable de 190 fotogramas a 25 fps: 7,6 segundos, con una pequeña pausa final para la caída del tono. No se presenta como una filmación 8K nativa.

| Archivo | Uso |
| --- | --- |
| `public/galaxy-launch-8k.mp4` | Máster real 7680×4320, H.264, seleccionado en pantallas grandes con decodificación fluida compatible. |
| `public/galaxy-launch.mp4` | Versión compatible 1920×1080, generada desde el máster de curvas. |
| `public/galaxy-launch-motion.svg` | La misma secuencia como animación vectorial escalable, sin dependencia de autoplay de medios. |
| `public/galaxy-launch-poster.webp` | Imagen de espera Full HD. |
| `public/galaxy-launch-media.json` | Resoluciones, duración y datos de la pista de audio. |

Los dos MP4 incluyen una pista AAC estéreo a 48 kHz con el tono original sintetizado a partir de senos, ataque suave y caída natural. El tono empieza a los 6,48 segundos; no depende de cargar otro archivo de sonido ni de abrir un AudioContext en la aplicación.

El controlador intenta autoplay con audio. Si el navegador lo impide, vuelve a intentar automáticamente en silencio. Si el video tampoco puede reproducirse, inicia la secuencia SVG; si los archivos no están disponibles, anima el bot vectorial incorporado en el HTML. No se muestra una confirmación ni se abandona la presentación por haber terminado de cargar el backend. Los recursos llevan la versión del despliegue y la versión compatible/SVG/poster se precargan en la caché de la PWA. El máster 8K se descarga solo cuando se necesita.

Incorporar audio en un MP4 no elimina las restricciones de autoplay del navegador. Las PWA instaladas en Chrome pueden recibir permiso para reproducir sonido automáticamente; Safari y las preferencias del usuario pueden bloquearlo. No se intenta evadir esa política. Referencias: [Chrome](https://developer.chrome.com/blog/autoplay/), [Safari](https://developer.apple.com/documentation/webkit/delivering-video-content-for-safari).

## Reconstruir los recursos

Se necesitan Node.js, FFmpeg con libx264/AAC y `sharp` instalado en un directorio de herramientas separado de las dependencias de la aplicación. En esta entrega se utilizó sharp 0.35.6. Indica ese directorio con `GALAXY_MEDIA_TOOLS` y la ruta del ejecutable con `FFMPEG`, y ejecuta:

```text
node scripts/build-galaxy-intro.mjs
```

`--vectors-only` regenera únicamente el SVG y el poster. No hace falta instalar herramientas multimedia para ejecutar, probar o compilar la aplicación: los recursos generados están incluidos en el repositorio. Las pruebas inspeccionan directamente los MP4 para verificar dimensiones, duración, audio AAC estéreo y la ubicación de metadatos para inicio rápido. También verifican el modo automático, las restricciones de audio, las alternativas vectoriales y la espera del backend.
