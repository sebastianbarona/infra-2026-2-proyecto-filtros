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
- **Nodos privados.** Una política de la organización de la universidad
  (`constraints/compute.vmExternalIpAccess`) no deja que las máquinas virtuales
  tengan IP externa. Por defecto GKE se la asigna a los nodos, y la primera
  creación del clúster falló con ese mensaje. Se resolvió creando el clúster con
  `--enable-private-nodes`, y activando Private Google Access en la subred para
  que los nodos puedan bajar las imágenes de Artifact Registry.
- **Red `default`.** El proyecto no tenía la red `default` que GKE usa por
  defecto (la primera creación falló con `has no network named "default"`). Se
  creó una vez a mano con `gcloud compute networks create default
  --subnet-mode=auto`.
- **Acceso al clúster por DNS.** El plano de control quedó con las redes
  autorizadas activadas y ninguna en la lista, así que ni Cloud Shell ni GitHub
  Actions podían conectarse (`i/o timeout`). En vez de ir agregando direcciones
  IP, que en GitHub Actions cambian en cada ejecución, se activó el acceso por
  DNS (`--enable-dns-access`): quién puede entrar lo decide el permiso
  `container.clusters.connect`, que ya incluye el rol `container.developer` de la
  cuenta de servicio. Los comandos `get-credentials` llevan `--dns-endpoint`.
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

El primer análisis del repositorio, sobre 1.7k líneas de código, encontró 9
issues abiertos. En el análisis del Pull Request #3, que revisa los archivos de la
nube, aparecieron otros: 2 de severidad Blocker, 8 High y varios Medium. Después
de las correcciones, el Pull Request pasó la compuerta de calidad con 0 issues
nuevos y 0 puntos de seguridad.

| # | Hallazgo (regla y archivo) | Por qué importa | Cómo lo corregimos | Commit |
|---|---|---|---|---|
| 1 | La imagen del trabajador corre como root (`trabajador/Dockerfile`) | Si alguien explota el servicio, tiene root dentro del contenedor | Se crea el usuario `app` (uid 10001), con su carpeta personal, y se ejecuta con `USER 10001` | `f050436`, `a5f2319` |
| 2 | Dependencias sin versión fija y sin `--only-binary :all:` (`trabajador/Dockerfile`) | Una versión nueva y distinta podría entrar sin aviso, y un paquete podría ejecutar scripts al instalarse | Se fijaron las 8 versiones y se exige instalar solo paquetes ya compilados (`--only-binary=:all:`) | `3d35388`, `e0a59fa` |
| 3 | `inputs.replicas` escrito dentro de un `run` (`desplegar.yml`, Blocker) | Quien lance el flujo puede inyectar comandos en la máquina de GitHub | El valor pasa por la variable de entorno `REPLICAS` y se valida que sea un número | `3aae3bf` |
| 4 | Acciones de GitHub sin SHA completo (`ci.yml`, `desplegar.yml`) | Una etiqueta se puede mover a código distinto del que se revisó | Cada acción quedó fijada a un commit exacto | `3aae3bf` |
| 5 | `[` en vez de `[[` (`entorno.sh`, `correr-lote.sh`, `medir.sh`) | Pruebas condicionales más frágiles en bash | Se cambió a `[[ ]]` | `29e827e` |
| 6 | Token de cuenta de servicio montado y sin límite de almacenamiento (`trabajador-deployment.yaml`, `despachador-job.yaml`) | Un pod comprometido podría usar el token, y sin límite puede llenar el disco del nodo | `automountServiceAccountToken: false` y `ephemeral-storage` en requests y limits | `ec1674a` |

Hallazgos que no se corrigieron, con su motivo:

- **La imagen del despachador corre como root** (`despachador/Dockerfile`, severidad
  Low). Escribe resultados en el volumen del clúster y en la carpeta `mediciones/`
  montada desde el repositorio en el despliegue local; con otro usuario habría que
  ajustar permisos y repetir las mediciones del servicio local.
- **Protección CSRF** (`trabajador/app.py`). Es una API sin cookies ni sesiones, no
  hay nada que falsificar.
- **Path traversal** en `motor/bench/grafica.py` y `motor/bench/tabla.py`, y `[`
  en vez de `[[` en `motor/bench/localidad.sh` y `motor/tests/pruebas.sh`. Son
  herramientas locales de otras personas del equipo.

### Throughput con 1 y 3 réplicas

Se midió con `deploy/nube/medir.sh`. El script escala el Deployment, hace una
primera corrida que no se anota (genera las imágenes del lote y baja la imagen
a los nodos) y guarda cinco corridas del lote de 64 imágenes de 1024x1024 en
`mediciones/nube.csv`. El tiempo es el que mide el propio despachador, el mismo
que en el despliegue local, con la cadena `gris,gaussiano,sobel,otsu` y
concurrencia 8. La tabla sale de `deploy/nube/resumir-nube.py`.

| Réplicas | Corridas | Mediana [s] | Imágenes/s | Speedup | Eficiencia |
|---:|---:|---:|---:|---:|---:|
| 1 | 5 | 1.49 | 43.0 | 1.00 | 1.00 |
| 3 | 5 | 1.16 | 55.2 | 1.28 | 0.43 |

Las corridas son estables: con 1 réplica van de 1.46 s a 1.56 s y con 3 réplicas
de 1.15 s a 1.19 s.

Con 3 réplicas el lote es un 28 % más rápido, no tres veces. Los tres
trabajadores quedaron en nodos distintos (`kubectl get pods -o wide`), así que no
compiten por los mismos núcleos. Para ver si el límite era que el despachador no
mandaba suficientes peticiones a la vez, se repitió la medición con 3 réplicas y
la concurrencia en 24 en lugar de 8 (`mediciones/nube-concurrencia24.csv`):

| Concurrencia | Corridas (s) | Mediana [s] | Imágenes/s |
|---:|---|---:|---:|
| 8 | 1.19, 1.15, 1.17, 1.15, 1.16 | 1.16 | 55.2 |
| 24 | 1.19, 1.20, 1.24 | 1.20 | 53.3 |

No mejoró, así que la concurrencia no es la causa. Con las dos medianas, y suponiendo
un modelo `T = a + b/n` (con `n` réplicas), sale una parte fija `a` de unos 1.0 s
y una parte repartible `b` de unos 0.5 s; es decir, una fracción paralela de
alrededor de 0.33 y, según la ley de Amdahl, un tope de speedup cercano a 1.5
aunque se agreguen más réplicas. Son cálculos aproximados a partir de dos puntos.
El motor tarda unos 26 ms por imagen, muy poco frente a 1.16 s, así que el tiempo
que no se reparte debe estar en lo que hace un solo proceso de Python: leer y enviar
64 imágenes de unos 3 MB y recibir los resultados. No se midió en qué parte
exacta del despachador se va ese tiempo, así que esta es la explicación más
probable y no una comprobación.

Estos números no se pueden comparar directamente con los de la sección 1: allá
se midió con la cadena preliminar `gris,caja`, que casi no usa CPU.

### Gasto del crédito y apagado del clúster

El crédito es de 50 USD (válido hasta el 21 de octubre de 2027). El clúster
tenía 3 nodos `e2-standard-4` y se anotó la hora en `mediciones/nube-horas.txt`.
Según el `createTime` del clúster estuvo encendido desde las 01:03:05 UTC hasta
las 19:16:34 UTC del 12 de diciembre de 2026, unas **18.2 horas**. Estuvo
encendido tanto tiempo porque la creación falló varias veces por las políticas de
la organización y hubo que resolverlas antes de poder medir.

Estimación a precio de lista, sin contrastar con la factura: una `e2-standard-4`
cuesta unos 0.13 USD por hora en `us-central1`, o sea unos 0.40 USD por hora
con 3 nodos, y 18.2 horas dan unos 7.3 USD. Los 150 GB de disco de los nodos
suman unos 0.4 USD más. En total, alrededor de 8 USD.

`apagar.sh` borra primero el namespace porque el disco del PVC puede quedar
cobrando aunque se borre el clúster, borra el clúster y al final guarda en
`mediciones/evidencia-apagado.txt` la lista de clústeres, discos, balanceadores,
IP e instancias que quedan en el proyecto. Con el clúster apagado, esas listas
salieron vacías. Lo único que queda es el repositorio de imágenes de Artifact
Registry, que cuesta centavos al mes.

El gasto estimado, unos 8 USD, es alrededor del 16 % del crédito de 50 USD. El
clúster ya no existe y el proyecto no tiene máquinas, discos ni balanceadores,
como muestra `mediciones/evidencia-apagado.txt`.
