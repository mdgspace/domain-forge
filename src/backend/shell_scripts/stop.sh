#!/bin/bash
set -euo pipefail

# This script takes in 1 command line argument (the container name)

id -u
if [ "$#" -ne 1 ]; then
    echo "Usage: $0 container_name"
    exit 1
fi

arg1=$1

if [[ ! "$arg1" =~ ^[a-zA-Z0-9_.-]+$ ]]; then
    echo "Error: Invalid container name '$arg1'. Allowed characters: letters, digits, '.', '-', '_'." >&2
    exit 1
fi

status_dir="$(pwd)/status"
mkdir -p "$status_dir"
status_file="$status_dir/$arg1.status"
trap 'echo "FAILED" > "$status_file"' ERR
echo "STOPPING" > "$status_file"

echo "Stopping... $arg1"

# Nginx must stop forwarding before Docker releases the port.
sudo rm -f -- "/etc/nginx/sites-enabled/$arg1.conf" "/etc/nginx/sites-enabled/$arg1"
sudo nginx -t
sudo systemctl reload nginx
sudo docker stop -- "$arg1"

printf '%s\n' "STOPPED" > "$status_file"
