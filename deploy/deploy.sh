#!/usr/bin/env bash
# Atualiza o sistema no VPS: baixa o código, gera o frontend e (re)sobe os containers.
# Rodar como deploy em /opt/michelin:   bash app/deploy/deploy.sh [branch]
set -euo pipefail
cd /opt/michelin
BRANCH="${1:-main}"

[ -f .env ] || { echo "Falta /opt/michelin/.env (ver app/deploy/env.producao.example)"; exit 1; }

echo "▶ Código ($BRANCH)"
if [ -d app/.git ]; then
  git -C app fetch --quiet origin && git -C app checkout --quiet "$BRANCH" && git -C app reset --quiet --hard "origin/$BRANCH"
else
  git clone --quiet --branch "$BRANCH" https://github.com/paulosergiomichelin-alt/MICHELIN-SEGUROS.git app
fi
echo "  commit: $(git -C app log -1 --format='%h %s')"

echo "▶ Build do frontend (Vite) num container descartável"
docker run --rm \
  --env-file <(grep -E '^VITE_' .env) \
  --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v /opt/michelin/app:/app -w /app \
  node:24-alpine sh -c "npm ci --no-audit --no-fund --loglevel=error && npm run build"

echo "▶ Agendamento do backup (03:00 todo dia)"
chmod +x app/deploy/*.sh
CRON_LINE='0 3 * * * /opt/michelin/app/deploy/backup.sh >> /opt/michelin/backups/backup.log 2>&1'
( crontab -l 2>/dev/null | grep -vF 'deploy/backup.sh'; echo "$CRON_LINE" ) | crontab -

echo "▶ Containers"
cp app/deploy/docker-compose.yml docker-compose.yml
docker compose up -d --build --remove-orphans

echo "▶ Aguardando backend"
for i in $(seq 1 30); do
  if docker compose exec -T backend wget -qO- http://127.0.0.1:3000/api/health 2>/dev/null | grep -q '"postgres":"online"'; then
    echo "✔ Backend no ar com banco online"; docker image prune -f >/dev/null; exit 0
  fi
  sleep 3
done
echo "✘ Backend não respondeu com banco online — ver: docker compose logs backend --tail 100"
exit 1
