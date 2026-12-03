-- Cloudflare D1 Schema for KasirToko Sales Relay (Store & Forward)
-- Run: wrangler d1 execute kasirtoko_sales_db --remote --file=schema.sql

CREATE TABLE IF NOT EXISTS stores (
  store_id TEXT PRIMARY KEY,
  store_name TEXT NOT NULL,
  relay_token_hash TEXT NOT NULL,
  telegram_chat_id TEXT,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS store_snapshots (
  store_id TEXT PRIMARY KEY,
  snapshot_json TEXT NOT NULL,
  snapshot_version INTEGER NOT NULL DEFAULT 1,
  updated_by_device TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS relay_outbox (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  store_id TEXT NOT NULL,
  event_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  salesperson_name TEXT NOT NULL,
  event_type TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending',
  acked_by TEXT,
  acked_at TEXT,
  created_at TEXT NOT NULL,
  UNIQUE(store_id, event_id)
);

CREATE INDEX IF NOT EXISTS idx_relay_outbox_store_status
  ON relay_outbox (store_id, status, id);
