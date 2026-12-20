#!/bin/sh
# micapacidad.sh - Sondear la capacidad máxima de envío DNS UDP (QPS real y concurrencia máxima)
# Compatible con POSIX sh

apt-get install dnsperf

TARGET_DOMAIN="hackingyseguridad.com"
TARGET_SERVER="1.1.1.1"
QUERY_FILE="/tmp/dns_queries.txt"
DURATION=10
# Umbral de perdida aceptable (%) para considerar una concurrencia "valida"
MAX_LOSS_PCT=2

if ! command -v dnsperf >/dev/null 2>&1; then
    echo "Error: dnsperf no esta instalado. Ejecuta: sudo apt install dnsperf"
    exit 1
fi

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

# Prueba sin -Q (tasa no limitada): mide QPS real y % perdida a una concurrencia dada
probe_concurrency() {
    c=$1
    output=`dnsperf -s "$TARGET_SERVER" -d "$QUERY_FILE" -l "$DURATION" -c "$c" 2>&1`
    actual_qps=`echo "$output" | grep -i "Queries per second" | awk '{print $NF}'`
    loss_pct=`echo "$output" | grep -i "lost" | sed -n 's/.*(\([0-9.]*\)%).*/\1/p'`
    echo "Concurrencia=$c | QPS real=$actual_qps | Perdida=${loss_pct}%"
}

generate_queries

echo ""
echo "=========================================="
echo "Sondeo de concurrencia maxima (sin -Q, tasa no limitada)"
echo "Servidor DNS: $TARGET_SERVER"
echo "Duracion por ronda: ${DURATION}s | Umbral perdida aceptable: ${MAX_LOSS_PCT}%"
echo "=========================================="
echo ""

max_qps_real=0
max_qps_concurrencia=0
max_conc_valida=0

set -- 1 5 10 20 50 100 200 500 1000 2000 5000
while [ $# -gt 0 ]; do
    c=$1
    shift

    echo "--- Probando concurrencia: $c ---"
    linea=`probe_concurrency "$c"`
    echo "$linea"

    actual=`echo "$linea" | sed -n 's/.*QPS real=\([0-9.]*\).*/\1/p'`
    actual_int=${actual%%.*}
    loss=`echo "$linea" | sed -n 's/.*Perdida=\([0-9.]*\)%.*/\1/p'`
    loss_int=${loss%%.*}

    if [ -n "$actual_int" ] && [ "$actual_int" -gt "$max_qps_real" ] 2>/dev/null; then
        max_qps_real=$actual_int
        max_qps_concurrencia=$c
    fi

    if [ -n "$loss_int" ] && [ "$loss_int" -le "$MAX_LOSS_PCT" ] 2>/dev/null; then
        if [ "$c" -gt "$max_conc_valida" ] 2>/dev/null; then
            max_conc_valida=$c
        fi
    fi

    sleep 1
done

echo ""
echo "===== RESUMEN FINAL ====="
echo "QPS maximas alcanzadas         : $max_qps_real (con concurrencia $max_qps_concurrencia)"
echo "Concurrencia maxima sana (<= ${MAX_LOSS_PCT}% perdida): $max_conc_valida"
