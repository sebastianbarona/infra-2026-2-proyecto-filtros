#!/usr/bin/env bash
# Aplica los manifiestos. El Job no va aquí, ese lo lanza correr-lote.sh.
set -eu
# shellcheck source=/dev/null
source "$(dirname "$0")/entorno.sh"
cd "$DIR_NUBE"

kubectl apply -f namespace.yaml
kubectl apply -f configmap.yaml
kubectl apply -f pvc.yaml
kubectl apply -f trabajador-service.yaml
# envsubst cambia ${IMAGEN_TRABAJADOR} por el valor real
# shellcheck disable=SC2016
envsubst '${IMAGEN_TRABAJADOR}' < trabajador-deployment.yaml | kubectl apply -f -
kubectl -n "$NS" rollout status deployment/trabajador --timeout=300s
