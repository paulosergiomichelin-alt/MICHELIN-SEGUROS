#!/usr/bin/env bash
# Etapa 4 — backup diário do banco. Agendado pelo cron do usuário deploy:
#   0 3 * * * /opt/michelin/app/deploy/backup.sh >> /opt/michelin/backups/backup.log 2>&1
# Cópia externa: se existir um remote rclone chamado "nuvem" (rclone config), envia para nuvem:michelin-backups
set -euo pipefail
cd /opt/michelin
DIR=/opt/michelin/backups
KEEP_DAYS=14
FILE="$DIR/michelin-$(date +%F_%H%M).dump"

echo "[$(date '+%F %T')] iniciando backup"
docker compose exec -T postgres pg_dump -U michelin -d michelin -Fc --no-owner > "$FILE.tmp"

# Valida o arquivo antes de considerá-lo bom (lista o conteúdo do dump)
docker compose exec -T postgres pg_restore --list < "$FILE.tmp" > /dev/null
mv "$FILE.tmp" "$FILE"
echo "  ok: $FILE ($(du -h "$FILE" | cut -f1))"

find "$DIR" -name 'michelin-*.dump' -mtime +$KEEP_DAYS -delete

if rclone listremotes 2>/dev/null | grep -q '^nuvem:'; then
  rclone copy "$FILE" nuvem:michelin-backups/ && echo "  copiado para nuvem"
  rclone delete --min-age ${KEEP_DAYS}d nuvem:michelin-backups/ || true
else
  echo "  AVISO: sem cópia externa (remote rclone 'nuvem' não configurado)"
fi
