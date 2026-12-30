#!/usr/bin/env bash
# ROLLBACK (até 14 dias após a virada) — devolve os dados do VPS para o Neon,
# preservando tudo o que foi gravado no sistema novo. Depois: religar o Railway.
#   NEON_URL='postgresql://...neon.tech/neondb?sslmode=require' bash app/deploy/reverter-para-neon.sh
# ATENÇÃO: substitui o schema public do Neon. Parar o backend do VPS antes (docker compose stop backend).
set -euo pipefail
cd /opt/michelin
: "${NEON_URL:?defina NEON_URL}"
NEON_URL="${NEON_URL/-pooler./.}"
STAMP=$(date +%F_%H%M)

if docker compose ps --status running backend | grep -q backend; then
  echo "✘ Backend do VPS ainda rodando — pare com: docker compose stop backend"; exit 1
fi

COUNT_SQL="select table_name || '=' || (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from public.%I', table_name), false, true, '')))[1]::text
           from information_schema.tables where table_schema='public' and table_type='BASE TABLE' order by 1"
pg() { docker run --rm -i postgres:18 "$@"; }

echo "▶ 1/4 Backup de segurança do Neon atual"
pg pg_dump "$NEON_URL" -n public -Fc --no-owner --no-privileges > "/opt/michelin/backups/neon-antes-rollback-$STAMP.dump"

echo "▶ 2/4 Exportando do VPS"
docker compose exec -T postgres pg_dump -U michelin -d michelin -n public -Fc --no-owner --no-privileges > "/tmp/vps-$STAMP.dump"
docker compose exec -T postgres psql -U michelin -d michelin -Atc "$COUNT_SQL" > "/tmp/contagem-vps-$STAMP.txt"

echo "▶ 3/4 Restaurando no Neon"
pg psql "$NEON_URL" -v ON_ERROR_STOP=1 -qc "drop schema if exists public cascade; create schema public;"
pg pg_restore -l < "/tmp/vps-$STAMP.dump" | grep -v ' SCHEMA - public ' > "/tmp/lista-$STAMP.txt"
docker run --rm -i -v /tmp:/tmp postgres:18 pg_restore -d "$NEON_URL" --no-owner --no-privileges --exit-on-error \
  -L "/tmp/lista-$STAMP.txt" "/tmp/vps-$STAMP.dump"

echo "▶ 4/4 Conferindo"
pg psql "$NEON_URL" -Atc "$COUNT_SQL" > "/tmp/contagem-neon-$STAMP.txt"
if diff -u "/tmp/contagem-vps-$STAMP.txt" "/tmp/contagem-neon-$STAMP.txt"; then
  echo "✔ Neon com os mesmos dados do VPS. Agora: religar o Railway (railway up) e desfazer o redirecionamento da Vercel."
else
  echo "✘ DIFERENÇA — investigar antes de religar o Railway"; exit 1
fi
