# Arranque de la aplicación

La app instalada y la pestaña del navegador usan el mismo arranque directo. El HTML no carga medios de bienvenida, reproductores, tonos ni una capa que retrase el acceso. El service worker precarga únicamente el HTML, manifest e iconos; las versiones antiguas de su caché se eliminan al activar la nueva.

Las pantallas pesadas se descargan por separado cuando se necesitan: reuniones, calendario, PNL, trading, reportes, tienda y mensajes. La estructura principal permanece utilizable mientras aparece el estado de carga de una sección. Reuniones se monta al abrirla, aceptar una invitación o restaurar una sesión guardada; después se mantiene montada al navegar para conservar las llamadas en segundo plano.

La configuración pública sigue siendo una dependencia explícita de la conexión. Las cuentas se verifican contra el servidor antes de mostrar contenido privado; no se simula una sesión ni se elimina la comprobación de acceso para aparentar mayor velocidad. El límite de 12 segundos del bootstrap es un máximo ante fallos de red, no una espera mínima: una respuesta rápida se muestra inmediatamente.

La validación comprueba el tamaño del bundle inicial, el arranque compilado en modo instalado y normal, ausencia de solicitudes multimedia, navegación por módulos y continuidad del componente de reuniones tras abrirlo. Se conservan las restricciones de actualización durante llamadas, diálogos y formularios sin enviar.
