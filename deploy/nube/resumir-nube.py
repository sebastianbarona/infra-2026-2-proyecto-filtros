#!/usr/bin/env python3
# Lee mediciones/nube.csv y escribe la tabla de throughput en Markdown.
# Uso: python3 deploy/nube/resumir-nube.py [lote]    (lote = imágenes por corrida, 64 por defecto)
import csv
import statistics
import sys
from pathlib import Path

lote = int(sys.argv[1]) if len(sys.argv) > 1 else 64
ruta = Path(__file__).resolve().parent.parent.parent / "mediciones" / "nube.csv"

# agrupo los segundos de cada corrida por número de réplicas
tiempos = {}
with open(ruta, newline="", encoding="utf-8") as f:
    for fila in csv.DictReader(f):
        tiempos.setdefault(int(fila["replicas"]), []).append(float(fila["segundos"]))

if 1 not in tiempos:
    sys.exit("hace falta medir con 1 réplica para calcular el speedup")

base = statistics.median(tiempos[1])  # mediana con 1 réplica

print("| Réplicas | Corridas | Mediana [s] | Imágenes/s | Speedup | Eficiencia |")
print("|---:|---:|---:|---:|---:|---:|")
for n in sorted(tiempos):
    mediana = statistics.median(tiempos[n])
    speedup = base / mediana
    print(f"| {n} | {len(tiempos[n])} | {mediana:.2f} | {lote / mediana:.1f} | {speedup:.2f} | {speedup / n:.2f} |")
