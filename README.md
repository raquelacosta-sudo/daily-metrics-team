# Monitor KPIs del equipo (daily-metrics-team)

Tablero web que muestra, día a día, cómo van las métricas del equipo de KAMs de Rappi MX
(órdenes, GMV, conversión, cancelaciones, etc.) y qué marcas están cayendo.

Se actualiza solo todos los días. No hace falta instalar nada para verlo: basta con abrir la página.

---

## 1. Qué hay en el repositorio

| Archivo | Para qué sirve |
|---|---|
| `index.html` | El tablero. Es una sola página con todo el diseño y la lógica. Lee los datos de `monitor_data.json` y dibuja las gráficas con Chart.js. |
| `monitor_data.json` | Los datos que muestra el tablero. **No se edita a mano**: lo genera el script cada día. |
| `scripts/update_data.py` | Script en Python que descarga los datos de Google Sheets, los limpia y escribe `monitor_data.json`. |
| `scripts/requirements.txt` | Librerías que necesita el script (`google-auth` y `requests`). |
| `.github/workflows/update-dashboard.yml` | La tarea automática de GitHub que corre el script cada día y guarda el resultado en el repositorio. |

---

## 2. Cómo funciona, en pocas palabras

```
Data warehouse     ──►  Google Sheets  ──►  update_data.py  ──►  monitor_data.json  ──►  index.html
  (vía Aleph)           (se refresca       (GitHub Actions,     (se guarda en el       (el tablero
                         ~9:00 AM CDMX)     ~10:00 AM CDMX)       repositorio)           lo lee)
```

1. Una hoja de Google Sheets se llena cada mañana (alrededor de las 9:00 AM, hora CDMX) con una consulta conectada al data warehouse.
2. A las 10:00 AM CDMX (16:00 UTC), GitHub corre el workflow **"📊 Actualizar Dashboard Diario"**.
3. El workflow ejecuta `scripts/update_data.py`, que descarga dos pestañas de la hoja como CSV y arma `monitor_data.json`.
4. Si los datos cambiaron, el workflow hace un commit automático con el mensaje `data: auto-update AAAA-MM-DD`.
5. El tablero (`index.html`) carga `monitor_data.json` cada vez que alguien abre la página.

> GitHub a veces corre las tareas programadas con retraso (minutos u horas). Si a media mañana no ves el commit del día, espera un rato o córrelo a mano (ver sección 5).

---

## 3. De dónde salen los datos

El script lee **una sola hoja de Google Sheets** (su ID está en `scripts/update_data.py`, en la variable `SHEET_ID`). De esa hoja usa dos pestañas:

| Pestaña (GID) | Contenido | Se usa para |
|---|---|---|
| `428953227` — **Daily KPIs** | Una fila por día (desde enero 2024) con el total del equipo. La tabla empieza en la fila cuya primera columna dice `FECHA`. | Pestañas WTD, MTD y Tendencias |
| `1492498804` — **WTD Brands** | Una fila por marca, con su KAM y la comparación semana actual vs. semana anterior. La tabla empieza en la fila cuya primera columna dice `KAM_NOMBRE`. | Alertas por marca y Pareto |

Columnas que el script espera encontrar:

- **Daily KPIs:** `FECHA`, `ORDERS`, `GMV_MXN`, `SALES_USD`, `AOV_MXN`, `MKD_PCT_GMV`, `MKD_PRIME_MXN`, `TOTAL_RAPPI_SPEND_MXN`, `TRAFFIC_SS`, `CVR_PCT`, `REVENUE_MXN`, `BURN_RAPPI_MXN`, `COMMISSION_PCT`, `AVAILABILITY_PCT`, `CANCEL_RATE_PCT`, `DEFECT_RATE_PCT`, `TIENDAS_CON_VENTA`.
- **WTD Brands:** `KAM_NOMBRE`, `KAM_EMAIL`, `BRAND_NAME`, `GMV_CURR`, `GMV_PREV`, `GMV_DELTA_PCT`, `ORDERS_CURR`, `ORDERS_PREV`, `ORDERS_DELTA_PCT`, `CANCEL_CURR_PCT`, `DEFECT_CURR_PCT`.

Si alguien cambia el nombre de una columna o de la primera celda de la tabla en la hoja, el script dejará de encontrar los datos. Es lo primero que hay que revisar cuando algo falla.

### Qué contiene `monitor_data.json`

```json
{
  "meta":   { "updated": "...", "wtd_curr": [...], "wtd_prev": [...], "mtd_curr": [...], "mtd_prev": [...], "t90_start": "...", "t90_end": "...", "pareto_brands": 184 },
  "daily":  [ { "FECHA": "2024-01-01", "ORDERS": ..., "GMV_MXN": ..., ... } ],
  "wtd":    [ { "KAM_NOMBRE": "...", "BRAND_NAME": "...", "GMV_CURR": ..., ... } ],
  "pareto": [ { "BRAND_NAME": "...", "GMV_MXN": ..., ... } ]
}
```

- `meta`: fecha del último dato y los rangos de fechas de cada periodo.
- `daily`: la serie diaria del equipo.
- `wtd`: las marcas con su comparación semanal.
- `pareto`: las mismas marcas de `wtd`, con los campos renombrados (ver "Cosas a saber").

---

## 4. Qué muestra cada pestaña del tablero

| Pestaña | Qué ves |
|---|---|
| ⚡ **WTD Equipo** | Semana actual (lunes a sábado) vs. semana anterior. Tarjetas con cada KPI y gráficas día por día de órdenes, GMV, CVR y cancelaciones. |
| 📅 **MTD Equipo** | Mes en curso vs. el mismo periodo del mes anterior, con GMV y órdenes acumuladas. |
| 🔔 **Alertas por Marca** | Tabla de marcas con su variación de GMV y órdenes. Se puede filtrar por KAM y ordenar por columna. |
| 📈 **Tendencias 90d** | Últimos 90 días de cada métrica, con promedio móvil de 7 días (MA7). |
| 🎯 **Pareto por KAM** | Para cada KAM, cuántas marcas suman el 80% de su GMV. |

**Colores de alerta:**

- 🔴 Caída crítica: más de 15%.
- 🟠 Caída moderada: entre 5% y 15%.
- 🟢 Estable o mejorando.

En métricas donde "subir es malo" (Cancel Rate, Defect Rate, MKD %) la lógica se invierte. Los umbrales de cada métrica están en la lista `METRICS` dentro de `index.html`.

---

## 5. Cómo correrlo

### Ver el tablero

- **En línea:** el repositorio tiene GitHub Pages activado, así que el tablero debería verse en `https://raquelacosta-sudo.github.io/daily-metrics-team/` (la dirección exacta está en **Settings → Pages**).
- **En tu computadora:** abrir `index.html` con doble clic **no funciona**, porque el navegador bloquea la lectura de `monitor_data.json`. Levanta un servidor sencillo desde la carpeta del repositorio:

  ```bash
  python3 -m http.server 8000
  ```

  y abre `http://localhost:8000` en el navegador.

### Actualizar los datos a mano

**Desde GitHub (lo más fácil):** pestaña **Actions** → "📊 Actualizar Dashboard Diario" → **Run workflow**. Puedes escribir un motivo (opcional).

**Desde tu computadora:**

```bash
pip install -r scripts/requirements.txt
python scripts/update_data.py
```

Esto reescribe `monitor_data.json`. Si quieres que se vea en línea, haz commit y push del archivo.

### Acceso a la hoja de Google

El script funciona de dos formas:

1. **Hoja pública** ("Cualquier persona con el enlace puede ver"): no necesita nada más.
2. **Hoja privada:** hay que definir la variable de entorno `GOOGLE_CREDENTIALS` con el JSON de una cuenta de servicio de Google que tenga permiso de lectura sobre la hoja.
   - En GitHub, ese valor vive como secreto del repositorio: **Settings → Secrets and variables → Actions → `GOOGLE_CREDENTIALS`**.
   - Nunca pegues ese JSON en el código ni lo subas al repositorio.

---

## 6. Si algo falla

| Síntoma | Causa probable | Qué hacer |
|---|---|---|
| El tablero muestra "X días sin actualizar" | El workflow no corrió o falló | Revisa la pestaña **Actions** y abre la última ejecución. |
| El workflow dice `ERROR 401 – La hoja NO es pública` | La hoja se volvió privada y no hay credenciales | Vuelve a compartir la hoja como pública o configura el secreto `GOOGLE_CREDENTIALS`. |
| El workflow dice `Sin datos en Daily` o `Sin datos en WTD` | Cambió la estructura de la hoja (columna `FECHA` o `KAM_NOMBRE` movida o renombrada), o la hoja quedó vacía | Revisa la hoja y que la consulta de la mañana haya corrido. |
| "Sin cambios en monitor_data.json" | La hoja no se actualizó ese día | Revisa que la consulta que alimenta la hoja siga programada. |
| La página dice "Error cargando datos" | Se abrió `index.html` sin servidor, o falta `monitor_data.json` | Usa `python3 -m http.server` o la dirección de GitHub Pages. |

---

## 7. Cosas a saber (detalles conocidos)

- **"MTD" en Alertas y Pareto usa datos semanales.** La hoja solo trae comparación por marca de la semana (WTD). El script copia esas mismas marcas a `pareto`, así que el botón **MTD** de Alertas por Marca y la pestaña Pareto muestran cifras de la semana, no del mes.
- **La tarjeta "Tiendas c/venta" puede salir en cero.** El tablero busca la columna `TIENDAS_CON_VENTA`, pero el script la guarda como `STORES_WITH_SALES`. Para arreglarlo, basta con usar el mismo nombre en los dos lados.
- **Etiquetas fijas en MTD.** Los subtítulos de las gráficas acumuladas dicen "May vs Abr" aunque los datos sí corresponden al mes actual.
- **`BOOKINGS` siempre vale 0.** Es un campo reservado que hoy no se llena.
- **El repositorio es público.** `monitor_data.json` incluye nombres y correos de KAMs y cifras de marcas. Tenlo en cuenta antes de compartir el enlace o si se decide hacerlo privado (en ese caso, GitHub Pages puede requerir otro plan).

---

## 8. Checklist para quien recibe el tablero

- [ ] Confirmar que tienes acceso de edición a la hoja de Google Sheets que usa el script.
- [ ] Confirmar quién es dueño de la consulta que llena la hoja cada mañana y que siga programada.
- [ ] Revisar que tienes permisos de administrador en este repositorio (para correr el workflow y ver los secretos).
- [ ] Si la hoja es privada, confirmar que el secreto `GOOGLE_CREDENTIALS` sigue vigente.
- [ ] Revisar la lista de KAMs en la hoja y actualizarla si cambia el equipo.
