-- =====================================================================
-- Diagnóstico Pro vs Rappi · México total + CDMX, GDL, MTY y MID
-- Pregunta: ¿Pro crece más, igual o menos que Rappi?
-- Métricas: crecimiento (usuarios, órdenes, GMV), retención M1,
--           frecuencia, ticket promedio, peso de Pro y conversión.
-- Comparación: sep–nov 2026 contra sep–nov 2025 (meses completos).
-- Definiciones tomadas del Growth Tracker MX (hoja "Queries"):
--   * Pro = PRIME_ACCOUNT_STATUS_DAILY con CURRENT_STATE en
--     Active / Pending Churn / Payment Error ese día.
--   * Pro pago = además SUBSCRIPTION_STATUS en Paid / Partial.
--   * Conversión = PTC > OP de BUSINESS_REVIEW ('Pro PTC > OP',
--     'Non-Pro PTC > OP', 'PTC > OP CVR').
-- =====================================================================

USE ROLE RP_READ_ACCESS_PU_ROLE;

-- ---------------------------------------------------------------------
-- PASO 0 · Confirmar cómo se llaman las ciudades (correr primero)
-- Revisar que los patrones del CASE de abajo atrapen las 4 ciudades.
-- ---------------------------------------------------------------------
SELECT z.CITY, COUNT(*) AS ORDERS
FROM RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS o
JOIN RP_SILVER_DB_PROD.DES_PROD.MICROZONES z
  ON z.MICROZONE_ID = o.STORE_MICROZONE_ID
 AND LEFT(z.COUNTRY, 2) = 'MX'
WHERE o.COUNTRY = 'MX'
  AND o.COUNT_TO_GMV = TRUE
  AND o.CLOSED_AT >= '2026-11-01' AND o.CLOSED_AT < '2026-12-01'
GROUP BY 1
ORDER BY 2 DESC
LIMIT 30;

SELECT DISTINCT CITY
FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.BUSINESS_REVIEW
WHERE COUNTRY = 'MX' AND TIME_FRAME = 'WEEKLY' AND DATE >= '2026-11-01'
ORDER BY 1;

-- ---------------------------------------------------------------------
-- PASO 1 · Pro vs Rappi con órdenes: crecimiento, frecuencia, ticket,
--          retención M1 y peso de Pro. País + 4 ciudades, año contra año.
-- ---------------------------------------------------------------------
WITH zonas AS (
    SELECT MICROZONE_ID, ANY_VALUE(CITY) AS CITY
    FROM RP_SILVER_DB_PROD.DES_PROD.MICROZONES
    WHERE LEFT(COUNTRY, 2) = 'MX'
    GROUP BY 1
),
ordenes AS (
    SELECT o.ORDER_ID,
           o.APPLICATION_USER_ID                    AS uid,
           o.CLOSED_AT::DATE                        AS dia,
           DATE_TRUNC('month', o.CLOSED_AT)::DATE   AS mes,
           o.GMV_USD,
           CASE  -- ✅ ajustar con el resultado del PASO 0
               WHEN z.CITY ILIKE ANY ('%mexico%', '%méxico%', '%cdmx%', '%ciudad de m%') THEN 'CDMX'
               WHEN z.CITY ILIKE '%guadalajara%'                                       THEN 'GDL'
               WHEN z.CITY ILIKE '%monterrey%'                                         THEN 'MTY'
               WHEN z.CITY ILIKE ANY ('%merida%', '%mérida%')                          THEN 'MID'
               ELSE 'Resto'
           END                                      AS ciudad
    FROM RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS o
    LEFT JOIN zonas z ON z.MICROZONE_ID = o.STORE_MICROZONE_ID
    WHERE o.COUNTRY = 'MX'
      AND o.COUNT_TO_GMV = TRUE
      AND (   (o.CLOSED_AT >= '2025-09-01' AND o.CLOSED_AT < '2026-01-01')   -- año pasado (+ dic para retención)
           OR (o.CLOSED_AT >= '2026-09-01' AND o.CLOSED_AT < CURRENT_DATE))  -- este año
),
pro AS (
    SELECT p.APPLICATION_USER_ID AS uid,
           p.DATE::DATE          AS dia,
           MIN(IFF(p.SUBSCRIPTION_STATUS IN ('Paid', 'Partial'), 1, 2)) AS tipo  -- 1 = pago, 2 = sin pago
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY p
    WHERE p.COUNTRY = 'MX'
      AND p.CURRENT_STATE IN ('Active', 'Pending Churn', 'Payment Error')
      AND (   (p.DATE >= '2025-09-01' AND p.DATE < '2026-01-01')
           OR (p.DATE >= '2026-09-01' AND p.DATE < CURRENT_DATE))
    GROUP BY 1, 2
),
orden_seg AS (
    SELECT o.*, COALESCE(p.tipo, 3) AS tipo   -- 3 = no Pro
    FROM ordenes o
    LEFT JOIN pro p ON p.uid = o.uid AND p.dia = o.dia
),
usuario_mes AS (  -- un renglón por usuario y mes
    SELECT mes, uid,
           MIN(tipo)                   AS tipo,     -- si ordenó como Pro pago en el mes, cuenta como Pro pago
           MODE(ciudad)                AS ciudad,   -- ciudad donde más ordenó
           COUNT(DISTINCT ORDER_ID)    AS ordenes,
           SUM(GMV_USD)                AS gmv_usd
    FROM orden_seg
    GROUP BY 1, 2
),
con_retencion AS (
    SELECT a.*,
           IFF(b.uid IS NOT NULL, 1, 0) AS regreso_mes_siguiente,
           IFF(DATEADD('month', 1, a.mes) < DATE_TRUNC('month', CURRENT_DATE), 1, 0) AS retencion_medible
    FROM usuario_mes a
    LEFT JOIN (SELECT DISTINCT mes, uid FROM usuario_mes) b
      ON b.uid = a.uid AND b.mes = DATEADD('month', 1, a.mes)
    WHERE a.mes IN ('2025-09-01', '2025-10-01', '2025-11-01',
                    '2026-09-01', '2026-10-01', '2026-11-01')
),
seg AS (  -- cada usuario-mes cuenta en su segmento y en "Total Rappi"
    SELECT *, CASE tipo WHEN 1 THEN 'Pro pago' WHEN 2 THEN 'Pro sin pago' ELSE 'No Pro' END AS segmento
    FROM con_retencion
    UNION ALL
    SELECT *, 'Total Rappi' FROM con_retencion
),
geo AS (  -- cada renglón cuenta en su ciudad y en "MX total"
    SELECT *, ciudad AS zona FROM seg
    UNION ALL
    SELECT *, 'MX total' FROM seg
),
res AS (
    SELECT YEAR(mes)                          AS anio,
           zona,
           segmento,
           COUNT(*)                           AS usuario_meses,
           COUNT(DISTINCT uid)                AS usuarios_unicos,
           SUM(ordenes)                       AS ordenes,
           SUM(gmv_usd)                       AS gmv_usd,
           SUM(ordenes) / NULLIF(COUNT(*), 0) AS frecuencia_mensual,   -- órdenes por usuario activo al mes
           SUM(gmv_usd) / NULLIF(SUM(ordenes), 0) AS ticket_usd,
           SUM(IFF(retencion_medible = 1, regreso_mes_siguiente, 0))
             / NULLIF(SUM(retencion_medible), 0)  AS retencion_m1
    FROM geo
    WHERE zona IN ('MX total', 'CDMX', 'GDL', 'MTY', 'MID')
    GROUP BY 1, 2, 3
)
SELECT ty.zona,
       ty.segmento,
       ty.usuario_meses                                   AS usuarios_mes_2026,
       ty.usuario_meses / NULLIF(ly.usuario_meses, 0) - 1 AS crec_usuarios_yoy,
       ty.ordenes / NULLIF(ly.ordenes, 0) - 1             AS crec_ordenes_yoy,
       ty.gmv_usd / NULLIF(ly.gmv_usd, 0) - 1             AS crec_gmv_usd_yoy,
       ty.frecuencia_mensual                              AS frecuencia_2026,
       ly.frecuencia_mensual                              AS frecuencia_2025,
       ty.ticket_usd                                      AS ticket_usd_2026,
       ly.ticket_usd                                      AS ticket_usd_2025,
       ty.retencion_m1                                    AS retencion_m1_2026,   -- sep y oct 2026
       ly.retencion_m1                                    AS retencion_m1_2025,   -- sep–nov 2025
       ty.ordenes / NULLIF(tot_ty.ordenes, 0)             AS peso_en_ordenes_2026,
       ly.ordenes / NULLIF(tot_ly.ordenes, 0)             AS peso_en_ordenes_2025,
       ty.gmv_usd / NULLIF(tot_ty.gmv_usd, 0)             AS peso_en_gmv_2026,
       ly.gmv_usd / NULLIF(tot_ly.gmv_usd, 0)             AS peso_en_gmv_2025
FROM res ty
LEFT JOIN res ly     ON ly.anio = 2025 AND ly.zona = ty.zona AND ly.segmento = ty.segmento
LEFT JOIN res tot_ty ON tot_ty.anio = 2026 AND tot_ty.zona = ty.zona AND tot_ty.segmento = 'Total Rappi'
LEFT JOIN res tot_ly ON tot_ly.anio = 2025 AND tot_ly.zona = ty.zona AND tot_ly.segmento = 'Total Rappi'
WHERE ty.anio = 2026
ORDER BY CASE ty.zona WHEN 'MX total' THEN 0 WHEN 'CDMX' THEN 1 WHEN 'GDL' THEN 2 WHEN 'MTY' THEN 3 ELSE 4 END,
         CASE ty.segmento WHEN 'Total Rappi' THEN 0 WHEN 'Pro pago' THEN 1 WHEN 'Pro sin pago' THEN 2 ELSE 3 END;

-- ---------------------------------------------------------------------
-- PASO 2 · Conversión (PTC > OP) Pro vs no Pro vs total, por ciudad.
-- Últimas 12 semanas contra las mismas semanas del año pasado.
-- Mismas métricas de BUSINESS_REVIEW que usa el Growth Tracker MX.
-- ---------------------------------------------------------------------
WITH br AS (
    SELECT b.DATE, b.METRIC, b.NUM, b.DEN,
           CASE  -- ✅ ajustar con el resultado del PASO 0
               WHEN b.CITY ILIKE ANY ('%mexico%', '%méxico%', '%cdmx%', '%ciudad de m%') THEN 'CDMX'
               WHEN b.CITY ILIKE '%guadalajara%'                                       THEN 'GDL'
               WHEN b.CITY ILIKE '%monterrey%'                                         THEN 'MTY'
               WHEN b.CITY ILIKE ANY ('%merida%', '%mérida%')                          THEN 'MID'
               ELSE 'Resto'
           END AS ciudad,
           IFF(b.DATE >= DATEADD('week', -12, DATE_TRUNC('week', CURRENT_DATE)), 2026, 2025) AS anio
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.BUSINESS_REVIEW b
    WHERE b.COUNTRY = 'MX'
      AND b.TIME_FRAME = 'WEEKLY'
      AND b.METRIC IN ('PTC > OP CVR', 'Pro PTC > OP', 'Non-Pro PTC > OP')
      AND COALESCE(b.CITY, '') <> 'All'   -- sin fila país: se suman microzonas x TIER
      AND (   b.DATE BETWEEN DATEADD('week', -12, DATE_TRUNC('week', CURRENT_DATE)) AND DATEADD('week', -1, DATE_TRUNC('week', CURRENT_DATE))
           OR b.DATE BETWEEN DATEADD('week', -64, DATE_TRUNC('week', CURRENT_DATE)) AND DATEADD('week', -53, DATE_TRUNC('week', CURRENT_DATE)))
),
geo AS (
    SELECT *, ciudad AS zona FROM br
    UNION ALL
    SELECT *, 'MX total' FROM br
)
SELECT zona, METRIC, anio,
       SUM(NUM) / NULLIF(SUM(DEN), 0) AS conversion_ptc_op
FROM geo
WHERE zona IN ('MX total', 'CDMX', 'GDL', 'MTY', 'MID')
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- ---------------------------------------------------------------------
-- PASO 3 · Miembros de pago y churn por ciudad (BUSINESS_REVIEW)
-- Promedio de las últimas 4 semanas contra las mismas 4 del año pasado.
-- ---------------------------------------------------------------------
WITH br AS (
    SELECT b.DATE, b.METRIC, b.NUM, b.DEN,
           CASE
               WHEN b.CITY ILIKE ANY ('%mexico%', '%méxico%', '%cdmx%', '%ciudad de m%') THEN 'CDMX'
               WHEN b.CITY ILIKE '%guadalajara%'                                       THEN 'GDL'
               WHEN b.CITY ILIKE '%monterrey%'                                         THEN 'MTY'
               WHEN b.CITY ILIKE ANY ('%merida%', '%mérida%')                          THEN 'MID'
               ELSE 'Resto'
           END AS ciudad,
           IFF(b.DATE >= DATEADD('week', -4, DATE_TRUNC('week', CURRENT_DATE)), 2026, 2025) AS anio
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.BUSINESS_REVIEW b
    WHERE b.COUNTRY = 'MX'
      AND b.TIME_FRAME = 'WEEKLY'
      AND b.METRIC IN ('Pro Paid Users', 'Pro Paid Churn Rate')
      AND COALESCE(b.CITY, '') <> 'All'
      AND (   b.DATE BETWEEN DATEADD('week', -4, DATE_TRUNC('week', CURRENT_DATE)) AND DATEADD('week', -1, DATE_TRUNC('week', CURRENT_DATE))
           OR b.DATE BETWEEN DATEADD('week', -56, DATE_TRUNC('week', CURRENT_DATE)) AND DATEADD('week', -53, DATE_TRUNC('week', CURRENT_DATE)))
),
geo AS (
    SELECT *, ciudad AS zona FROM br
    UNION ALL
    SELECT *, 'MX total' FROM br
)
SELECT zona, METRIC, anio,
       IFF(METRIC = 'Pro Paid Users',
           SUM(NUM) / COUNT(DISTINCT DATE),        -- miembros de pago promedio por semana
           SUM(NUM) / NULLIF(SUM(DEN), 0)) AS valor -- churn
FROM geo
WHERE zona IN ('MX total', 'CDMX', 'GDL', 'MTY', 'MID')
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- =====================================================================
-- Supuestos / riesgos
-- * La ciudad sale de la microzona de la tienda (STORE_MICROZONE_ID).
--   Un usuario se asigna a la ciudad donde más ordenó en el mes.
-- * GMV en USD: la variación año contra año incluye el tipo de cambio.
--   Si se quiere sin ese efecto, usar en BUSINESS_REVIEW las métricas
--   "Fixed FX" (como hace el Growth Tracker).
-- * Retención M1 de 2026 solo cubre sep y oct (nov necesita dic completo).
-- * PRIME_ACCOUNT_STATUS_DAILY debe tener historia desde sep-2025;
--   si no, el corte Pro del año pasado sale vacío.
-- * El churn de BR por ciudad se suma por microzona; validar contra la
--   fila país del tracker (10–12% en nov-2026).
-- * Consulta pesada (órdenes de 2 años × estatus diario): correr cada
--   PASO por separado.
-- =====================================================================
