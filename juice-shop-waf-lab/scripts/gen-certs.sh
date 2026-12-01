#!/usr/bin/env sh
set -eu
mkdir -p certs
if [ ! -f certs/server.crt ] || [ ! -f certs/server.key ]; then
  openssl req -x509 -nodes -newkey rsa:3072 -sha256 -days 365 \
    -keyout certs/server.key -out certs/server.crt \
    -subj "/CN=localhost" \
    -addext "subjectAltName=DNS:localhost,IP:127.0.0.1"
  chmod 600 certs/server.key
  echo "Created self-signed development certificate in ./certs"
else
  echo "Certificate already exists; leaving it unchanged."
fi
