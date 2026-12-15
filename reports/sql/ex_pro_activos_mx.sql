-- =====================================================================
-- Ex Pro que siguen pidiendo en Rappi · México
-- Pregunta: ¿cuántos usuarios pagaron Pro en los últimos 12 meses,
--           hoy ya no tienen Pro, pero siguen haciendo pedidos?
-- Para qué: es la lista para "Regresa y te cuesta la mitad".
-- Definiciones (mismas del Growth Tracker MX):
--   * Pro activo = PRIME_ACCOUNT_STATUS_DAILY con CURRENT_STATE en
--     Active / Pending Churn / Payment Error.
--   * Pagó = SUBSCRIPTION_STATUS en Paid / Partial (no cuenta pruebas gratis).
--   * Motivo de salida = último estado que tuvo como Pro:
--     Payment Error -> cobro fallido · Pending Churn -> canceló.
-- =====================================================================

USE ROLE RP_READ_ACCESS_PU_ROLE;

-- ---------------------------------------------------------------------
-- PASO 0 · Revisar frescura y los valores de estado (correr primero)
-- ---------------------------------------------------------------------
SELECT MAX(DATE) AS ULTIMA_FECHA,
       DATEDIFF('day', MAX(DATE), CURRENT_DATE) AS DIAS_DE_ATRASO
FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY
WHERE COUNTRY = 'MX';

SELECT CURRENT_STATE, SUBSCRIPTION_STATUS, COUNT(DISTINCT APPLICATION_USER_ID) AS USUARIOS
FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY
WHERE COUNTRY = 'MX'
  AND DATE = (SELECT MAX(DATE) FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY WHERE COUNTRY = 'MX')
GROUP BY 1, 2
ORDER BY 3 DESC;

-- ---------------------------------------------------------------------
-- PASO 1 · Cuántos ex Pro hay y cuántos siguen pidiendo
-- Corte por motivo de salida y por meses desde que dejaron de pagar.
-- ---------------------------------------------------------------------
WITH hoy AS (
    SELECT MAX(DATE)::DATE AS d
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY
    WHERE COUNTRY = 'MX'
),
pago_12m AS (  -- pagaron Pro al menos un día en los últimos 12 meses
    SELECT p.APPLICATION_USER_ID AS uid,
           MAX(p.DATE)::DATE     AS ultimo_dia_pago
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY p
    CROSS JOIN hoy
    WHERE p.COUNTRY = 'MX'
      AND p.CURRENT_STATE IN ('Active', 'Pending Churn', 'Payment Error')
      AND p.SUBSCRIPTION_STATUS IN ('Paid', 'Partial')
      AND p.DATE >= DATEADD('month', -12, hoy.d)
    GROUP BY 1
),
pro_hoy AS (  -- hoy tienen Pro (pago, prueba o en cobro)
    SELECT DISTINCT p.APPLICATION_USER_ID AS uid
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY p
    CROSS JOIN hoy
    WHERE p.COUNTRY = 'MX'
      AND p.DATE = hoy.d
      AND p.CURRENT_STATE IN ('Active', 'Pending Churn', 'Payment Error')
),
ex_pro AS (  -- ✅ pagaron en los últimos 12 meses y hoy no tienen Pro
    SELECT e.*
    FROM pago_12m e
    LEFT JOIN pro_hoy h ON h.uid = e.uid
    WHERE h.uid IS NULL
),
salida AS (  -- último estado que tuvieron como Pro
    SELECT p.APPLICATION_USER_ID AS uid,
           p.CURRENT_STATE       AS estado_final
    FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY p
    JOIN ex_pro e ON e.uid = p.APPLICATION_USER_ID
    WHERE p.COUNTRY = 'MX'
      AND p.CURRENT_STATE IN ('Active', 'Pending Churn', 'Payment Error')
      AND p.DATE >= DATEADD('month', -13, CURRENT_DATE)
    QUALIFY ROW_NUMBER() OVER (PARTITION BY p.APPLICATION_USER_ID ORDER BY p.DATE DESC) = 1
),
ordenes AS (  -- pedidos de los últimos 90 días
    SELECT o.APPLICATION_USER_ID AS uid,
           COUNT(DISTINCT o.ORDER_ID)                                              AS ordenes_90d,
           COUNT(DISTINCT IFF(o.CLOSED_AT >= DATEADD('day', -30, hoy.d), o.ORDER_ID, NULL)) AS ordenes_30d,
           SUM(IFF(o.CLOSED_AT >= DATEADD('day', -30, hoy.d), o.GMV_USD, 0))       AS gmv_usd_30d,
           MAX(o.CLOSED_AT)::DATE                                                  AS ultima_orden
    FROM RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS o
    CROSS JOIN hoy
    WHERE o.COUNTRY = 'MX'
      AND o.COUNT_TO_GMV = TRUE
      AND o.CLOSED_AT >= DATEADD('day', -90, hoy.d)
      AND o.CLOSED_AT <  DATEADD('day', 1, hoy.d)
    GROUP BY 1
),
base AS (
    SELECT e.uid,
           DATEDIFF('month', e.ultimo_dia_pago, hoy.d) AS meses_fuera,
           CASE s.estado_final
               WHEN 'Payment Error' THEN 'Cobro fallido'
               WHEN 'Pending Churn' THEN 'Canceló'
               ELSE 'Otro'
           END                              AS motivo,
           COALESCE(o.ordenes_90d, 0)       AS ordenes_90d,
           COALESCE(o.ordenes_30d, 0)       AS ordenes_30d,
           COALESCE(o.gmv_usd_30d, 0)       AS gmv_usd_30d
    FROM ex_pro e
    CROSS JOIN hoy
    LEFT JOIN salida  s ON s.uid = e.uid
    LEFT JOIN ordenes o ON o.uid = e.uid
)
SELECT COALESCE(motivo, 'TOTAL')                                   AS motivo,
       CASE WHEN meses_fuera <= 3 THEN '0-3 meses'
            WHEN meses_fuera <= 6 THEN '4-6 meses'
            ELSE '7-12 meses' END                                  AS tiempo_fuera,
       COUNT(*)                                                    AS ex_pro_12m,
       COUNT_IF(ordenes_90d > 0)                                   AS activos_90d,
       COUNT_IF(ordenes_30d > 0)                                   AS activos_30d,
       COUNT_IF(ordenes_30d >= 3)                                  AS activos_30d_3_o_mas,   -- los mejores para win-back
       SUM(ordenes_30d) / NULLIF(COUNT_IF(ordenes_30d > 0), 0)     AS pedidos_30d_por_activo,
       SUM(gmv_usd_30d)                                            AS gmv_usd_30d
FROM base
GROUP BY GROUPING SETS ((motivo, tiempo_fuera), (motivo), ())
ORDER BY motivo, tiempo_fuera;

-- ---------------------------------------------------------------------
-- PASO 2 · Lista para CRM: ex Pro activos en 30 días, con su tier
-- (reusar los CTE del PASO 1 hasta "base" y cambiar el SELECT final)
-- ---------------------------------------------------------------------
-- , tier AS (
--     SELECT v.APPLICATION_USER_ID AS uid, v.TIER
--     FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.VALUE_RISK_SEGMENTS v
--     WHERE v.COUNTRY = 'MX'
--       AND v.WEEK = (SELECT MAX(WEEK) FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.VALUE_RISK_SEGMENTS WHERE COUNTRY = 'MX')
-- )
-- SELECT b.uid, b.motivo, b.meses_fuera, b.ordenes_30d, b.gmv_usd_30d, t.TIER
-- FROM base b
-- LEFT JOIN tier t ON t.uid = b.uid
-- WHERE b.ordenes_30d > 0
-- ORDER BY b.ordenes_30d DESC;

-- =====================================================================
-- Supuestos / riesgos
-- * Si un usuario tiene varias filas el mismo día, cuenta una vez.
-- * "Pending Churn" se toma como cancelación y "Payment Error" como
--   cobro fallido; validar con el equipo de Pro (PASO 0 muestra los valores).
-- * GMV en USD con tipo de cambio corriente.
-- * Fuera de alcance: usuarios que solo tuvieron prueba gratis (no pagaron).
-- * PASO 1 cruza 12 meses de estatus diario: correrlo fuera de horas pico.
-- =====================================================================
