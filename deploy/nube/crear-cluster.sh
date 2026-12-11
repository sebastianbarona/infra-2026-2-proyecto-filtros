#!/usr/bin/env bash
# Crea el repositorio de imágenes y el clúster de GKE.
set -eu
# shellcheck source=/dev/null
source "$(dirname "$0")/entorno.sh"
TIPO_MAQUINA="${TIPO_MAQUINA:-e2-standard-4}"
NODOS="${NODOS:-3}"

gcloud services enable container.googleapis.com artifactregistry.googleapis.com --project "$PROYECTO"

# el repositorio solo se crea si todavía no existe
gcloud artifacts repositories describe "$REPO_AR" --location "$REGION" --project "$PROYECTO" >/dev/null 2>&1 ||
  gcloud artifacts repositories create "$REPO_AR" --repository-format=docker \
    --location "$REGION" --project "$PROYECTO"

gcloud container clusters create "$CLUSTER" --project "$PROYECTO" --zone "$ZONA" \
  --num-nodes "$NODOS" --machine-type "$TIPO_MAQUINA" --disk-size 50

# guardo la hora para sacar después cuántas horas estuvo prendido
echo "creado   $(date -u +%FT%TZ)  $CLUSTER  $NODOS x $TIPO_MAQUINA" >> "$DIR_MEDICIONES/nube-horas.txt"

gcloud container clusters get-credentials "$CLUSTER" --zone "$ZONA" --project "$PROYECTO"
