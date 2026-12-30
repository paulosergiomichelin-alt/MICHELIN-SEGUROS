#!/usr/bin/env bash
# Etapa 4 — prova que o backup mais recente restaura de verdade.
# Restaura num banco TEMPORÁRIO (michelin_teste), compara contagens com o banco real e apaga.
#   bash app/deploy/testar-restauracao.sh [arquivo.dump]
set -euo pipefail
cd /opt/michelin
DUMP="${1:-$(ls -t /opt/michelin/backups/michelin-*.dump | head -1)}"
echo "▶ Testando: $DUMP"

COUNT_SQL="select table_name || '=' || (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from public.%I', table_name), false, true, '')))[1]::text
           from information_schema.tables where table_schema='public' and table_type='BASE TABLE' order by 1"
psqlc() { docker compose exec -T postgres psql -U michelin -v ON_ERROR_STOP=1 "$@"; }

psqlc -d michelin -qc "drop database if exists michelin_teste" -c "create database michelin_teste"
docker compose cp "$DUMP" postgres:/tmp/teste.dump
docker compose exec -T postgres pg_restore -U michelin -d michelin_teste --no-owner --exit-on-error /tmp/teste.dump
docker compose exec -T postgres rm -f /tmp/teste.dump

psqlc -d michelin_teste -Atc "$COUNT_SQL" > /tmp/contagem-teste.txt
psqlc -d michelin -Atc "$COUNT_SQL" > /tmp/contagem-real.txt
psqlc -d michelin -qc "drop database michelin_teste"

echo "  tabelas restauradas: $(wc -l < /tmp/contagem-teste.txt)"
if diff -q /tmp/contagem-real.txt /tmp/contagem-teste.txt >/dev/null; then
  echo "✔ Restauração OK — contagens idênticas ao banco atual"
else
  echo "⚠ Contagens diferentes do banco atual (normal se houve uso depois do backup):"
  diff /tmp/contagem-real.txt /tmp/contagem-teste.txt || true
fi
