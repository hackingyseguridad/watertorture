#!/bin/sh
# micapacidad.sh - Sondear la capacidad máxima de envío de consultas DNS UDP de la máquina local
# Compatible con POSIX sh
# mi propia capacidad de mi pc local

apt-get install dnsperf

# Uso: sh micapacidad.sh

TARGET_DOMAIN="hackingyseguridad.com"
TARGET_SERVER="1.1.1.1"
QUERY_FILE="/tmp/dns_queries.txt"
DURATION=10
CONCURRENCY=10

# Comprobar dnsperf de forma POSIX
if ! command -v dnsperf >/dev/null 2>&1; then
    echo "Error: dnsperf no esta instalado. Ejecuta: sudo apt install dnsperf"
    exit 1
fi

# Generar archivo de consultas aleatorias (sin seq, sin local)
generate_queries() {
    echo "Generando archivo de consultas..."
    > "$QUERY_FILE"
    i=0
    while [ $i -lt 1000 ]; do
        RAND=`head -c 8 /dev/urandom | base64 | tr -dc 'a-z0-9' | head -c 8`
        echo "${RAND}.${TARGET_DOMAIN} A" >> "$QUERY_FILE"
        i=`expr $i + 1`
    done
    echo "Generadas 1000 consultas aleatorias en $QUERY_FILE"
}

# Probar QPS con un valor especifico
probe_qps() {
    qps=$1
    output=`dnsperf -s "$TARGET_SERVER" -d "$QUERY_FILE" -l "$DURATION" -c "$CONCURRENCY" -Q "$qps" 2>&1`
    actual_qps=`echo "$output" | grep "Queries per second" | awk '{print $4}'`
    lost=`echo "$output" | grep "Lost" | awk '{print $2}'`
    echo "Objetivo QPS=$qps | QPS real=$actual_qps | Perdidos=$lost"
}

generate_queries

echo ""
echo "=========================================="
echo "Sondeo de capacidad de envio DNS local"
echo "Dominio objetivo: $TARGET_DOMAIN"
echo "Servidor DNS: $TARGET_SERVER"
echo "Duracion por ronda: ${DURATION}s"
echo "=========================================="
echo ""

max_qps_real=0
max_qps_objetivo=0

# Sondear gradualmente (sin for con lista, por compatibilidad)
set -- 100 500 1000 2000 5000 10000 20000
while [ $# -gt 0 ]; do
    qps=$1
    shift

    echo "--- Probando QPS objetivo: $qps ---"
    linea=`probe_qps "$qps"`
    echo "$linea"

    # Extraer "QPS real=<numero>" de la linea
    actual=`echo "$linea" | sed -n 's/.*QPS real=\([0-9.]*\).*/\1/p'`
    actual_int=${actual%%.*}

    if [ -n "$actual_int" ] && [ "$actual_int" -gt "$max_qps_real" ] 2>/dev/null; then
        max_qps_real=$actual_int
        max_qps_objetivo=$qps
    fi

    sleep 1
done

echo ""
echo "Sondeo completado. El QPS real mas alto es el limite de envio de tu maquina local."
echo "Nota: Esto no equivale a la capacidad del servidor DNS objetivo, solo refleja el techo de tu lado."
echo ""
echo "===== RESUMEN FINAL ====="
echo "QPS maximas alcanzadas : $max_qps_real (objetivo que las produjo: $max_qps_objetivo)"
echo "Hilos/conexiones maximas usadas (-c): $CONCURRENCY"
