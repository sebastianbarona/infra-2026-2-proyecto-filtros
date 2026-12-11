#!/usr/bin/env bash
# Corre el lote una vez e imprime los segundos que midió el despachador.
set -eu
# shellcheck source=/dev/null
source "$(dirname "$0")/entorno.sh"
cd "$DIR_NUBE"

# cuántas réplicas tiene el trabajador ahora, para ponerlo en el Job
REPLICAS=$(kubectl -n "$NS" get deployment trabajador -o jsonpath='{.spec.replicas}')
export REPLICAS

# un Job no se puede volver a correr, hay que borrarlo y crearlo otra vez
kubectl -n "$NS" delete job despachador --ignore-not-found >&2
# shellcheck disable=SC2016
envsubst '${IMAGEN_DESPACHADOR} ${REPLICAS}' < despachador-job.yaml | kubectl apply -f - >&2

# espero hasta 20 minutos a que termine
for _ in $(seq 1 400); do
  ok=$(kubectl -n "$NS" get job despachador -o jsonpath='{.status.succeeded}')
  mal=$(kubectl -n "$NS" get job despachador -o jsonpath='{.status.failed}')
  [[ "${ok:-0}" -ge 1 ]] && break
  if [[ "${mal:-0}" -ge 1 ]]; then
    kubectl -n "$NS" logs job/despachador --tail=50 >&2
    echo "el lote falló" >&2
    exit 1
  fi
  sleep 3
done

# despachar.py imprime "64 imagenes en 3.21 s"; de ahí saco los segundos
kubectl -n "$NS" logs job/despachador | sed -n 's/^[0-9]* imagenes en \([0-9.]*\) s$/\1/p'
