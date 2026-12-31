# daily-metrics-team

## Seguimiento semanal del plan de markdown (CDMX)

Cada lunes a las 10:00 AM (hora CDMX) el workflow `markdown-plan.yml` compara el
markdown real de CDMX por marca contra el plan:

- **Meta total:** 13.8 % del GMV la semana del 7-dic-2026 (las metas por semana viven en `METAS_SEMANALES` de `scripts/markdown_plan.py`).
- **Meta por marca:** regresar a su markdown histórico promedio de sep–oct 2026.
- **Fuera del plan:** Potzolcalli y Sushi Roll.
- **Turbo:** se reporta, pero su markdown no se homologa (sin meta por marca).

Resultado: `markdown_plan.json` (para el dashboard) y `markdown_plan.md` (resumen legible en GitHub).

**Configuración (una sola vez):**
1. En la hoja de Google Sheets, crea una pestaña "Markdown Plan" con la conexión Data Warehouse y pega `sql/markdown_cdmx_marca_semanal.sql`. Prográmala para que se actualice a las 9 AM.
2. Copia el `gid` de esa pestaña (está en la URL) y guárdalo en GitHub como variable del repo `GID_MARKDOWN` (Settings → Secrets and variables → Actions → Variables).

Mientras `GID_MARKDOWN` no exista, el workflow termina sin error y no cambia nada.

Para correrlo a mano con un CSV exportado de Snowflake:

```bash
python scripts/markdown_plan.py --csv salida_query.csv [--semana 2026-12-07]
```
