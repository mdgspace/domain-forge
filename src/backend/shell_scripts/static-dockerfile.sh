#!/bin/bash
set -euo pipefail

# Run in the cloned site root. Only compiled output reaches the runtime image.
if [ -f package.json ]; then
    cat > Dockerfile <<'DOCKER'
FROM node:22-alpine AS builder
WORKDIR /app
COPY . .
RUN if [ -f package-lock.json ]; then npm ci; else npm install; fi
RUN npm run build
RUN if [ -f dist/index.html ]; then mv dist /site; elif [ -f build/index.html ]; then mv build /site; elif [ -f out/index.html ]; then mv out /site; else echo 'Static build must produce index.html in dist, build, or out' >&2; exit 1; fi
FROM nginx:alpine
RUN rm -rf /usr/share/nginx/html/*
COPY --from=builder /site /usr/share/nginx/html
DOCKER
else
    if [ ! -f index.html ]; then
        echo 'Static site requires index.html, or package.json with a build script' >&2
        exit 1
    fi
    cat > Dockerfile <<'DOCKER'
FROM nginx:alpine
RUN rm -rf /usr/share/nginx/html/*
COPY . /usr/share/nginx/html
DOCKER
fi
cat >> Dockerfile <<'DOCKER'
RUN printf 'server {\n listen 80;\n server_name _;\n root /usr/share/nginx/html;\n index index.html;\n location ~ /\\. { deny all; }\n location / { try_files $uri $uri/ /index.html; }\n}\n' > /etc/nginx/conf.d/default.conf
DOCKER

# Build tools and repository metadata must not be served as website content.
printf '\n.git\nnode_modules\nDockerfile\n.dockerignore\n' >> .dockerignore
if [ ! -f package.json ]; then
    printf '.env\n.env.*\n' >> .dockerignore
fi
