FROM python:3.12-slim AS compilar
RUN apt-get update && apt-get install -y --no-install-recommends g++ make && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY motor/ motor/
RUN make -C motor

FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends libgomp1 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY trabajador/requirements.txt .
RUN pip install --no-cache-dir --only-binary :all: -r requirements.txt
COPY --from=compilar /src/motor/motor /app/motor
COPY trabajador/app.py .
RUN useradd --system --uid 10001 --no-create-home app
USER 10001
ENV MOTOR=/app/motor OMP_NUM_THREADS=2
EXPOSE 8000
CMD ["gunicorn", "-b", "0.0.0.0:8000", "-w", "2", "--timeout", "300", "app:app"]