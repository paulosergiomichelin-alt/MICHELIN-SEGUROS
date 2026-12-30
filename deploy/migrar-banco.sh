#!/usr/bin/env bash
# Etapas 3 e 8 — copia o banco do Neon para o Postgres do VPS e confere tabela por tabela.
#   NEON_URL='postgresql://...neon.tech/neondb?sslmode=require' bash app/deploy/migrar-banco.sh
# Usa a URL SEM "-pooler" no host (conexão direta; pg_dump não deve passar pelo PgBouncer).
# ATENÇÃO: apaga e recria o conteúdo do banco do VPS.
set -euo pipefail
cd /opt/michelin
: "${NEON_URL:?defina NEON_URL}"
NEON_URL="${NEON_URL/-pooler./.}"
STAMP=$(date +%F_%H%M)
DUMP="/opt/michelin/backups/neon-$STAMP.dump"

COUNT_SQL="select table_name || '=' || (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from public.%I', table_name), false, true, '')))[1]::text
           from information_schema.tables where table_schema='public' and table_type='BASE TABLE' order by 1"

pg() { docker run --rm -i postgres:18 "$@"; }

echo "▶ 1/4 Exportando do Neon"
pg pg_dump "$NEON_URL" -n public -Fc --no-owner --no-privileges > "$DUMP"
echo "  $DUMP ($(du -h "$DUMP" | cut -f1))"

echo "▶ 2/4 Contagens no Neon"
pg psql "$NEON_URL" -Atc "$COUNT_SQL" > "/tmp/contagem-neon-$STAMP.txt"

echo "▶ 3/4 Restaurando no VPS (recria o schema public)"
docker compose exec -T postgres psql -U michelin -d michelin -v ON_ERROR_STOP=1 -qc \
  "drop schema if exists public cascade; create schema public authorization michelin;"
# Remove da lista o "CREATE SCHEMA public" (se o dump tiver), pois o schema já foi recriado acima
docker compose cp "$DUMP" postgres:/tmp/restore.dump
docker compose exec -T postgres sh -c "pg_restore -l /tmp/restore.dump | grep -v ' SCHEMA - public ' > /tmp/restore.list"
docker compose exec -T postgres pg_restore -U michelin -d michelin --no-owner --no-privileges --exit-on-error \
  -L /tmp/restore.list /tmp/restore.dump
docker compose exec -T postgres rm -f /tmp/restore.dump /tmp/restore.list

echo "▶ 4/4 Conferindo contagens"
docker compose exec -T postgres psql -U michelin -d michelin -Atc "$COUNT_SQL" > "/tmp/contagem-vps-$STAMP.txt"
if diff -u "/tmp/contagem-neon-$STAMP.txt" "/tmp/contagem-vps-$STAMP.txt"; then
  echo "✔ IDÊNTICO: $(wc -l < /tmp/contagem-vps-$STAMP.txt) tabelas, $(awk -F= '{s+=$2} END {print s}' /tmp/contagem-vps-$STAMP.txt) linhas"
else
  echo "✘ DIFERENÇA ENCONTRADA — NÃO prosseguir com a virada"; exit 1
fi
