#!/usr/bin/env sh
set -eu
BASE="${BASE_URL:-https://localhost:8443}"
echo "[1] Normal request (self-signed cert accepted for local test)"
curl -k -sS -o /dev/null -w "HTTP %{http_code}\n" "$BASE/"
echo "[2] CRS SQLi probe (expected to be blocked; rule tuning may change result)"
curl -k -sS -o /dev/null -w "HTTP %{http_code}\n" \
  --get --data-urlencode "q=1' OR '1'='1" "$BASE/rest/products/search"
echo "[3] Archive files"
find data/archive -type f -name '*.jsonl.gz' -print
