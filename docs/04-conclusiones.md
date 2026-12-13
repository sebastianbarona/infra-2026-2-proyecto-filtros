# Conclusiones

El proyecto lleva un filtro de imágenes desde un programa en C++ con OpenMP hasta
un servicio que corre en Kubernetes. En cada nivel se midió cuánto se gana al
repartir el trabajo, y en los tres la ganancia quedó por debajo de lo que dice
la cuenta simple. Estas conclusiones recogen qué se midió, por qué creemos que
pasó y qué no pudimos comprobar.

## Resultados principales

| Nivel | Qué se comparó | Resultado |
|---|---|---|
| Algoritmo | Gaussiano directo 5x5 contra separable, un hilo, imagen de 4096x4096 | 571.6 ms contra 201.5 ms: la separable es 2.84 veces más rápida |
| Localidad | Gaussiano de dos pasadas contra fusionado, 8 hilos | 157.1 ms contra 69.3 ms: 2.27 veces más rápido |
| Histogramas | Acumulador privado por hilo, 4 contra 8 hilos | Mejor con 4 hilos (0.70 ms); con 8 sube a 6.02 ms |
| Servicio local | 1 contra 4 trabajadores en Docker Compose, cadena `gris,caja` | 30.6 contra 34.8 imágenes/s |
| Nube | 1 contra 3 réplicas en GKE, cadena completa | 43.0 contra 55.2 imágenes/s: speedup 1.28, eficiencia 0.43 |

## Lo que aprendimos

**Cambiar el algoritmo rinde más que agregar núcleos.** La forma separable hace
10 multiplicaciones por píxel en vez de 25 y, con un solo hilo, ya supera la
ganancia que dan los núcleos en ese mismo filtro. La cuenta de operaciones
predecía 2.5 veces y se midió 2.84, porque la directa además lee 25 bytes
dispersos por píxel.

**En el motor el límite es la memoria.** La versión del gaussiano de dos pasadas
se estancaba en un speedup de 1.3 porque todos los hilos esperaban al mismo bus
de memoria. Al fusionar las pasadas, cada hilo trabaja sobre sus propias filas
y su propia caché, y el speedup con 8 hilos sube a 1.82. Contra el tiempo de un
hilo de la versión de dos pasadas, que es la referencia honesta, la ganancia es
de 2.86 veces. Repartir por filas y no por columnas también evita que los hilos
se disputen las mismas líneas de caché.

**Más hilos no siempre es mejor.** En los histogramas, el tiempo con 8 hilos fue
peor que con 4, y en Otsu también. No logramos aislar la causa: puede haber false
sharing entre los acumuladores privados, pero no se midió por separado, y también
influyen los costos de coordinar los hilos. Lo dejamos como hipótesis y no como
resultado.

**En el servicio, lo que no se reparte es lo que limita.** En la nube, 3 réplicas
bajan el lote de 64 imágenes de 1.49 s a 1.16 s. Con las dos medianas sale una
parte fija de unos 1.0 s y una parte repartible de unos 0.5 s, o sea una
fracción paralela cercana a 0.33 y un tope de speedup alrededor de 1.5 según
Amdahl. Es una estimación a partir de solo dos puntos. Subir la concurrencia del
despachador de 8 a 24 no mejoró el tiempo (1.20 s), y los tres trabajadores
quedaron en nodos distintos, así que esas dos causas quedan descartadas. El motor
tarda unos 26 ms por imagen: el tiempo se va en mover 64 imágenes de unos 3 MB,
en los archivos temporales y en arrancar el proceso del motor en cada petición,
que es lo que ya había observado la medición local. No medimos cuánto aporta cada
una de esas partes.

**En las tres escalas hay una parte que no se reparte.** Dentro del motor es el
acceso a la memoria compartida y la sincronización de los hilos; en el servicio,
la transferencia de datos y el trabajo de un solo despachador. Eso es lo que
describe la ley de Amdahl, y en los tres casos hay que medir antes de decidir
dónde optimizar. Solo en el servicio en la nube estimamos la fracción repartible;
en el motor no se calculó una fracción secuencial exacta.

## Lo que aprendimos del despliegue

- **Las políticas de la organización mandan.** La cuenta de la universidad
  prohíbe las IP externas en las máquinas, el proyecto no tenía la red `default`
  y el plano de control quedó sin redes autorizadas. Se resolvió con nodos
  privados, una red creada a mano y acceso por DNS. Son problemas propios de una
  cuenta dentro de una organización, que no esperábamos al empezar, y el clúster
  estuvo encendido unas 18.2 horas, buena parte por resolverlos.
- **Autenticar sin llaves es posible y más seguro.** GitHub Actions entra a
  Google Cloud con Workload Identity Federation y no hay ningún JSON de
  credenciales guardado en el repositorio.
- **El análisis estático encontró fallos reales.** SonarQube marcó, entre otros,
  una inyección de comandos en nuestro propio flujo de despliegue (severidad
  Blocker), una imagen que corría como root y dependencias sin versión fija. Se
  corrigieron y la compuerta de calidad del Pull Request pasó.
- **El costo fue bajo, pero hay que apagar.** Con unos 8 USD estimados de un
  crédito de 50, el gasto fue pequeño porque el clúster se apagó al terminar.
  `apagar.sh` deja la evidencia de que no quedó nada encendido.

## Limitaciones

- Las mediciones del motor se hicieron en WSL2 con 8 hilos de hardware y unos
  3.6 GiB de memoria, y dependen de la carga de esa máquina. No se repitieron en
  otros equipos.
- La medición local del servicio usó la cadena preliminar `gris,caja`, que casi no
  usa CPU. No se puede comparar con la de la nube, que usa la cadena completa
  `gris,gaussiano,sobel,otsu`.
- En la nube solo se probó con 1 y 3 réplicas, con 5 corridas cada una y con un
  lote de 64 imágenes. Cada corrida dura poco más de un segundo, lo que deja poco
  margen para detectar diferencias finas.
- El gasto es una estimación a precio de lista, sin contrastar con la factura.
- No se perfiló el despachador, así que la explicación de dónde se va el tiempo
  fijo es la más probable y no una comprobación.

## Qué se haría con más tiempo

- Medir por separado el tiempo de transferencia, de archivos temporales y de
  arranque del motor, para saber cuál pesa más.
- Repetir la medición con un lote mayor o con imágenes más grandes, donde el
  cómputo pese más que la transferencia.
- Probar con más réplicas y con un despachador que reparta entre varios procesos.
- Medir el false sharing de los histogramas con un acumulador alineado a 64 bytes.
