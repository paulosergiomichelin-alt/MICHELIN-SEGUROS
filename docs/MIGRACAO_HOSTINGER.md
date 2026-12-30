# Projeto de Migração — Vercel + Railway + Neon ➜ VPS Hostinger KVM 2

> **Princípio de segurança:** o sistema atual continua no ar, intocado, até o novo estar
> 100% testado. Nada é cancelado ou apagado antes da Etapa 9. Cada etapa tem critério de
> conclusão e plano de volta (rollback).

---

## 1. Situação atual (levantada em 30/12/2026)

| Componente | Onde roda hoje | Destino |
|---|---|---|
| Frontend (React/Vite → `dist/`) | Vercel — `michelin-seguros.vercel.app` | VPS (servido pelo Caddy) |
| Backend (Node 24, Express, socket.io, `server.ts`) | Railway — Docker | VPS (Docker) |
| Banco PostgreSQL 18 (39 tabelas, 33 MB, sem extensões) | Neon | VPS (Docker, PostgreSQL 18) |
| Login (Firebase Auth) | Google Firebase | **Continua** (grátis) |
| Arquivos/documentos (Firebase Storage) | Google Firebase | **Continua** |
| E-mail do domínio | Outlook / Microsoft | **Continua — não será tocado** |
| Monitoramento (Datadog) | Datadog | Decidir: desligar ou manter |

Plataformas canceladas ao final: **Vercel, Railway, Neon** (e possivelmente Datadog).

---

## 2. Arquitetura de destino

```
Internet ──HTTPS──► Caddy (portas 80/443, SSL automático Let's Encrypt)
                      ├── /              → arquivos estáticos do frontend (dist/)
                      ├── /api/*         → backend:3000
                      └── /socket.io/*   → backend:3000 (WebSocket)

Rede interna Docker (não exposta à internet):
   backend (Node 24)  ──►  postgres:18 (volume persistente)

Backup diário 03:00 → pg_dump → /backups (14 dias) + cópia externa (nuvem)
```

Tudo roda com **Docker Compose** (`postgres`, `backend`, `caddy`), com reinício automático.

**Endereço do sistema:** usar um **subdomínio**, ex.: `sistema.SEUDOMINIO.com.br`.
Isso exige criar **apenas um registro DNS novo (tipo A)** — os registros do Outlook
(MX, SPF, DKIM, autodiscover) **não são alterados**, então o e-mail não corre risco.

---

## 3. Etapas

### Etapa 0 — Preparação (antes de mexer no VPS)

| # | Tarefa | Responsável |
|---|---|---|
| 0.1 | Contratar VPS KVM 2 — **Ubuntu 24.04 puro**, região **Brasil** se houver | Paulo |
| 0.2 | Informar IP + senha root do VPS | Paulo |
| 0.3 | Informar o domínio e onde está registrado (Registro.br, GoDaddy, Microsoft…) | Paulo |
| 0.4 | Escolher o subdomínio (sugestão: `sistema.`) | Paulo |
| 0.5 | **Backup completo do Neon** (`pg_dump`) salvo no computador local | Claude |
| 0.6 | Exportar todas as variáveis de ambiente do Railway e da Vercel para arquivo local seguro | Claude |
| 0.7 | Garantir acesso ao Firebase Console, Google Cloud Console (OAuth Gmail) e Azure/Entra (OAuth Microsoft) | Paulo |
| 0.8 | Refazer login da Vercel CLI (`vercel login`) | Paulo |

**Concluída quando:** backup do banco existe localmente e foi aberto/validado.
**Rollback:** nada foi alterado.

---

### Etapa 1 — Proteger o servidor

1. Atualizar o sistema (`apt update && apt upgrade`).
2. Criar usuário `deploy` com sudo; acesso SSH **por chave**.
3. Desativar login root e login por senha no SSH.
4. Firewall (UFW): liberar apenas **22, 80, 443**. Banco **nunca** exposto.
5. `fail2ban` (bloqueia tentativas de invasão por SSH).
6. Atualizações de segurança automáticas (`unattended-upgrades`).
7. Fuso horário `America/Sao_Paulo`, swap de 2 GB.

**Concluída quando:** login só por chave funciona; root/senha recusados; `ufw status` correto.
**Rollback:** reinstalar o SO pelo painel Hostinger (nada de produção depende do VPS ainda).

---

### Etapa 2 — Instalar a base

1. Docker Engine + Docker Compose.
2. Estrutura em `/opt/michelin/`:
   - `docker-compose.yml`, `Caddyfile`, `.env` (permissão 600)
   - `app/` (código do GitHub), `backups/`, `scripts/`
3. Clonar o repositório `MICHELIN-SEGUROS` (branch `main`).

**Concluída quando:** `docker run hello-world` funciona e código está no servidor.

---

### Etapa 3 — Banco de dados (ensaio)

1. Subir `postgres:18` com volume persistente e senha forte, acessível só pela rede Docker.
2. Restaurar o backup da Etapa 0.5.
3. **Validação obrigatória:** comparar, tabela por tabela, a contagem de linhas Neon × VPS.
   Qualquer diferença = parar e investigar.

**Concluída quando:** 39 tabelas, contagens idênticas.
**Rollback:** apagar o volume e restaurar de novo (o Neon segue sendo o banco oficial).

---

### Etapa 4 — Backups automáticos (antes de qualquer dado real!)

1. Script `backup.sh`: `pg_dump` compactado diário às **03:00**, mantém **14 dias**.
2. Cópia externa diária (fora do VPS) — Google Drive ou OneDrive via `rclone`.
3. Snapshot semanal do VPS pelo painel Hostinger.
4. **Teste de restauração:** restaurar um backup num banco temporário e conferir contagens.

**Concluída quando:** existe backup local + externo, e uma restauração de teste deu certo.

---

### Etapa 5 — Backend e frontend (endereço provisório)

1. Backend em Docker com as variáveis do Railway, ajustando:
   - `DATABASE_URL` → Postgres local (`postgres://...@postgres:5432/...`)
   - `CORS_ORIGIN` → `https://sistema.SEUDOMINIO.com.br`
   - `*_REDIRECT_URI` (Gmail/Microsoft/Agenda) → novo domínio
   - **Driver do banco:** ✅ feito — `_api/lib/db.ts` escolhe o driver pelo host
     (Neon → `@neondatabase/serverless`; outro Postgres → `pg`). `DB_DRIVER=pg|neon` força um deles.
     Testado contra o banco real: consulta + transação nos dois drivers.
2. Frontend: `npm run build` com as variáveis `VITE_*` da Vercel; `VITE_API_URL` aponta para o
   mesmo domínio. Caddy serve o `dist/`.
3. Caddy com SSL automático; regras equivalentes ao `vercel.json` (headers de segurança,
   cache de `/assets`, fallback SPA para `index.html`, proxy de `/api` e `/socket.io`).

Antes do DNS, testar pelo IP / subdomínio temporário.

**Concluída quando:** `https://<novo>/api/health` → `"postgres":"online"`.
**Rollback:** sistema antigo continua sendo o oficial; nada a desfazer.

---

### Etapa 6 — Liberar o novo domínio nos serviços externos

**Adicionar** (sem remover os antigos, para os dois sistemas funcionarem em paralelo):

| Serviço | O que adicionar |
|---|---|
| Firebase Console → Authentication → Domínios autorizados | `sistema.SEUDOMINIO.com.br` |
| Google Cloud Console → OAuth (Gmail/Agenda) → URIs de redirecionamento | URIs com o novo domínio |
| Azure / Entra ID → App (Outlook/Agenda) → Redirect URIs | URIs com o novo domínio |
| DNS do domínio | **Somente** registro **A**: `sistema` → IP do VPS |

⚠️ **Não alterar** registros MX, TXT (SPF), CNAME `autodiscover`, `selector1/selector2` (DKIM) —
são do Outlook.

**Concluída quando:** novo endereço abre com cadeado (HTTPS) e o login Firebase funciona.

---

### Etapa 7 — Testes de aceitação (com cópia dos dados)

Testar no **novo** endereço, marcando cada item:

- [ ] Login / logout / recuperação de senha
- [ ] Dashboard e cards da Carteira (filtros por seguradora/produto)
- [ ] Clientes: listar, buscar, abrir, editar, criar
- [ ] Documentos/anexos: upload, visualizar PDF, download
- [ ] Leads, campanhas, relatórios
- [ ] Consulta CNPJ, seguradoras, NFS-e
- [ ] E-mail e agenda: conectar conta Gmail/Microsoft
- [ ] Atualização em tempo real (socket.io) entre duas abas
- [ ] Celular (layout e rolagem)
- [ ] Reinício do VPS → sistema volta sozinho

⚠️ Alterações feitas nesta fase **serão descartadas** na virada (o banco é recarregado do Neon).

**Concluída quando:** todos os itens OK e aprovados pelo Paulo.

---

### Etapa 8 — Virada (dia D)

Fazer em horário sem uso (noite ou fim de semana). Duração estimada: **~30 minutos**.

1. Avisar usuários: "sistema em manutenção por 30 min".
2. Parar o backend no Railway (congela gravações no Neon).
3. `pg_dump` final do Neon → restaurar no VPS → **conferir contagens tabela por tabela**.
4. Subir o backend no VPS e checar `/api/health`.
5. Na Vercel, trocar o projeto por um **redirecionamento** de `michelin-seguros.vercel.app`
   ➜ novo endereço (para links/favoritos antigos continuarem funcionando).
6. Teste rápido: login, abrir cliente, abrir documento.
7. Liberar usuários.

**Rollback (até 7 dias após a virada):**
1. `pg_dump` do VPS → restaurar no Neon (preserva o que foi gravado no novo sistema).
2. Religar o Railway e desfazer o redirecionamento da Vercel.

---

### Etapa 9 — Acompanhamento e cancelamentos

| Quando | Ação |
|---|---|
| Dias 1–7 | Monitorar logs, backups diários e uso de CPU/RAM/disco |
| Dia 7 | Se tudo OK: **cancelar Railway** |
| Dia 14 | Último dump do Neon guardado localmente → **cancelar Neon** |
| Dia 14 | Vercel: manter só o redirecionamento (plano grátis) ou desligar |
| Dia 14 | Datadog: cancelar se não for usado |

---

## 4. Riscos e prevenções

| Risco | Prevenção |
|---|---|
| Perda de dados na cópia | Contagem por tabela nas Etapas 3 e 8; Neon mantido 14 dias |
| E-mail Outlook parar | Usar subdomínio; só criar registro A; não tocar MX/TXT/CNAME |
| Login Google/Microsoft falhar | Adicionar novos domínios/URIs **antes** da virada (Etapa 6) |
| Servidor invadido | SSH só por chave, firewall, fail2ban, atualizações automáticas, banco fechado |
| Disco/servidor perdido | Backup diário externo + snapshot semanal + restauração testada |
| Driver Neon incompatível | ✅ Driver `pg` já implementado e testado |
| Sistema não volta após reboot | `restart: unless-stopped` no Docker; testado na Etapa 7 |

## 5. Pontos de atenção encontrados no código

- `VITE_OPENROUTER_API_KEY` está no frontend → a chave fica visível para qualquer visitante.
  Recomendado mover chamadas de IA para o backend (não bloqueia a migração).
- `GMAIL_REDIRECT_URI` e `MICROSOFT_REDIRECT_URI` no Railway apontam para `localhost:3001`
  (só as de agenda usam o domínio real). Na migração, todas passam a usar o novo domínio.
- O repositório no GitHub é **público**. Não há chaves completas no código, mas a lógica do
  sistema fica visível. Recomendado torná-lo privado (o VPS passa a usar uma *deploy key*).
- O Neon tem um schema `neon_auth` (9 tabelas, recurso do Neon) que o sistema não usa — a
  migração copia apenas o schema `public`.
- `EMAIL_ENCRYPTION_KEY` precisa ser **exatamente** a mesma do Railway, senão as contas de
  e-mail conectadas deixam de funcionar.

## 6. Arquivos prontos (pasta `deploy/`)

| Arquivo | Uso |
|---|---|
| `setup-servidor.sh` | Etapas 1–2: atualiza, cria usuário `deploy`, firewall, fail2ban, swap, Docker. `--travar` desativa root/senha **só depois** de testar o acesso por chave |
| `docker-compose.yml` | Postgres 18 (fechado), backend e Caddy, com reinício automático |
| `Caddyfile` | SSL automático + regras equivalentes ao `vercel.json` |
| `env.producao.example` | Modelo do `.env` do servidor |
| `migrar-banco.sh` | Etapas 3 e 8: Neon → VPS e comparação de contagens tabela por tabela (para se houver diferença) |
| `backup.sh` | Etapa 4: backup diário validado, 14 dias + cópia externa via rclone |
| `deploy.sh` | Baixa o código, gera o frontend, sobe os containers e confere `/api/health` |

Backup de segurança local feito em 30/12/2026: `Desktop\BACKUP-BANCO-MICHELIN\2026-12-30`
(JSON, 39 tabelas, 5.306 linhas).

## 7. Acompanhamento

| Etapa | Status | Data |
|---|---|---|
| 0 — Preparação | ⏳ backup local, driver e scripts prontos; aguardando VPS | 30/12/2026 |
| 1 — Proteger servidor | ⬜ | |
| 2 — Base | ⬜ | |
| 3 — Banco (ensaio) | ⬜ | |
| 4 — Backups | ⬜ | |
| 5 — Backend/frontend | ⬜ | |
| 6 — Domínio e serviços | ⬜ | |
| 7 — Testes | ⬜ | |
| 8 — Virada | ⬜ | |
| 9 — Cancelamentos | ⬜ | |
