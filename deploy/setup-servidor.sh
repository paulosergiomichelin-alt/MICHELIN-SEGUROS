#!/usr/bin/env bash
# Etapas 1 e 2 — prepara um Ubuntu 24.04 novo. Rodar como root:
#   bash setup-servidor.sh            → instala tudo e cria o usuário deploy (NÃO trava o root ainda)
#   bash setup-servidor.sh --travar   → só depois de confirmar que `ssh deploy@IP` funciona:
#                                       desativa login root e por senha
set -euo pipefail

DEPLOY_USER=deploy
PUBKEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGY8r2P/acs5lIG5h831g5kp1Ycp42IF5MvWaw8xnvc3 michelin-vps'

[ "$(id -u)" = 0 ] || { echo "Rode como root"; exit 1; }

if [ "${1:-}" = "--travar" ]; then
  [ -s /home/$DEPLOY_USER/.ssh/authorized_keys ] || { echo "Chave do deploy ausente — abortando para não perder acesso"; exit 1; }
  cat > /etc/ssh/sshd_config.d/99-michelin.conf <<'EOF'
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
EOF
  sshd -t && systemctl reload ssh
  echo "✔ SSH travado: só chave, sem root. (Acesso de emergência: console do painel Hostinger)"
  exit 0
fi

export DEBIAN_FRONTEND=noninteractive

echo "▶ Atualizando sistema"
apt-get update -q && apt-get -yq upgrade
apt-get -yq install ca-certificates curl git ufw fail2ban unattended-upgrades rclone jq

echo "▶ Fuso horário"
timedatectl set-timezone America/Sao_Paulo

echo "▶ Swap 2G"
if ! swapon --show | grep -q /swapfile; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  grep -q /swapfile /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

echo "▶ Usuário $DEPLOY_USER"
id $DEPLOY_USER &>/dev/null || adduser --disabled-password --gecos "" $DEPLOY_USER
usermod -aG sudo $DEPLOY_USER
echo "$DEPLOY_USER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-$DEPLOY_USER && chmod 440 /etc/sudoers.d/90-$DEPLOY_USER
install -d -m 700 -o $DEPLOY_USER -g $DEPLOY_USER /home/$DEPLOY_USER/.ssh
touch /home/$DEPLOY_USER/.ssh/authorized_keys
grep -qF "$PUBKEY" /home/$DEPLOY_USER/.ssh/authorized_keys || echo "$PUBKEY" >> /home/$DEPLOY_USER/.ssh/authorized_keys
chown $DEPLOY_USER:$DEPLOY_USER /home/$DEPLOY_USER/.ssh/authorized_keys && chmod 600 /home/$DEPLOY_USER/.ssh/authorized_keys

echo "▶ Firewall"
ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow 443/udp
ufw --force enable

echo "▶ fail2ban"
cat > /etc/fail2ban/jail.d/sshd.local <<'EOF'
[sshd]
enabled = true
maxretry = 5
bantime = 1h
EOF
systemctl enable --now fail2ban && systemctl restart fail2ban

echo "▶ Atualizações automáticas de segurança"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

echo "▶ Docker"
if ! command -v docker &>/dev/null; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -q
  apt-get -yq install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
usermod -aG docker $DEPLOY_USER
# Logs do Docker com limite de tamanho (evita encher o disco)
cat > /etc/docker/daemon.json <<'EOF'
{ "log-driver": "json-file", "log-opts": { "max-size": "20m", "max-file": "5" } }
EOF
systemctl restart docker

echo "▶ Pastas"
install -d -m 750 -o $DEPLOY_USER -g $DEPLOY_USER /opt/michelin /opt/michelin/backups

echo
echo "✔ Pronto. Próximo passo: testar 'ssh -i ~/.ssh/id_ed25519_hostinger $DEPLOY_USER@IP'"
echo "  e, se entrar, rodar: bash setup-servidor.sh --travar"
