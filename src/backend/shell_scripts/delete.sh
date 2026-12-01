#!/bin/bash
set -euo pipefail

if [ "$#" -ne 1 ] || [[ ! "$1" =~ ^[a-zA-Z0-9_.-]+$ ]]; then
    echo "Usage: $0 container_name" >&2
    exit 1
fi
name=$1

# Keep the saved route as a port reservation until nginx stops forwarding.
sudo rm -f -- "/etc/nginx/sites-enabled/$name.conf" "/etc/nginx/sites-enabled/$name"
sudo nginx -t
sudo systemctl reload nginx
sudo rm -f -- "/etc/nginx/sites-available/$name.conf" "/etc/nginx/sites-available/$name"

# URL/PORT mappings and already removed containers need no Docker cleanup.
container_names="$(sudo docker ps -a --format '{{.Names}}')"
if printf '%s\n' "$container_names" | grep -Fxq -- "$name"; then
    sudo docker stop -- "$name"
    sudo docker rm -- "$name"
    sudo docker rmi -- "$name"
fi
