#!/usr/bin/env bash
# Variables que usan todos los scripts.
# Se leen de config.env; en GitHub Actions vienen del entorno.
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$dir/config.env" ]]; then
  set -a
  # shellcheck source=/dev/null
  . "$dir/config.env"
  set +a
fi

ETIQUETA="${ETIQUETA:-latest}"
IMAGENES="${IMAGENES:-64}"

export NS=filtros
export IMAGEN_TRABAJADOR="${REGION}-docker.pkg.dev/${PROYECTO}/${REPO_AR}/trabajador:${ETIQUETA}"
export IMAGEN_DESPACHADOR="${REGION}-docker.pkg.dev/${PROYECTO}/${REPO_AR}/despachador:${ETIQUETA}"
export DIR_NUBE="$dir"
export DIR_MEDICIONES="$dir/../../mediciones"
