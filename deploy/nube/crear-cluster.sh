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

# la organización no deja que las máquinas tengan IP externa, así que los nodos
# son privados; para que puedan bajar las imágenes de Artifact Registry la
# subred necesita Private Google Access
gcloud compute networks subnets update default --region "$REGION" \
  --enable-private-ip-google-access --project "$PROYECTO"

# con el acceso por DNS, quien puede entrar al clúster lo decide un permiso de
# Google (container.clusters.connect) y no una lista de direcciones IP
gcloud container clusters create "$CLUSTER" --project "$PROYECTO" --zone "$ZONA" \
  --num-nodes "$NODOS" --machine-type "$TIPO_MAQUINA" --disk-size 50 \
  --enable-ip-alias --enable-private-nodes --enable-dns-access

# guardo la hora para sacar después cuántas horas estuvo prendido
echo "creado   $(date -u +%FT%TZ)  $CLUSTER  $NODOS x $TIPO_MAQUINA" >> "$DIR_MEDICIONES/nube-horas.txt"

gcloud container clusters get-credentials "$CLUSTER" --zone "$ZONA" --project "$PROYECTO" --dns-endpoint
