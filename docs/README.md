# Informe

- [Arquitectura del servicio](./01-arquitectura.md)
- [El motor: filtros, paralelización y mediciones](./02-motor.md)
- [Despliegue](./03-despliegue.md)
- [Conclusiones](./04-conclusiones.md)

## Criterio de la rúbrica y archivo donde se atiende

| Criterio | Archivo |
|---|---|
| Corrección de los filtros nuevos | [02-motor.md](./02-motor.md); las pruebas están en `motor/tests/` |
| Paralelización con OpenMP | [02-motor.md](./02-motor.md) |
| Instrumentación y análisis | [02-motor.md](./02-motor.md) para el motor; [03-despliegue.md](./03-despliegue.md#throughput-con-1-y-3-réplicas) para el servicio en la nube |
| Separación de componentes y despliegue local | [01-arquitectura.md](./01-arquitectura.md) y [03-despliegue.md](./03-despliegue.md#1-servicio-local-con-docker-y-compose) |
| Despliegue en la nube con Kubernetes | [03-despliegue.md](./03-despliegue.md#2-nube-gke); los manifiestos están en `deploy/nube/` y los datos de las mediciones en `mediciones/nube.csv` |
| Automatización y calidad de código | [03-despliegue.md](./03-despliegue.md#automatización-con-github-actions) y [SonarQube](./03-despliegue.md#sonarqube); los flujos están en `.github/workflows/` |
| Informe y conclusiones | [04-conclusiones.md](./04-conclusiones.md) |
