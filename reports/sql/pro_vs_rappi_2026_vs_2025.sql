-- =====================================================================
-- Pro vs Rappi México · 2026 contra 2025, mes a mes (ene–nov)
-- Alimenta la pestaña "Pro vs Rappi 2026 vs 2025" del plan Pro México.
--
-- Qué sale (un solo resultado largo, fácil de graficar):
--   zona      : 'MX total' + top 5 ciudades por órdenes 2026
--   segmento  : 'Total Rappi' / 'Pro pago' / 'No Pro'
--   tipo_zona : 'Todas' / 'Wealthy' / 'Non wealthy'
--   mes       : 1..11, con columnas 2025 y 2026 lado a lado
--   métricas  : órdenes, usuarios, nuevos, retenidos, reactivados,
--               churn (ordenó el mes anterior y este no)
--
-- Definiciones (mismas del diagnóstico y del Growth Tracker MX):
--   * Pro pago = PRIME_ACCOUNT_STATUS_DAILY con CURRENT_STATE en
--     Active / Pending Churn / Payment Error ese día y
--     SUBSCRIPTION_STATUS en Paid / Partial.
--   * Un usuario es "Pro pago" en el mes si hizo al menos una orden
--     siendo Pro pago ese día.
--   * Nuevo      = su primera orden (desde ene-2024) cae en ese mes.
--   * Retenido   = ordenó este mes y también el mes anterior.
--   * Reactivado = ordenó este mes, no el anterior, pero sí antes.
--   * Churn      = ordenó el mes anterior y este mes no.
-- =====================================================================

USE ROLE RP_READ_ACCESS_PU_ROLE;

-- ---------------------------------------------------------------------
-- PASO 0 · Frescura y nombres de ciudad (correr primero)
-- ---------------------------------------------------------------------
SELECT MAX(CLOSED_AT) AS ultima_orden,
       DATEDIFF('day', MAX(CLOSED_AT), CURRENT_DATE) AS dias_de_atraso
FROM RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS
WHERE COUNTRY = 'MX' AND COUNT_TO_GMV = TRUE;

SELECT MIN(DATE) AS primer_dia, MAX(DATE) AS ultimo_dia   -- ✅ debe arrancar antes de ene-2025
FROM RP_GOLD_DB_PROD.GLOBAL_GROWTH.PRIME_ACCOUNT_STATUS_DAILY
WHERE COUNTRY = 'MX';

-- ⚠️ Tabla de zonas Wealthy / Non wealthy: confirmar cuál existe en PROD.
--    La original (SEQ_OPS_ZONES_CLASSIFICATION_Q4_2024) solo aparece como
--    copia _DEV (reportado en #data-analyst-copilot, 25-nov-2026).
--    Preguntar al bigdata-bot: "homólogo phoenix de
--    SEQ_OPS_ZONES_CLASSIFICATION_Q4_2024" y ajustar el CTE zonas_w.

-- ---------------------------------------------------------------------
-- PASO 1 · Serie mensual 2025 vs 2026
-- ---------------------------------------------------------------------
WITH zonas AS (
    SELECT MICROZONE_ID,
           ANY_VALUE(CITY)    AS city,
           ANY_VALUE(ZONE_ID) AS zone_id          -- ✅ validar nombre de columna
    FROM RP_SILVER_DB_PROD.DES_PROD.MICROZONES
    WHERE LEFT(COUNTRY, 2) = 'MX'
    GROUP BY 1
),
zonas_w AS (  -- ⚠️ <TABLA_ZONAS_WEALTHY>: poner aquí la tabla que confirme el bigdata-bot (ver PASO 0)
    SELECT zone_id,
           IFF(wealthy = 1, 'Wealthy', 'Non wealthy') AS tipo_zona
    FROM <TABLA_ZONAS_WEALTHY>
    WHERE country = 'MX'
),
ordenes AS (
    SELECT o.ORDER_ID,
           o.APPLICATION_USER_ID                  AS uid,
           o.CLOSED_AT::DATE                      AS dia,
           DATE_TRUNC('month', o.CLOSED_AT)::DATE AS mes,
           COALESCE(z.city, 'Sin ciudad')         AS ciudad,
           COALESCE(w.tipo_zona, 'Non wealthy')   AS tipo_zona
    FROM RP_GOLD_DB_PROD.DES_PROD.ORDER_DIMENSIONS o
    LEFT JOIN zonas   z ON z.MICROZONE_ID = o.STORE_MICROZONE_ID
    LEFT JOIN zonas_w w ON w.zone_id = z.zone_id
    WHERE o.COUNTRY = 'MX'
      AND o.COUNT_TO_GMV = TRUE
      AND o.CLOSED_AT >= '2024-01-01'              -- historia para "nuevo" y "reactivado"
      AND o.CLOSED_AT <  DATE_TRUNC('month', CURRENT_DATE)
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
usuario_mes AS (  -- un renglón por usuario y mes
    SELECT o.mes, o.uid,
           MAX(IFF(p.uid IS NOT NULL, 1, 0)) AS es_pro,
           MODE(o.ciudad)                    AS ciudad,     -- ciudad donde más ordenó
           MODE(o.tipo_zona)                 AS tipo_zona,
           COUNT(DISTINCT o.ORDER_ID)        AS ordenes
    FROM ordenes o
    LEFT JOIN pro p ON p.uid = o.uid AND p.dia = o.dia
    GROUP BY 1, 2
),
primera AS (
    SELECT uid, MIN(mes) AS primer_mes FROM usuario_mes GROUP BY 1
),
ciclo AS (
    SELECT a.*,
           CASE
               WHEN a.mes = f.primer_mes THEN 'Nuevo'
               WHEN b.uid IS NOT NULL    THEN 'Retenido'
               ELSE 'Reactivado'
           END AS ciclo
    FROM usuario_mes a
    JOIN primera f ON f.uid = a.uid
    LEFT JOIN usuario_mes b ON b.uid = a.uid AND b.mes = DATEADD('month', -1, a.mes)
),
churn AS (  -- ordenó el mes anterior y este no: se cuenta en el mes en que se va
    SELECT DATEADD('month', 1, a.mes) AS mes, a.uid, a.es_pro, a.ciudad, a.tipo_zona
    FROM usuario_mes a
    LEFT JOIN usuario_mes b ON b.uid = a.uid AND b.mes = DATEADD('month', 1, a.mes)
    WHERE b.uid IS NULL
      AND DATEADD('month', 1, a.mes) < DATE_TRUNC('month', CURRENT_DATE)
),
top5 AS (
    SELECT ciudad
    FROM usuario_mes
    WHERE mes >= '2026-01-01'
    GROUP BY 1
    ORDER BY SUM(ordenes) DESC
    LIMIT 5
),
base AS (
    SELECT mes, uid, es_pro, ciudad, tipo_zona, ordenes, ciclo, 0 AS churn FROM ciclo
    UNION ALL
    SELECT mes, uid, es_pro, ciudad, tipo_zona, 0, NULL, 1 FROM churn
),
-- cada renglón cuenta en: (su segmento + Total) × (su ciudad + MX total) × (su tipo de zona + Todas)
seg AS (
    SELECT b.*, 'Total Rappi' AS segmento FROM base b WHERE b.mes >= '2025-01-01'
    UNION ALL
    SELECT b.*, IFF(b.es_pro = 1, 'Pro pago', 'No Pro') FROM base b WHERE b.mes >= '2025-01-01'
),
geo AS (
    SELECT s.*, 'MX total' AS zona FROM seg s
    UNION ALL
    SELECT s.*, s.ciudad FROM seg s WHERE s.ciudad IN (SELECT ciudad FROM top5)
),
exp AS (
    SELECT g.*, 'Todas' AS tz FROM geo g
    UNION ALL
    SELECT g.*, g.tipo_zona FROM geo g
),
res AS (
    SELECT zona, segmento, tz AS tipo_zona,
           YEAR(mes) AS anio, MONTH(mes) AS mes,
           SUM(ordenes)                                    AS ordenes,
           COUNT(DISTINCT IFF(churn = 0, uid, NULL))       AS usuarios,
           COUNT(DISTINCT IFF(ciclo = 'Nuevo', uid, NULL))      AS nuevos,
           COUNT(DISTINCT IFF(ciclo = 'Retenido', uid, NULL))   AS retenidos,
           COUNT(DISTINCT IFF(ciclo = 'Reactivado', uid, NULL)) AS reactivados,
           COUNT(DISTINCT IFF(churn = 1, uid, NULL))       AS churn_usuarios
    FROM exp
    GROUP BY 1, 2, 3, 4, 5
)
SELECT a.zona, a.segmento, a.tipo_zona, a.mes,
       l.ordenes        AS ordenes_2025,      a.ordenes        AS ordenes_2026,
       l.usuarios       AS usuarios_2025,     a.usuarios       AS usuarios_2026,
       l.nuevos         AS nuevos_2025,       a.nuevos         AS nuevos_2026,
       l.retenidos      AS retenidos_2025,    a.retenidos      AS retenidos_2026,
       l.reactivados    AS reactivados_2025,  a.reactivados    AS reactivados_2026,
       l.churn_usuarios AS churn_2025,        a.churn_usuarios AS churn_2026,
       a.ordenes  / NULLIF(l.ordenes, 0)  - 1 AS ordenes_yoy,
       a.usuarios / NULLIF(l.usuarios, 0) - 1 AS usuarios_yoy
FROM res a
LEFT JOIN res l
  ON l.zona = a.zona AND l.segmento = a.segmento AND l.tipo_zona = a.tipo_zona
 AND l.mes = a.mes AND l.anio = 2025
WHERE a.anio = 2026
ORDER BY 1, 2, 3, 4;

-- =====================================================================
-- Supuestos / riesgos
-- * Consulta pesada (órdenes 2024–2026 × estatus Pro diario). Si tarda,
--   correrla primero solo para 'MX total' (quitar la segunda parte de geo).
-- * Mientras no exista <TABLA_ZONAS_WEALTHY>, borrar el CTE zonas_w y su
--   LEFT JOIN: todo saldrá como 'Non wealthy' y solo sirve 'Todas'.
-- * "Nuevo" usa órdenes desde ene-2024: alguien que pidió por última vez
--   antes de 2024 cuenta como nuevo, no como reactivado.
-- * La ciudad sale de la microzona de la tienda; un usuario se asigna a la
--   ciudad y tipo de zona donde más ordenó en el mes.
-- * Wealthy / Non wealthy depende de una tabla que hoy no está confirmada
--   en PROD (ver PASO 0). Sin ella, todo cae en "Non wealthy".
-- * Las cifras de nov-2026 pueden moverse unos días por cierres tardíos.
-- =====================================================================
