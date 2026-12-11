#!/usr/bin/env bash
# Apaga todo y guarda la evidencia en mediciones/evidencia-apagado.txt
set -eu
# shellcheck source=/dev/null
source "$(dirname "$0")/entorno.sh"
evidencia="$DIR_MEDICIONES/evidencia-apagado.txt"

# primero el namespace para que se borre también el disco del PVC
kubectl delete namespace "$NS" --ignore-not-found || true
gcloud container clusters delete "$CLUSTER" --zone "$ZONA" --project "$PROYECTO"

echo "apagado  $(date -u +%FT%TZ)  $CLUSTER" >> "$DIR_MEDICIONES/nube-horas.txt"

# si alguna lista sale con algo, todavía está gastando
{
  echo "# $(date -u +%FT%TZ)  proyecto $PROYECTO"
  echo "## clusteres";    gcloud container clusters list --project "$PROYECTO"
  echo "## discos";       gcloud compute disks list --project "$PROYECTO"
  echo "## balanceadores"; gcloud compute forwarding-rules list --project "$PROYECTO"
  echo "## ips";          gcloud compute addresses list --project "$PROYECTO"
  echo "## instancias";   gcloud compute instances list --project "$PROYECTO"
} 2>&1 | tee -a "$evidencia"
