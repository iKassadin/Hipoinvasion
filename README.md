# SLiM 5.2 — Hipopótamos invasores en Colombia (manuscrito + scripts)

Este repositorio contiene el manuscrito (LaTeX) y los scripts utilizados para generar las figuras/tablas del artículo sobre dinámica demográfica y deriva genética en *Hippopotamus amphibius* invasor en Colombia, usando simulaciones forward-in-time con SLiM 5.2 (modelo nonWF + Tree-Sequence Recording).

## Contenido

- `articulo.pdf`: versión compilada del manuscrito.
- `articulo.tex`: fuente LaTeX del manuscrito.
- `figures/`: figuras y tablas (salidas) usadas por el manuscrito.
- `scripts/`: scripts para procesar resultados y generar figuras (R/Python).
- `slim/`: scripts SLiM de los escenarios (baseline, metapoblación, pulso de control, extracción, y un escenario genético exploratorio).
- `runners/`: scripts auxiliares para ejecución por lotes/paralelización (según el entorno local).

## Nota sobre resultados

Las figuras/tablas incluidas fueron generadas a partir de salidas de simulación (TSV) producidas en el proyecto original. En este repositorio se publica el material del artículo (manuscrito + scripts + salidas resumidas) para facilitar revisión y reutilización.
