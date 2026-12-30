import { drizzle as drizzleNeon } from 'drizzle-orm/neon-serverless';
import { drizzle as drizzlePg, type NodePgDatabase } from 'drizzle-orm/node-postgres';
import { Pool as NeonPool, neonConfig } from '@neondatabase/serverless';
import pg from 'pg';
import ws from 'ws';
import * as schema from '../db/schema';

// Dois drivers, escolhidos pelo host do DATABASE_URL:
//  - Neon (*.neon.tech): neon-serverless via WebSocket. NÃO usar neon-http — ele não suporta
//    transações (getDb().transaction()), necessárias no bootstrap de onboarding, nos locks
//    distribuídos e no endpoint _batch.
//  - Qualquer outro Postgres (ex.: VPS Hostinger): node-postgres (pg) padrão via TCP.
// Ambos expõem a mesma API do Drizzle (PgDatabase), inclusive transações.
neonConfig.webSocketConstructor = ws;

type Db = NodePgDatabase<typeof schema>;
let _db: Db | null = null;

export function isNeonUrl(url: string): boolean {
  try {
    return new URL(url).hostname.endsWith('.neon.tech');
  } catch {
    return false;
  }
}

export function getDb(): Db {
  if (_db) return _db;
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error('DATABASE_URL não definida — configure .env (dev) ou a env var do servidor (prod)');

  // DB_DRIVER=pg|neon força um driver (útil para testar o pg contra o Neon); padrão: pelo host.
  const forced = process.env.DB_DRIVER;
  const useNeon = forced ? forced === 'neon' : isNeonUrl(url);

  if (useNeon) {
    _db = drizzleNeon(new NeonPool({ connectionString: url }), { schema }) as unknown as Db;
  } else {
    const pool = new pg.Pool({ connectionString: url, max: 10, idleTimeoutMillis: 30_000 });
    pool.on('error', (err) => process.stderr.write(`[db] erro no pool pg: ${err.message}\n`));
    _db = drizzlePg(pool, { schema });
  }
  return _db;
}
