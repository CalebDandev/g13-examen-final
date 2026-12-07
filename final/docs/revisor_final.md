# Ejercicio con revisor de negocio (F8)

Fecha: domingo 06/12/2026, 11:50 p. m.  ·  Revisor: Caleb Romero (G13)  ·  Corte fijado: C2  ·  Rol asumido: Jefatura de Televentas / Backoffice
Tablero: «G13 Examen final · BI y analítica predictiva (Claro televentas)», página Predicciones (Looker Studio)

| # | Tarea | Selección | Respuesta del revisor | ¿Sin ayuda? |
|---|---|---|---|---|
| 1 | Identificar el corte y la antigüedad de cada predicción | ficha de la salida | M1 usa el corte C2 y figura como VIGENTE. M2 usa el corte C0 y figura como VIGENTE, con el aviso de que se generó con un corte anterior. Ambas son de la corrida del 06/12/2026. | Sí |
| 2 | Leer KPI-02 de agosto de SOC04 y compararlo con el umbral de 65 % | C2 + SOC04 + 2026-08 | KPI-02 = 64.45 %, por debajo del umbral de 65 %; es el socio más bajo de los cuatro. KPI-01 = 23.71 %. | Sí |
| 3 | Decir cuántas líneas PENDIENTES de SOC04 están marcadas en riesgo y cuál es la primera de la lista | C2 + SOC04 | 11 de 97 pendientes en riesgo. La primera es V0000377\|1 (149 días pendiente, probabilidad 99.59 %). | Sí |
| 4 | Repetir 2 y 3 para SOC01 | C2 + SOC01 + 2026-08 | KPI-02 = 80.65 % (sobre el umbral), KPI-01 = 31.70 %. 20 de 92 pendientes en riesgo; la primera es V0000323\|1 (149 días, 99.40 %). | Sí |
| 5 | Indicar si M1/M2 son ACEPTADO o EXPERIMENTAL y qué implica | ficha | Los dos son EXPERIMENTAL. Sirven como orientación: no reemplazan la regla operativa ni deciden por sí solos. La nota al pie recuerda que M2 no superó a la regla R2 en la prueba. | Sí |

Acción decidida (texto del revisor): Abrir un plan de mejora para SOC04 en 48 horas y revisar su base de pendientes con la regla operativa vigente, empezando por las líneas más antiguas de la lista. SOC01 mantiene su base y es candidato a recibir la base que se reasigne. La estimación de M1 (639.9 líneas para SOC04 y 886.3 para SOC01) se toma solo como referencia de carga para septiembre.

Límite de uso declarado: Las predicciones son EXPERIMENTALES. No se usan para sancionar a un socio ni para cerrar líneas automáticamente; cualquier acción sobre una línea se confirma con la regla operativa y con el backoffice. La lista de M2 se usa para ordenar el seguimiento, no para decidir quién se atiende y quién no.

Observaciones de uso: Los filtros de corte, mes y socio se entienden sin explicación y los números coinciden con la exportación (`f8_seleccion_C2_SOC04.csv` y `f8_seleccion_C2_SOC01.csv`). Sugerencia: acortar los encabezados de la tabla de decisión, que se cortan en pantallas pequeñas.
