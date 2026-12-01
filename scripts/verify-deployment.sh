#!/usr/bin/env bash
# Post-deploy verification (pipeline + demo):
#   1. wizexercise.txt exists in the RUNNING container
#   2. the public ALB serves the app (HTTPS on APP_DOMAIN when TLS is on, plus HTTP -> HTTPS redirect)
#   3. an end-to-end signup/login/todo round-trip works through the ALB (data lands in MongoDB)
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
HOST="${1:-$(cat "$ROOT/.alb-hostname" 2>/dev/null || kubectl -n tasky get ingress tasky -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')}"
BASE=$(cat "$ROOT/.app-url" 2>/dev/null || echo "http://$HOST")

# With TLS, talk to the domain but pin it to the ALB's IP (--resolve): this tests the real
# certificate and hostname without depending on how fast public DNS caches pick up the record.
PIN=()
pin() {
  case "$BASE" in
    https://*)
      local d=${BASE#https://} ip
      ip=$(getent ahostsv4 "$HOST" | awk 'NR==1{print $1}')
      PIN=(); [ -n "$ip" ] && PIN=(--resolve "$d:443:$ip")
      ;;
  esac
}

echo "==> wizexercise.txt inside the running pod"
POD=$(kubectl -n tasky get pod -l app.kubernetes.io/name=tasky -o jsonpath='{.items[0].metadata.name}')
kubectl -n tasky exec "$POD" -- cat /app/wizexercise.txt

echo "==> waiting for $BASE (new ALBs take 1-3 min to resolve and pass health checks)"
for _ in $(seq 1 40); do
  pin
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "${PIN[@]}" "$BASE/" || true)
  [ "$code" = "200" ] && break
  sleep 10
done
[ "${code:-}" = "200" ] || { echo "app did not return 200 (last: ${code:-none})"; exit 1; }
echo "GET $BASE/ -> 200"

if [[ "$BASE" == https://* ]]; then
  redirect=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' --max-time 5 "http://$HOST/")
  [[ "$redirect" == 301\ https://* ]] || { echo "expected HTTP -> HTTPS redirect, got: $redirect"; exit 1; }
  echo "GET http://<alb>/ -> $redirect"
fi

echo "==> end-to-end smoke test through the ALB"
JAR=$(mktemp); trap 'rm -f "$JAR"' EXIT
EMAIL="smoke-$(date +%s)@example.com"
curl -sf "${PIN[@]}" -c "$JAR" -H 'Content-Type: application/json' \
  -d "{\"username\":\"smoke\",\"email\":\"$EMAIL\",\"password\":\"Sm0ke-test!\"}" "$BASE/signup" >/dev/null
USERID=$(awk '$6=="userID"{print $7}' "$JAR")
curl -sf "${PIN[@]}" -b "$JAR" -H 'Content-Type: application/json' -d '{"name":"pipeline smoke test","status":"pending"}' \
  "$BASE/todo/$USERID" >/dev/null
COUNT=$(curl -sf "${PIN[@]}" -b "$JAR" "$BASE/todos/$USERID" | grep -o '"pipeline smoke test"' | wc -l)
[ "$COUNT" -ge 1 ] || { echo "todo not returned"; exit 1; }
curl -sf "${PIN[@]}" -b "$JAR" -X DELETE "$BASE/todos/$USERID" >/dev/null
echo "signup -> create todo -> read back from MongoDB -> cleanup: OK"
