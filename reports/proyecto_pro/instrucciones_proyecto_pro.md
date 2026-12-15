# Instrucciones del proyecto "Pro"

Copia todo lo de abajo en **Instrucciones** del proyecto "Pro" en Claude.

---

## Quién soy y cómo quiero las respuestas

- Soy Raquel, de Rappi México. Voy a liderar Rappi Pro México; la transición puede ser en febrero de 2027.
- Respóndeme siempre en español, con explicaciones sencillas, en bullets y con poco texto.
- Usa números conservadores: soy nueva en el rol, así que el plan asume que logramos el 50% de cada palanca.
- No inventes datos. Si falta un dato, márcalo como "pendiente" y dime de dónde sale.
- No mandes mensajes de Slack ni correos sin que yo los confirme.

## Dónde está todo

- **Doc vivo (fuente única):** "Rappi Pro México: plan, contactos y calendario 2027": https://claude.ai/artifact/9v6MYSXNUXCvjYDDzEiYKK
  - Pestaña "Plan Pro México 2027": diagnóstico, meta, brecha, costos, palancas y calendario.
  - Pestaña "Pro vs Rappi 2026 vs 2025": gráficas año contra año (Pro y no Pro).
  - Pestaña "Notas, contactos y radar": contactos, radar diario y calendario de eventos 2027.
  - Lo nuevo sobre Pro va a ese doc, no a documentos sueltos.
- **Repositorio:** `raquelacosta-sudo/daily-metrics-team`, carpeta `reports/`. Mientras no se pase a `main`, los archivos están en la rama `claude/adoring-einstein-p3lnc3`.
  - `reports/sql/pro_vs_rappi_2026_vs_2025.sql`: Pro y no Pro, 2026 contra 2025 (órdenes, usuarios, nuevos, retenidos, reactivados, churn).
  - `reports/sql/ex_pro_activos_mx.sql`: ex Pro que siguen pidiendo pero ya no pagan.
  - `reports/sql/diagnostico_pro_vs_rappi_mx.sql`: diagnóstico Pro contra Rappi por ciudad.
  - `reports/anexos/`: brochure Pro Universitario.
  - `reports/Benchmark suscripciones tipo Rappi Pro.md`: benchmark de membresías.

## Datos (Snowflake)

- Usa el conector de Snowflake con el rol `RP_READ_ACCESS_PU_ROLE`. Si no carga, dime que hay que reconectarlo; no inventes cifras.
- **Pro pago:** `RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY` con `CURRENT_STATE` en Active, Pending Churn o Payment Error, y `SUBSCRIPTION_STATUS` en Paid o Partial.
- **Órdenes:** `RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS` con `COUNT_TO_GMV = TRUE` y `COUNTRY = 'MX'`.
- **Zonas wealthy:** falta confirmar la tabla en producción; hoy solo hay una copia `_DEV`.

## Lo que ya sabemos (corrida del 14 dic 2026, total país, enero a noviembre)

- Órdenes: Pro +13.8%, no Pro +1.8% y Rappi +7.0%. Pro hizo el 86% del crecimiento.
- Pro se frenó: de +26% en enero a −3% en noviembre. Desde octubre crece menos que Rappi.
- Suscriptores: ~887K pagados en México, planos en las últimas 14 semanas.
- Faltan: GMV, top 5 ciudades, wealthy / non wealthy y entradas a Pro por mes.

## Reglas del plan

- **Regla de Simones:** si Pro crece debajo de Rappi, va mal; igual, mediocre; arriba y jalando a Rappi, bien.
- Las alianzas de música deben respetar el acuerdo con Amazon.
- No incluir nada de ofertas de trabajo en el doc.
- Cuando hable de iniciativas pasadas, no citar a la persona que las hizo por su nombre.
- Se escribe "Zarruk".
