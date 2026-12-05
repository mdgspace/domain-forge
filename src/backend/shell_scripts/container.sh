#!/bin/bash
set -o pipefail
SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT_MIN=8010
PORT_MAX=8099
flag=$1
name=$2
resource=$3
exp_port=$4
max_mem=$5 
author=${6:-"anonymous"}

# Logging and Status tracking setup
# Use absolute paths to avoid issues when the script cd's into subdirectories
SCRIPT_CWD="$(pwd)"
LOG_DIR="$SCRIPT_CWD/logs"
STATUS_DIR="$SCRIPT_CWD/status"
mkdir -p "$LOG_DIR" "$STATUS_DIR"
LOG_FILE="$LOG_DIR/$name.log"
STATUS_FILE="$STATUS_DIR/$name.status"

# Redirect all output to log file and update status
# We use tee to still see logs in the console
exec > >(tee -a "$LOG_FILE") 2>&1

echo "DEPLOYING" > "$STATUS_FILE"

replacement_started=false
replacement_created=false
route_disabled=false

# Mark failed deployments and remove their temporary files.
cleanup_temp_files() {
    sudo rm -f "$SCRIPT_CWD/.env.$name" "$SCRIPT_CWD/Dockerfile.$name" "$SCRIPT_CWD/.dockerignore.$name" 2>/dev/null || true
    sudo rm -rf "$SCRIPT_CWD/$name" 2>/dev/null || true
}

error_handler() {
    echo "FAILED" > "$STATUS_FILE"
    cleanup_temp_files
    # Remove a failed replacement before removing its route.
    if [ "$replacement_created" = true ]; then
        if ! sudo docker rm -f "$name"; then
            echo "WARN: could not remove replacement; keeping its saved route" >&2
            exit 1
        fi
    fi
    # After replacement starts, the old route may point at a recycled port.
    if [ "$replacement_started" = true ]; then
        ps_out=""
    elif ! ps_out="$(sudo docker ps -a --format '{{.Names}}' 2>/dev/null)"; then
        echo "WARN: docker ps failed; keeping nginx confs for $name" >&2
        exit 1
    fi
    if printf '%s\n' "$ps_out" | grep -Fxq -- "$name"; then
        if [ "$route_disabled" = true ]; then
            sudo ln -sf "/etc/nginx/sites-available/$name.conf" "/etc/nginx/sites-enabled/$name.conf"
            sudo nginx -t && sudo systemctl reload nginx
        fi
    else
        sudo rm -f "/etc/nginx/sites-enabled/$name.conf"
        if sudo nginx -t && sudo systemctl reload nginx; then
            sudo rm -f "/etc/nginx/sites-available/$name.conf"
        else
            echo "WARN: nginx reload failed; keeping the saved route to reserve its port" >&2
        fi
    fi
    exit 1
}
trap 'error_handler' ERR

# Missing or malformed ports shift the positional arguments and break the
# deployment, so reject them before cloning, building, or changing routes.
if ! [[ "$exp_port" =~ ^[0-9]+$ ]]; then
    echo "ERROR: container port must be a whole number between 1 and 65535 (got '${exp_port}')" >&2
    error_handler
fi
port_number=$((10#$exp_port))
if (( port_number < 1 || port_number > 65535 )); then
    echo "ERROR: container port must be a whole number between 1 and 65535 (got '${exp_port}')" >&2
    error_handler
fi

# Saved routes reserve ports even when their containers have stopped.
route_dirs=()
for dir in /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/nginx/conf.d; do
    if sudo test -d "$dir"; then
        route_dirs+=("$dir")
    fi
done
if [ "${#route_dirs[@]}" -eq 0 ]; then
    echo "ERROR: no nginx route directories found" >&2
    error_handler
fi
if route_targets="$(sudo grep -RhEo 'https?://(localhost|127\.0\.0\.1|\[::1\]):[0-9]+' "${route_dirs[@]}")"; then
    reserved_ports="$(printf '%s\n' "$route_targets" | sed -E 's/.*:([0-9]+)$/\1/')"
elif [ "$?" -eq 1 ]; then
    reserved_ports=""
else
    echo "ERROR: could not read nginx port reservations" >&2
    error_handler
fi
if ! listeners="$(ss -H -lnt)"; then
    echo "ERROR: could not read listening ports" >&2
    error_handler
fi
listening_ports="$(printf '%s\n' "$listeners" | awk '{print $4}' | sed 's/.*://')"
available_port=""
for ((port=PORT_MIN; port<=PORT_MAX; port++)); do
    if ! printf '%s\n%s\n' "$reserved_ports" "$listening_ports" | grep -Fxq -- "$port"; then
        available_port=$port
        break
    fi
done

if [ -z "$available_port" ]; then
    echo "ERROR: No available ports in range $PORT_MIN-$PORT_MAX" >&2
    error_handler
fi

echo "Using free port: $available_port"
echo "Creating subdomain $name"
git clone $resource $name
# Check for subdomain-specific .env file
if [ -f ".env.$name" ]; then
    sudo cp ".env.$name" "$name/.env"
fi
cd $name

if [ $flag = "-g" ]; then
    sudo cp "../Dockerfile.$name" ./Dockerfile
    sudo cp "../.dockerignore.$name" ./.dockerignore 2>/dev/null || true
elif [ $flag = "-s" ]; then
    bash "$SCRIPTS_DIR/static-dockerfile.sh"
fi

sudo docker build -t $name .

# EXPOSE is advisory metadata; preserve the explicitly configured runtime port.
declared="$(sudo docker image inspect --format '{{range $p, $_ := .Config.ExposedPorts}}{{$p}} {{end}}' "$name" 2>/dev/null || true)"
tcp_ports="$(echo "$declared" | tr -s ' ' '\n' | sed -n 's|/tcp$||p')"
if [ -n "$tcp_ports" ] && ! printf '%s\n' "$tcp_ports" | grep -Fxq -- "$exp_port"; then
    echo "WARN: requested port ${exp_port} is not declared by the image (declares: ${declared})."
    echo "      Keeping port ${exp_port}; verify the app listens on this port inside the container."
fi

# Disable the old route before releasing its container port.
if sudo test -e "/etc/nginx/sites-enabled/$name.conf" || sudo test -L "/etc/nginx/sites-enabled/$name.conf"; then
    route_disabled=true
    sudo rm -f "/etc/nginx/sites-enabled/$name.conf"
    sudo nginx -t
    sudo systemctl reload nginx
fi
if sudo docker rm -f "$name"; then
    replacement_started=true
else
    if ! ps_out="$(sudo docker ps -a --format '{{.Names}}')"; then
        error_handler
    fi
    if printf '%s\n' "$ps_out" | grep -Fxq -- "$name"; then
        echo "ERROR: the original container still exists; aborting replacement" >&2
        error_handler
    fi
    replacement_started=true
fi

LABEL_ARGS="--label df_subdomain=$name"
if [ -n "$author" ]; then
    LABEL_ARGS="$LABEL_ARGS --label df_author=$author"
fi

sudo docker run $LABEL_ARGS --memory=$max_mem --name=$name -d -p 127.0.0.1:${available_port}:$exp_port $name
replacement_created=true
cd ..
cleanup_temp_files

sudo touch /etc/nginx/sites-available/$name.conf
sudo chmod 644 /etc/nginx/sites-available/$name.conf
echo "# Virtual Host configuration for $name
    server {
    listen 80;
    listen [::]:80;
    server_name $name;
    location / {
        proxy_pass http://localhost:${available_port};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_cache_bypass \$http_upgrade;
    }
    charset utf-8;
    client_max_body_size 20M;
    }" | sudo tee /etc/nginx/sites-available/$name.conf > /dev/null
sudo ln -sf /etc/nginx/sites-available/$name.conf /etc/nginx/sites-enabled/$name.conf
sudo nginx -t
sudo systemctl reload nginx

echo "READY" > "$STATUS_FILE"
