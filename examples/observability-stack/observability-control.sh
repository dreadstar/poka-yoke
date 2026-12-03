#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="docker-compose.observability.yml"

RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }

preflight_port_cleanup() {
    log_info "Performing proactive pre-flight check for occupied ports and stale processes..."
    
    # Check ports 3100 (Tempo), 9090 (Prometheus), 3000 (Grafana), and OTLP ports
    for port in 3100 9090 3000 4317 4318; do
        local pids=""
        if command -v ss &> /dev/null; then
            pids=$(sudo ss -tulnp 2>/dev/null | grep -E ":$port\b" | grep -oP 'pid=\K[0-9]+' || true)
        fi
        if [ -z "$pids" ] && command -v lsof &> /dev/null; then
            pids=$(sudo lsof -t -i :"$port" -sTCP:LISTEN 2>/dev/null || true)
        fi
        
        if [ -n "$pids" ]; then
            log_info "Found active/orphaned process(es) holding port $port (PIDs: $pids). Forcibly terminating..."
            echo "$pids" | xargs -r sudo kill -9 2>/dev/null || true
            sleep 0.5
        fi
    done
}

stop_observability() {
    log_info "Stopping Observability stack..."
    cd "$SCRIPT_DIR" || return 1
    
    if [ -f "$COMPOSE_FILE" ]; then
        podman compose -f "$COMPOSE_FILE" down --remove-orphans 2>/dev/null || true
    fi
    
    podman ps -a --filter "label=io.podman.compose.project=observability-stack" --format "{{.ID}}" 2>/dev/null | xargs -r podman rm -f 2>/dev/null || true
    podman rm -f observability-stack_tempo_1 observability-stack_prometheus_1 observability-stack_grafana_1 2>/dev/null || true

    preflight_port_cleanup
    log_success "Observability stack stopped and ports scrubbed."
}

start_observability() {
    log_info "Starting Observability stack..."
    cd "$SCRIPT_DIR" || return 1

    # Scrub ports and stale containers before compose runs.
    stop_observability >/dev/null 2>&1 || true
    preflight_port_cleanup

    if ! podman compose -f "$COMPOSE_FILE" up -d; then
        log_error "podman compose up -d exited non-zero."
        return 1
    fi

    # podman-compose 1.0.6 returns 0 even when individual `podman run`
    # calls fail. Verify each expected container is actually running.
    local expected=(
        observability-stack_tempo_1
        observability-stack_prometheus_1
        observability-stack_grafana_1
    )
    local missing=()

    for name in "${expected[@]}"; do
        local state
        state=$(podman inspect -f '{{.State.Status}}' "$name" 2>/dev/null || echo "missing")
        if [[ "$state" != "running" ]]; then
            missing+=("$name ($state)")
        fi
    done

    if (( ${#missing[@]} > 0 )); then
        log_error "Observability stack is NOT fully up. Missing or not running:"
        for m in "${missing[@]}"; do
            echo "    - $m"
        done
        echo ""
        log_info "Recent container logs:"
        for name in "${expected[@]}"; do
            echo "  --- $name ---"
            podman logs --tail 5 "$name" 2>&1 | sed 's/^/    /'
        done
        return 1
    fi

    log_success "Observability stack started successfully."
    echo "  Tempo:      http://localhost:3100"
    echo "  Prometheus: http://localhost:9090"
    echo "  Grafana:    http://localhost:3000"
}

status_observability() {
    cd "$SCRIPT_DIR" || return 1
    [ -f "$COMPOSE_FILE" ] && podman compose -f "$COMPOSE_FILE" ps
    echo ""
    for port in 3100 9090 3000; do
        if ss -tuln 2>/dev/null | grep -q ":$port "; then
            echo -e "  Port $port: ${GREEN}✓ listening${NC}"
        else
            echo -e "  Port $port: ${RED}✗ not listening${NC}"
        fi
    done
}

case "${1:-}" in
    start) start_observability ;;
    stop) stop_observability ;;
    restart) stop_observability; start_observability ;;
    status) status_observability ;;
    *) echo "Usage: $0 {start|stop|restart|status}"; exit 1 ;;
esac