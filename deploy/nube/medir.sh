#!/usr/bin/env bash
# Uso: ./medir.sh REPLICAS [REPETICIONES]
# Ejemplo: ./medir.sh 3 3
# Guarda los resultados en mediciones/nube.csv
set -eu
# shellcheck source=/dev/null
source "$(dirname "$0")/entorno.sh"
replicas="${1:?uso: $0 REPLICAS [REPETICIONES]}"
repeticiones="${2:-3}"
csv="$DIR_MEDICIONES/nube.csv"

[[ -f "$csv" ]] || echo "replicas,repeticion,segundos,imagenes_por_segundo" > "$csv"

kubectl -n "$NS" scale deployment/trabajador --replicas="$replicas"
kubectl -n "$NS" rollout status deployment/trabajador --timeout=300s

# la primera corrida no se anota: genera las imágenes del lote y baja la imagen a los nodos
"$DIR_NUBE/correr-lote.sh" > /dev/null

for i in $(seq 1 "$repeticiones"); do
  seg=$("$DIR_NUBE/correr-lote.sh")
  tput=$(awk -v n="$IMAGENES" -v s="$seg" 'BEGIN { printf "%.3f", n / s }')
  echo "$replicas,$i,$seg,$tput" | tee -a "$csv"
done
