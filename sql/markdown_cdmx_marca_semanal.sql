-- ════════════════════════════════════════════════════════════════════════════
-- Markdown CDMX por marca: base histórica (sep–oct 2026) + semanas recientes
-- ════════════════════════════════════════════════════════════════════════════
-- Para qué sirve:
--   Alimenta la pestaña "Markdown Plan" de la hoja de Google Sheets (conexión
--   Data Warehouse, igual que Daily KPIs y WTD Brands). El script
--   scripts/markdown_plan.py lee esa pestaña y compara cada semana el markdown
--   real de cada marca contra su markdown histórico promedio de sep–oct.
--
-- Salida (una fila por marca y periodo):
--   TIPO        'BASE'   → promedio sep–oct 2026 (meta de la marca)
--               'SEMANA' → semana lunes–domingo desde el 2-nov-2026
--   SEMANA      lunes de la semana (NULL en BASE)
--   BRAND_ID, BRAND_NAME
--   ES_TURBO    TRUE si la marca es Turbo (no se homologa su markdown)
--   EXCLUIDA    TRUE para Potzolcalli y Sushi Roll (fuera del plan)
--   GMV_USD, MKD_USD, ORDERS, MKD_ORDERS
--
-- Markdown % = SUM(MKD) / SUM(GMV_USD_)  (razón de sumas, nunca promedio de tasas)
-- ════════════════════════════════════════════════════════════════════════════

-- ✅ Correr con rol Phoenix (RP_READ_ACCESS_PU_ROLE o el de tu dominio).
--    Solo tablas Silver/Gold: sirve para cuentas de servicio y la hoja conectada.
-- USE ROLE RP_READ_ACCESS_PU_ROLE;

WITH base AS (
  SELECT
    g.DAY,
    DATE_TRUNC('week', g.DAY)                         AS SEMANA,
    g.BRAND_ID,
    g.BRAND_NAME,
    g.GMV_USD_,
    g.MKD,
    g.TOTAL_ORDERS,
    g.MKD_ORDERS
  FROM RP_SILVER_DB_PROD.RESTAURANTES_RADS.FOLLOW_UP_GROWTH_METRICS_DIMENSIONS g
  WHERE g.COUNTRY = 'MX'
    -- ✅ Solo CDMX (validar el valor exacto de STORE_CITY si cambia el catálogo)
    AND (g.STORE_CITY ILIKE 'ciudad de m_xico%' OR g.STORE_CITY ILIKE 'cdmx%')
    AND g.DAY >= '2026-09-01'
    AND g.DAY <  CURRENT_DATE
),
marcas AS (
  SELECT
    BRAND_ID,
    ANY_VALUE(BRAND_NAME)                                            AS BRAND_NAME,
    -- ✅ Turbo: se reporta, pero su markdown no se homologa al histórico
    BOOLOR_AGG(BRAND_NAME ILIKE '%turbo%')                           AS ES_TURBO,
    -- ✅ Marcas fuera del plan
    BOOLOR_AGG(BRAND_NAME ILIKE '%potzolcalli%'
            OR BRAND_NAME ILIKE '%sushi roll%')                      AS EXCLUIDA
  FROM base
  GROUP BY BRAND_ID
)
SELECT
  'BASE'                       AS TIPO,
  NULL::DATE                   AS SEMANA,
  m.BRAND_ID, m.BRAND_NAME, m.ES_TURBO, m.EXCLUIDA,
  SUM(b.GMV_USD_)              AS GMV_USD,
  SUM(b.MKD)                   AS MKD_USD,
  SUM(b.TOTAL_ORDERS)          AS ORDERS,
  SUM(b.MKD_ORDERS)            AS MKD_ORDERS
FROM base b
JOIN marcas m ON m.BRAND_ID = b.BRAND_ID
WHERE b.DAY BETWEEN '2026-09-01' AND '2026-10-31'      -- ✅ periodo histórico sep–oct
GROUP BY 1, 2, 3, 4, 5, 6

UNION ALL

SELECT
  'SEMANA'                     AS TIPO,
  b.SEMANA,
  m.BRAND_ID, m.BRAND_NAME, m.ES_TURBO, m.EXCLUIDA,
  SUM(b.GMV_USD_), SUM(b.MKD), SUM(b.TOTAL_ORDERS), SUM(b.MKD_ORDERS)
FROM base b
JOIN marcas m ON m.BRAND_ID = b.BRAND_ID
WHERE b.SEMANA >= '2026-11-02'                          -- ✅ semanas del plan
GROUP BY 1, 2, 3, 4, 5, 6
ORDER BY TIPO, SEMANA, GMV_USD DESC;

-- Revisión de frescura (correr antes de leer la semana):
-- SELECT MAX(DAY), DATEDIFF('day', MAX(DAY), CURRENT_DATE)
-- FROM RP_SILVER_DB_PROD.RESTAURANTES_RADS.FOLLOW_UP_GROWTH_METRICS_DIMENSIONS
-- WHERE COUNTRY = 'MX';
