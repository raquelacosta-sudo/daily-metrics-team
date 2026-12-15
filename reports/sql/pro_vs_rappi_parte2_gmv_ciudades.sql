-- =====================================================================
-- Pro vs Rappi México · PARTE 2 · lo que faltó en la primera corrida
-- GMV, top 5 ciudades, Wealthy / Non wealthy y entradas / salidas de Pro.
-- 2026 contra 2025, mes a mes (ene–nov).
--
-- Son 4 consultas cortas e independientes. Correr una por una y
-- exportar cada resultado a CSV (nombre sugerido al inicio de cada una).
-- Cada resultado es chico (cientos de renglones), así no se cae.
--
-- Definición de Pro pago (la misma de la parte 1):
--   PRIME_ACCOUNT_STATUS_DAILY con CURRENT_STATE en
--   Active / Pending Churn / Payment Error y SUBSCRIPTION_STATUS en
--   Paid / Partial. Una orden es "Pro" si el usuario era Pro pago ese día.
-- =====================================================================

USE ROLE RP_READ_ACCESS_PU_ROLE;

-- ---------------------------------------------------------------------
-- PASO 0 · Revisar nombres de columnas (si algo falla, ver aquí)
-- ---------------------------------------------------------------------
SELECT TABLE_NAME, COLUMN_NAME
FROM RP_SILVER_DB_PROD.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'DES_PROD' AND TABLE_NAME = 'MICROZONES'
  AND COLUMN_NAME ILIKE ANY ('%CITY%', '%ZONE%', '%WEALTH%', '%TIER%');

SELECT TABLE_NAME, COLUMN_NAME
FROM RP_GOLD_DB_PROD.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'DES_PROD' AND TABLE_NAME = 'ORDER_DIMENSIONS'
  AND COLUMN_NAME ILIKE ANY ('%GMV%', '%MICROZONE%', '%CITY%');


-- ---------------------------------------------------------------------
-- CONSULTA A · GMV y ticket, MX total y top 5 ciudades
-- Exportar como: pro_parte2_A_gmv_ciudades.csv
-- ---------------------------------------------------------------------
WITH zonas AS (
    SELECT MICROZONE_ID, ANY_VALUE(CITY) AS ciudad   -- ✅ si CITY no existe, usar la del PASO 0
    FROM RP_SILVER_DB_PROD.DES_PROD.MICROZONES
    WHERE LEFT(COUNTRY, 2) = 'MX'
    GROUP BY 1
),
pro AS (
    SELECT APPLICATION_USER_ID AS uid, DATE::DATE AS dia
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY
    WHERE COUNTRY = 'MX'
      AND CURRENT_STATE IN ('Active', 'Pending Churn', 'Payment Error')
      AND SUBSCRIPTION_STATUS IN ('Paid', 'Partial')
      AND DATE >= '2025-01-01'
    GROUP BY 1, 2
),
ordenes AS (
    SELECT o.ORDER_ID,
           o.APPLICATION_USER_ID                        AS uid,
           YEAR(o.CLOSED_AT)                            AS anio,
           MONTH(o.CLOSED_AT)                           AS mes,
           COALESCE(z.ciudad, 'Sin ciudad')             AS ciudad,
           IFF(p.uid IS NOT NULL, 'Pro pago', 'No Pro') AS segmento,
           o.GMV_USD                                    AS gmv_usd,   -- ✅ métrica estándar
           o.GMV                                        AS gmv_mxn    -- moneda local, sin efecto tipo de cambio
    FROM RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS o
    LEFT JOIN zonas z ON z.MICROZONE_ID = o.STORE_MICROZONE_ID
    LEFT JOIN pro   p ON p.uid = o.APPLICATION_USER_ID AND p.dia = o.CLOSED_AT::DATE
    WHERE o.COUNTRY = 'MX'
      AND o.COUNT_TO_GMV = TRUE
      AND o.CLOSED_AT >= '2025-01-01'
      AND o.CLOSED_AT <  '2026-12-01'
      AND MONTH(o.CLOSED_AT) <= 11                  -- ene–nov en los dos años
),
top5 AS (
    SELECT ciudad FROM ordenes
    WHERE anio = 2026 AND ciudad <> 'Sin ciudad'
    GROUP BY 1 ORDER BY COUNT(*) DESC LIMIT 5
),
seg AS (
    SELECT *, segmento AS seg FROM ordenes
    UNION ALL
    SELECT *, 'Total Rappi' FROM ordenes
),
geo AS (
    SELECT *, 'MX total' AS zona FROM seg
    UNION ALL
    SELECT *, ciudad FROM seg WHERE ciudad IN (SELECT ciudad FROM top5)
)
SELECT zona, seg AS segmento, anio, mes,
       COUNT(DISTINCT ORDER_ID)                        AS ordenes,
       COUNT(DISTINCT uid)                             AS usuarios,
       SUM(gmv_usd)                                    AS gmv_usd,
       SUM(gmv_mxn)                                    AS gmv_mxn,
       SUM(gmv_mxn) / NULLIF(COUNT(DISTINCT ORDER_ID), 0) AS ticket_mxn
FROM geo
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;


-- ---------------------------------------------------------------------
-- CONSULTA B · Entradas y salidas de Pro pago por mes (solo estatus Pro)
-- Exportar como: pro_parte2_B_entradas_salidas.csv
--   miembros  = Pro pago al menos un día del mes
--   entradas  = Pro pago este mes y no el mes anterior
--   salidas   = Pro pago el mes anterior y no este mes
-- ---------------------------------------------------------------------
WITH pm AS (
    SELECT DISTINCT APPLICATION_USER_ID AS uid,
           DATE_TRUNC('month', DATE)::DATE AS mes
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY
    WHERE COUNTRY = 'MX'
      AND CURRENT_STATE IN ('Active', 'Pending Churn', 'Payment Error')
      AND SUBSCRIPTION_STATUS IN ('Paid', 'Partial')
      AND DATE >= '2024-12-01'
      AND DATE <  '2026-12-01'
),
x AS (  -- cada usuario-mes junto a su mes anterior
    SELECT COALESCE(a.mes, DATEADD('month', 1, b.mes))  AS mes,
           IFF(a.uid IS NOT NULL, 1, 0)                   AS miembro,
           IFF(a.uid IS NOT NULL AND b.uid IS NULL, 1, 0) AS entra,
           IFF(a.uid IS NULL AND b.uid IS NOT NULL, 1, 0) AS sale
    FROM pm a
    FULL OUTER JOIN pm b ON b.uid = a.uid AND b.mes = DATEADD('month', -1, a.mes)
)
SELECT YEAR(mes) AS anio, MONTH(mes) AS mes,
       SUM(miembro) AS miembros,
       SUM(entra)   AS entradas,
       SUM(sale)    AS salidas
FROM x
WHERE mes >= '2025-01-01' AND mes < '2026-12-01'
  AND MONTH(mes) <= 11
GROUP BY 1, 2
ORDER BY 1, 2;


-- ---------------------------------------------------------------------
-- CONSULTA C · Wealthy / Non wealthy (MX total)
-- Exportar como: pro_parte2_C_wealthy.csv
-- ⚠️ Necesita la tabla de clasificación de zonas. En PROD solo hay copia
--    _DEV de SEQ_OPS_ZONES_CLASSIFICATION_Q4_2024. Antes de correr:
--    1) Preguntar al bigdata-bot en #bigdata_on_schedule:
--       "homólogo phoenix de SEQ_OPS_ZONES_CLASSIFICATION_Q4_2024"
--    2) Poner esa tabla en <TABLA_ZONAS_WEALTHY> y revisar los nombres
--       de columna (zona y bandera wealthy).
-- ---------------------------------------------------------------------
WITH zonas AS (
    SELECT MICROZONE_ID, ANY_VALUE(ZONE_ID) AS zone_id   -- ✅ validar con PASO 0
    FROM RP_SILVER_DB_PROD.DES_PROD.MICROZONES
    WHERE LEFT(COUNTRY, 2) = 'MX'
    GROUP BY 1
),
zonas_w AS (
    SELECT zone_id, IFF(wealthy = 1, 'Wealthy', 'Non wealthy') AS tipo_zona
    FROM <TABLA_ZONAS_WEALTHY>
    WHERE country = 'MX'
),
pro AS (
    SELECT APPLICATION_USER_ID AS uid, DATE::DATE AS dia
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY
    WHERE COUNTRY = 'MX'
      AND CURRENT_STATE IN ('Active', 'Pending Churn', 'Payment Error')
      AND SUBSCRIPTION_STATUS IN ('Paid', 'Partial')
      AND DATE >= '2025-01-01'
    GROUP BY 1, 2
),
ordenes AS (
    SELECT o.ORDER_ID, o.APPLICATION_USER_ID AS uid,
           YEAR(o.CLOSED_AT) AS anio, MONTH(o.CLOSED_AT) AS mes,
           COALESCE(w.tipo_zona, 'Sin clasificar')      AS tipo_zona,
           IFF(p.uid IS NOT NULL, 'Pro pago', 'No Pro') AS segmento,
           o.GMV_USD AS gmv_usd, o.GMV AS gmv_mxn
    FROM RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS o
    LEFT JOIN zonas   z ON z.MICROZONE_ID = o.STORE_MICROZONE_ID
    LEFT JOIN zonas_w w ON w.zone_id = z.zone_id
    LEFT JOIN pro     p ON p.uid = o.APPLICATION_USER_ID AND p.dia = o.CLOSED_AT::DATE
    WHERE o.COUNTRY = 'MX' AND o.COUNT_TO_GMV = TRUE
      AND o.CLOSED_AT >= '2025-01-01' AND o.CLOSED_AT < '2026-12-01'
      AND MONTH(o.CLOSED_AT) <= 11
),
seg AS (
    SELECT *, segmento AS seg FROM ordenes
    UNION ALL
    SELECT *, 'Total Rappi' FROM ordenes
)
SELECT tipo_zona, seg AS segmento, anio, mes,
       COUNT(DISTINCT ORDER_ID) AS ordenes,
       COUNT(DISTINCT uid)      AS usuarios,
       SUM(gmv_usd)             AS gmv_usd,
       SUM(gmv_mxn)             AS gmv_mxn
FROM seg
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;


-- ---------------------------------------------------------------------
-- CONSULTA D · Churn de usuarios por ciudad (dejó de pedir), top 5
-- Exportar como: pro_parte2_D_churn_ciudades.csv
--   churn = pidió el mes anterior y este mes no (base: los del mes anterior)
-- ---------------------------------------------------------------------
WITH zonas AS (
    SELECT MICROZONE_ID, ANY_VALUE(CITY) AS ciudad
    FROM RP_SILVER_DB_PROD.DES_PROD.MICROZONES
    WHERE LEFT(COUNTRY, 2) = 'MX'
    GROUP BY 1
),
pro AS (
    SELECT APPLICATION_USER_ID AS uid, DATE::DATE AS dia
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY
    WHERE COUNTRY = 'MX'
      AND CURRENT_STATE IN ('Active', 'Pending Churn', 'Payment Error')
      AND SUBSCRIPTION_STATUS IN ('Paid', 'Partial')
      AND DATE >= '2024-12-01'
    GROUP BY 1, 2
),
um AS (  -- usuario-mes, con su ciudad principal y si fue Pro
    SELECT o.APPLICATION_USER_ID AS uid,
           DATE_TRUNC('month', o.CLOSED_AT)::DATE AS mes,
           MODE(COALESCE(z.ciudad, 'Sin ciudad')) AS ciudad,
           MAX(IFF(p.uid IS NOT NULL, 1, 0))      AS es_pro
    FROM RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS o
    LEFT JOIN zonas z ON z.MICROZONE_ID = o.STORE_MICROZONE_ID
    LEFT JOIN pro   p ON p.uid = o.APPLICATION_USER_ID AND p.dia = o.CLOSED_AT::DATE
    WHERE o.COUNTRY = 'MX' AND o.COUNT_TO_GMV = TRUE
      AND o.CLOSED_AT >= '2024-12-01' AND o.CLOSED_AT < '2026-12-01'
    GROUP BY 1, 2
),
top5 AS (
    SELECT ciudad FROM um WHERE mes >= '2026-01-01' AND ciudad <> 'Sin ciudad'
    GROUP BY 1 ORDER BY COUNT(*) DESC LIMIT 5
),
base AS (  -- los del mes anterior y si siguieron
    SELECT DATEADD('month', 1, a.mes) AS mes, a.ciudad,
           IFF(a.es_pro = 1, 'Pro pago', 'No Pro') AS segmento,
           IFF(b.uid IS NULL, 1, 0) AS se_fue
    FROM um a
    LEFT JOIN um b ON b.uid = a.uid AND b.mes = DATEADD('month', 1, a.mes)
    WHERE DATEADD('month', 1, a.mes) BETWEEN '2025-02-01' AND '2026-11-01'
),
seg AS (
    SELECT *, segmento AS seg FROM base
    UNION ALL
    SELECT *, 'Total Rappi' FROM base
),
geo AS (
    SELECT *, 'MX total' AS zona FROM seg
    UNION ALL
    SELECT *, ciudad FROM seg WHERE ciudad IN (SELECT ciudad FROM top5)
)
SELECT zona, seg AS segmento, YEAR(mes) AS anio, MONTH(mes) AS mes,
       COUNT(*)     AS base_mes_anterior,
       SUM(se_fue)  AS se_fueron,
       SUM(se_fue) / NULLIF(COUNT(*), 0) AS churn
FROM geo
WHERE MONTH(mes) <= 11
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;

-- =====================================================================
-- Supuestos / riesgos
-- * La ciudad sale de la microzona de la tienda (STORE_MICROZONE_ID).
-- * GMV en USD trae el efecto del tipo de cambio; GMV en MXN no.
--   Para crecimiento real conviene mirar MXN.
-- * La consulta B solo usa la tabla de estatus Pro (no órdenes):
--   cuenta altas y bajas reales de la membresía de pago.
-- * La consulta C no corre hasta tener la tabla de zonas wealthy en PROD.
-- * Nov-2026 puede moverse unos días por cierres tardíos.
-- =====================================================================
