# Simulador de referidos

La sección «Árbol Binario» representa la relación entre patrocinador y referido. Cada persona puede tener más de dos directos; no se coloca un referido bajo otra persona de forma automática.

Cada ingreso simulado reparte exactamente **$600.000 COP**. El reparto depende de los ancestros existentes, desde el patrocinador más cercano:

| Ancestros elegibles | Reparto, del más cercano al más lejano |
| --- | --- |
| 1 | $600.000 |
| 2 | $300.000 / $300.000 |
| 3 | $300.000 / $150.000 / $150.000 |
| 4 o más | $300.000 / $150.000 / $75.000 / $75.000 |

El alcance máximo de cada ingreso es de cuatro generaciones. Un quinto ancestro recibe $0 por ese ingreso, y los cuatro más cercanos mantienen el reparto anterior. Ninguna comisión positiva es inferior a $75.000. Un nuevo directo inicia otra rama.

En la cadena A → B → C → D → E, A recibe $600.000 + $300.000 + $150.000 + $75.000 = **$1.125.000 COP**. La etiqueta de ciclo alcanzado significa que una rama llegó a cuatro generaciones; no exige completar un árbol con dos hijos por persona ni limita otras ramas del participante.

El motor trabaja con pesos enteros, recalcula desde los eventos y no modifica saldos, pagos ni cuentas del sistema. El escenario admite hasta 127 personas por rendimiento de la visualización; este límite no es una regla comercial de directos. La reproducción permite comparar ingresos parciales, completos y ramas mixtas. Al eliminar una persona se elimina también su descendencia del escenario.

La conversión USD utiliza una tasa manual ilustrativa de COP por USD, editable y sin cotización en vivo. Los cálculos de comisiones permanecen siempre en COP.

Validación: pruebas del motor verifican los cuatro repartos, el corte de cuatro generaciones, conservación por evento y por persona, redes con múltiples directos, reproducción, eliminación de ramas y rechazo de redes inválidas. La interfaz se verifica también en navegador a tamaño de escritorio y móvil.
