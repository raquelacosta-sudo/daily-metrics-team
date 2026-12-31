#!/usr/bin/env python3
"""
Seguimiento semanal del plan de markdown de CDMX por marca.

Compara el markdown real de cada marca (MKD / GMV) contra su markdown
histórico promedio de sep–oct 2026, y el total de CDMX contra la meta semanal
del plan (13.8 % la semana del 7-dic-2026).

Reglas del plan:
  • Cada marca debe regresar a su markdown histórico promedio sep–oct.
  • Potzolcalli y Sushi Roll quedan fuera del plan (se reportan aparte).
  • En Turbo NO se homologa el markdown: se reporta, pero sin meta por marca.

Fuente: pestaña "Markdown Plan" de la misma hoja de Google Sheets que usa
update_data.py, alimentada con sql/markdown_cdmx_marca_semanal.sql
(conexión Data Warehouse). También acepta un CSV local con --csv.

Uso:
  python scripts/markdown_plan.py                    # lee la hoja (GID_MARKDOWN)
  python scripts/markdown_plan.py --csv datos.csv    # lee un CSV local
  python scripts/markdown_plan.py --semana 2026-12-07

Genera markdown_plan.json (para el dashboard) y markdown_plan.md (resumen legible).
"""

import argparse, csv, io, json, os, sys
from datetime import date, timedelta

from update_data import get_csv, parse_table, _f

# GID de la pestaña "Markdown Plan". Se puede definir aquí o con la variable
# de entorno GID_MARKDOWN (Settings → Secrets and variables → Actions → Variables).
GID_MARKDOWN = os.environ.get("GID_MARKDOWN", "")

ROOT     = os.path.normpath(os.path.join(os.path.dirname(__file__), ".."))
OUT_JSON = os.path.join(ROOT, "markdown_plan.json")
OUT_MD   = os.path.join(ROOT, "markdown_plan.md")

# Meta semanal de markdown total CDMX (% del GMV), por lunes de la semana.
# Agrega aquí las metas de semanas siguientes cuando se definan.
METAS_SEMANALES = {
    "2026-12-07": 13.8,
}

# Marcas fuera del plan (respaldo por si la query no trae la columna EXCLUIDA).
MARCAS_EXCLUIDAS = ("potzolcalli", "sushi roll")

# Margen en puntos porcentuales para considerar que una marca "está en su histórico".
TOLERANCIA_PP = 0.5

# ── Lectura ───────────────────────────────────────────────────────────────────

def _bool(v) -> bool:
    return str(v).strip().lower() in ("true", "1", "t", "yes", "si", "sí")

def _semana(v: str) -> str:
    v = (v or "").strip()
    return v.split(" ")[0] if v else ""

def leer_filas(csv_path: str | None) -> list[dict]:
    if csv_path:
        with open(csv_path, encoding="utf-8-sig") as f:
            texto = f.read()
    else:
        if not GID_MARKDOWN:
            print("ℹ️  GID_MARKDOWN no está configurado: no hay pestaña de markdown que leer.\n"
                  "   Crea la pestaña con sql/markdown_cdmx_marca_semanal.sql y guarda su GID\n"
                  "   como variable GID_MARKDOWN del repo. Nada que actualizar por ahora.")
            sys.exit(0)
        print(f"📥 Descargando Markdown Plan (GID {GID_MARKDOWN})…")
        texto = get_csv(GID_MARKDOWN)
    filas = parse_table(texto, "TIPO")
    print(f"   Markdown: {len(filas)} filas")
    return filas

def normalizar(filas: list[dict]) -> tuple[dict, dict]:
    """Devuelve (base por marca, semanas → marca → datos)."""
    base, semanas = {}, {}
    for r in filas:
        tipo = (r.get("TIPO") or "").strip().upper()
        bid  = (r.get("BRAND_ID") or "").strip()
        if not bid or tipo not in ("BASE", "SEMANA"):
            continue
        nombre = (r.get("BRAND_NAME") or "").strip()
        reg = {
            "BRAND_ID":   bid,
            "BRAND_NAME": nombre,
            "ES_TURBO":   _bool(r.get("ES_TURBO")) or "turbo" in nombre.lower(),
            "EXCLUIDA":   _bool(r.get("EXCLUIDA")) or any(m in nombre.lower() for m in MARCAS_EXCLUIDAS),
            "GMV_USD":    _f(r.get("GMV_USD")) or 0.0,
            "MKD_USD":    _f(r.get("MKD_USD")) or 0.0,
            "ORDERS":     _f(r.get("ORDERS")) or 0.0,
            "MKD_ORDERS": _f(r.get("MKD_ORDERS")) or 0.0,
        }
        if tipo == "BASE":
            base[bid] = reg
        else:
            sem = _semana(r.get("SEMANA"))
            if sem:
                semanas.setdefault(sem, {})[bid] = reg
    return base, semanas

# ── Cálculo ───────────────────────────────────────────────────────────────────

def pct(mkd: float, gmv: float) -> float | None:
    return round(100 * mkd / gmv, 2) if gmv else None

def semana_a_reportar(semanas: dict, forzada: str | None) -> str:
    if forzada:
        if forzada not in semanas:
            print(f"❌ No hay datos para la semana {forzada}. Disponibles: {sorted(semanas)}")
            sys.exit(1)
        return forzada
    hoy = date.today()
    completas = [s for s in semanas if date.fromisoformat(s) + timedelta(days=6) < hoy]
    return max(completas) if completas else max(semanas)

def evaluar_semana(sem: str, marcas: dict, base: dict) -> dict:
    detalle = []
    tot     = {"gmv": 0.0, "mkd": 0.0}
    plan    = {"gmv": 0.0, "mkd": 0.0, "mkd_hist": 0.0}
    fuera   = {"gmv": 0.0, "mkd": 0.0}

    for bid, r in marcas.items():
        b        = base.get(bid)
        mkd_pct  = pct(r["MKD_USD"], r["GMV_USD"])
        hist_pct = pct(b["MKD_USD"], b["GMV_USD"]) if b else None
        tot["gmv"] += r["GMV_USD"]; tot["mkd"] += r["MKD_USD"]

        if r["EXCLUIDA"]:
            estado = "Excluida del plan"
        elif r["ES_TURBO"]:
            estado = "Turbo (sin homologar)"
        elif hist_pct is None:
            estado = "Sin histórico sep–oct"
        elif mkd_pct is not None and mkd_pct > hist_pct + TOLERANCIA_PP:
            estado = "Arriba del histórico"
        else:
            estado = "En su histórico"

        en_plan = estado in ("Arriba del histórico", "En su histórico")
        brecha_pp = round(mkd_pct - hist_pct, 2) if en_plan and mkd_pct is not None else None
        exceso_usd = round(r["MKD_USD"] - r["GMV_USD"] * hist_pct / 100, 2) if en_plan else None

        if en_plan:
            plan["gmv"] += r["GMV_USD"]; plan["mkd"] += r["MKD_USD"]
            plan["mkd_hist"] += r["GMV_USD"] * hist_pct / 100
        else:
            fuera["gmv"] += r["GMV_USD"]; fuera["mkd"] += r["MKD_USD"]

        detalle.append({
            "BRAND_ID":       bid,
            "BRAND_NAME":     r["BRAND_NAME"],
            "ESTADO":         estado,
            "GMV_USD":        round(r["GMV_USD"], 2),
            "MKD_USD":        round(r["MKD_USD"], 2),
            "MKD_PCT":        mkd_pct,
            "MKD_HIST_PCT":   hist_pct,
            "BRECHA_PP":      brecha_pp,
            "EXCESO_MKD_USD": exceso_usd,
        })

    detalle.sort(key=lambda d: (d["EXCESO_MKD_USD"] is None, -(d["EXCESO_MKD_USD"] or 0)))

    meta = METAS_SEMANALES.get(sem)
    real = pct(tot["mkd"], tot["gmv"])
    # Markdown total que tendría CDMX si todas las marcas del plan estuvieran en su histórico
    proyectado = pct(plan["mkd_hist"] + fuera["mkd"], tot["gmv"])
    conteo = {}
    for d in detalle:
        conteo[d["ESTADO"]] = conteo.get(d["ESTADO"], 0) + 1

    return {
        "semana":                  sem,
        "meta_pct":                meta,
        "mkd_real_pct":            real,
        "brecha_vs_meta_pp":       round(real - meta, 2) if meta is not None and real is not None else None,
        "mkd_marcas_plan_pct":     pct(plan["mkd"], plan["gmv"]),
        "mkd_hist_marcas_plan_pct": pct(plan["mkd_hist"], plan["gmv"]),
        "mkd_fuera_plan_pct":      pct(fuera["mkd"], fuera["gmv"]),
        "mkd_si_todas_en_hist_pct": proyectado,
        "exceso_mkd_usd":          round(plan["mkd"] - plan["mkd_hist"], 2),
        "gmv_usd":                 round(tot["gmv"], 2),
        "mkd_usd":                 round(tot["mkd"], 2),
        "marcas_por_estado":       conteo,
        "marcas":                  detalle,
    }

# ── Salidas ───────────────────────────────────────────────────────────────────

def _fmt(v, suf="%"):
    return "–" if v is None else f"{v:,.2f}{suf}"

def resumen_md(rep: dict, historia: list[dict]) -> str:
    l = [f"# Plan de markdown CDMX – semana del {rep['semana']}", ""]
    l.append(f"- **Markdown real CDMX:** {_fmt(rep['mkd_real_pct'])}")
    l.append(f"- **Meta del plan:** {_fmt(rep['meta_pct'])}"
             + (f" (brecha {rep['brecha_vs_meta_pp']:+.2f} pp)" if rep['brecha_vs_meta_pp'] is not None else " (sin meta definida para esta semana)"))
    l.append(f"- **Marcas del plan:** {_fmt(rep['mkd_marcas_plan_pct'])} real vs {_fmt(rep['mkd_hist_marcas_plan_pct'])} histórico sep–oct")
    l.append(f"- **Si todas regresan a su histórico, CDMX quedaría en:** {_fmt(rep['mkd_si_todas_en_hist_pct'])}")
    l.append(f"- **Markdown de más vs histórico:** {_fmt(rep['exceso_mkd_usd'], ' USD')}")
    l.append(f"- **Fuera del plan (Turbo + excluidas):** {_fmt(rep['mkd_fuera_plan_pct'])}")
    l.append("- **Marcas por estado:** " + ", ".join(f"{k}: {v}" for k, v in sorted(rep["marcas_por_estado"].items())))
    l += ["", "## Marcas con más markdown de más", "",
          "| Marca | Real | Histórico | Brecha | Exceso USD |", "|---|---:|---:|---:|---:|"]
    for d in [m for m in rep["marcas"] if m["ESTADO"] == "Arriba del histórico"][:15]:
        l.append(f"| {d['BRAND_NAME']} | {_fmt(d['MKD_PCT'])} | {_fmt(d['MKD_HIST_PCT'])} | "
                 f"{d['BRECHA_PP']:+.2f} pp | {d['EXCESO_MKD_USD']:,.0f} |")
    l += ["", "## Evolución semanal", "", "| Semana | Real | Meta | Marcas plan | Si todas en histórico |",
          "|---|---:|---:|---:|---:|"]
    for h in historia:
        l.append(f"| {h['semana']} | {_fmt(h['mkd_real_pct'])} | {_fmt(h['meta_pct'])} | "
                 f"{_fmt(h['mkd_marcas_plan_pct'])} | {_fmt(h['mkd_si_todas_en_hist_pct'])} |")
    l += ["", "_Markdown % = MKD / GMV (USD). Histórico = promedio sep–oct 2026 por marca. "
          "Potzolcalli y Sushi Roll fuera del plan; Turbo sin homologar._", ""]
    return "\n".join(l)

# ── Main ──────────────────────────────────────────────────────────────────────

def main():
    ap = argparse.ArgumentParser(description="Seguimiento semanal del plan de markdown CDMX")
    ap.add_argument("--csv", help="CSV local con la salida de sql/markdown_cdmx_marca_semanal.sql")
    ap.add_argument("--semana", help="Lunes de la semana a reportar (AAAA-MM-DD)")
    args = ap.parse_args()

    base, semanas = normalizar(leer_filas(args.csv))
    if not base or not semanas:
        print("❌ Faltan datos: se necesitan filas BASE (sep–oct) y SEMANA.")
        sys.exit(1)

    sem      = semana_a_reportar(semanas, args.semana)
    reporte  = evaluar_semana(sem, semanas[sem], base)
    historia = [{k: v for k, v in evaluar_semana(s, semanas[s], base).items() if k != "marcas"}
                for s in sorted(semanas)]

    salida = {"meta": {"actualizado": date.today().isoformat(), "semana_reportada": sem,
                       "periodo_historico": ["2026-09-01", "2026-10-31"],
                       "tolerancia_pp": TOLERANCIA_PP},
              "reporte": reporte, "historia": historia}

    with open(OUT_JSON, "w", encoding="utf-8") as f:
        json.dump(salida, f, ensure_ascii=False, separators=(",", ":"))
    with open(OUT_MD, "w", encoding="utf-8") as f:
        f.write(resumen_md(reporte, historia))

    print(f"✅ {OUT_JSON} y {OUT_MD} actualizados")
    print(f"   Semana          : {sem}")
    print(f"   Markdown real   : {_fmt(reporte['mkd_real_pct'])}  (meta {_fmt(reporte['meta_pct'])})")
    print(f"   Si todas en hist: {_fmt(reporte['mkd_si_todas_en_hist_pct'])}")
    print(f"   Marcas          : {reporte['marcas_por_estado']}")

if __name__ == "__main__":
    main()
