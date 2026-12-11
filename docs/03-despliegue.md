# Despliegue

## 1. Servicio local con Docker y Compose

### Imágenes

**Trabajador (`trabajador/Dockerfile`), multi-stage:**
1. Etapa `compilar`: parte de `python:3.12-slim`, instala `g++` y `make` y compila el motor con `-fopenmp`.
2. Etapa final: parte de `python:3.12-slim` limpia, instala solo `libgomp1` (la biblioteca de OpenMP en tiempo de ejecución), Flask y gunicorn, y copia el binario `motor` desde la etapa anterior.

Así el compilador no queda en la imagen final, que pesa menos y tiene menos superficie de ataque. Las dos etapas usan la misma base para que el binario sea compatible con la `glibc` donde se ejecuta.

**Despachador (`despachador/Dockerfile`):** usa el mismo patrón, pero solo copia el binario `generar`, que se usa para crear el lote. El despachador no necesita dependencias de `pip`.

**`.dockerignore`** excluye `.venv`, `.git` y los binarios compilados en la máquina local. Si se copiaran, `make` los daría por actualizados y la imagen terminaría con un binario compilado para otra `glibc`.

### Compose (`deploy/local/docker-compose.yml`)

| Servicio | Detalle |
|---|---|
| `trabajador` | Sin `ports` ni `container_name`, para poder escalarlo con `--scale`. `OMP_NUM_THREADS=2`. `healthcheck` contra `/readyz`. |
| `despachador` | `depends_on` con `condition: service_healthy`, para que no empiece antes de que el trabajador esté listo. Monta el volumen `lote` en `/datos` y la carpeta `mediciones/` del repositorio en `/mediciones`. |
| volumen `lote` | Volumen con nombre, montado **solo en el despachador**. Guarda `entrada/` (las 64 imágenes generadas la primera vez) y `salida/`. |

Las réplicas del trabajador se encuentran por el DNS interno de Compose. El nombre `trabajador` resuelve a todas, así que el despachador no necesita saber cuántas hay.

### Cómo correrlo

```bash
cd deploy/local
docker compose up --build --exit-code-from despachador
```

### Medición de throughput

Lote de 64 imágenes de 1024x1024, concurrencia 8 en el despachador, 3 repeticiones por caso:

```bash
cd deploy/local
for n in 1 4; do
  TRABAJADORES=$n docker compose up -d --wait --scale trabajador=$n trabajador
  for r in 1 2 3; do
    TRABAJADORES=$n docker compose run --rm --no-deps despachador
  done
done
docker compose down
```

`--no-deps` es necesario: sin esa opción, `compose run` reajusta el servicio dependiente a una sola réplica y la medición con 4 trabajadores queda falsa.

Resultados en `mediciones/servicio.csv` (cadena `gris,caja`, preliminar):

| Trabajadores | Corridas (s) | Mediana (s) | Imágenes/s |
|---|---|---|---|
| 1 | 4.08, 2.09, 2.06 | 2.09 | 30.6 |
| 4 | 1.35, 1.85, 1.84 | 1.84 | 34.8 |

La primera corrida con 1 trabajador incluye el arranque en frío. Con `gris,caja` el cómputo por imagen es mínimo y el tiempo lo domina la transferencia de 3 MB por imagen, la escritura de archivos temporales y el arranque del proceso `motor`. Por eso 4 trabajadores mejoran poco: el cuello de botella no es la CPU. Además, todos los contenedores comparten los mismos núcleos de la máquina.

## 2. Nube (GKE)

El mismo servicio se despliega en un clúster de GKE (Google Kubernetes Engine).
Los manifiestos y los scripts están en `deploy/nube/`. Las imágenes son las
mismas del despliegue local: no se cambió nada del trabajador ni del
despachador.

### Qué hay en el clúster

| Recurso | Archivo | Para qué sirve |
|---|---|---|
| Namespace `filtros` | `namespace.yaml` | Tener todo junto y poder borrarlo de una vez |
| ConfigMap | `configmap.yaml` | Hilos de OpenMP, URL del trabajador, concurrencia y cadena de filtros |
| PVC `lote` | `pvc.yaml` | Disco donde están las 64 imágenes de entrada y los resultados |
| Deployment `trabajador` | `trabajador-deployment.yaml` | Las réplicas que ejecutan el motor |
| Service `trabajador` | `trabajador-service.yaml` | Una dirección fija (puerto 8000) para llegar a los trabajadores |
| Job `despachador` | `despachador-job.yaml` | Reparte el lote y termina |

Las variables del ConfigMap se llaman igual que las que lee `despachar.py`
(`URL_TRABAJADOR`, `CONCURRENCIA`, `FILTROS`, `ENTORNO`). El número de
trabajadores que escribe el despachador en su CSV se le pasa al Job al crearlo,
leyéndolo del Deployment.

### Decisiones que tomamos

- **CPU del trabajador.** gunicorn arranca 2 procesos y cada uno puede usar 2
  hilos de OpenMP, o sea hasta 4 hilos por réplica. Cada réplica pide 2 CPU
  para que el planificador las reparta, y no tiene límite de CPU para que
  pueda usar todo el nodo (con nodos de 4 CPU). Si se le pusiera un límite de 2,
  Kubernetes frenaría los hilos de sobra y los tiempos saldrían peores sin
  culpa del algoritmo.
- **Una réplica por nodo.** Usamos `topologySpreadConstraints` para que las
  réplicas no queden juntas. Así la comparación entre 1 y 3 réplicas es más
  justa.
- **El reparto lo hace el Service.** El despachador abre una conexión nueva por
  cada petición, así que el Service las reparte entre las réplicas. Si algún día
  reutilizara la misma conexión, todo llegaría a una sola réplica.
- **El despachador es un Job.** Procesa el lote y termina. Con
  `backoffLimit: 0` si falla no reintenta, para que un error no se mezcle con
  el tiempo medido.
- **El disco.** La primera vez, `entrada.sh` genera las 64 imágenes de
  1024x1024 en el disco; las siguientes veces ya están ahí. Es `ReadWriteOnce`
  porque solo lo monta el Job.
- **Pruebas de salud.** `/readyz` indica cuándo la réplica puede recibir
  peticiones y `/healthz` si hay que reiniciarla. Ya existían en el trabajador.

### Automatización con GitHub Actions

| Flujo | Cuándo corre | Qué hace |
|---|---|---|
| `ci.yml` | En cada push a `main` y en cada pull request | Compila el motor, corre las pruebas byte a byte y revisa los scripts con shellcheck |
| `desplegar.yml` | Solo a mano | Construye y sube las imágenes, aplica los manifiestos, escala el trabajador y corre el lote |

`desplegar.yml` no corre solo porque un clúster prendido gasta crédito.

Para autenticarse en Google Cloud usamos Workload Identity Federation. GitHub
da un token temporal y Google lo cambia por credenciales también temporales de
una cuenta de servicio, así que no hay que guardar ninguna llave JSON en el
repositorio. Solo este repositorio puede usar esa cuenta de servicio.

Las variables que usa el flujo (proyecto, región, zona, clúster, repositorio de
imágenes, proveedor y cuenta de servicio) están guardadas como variables del
repositorio. El flujo no necesita ningún secreto.

### SonarQube

El análisis lo hace SonarQube Cloud con su análisis automático, conectado al
repositorio de GitHub. Revisa cada push a `main` y cada pull request, y deja el
resultado como un check del PR (`SonarCloud Code Analysis`) con la compuerta de
calidad.

PENDIENTE: resumen del primer análisis (bugs, vulnerabilidades, code smells y
si pasó la compuerta de calidad).

| # | Hallazgo (regla y archivo) | Por qué importa | Cómo lo corregimos | Commit |
|---|---|---|---|---|
| 1 | PENDIENTE | | | |
| 2 | PENDIENTE | | | |

### Throughput con 1 y 3 réplicas

Se midió con `deploy/nube/medir.sh`. El script escala el Deployment, hace una
primera corrida que no se anota (genera las imágenes del lote y baja la imagen
a los nodos) y guarda tres corridas del lote de 64 imágenes en
`mediciones/nube.csv`. El tiempo es el que mide el propio despachador, el mismo
que en el despliegue local, y la cadena es `gris,gaussiano,sobel,otsu`.

| Réplicas | Mediana [s] | Imágenes/s | Speedup | Eficiencia |
|---:|---:|---:|---:|---:|
| 1 | PENDIENTE | | 1.00 | 1.00 |
| 3 | PENDIENTE | | | |

PENDIENTE: explicar por qué el speedup no llega a 3 y comparar con lo que se
vio en local.

### Gasto del crédito y apagado del clúster

`crear-cluster.sh` y `apagar.sh` anotan la hora en `mediciones/nube-horas.txt`
y de ahí se sacan las horas que estuvo prendido el clúster. `apagar.sh` borra
primero el namespace porque el disco del PVC puede quedar cobrando aunque se
borre el clúster. Al final guarda en `mediciones/evidencia-apagado.txt` la lista
de clústeres, discos, balanceadores, IP e instancias que quedan en el proyecto.

PENDIENTE:

- Horas de clúster, tipo de máquina y número de nodos usados.
- Captura del gasto en Facturación → Informes, con el crédito que queda.
- `evidencia-apagado.txt` con las listas vacías y captura de la consola de GKE
  sin clústeres.
