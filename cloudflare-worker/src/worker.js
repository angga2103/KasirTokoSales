/**
 * KasirToko Sales Relay Worker (Store & Forward via Cloudflare Worker + D1).
 * Enables field sales devices to work 100% offline-first and sync even when
 * the single store Admin phone is powered off or out of battery.
 */

const JSON_HEADERS = {
  'content-type': 'application/json; charset=utf-8',
  'access-control-allow-origin': '*',
  'access-control-allow-methods': 'GET, POST, OPTIONS',
  'access-control-allow-headers': 'Content-Type, Authorization, X-Relay-Token',
};

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

function getDb(env) {
  return env.DB ?? env.kasirtoko_sales_db;
}

async function sha256Hex(value) {
  const encoded = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest('SHA-256', encoded);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

function constantTimeEquals(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function extractToken(request) {
  const headerToken = request.headers.get('x-relay-token');
  if (headerToken && headerToken.trim().length > 0) {
    return headerToken.trim();
  }
  const authHeader = request.headers.get('authorization') || '';
  if (authHeader.toLowerCase().startsWith('bearer ')) {
    return authHeader.slice(7).trim();
  }
  return '';
}

async function authorizeRequest(request, env, storeId) {
  const token = extractToken(request);
  if (!token) {
    return { ok: false, status: 401, error: 'Token relay wajib diisi.' };
  }
  const tokenHash = await sha256Hex(token);

  if (env.RELAY_API_TOKEN && env.RELAY_API_TOKEN.trim().length > 0) {
    const expectedHash = await sha256Hex(env.RELAY_API_TOKEN.trim());
    if (constantTimeEquals(tokenHash, expectedHash)) {
      return { ok: true, tokenHash };
    }
  }

  if (storeId) {
    const row = await getDb(env).prepare(
      'SELECT relay_token_hash FROM stores WHERE store_id = ?',
    )
      .bind(storeId)
      .first();
    if (row && constantTimeEquals(tokenHash, row.relay_token_hash)) {
      return { ok: true, tokenHash };
    }
  }

  return { ok: false, status: 403, error: 'Token relay tidak valid.' };
}

async function parseJsonBody(request) {
  try {
    return await request.json();
  } catch {
    return null;
  }
}

async function notifyTelegram(env, text) {
  if (!env.TELEGRAM_BOT_TOKEN || !env.TELEGRAM_CHAT_ID) {
    return;
  }
  try {
    await fetch(
      `https://api.telegram.org/bot${env.TELEGRAM_BOT_TOKEN}/sendMessage`,
      {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({
          chat_id: env.TELEGRAM_CHAT_ID,
          text,
        }),
      },
    );
  } catch {
    // Non-fatal: sync must succeed even if Telegram notification fails.
  }
}

async function handlePublishSnapshot(request, env) {
  const body = await parseJsonBody(request);
  const storeId = (body?.storeId || '').toString().trim();
  if (!storeId || !body?.snapshot) {
    return jsonResponse(
      { ok: false, error: 'storeId dan snapshot wajib diisi.' },
      400,
    );
  }

  const auth = await authorizeRequest(request, env, storeId);
  if (!auth.ok) {
    return jsonResponse({ ok: false, error: auth.error }, auth.status);
  }

  const now = new Date().toISOString();
  const deviceId = (body.deviceId || 'admin-device').toString().trim();
  const storeName = (body.storeName || storeId).toString().trim();
  const snapshotJson = JSON.stringify(body.snapshot);

  await getDb(env).prepare(
    `INSERT INTO stores (store_id, store_name, relay_token_hash, updated_at)
     VALUES (?, ?, ?, ?)
     ON CONFLICT(store_id) DO UPDATE SET
       store_name = excluded.store_name,
       updated_at = excluded.updated_at`,
  )
    .bind(storeId, storeName, auth.tokenHash, now)
    .run();

  await getDb(env).prepare(
    `INSERT INTO store_snapshots (store_id, snapshot_json, snapshot_version, updated_by_device, updated_at)
     VALUES (?, ?, 1, ?, ?)
     ON CONFLICT(store_id) DO UPDATE SET
       snapshot_json = excluded.snapshot_json,
       snapshot_version = store_snapshots.snapshot_version + 1,
       updated_by_device = excluded.updated_by_device,
       updated_at = excluded.updated_at`,
  )
    .bind(storeId, snapshotJson, deviceId, now)
    .run();

  const updatedSnapshot = await getDb(env).prepare(
    'SELECT snapshot_version FROM store_snapshots WHERE store_id = ?',
  )
    .bind(storeId)
    .first();

  return jsonResponse({
    ok: true,
    storeId,
    snapshotVersion: updatedSnapshot?.snapshot_version ?? 1,
    updatedAt: now,
  });
}

async function handleGetSnapshot(request, env, url) {
  const storeId = (url.searchParams.get('storeId') || '').trim();
  if (!storeId) {
    return jsonResponse({ ok: false, error: 'Query storeId wajib diisi.' }, 400);
  }

  const auth = await authorizeRequest(request, env, storeId);
  if (!auth.ok) {
    return jsonResponse({ ok: false, error: auth.error }, auth.status);
  }

  const row = await getDb(env).prepare(
    'SELECT snapshot_json, snapshot_version, updated_by_device, updated_at FROM store_snapshots WHERE store_id = ?',
  )
    .bind(storeId)
    .first();

  if (!row) {
    return jsonResponse(
      { ok: false, error: 'Snapshot toko belum tersedia di relay.' },
      404,
    );
  }

  const ackedRows = await getDb(env).prepare(
    `SELECT event_id
     FROM relay_outbox
     WHERE store_id = ? AND status = 'acked'
     ORDER BY id DESC
     LIMIT 500`,
  )
    .bind(storeId)
    .all();

  const ackedEventIds = (ackedRows.results || []).map((r) => r.event_id);

  return jsonResponse({
    ok: true,
    storeId,
    snapshotVersion: row.snapshot_version,
    updatedByDevice: row.updated_by_device,
    updatedAt: row.updated_at,
    ackedEventIds,
    snapshot: JSON.parse(row.snapshot_json),
  });
}

async function handlePushOutbox(request, env) {
  const body = await parseJsonBody(request);
  const storeId = (body?.storeId || '').toString().trim();
  const events = Array.isArray(body?.events) ? body.events : [];
  if (!storeId || events.length === 0) {
    return jsonResponse(
      { ok: false, error: 'storeId dan daftar events wajib diisi.' },
      400,
    );
  }

  const auth = await authorizeRequest(request, env, storeId);
  if (!auth.ok) {
    return jsonResponse({ ok: false, error: auth.error }, auth.status);
  }

  const acceptedEventIds = [];
  let newlyInsertedCount = 0;
  let duplicateCount = 0;
  const defaultDevice = (body.deviceId || 'sales-device').toString().trim();

  for (const event of events) {
    const eventId = (event?.eventId || '').toString().trim();
    const eventType = (event?.eventType || '').toString().trim();
    const salespersonName = (event?.salespersonName || 'Sales').toString().trim();
    if (!eventId || !eventType) {
      continue;
    }

    const payloadJson = JSON.stringify(event.payload ?? {});
    const createdAt = (event.createdAt || new Date().toISOString()).toString();
    const deviceId = (event.deviceId || defaultDevice).toString().trim();

    const insertResult = await getDb(env).prepare(
      `INSERT OR IGNORE INTO relay_outbox
       (store_id, event_id, device_id, salesperson_name, event_type, payload_json, status, created_at)
       VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)`,
    )
      .bind(
        storeId,
        eventId,
        deviceId,
        salespersonName,
        eventType,
        payloadJson,
        createdAt,
      )
      .run();

    const insertedChanges = insertResult?.meta?.changes ?? 0;
    if (insertedChanges > 0) {
      newlyInsertedCount += 1;
    } else {
      duplicateCount += 1;
    }
    acceptedEventIds.push(eventId);
  }

  if (newlyInsertedCount > 0) {
    await notifyTelegram(
      env,
      `KasirToko Sales (${storeId}): menerima ${newlyInsertedCount} transaksi/data baru.`,
    );
  }

  return jsonResponse({
    ok: true,
    acceptedEventIds,
    newlyInsertedCount,
    duplicateCount,
  });
}

async function handleGetOutbox(request, env, url) {
  const storeId = (url.searchParams.get('storeId') || '').trim();
  const status = (url.searchParams.get('status') || 'pending').trim();
  if (!storeId) {
    return jsonResponse({ ok: false, error: 'Query storeId wajib diisi.' }, 400);
  }

  const auth = await authorizeRequest(request, env, storeId);
  if (!auth.ok) {
    return jsonResponse({ ok: false, error: auth.error }, auth.status);
  }

  const result = await getDb(env).prepare(
    `SELECT event_id, device_id, salesperson_name, event_type, payload_json, status, created_at
     FROM relay_outbox
     WHERE store_id = ? AND status = ?
     ORDER BY id ASC
     LIMIT 200`,
  )
    .bind(storeId, status)
    .all();

  const events = (result.results || []).map((row) => ({
    eventId: row.event_id,
    deviceId: row.device_id,
    salespersonName: row.salesperson_name,
    eventType: row.event_type,
    payload: JSON.parse(row.payload_json),
    status: row.status,
    createdAt: row.created_at,
  }));

  return jsonResponse({ ok: true, storeId, events });
}

async function handleAckOutbox(request, env) {
  const body = await parseJsonBody(request);
  const storeId = (body?.storeId || '').toString().trim();
  const eventIds = Array.isArray(body?.eventIds) ? body.eventIds : [];
  if (!storeId || eventIds.length === 0) {
    return jsonResponse(
      { ok: false, error: 'storeId dan eventIds wajib diisi.' },
      400,
    );
  }

  const auth = await authorizeRequest(request, env, storeId);
  if (!auth.ok) {
    return jsonResponse({ ok: false, error: auth.error }, auth.status);
  }

  const ackedBy = (body.deviceId || 'admin-device').toString().trim();
  const now = new Date().toISOString();

  for (const rawId of eventIds) {
    const eventId = (rawId || '').toString().trim();
    if (!eventId) continue;
    await getDb(env).prepare(
      `UPDATE relay_outbox
       SET status = 'acked', acked_by = ?, acked_at = ?
       WHERE store_id = ? AND event_id = ?`,
    )
      .bind(ackedBy, now, storeId, eventId)
      .run();
  }

  return jsonResponse({ ok: true, ackedCount: eventIds.length });
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: JSON_HEADERS });
    }

    const url = new URL(request.url);
    const path = url.pathname;

    if (request.method === 'GET' && path === '/health') {
      return jsonResponse({
        ok: true,
        service: 'kasirtoko-sales-relay',
        dbConnected: Boolean(getDb(env)),
        timestamp: new Date().toISOString(),
      });
    }

    if (!getDb(env)) {
      return jsonResponse(
        { ok: false, error: 'Database D1 belum terhubung pada binding Worker.' },
        500,
      );
    }

    if (request.method === 'POST' && path === '/api/v1/relay/snapshot') {
      return handlePublishSnapshot(request, env);
    }
    if (request.method === 'GET' && path === '/api/v1/relay/snapshot') {
      return handleGetSnapshot(request, env, url);
    }
    if (request.method === 'POST' && path === '/api/v1/relay/outbox') {
      return handlePushOutbox(request, env);
    }
    if (request.method === 'GET' && path === '/api/v1/relay/outbox') {
      return handleGetOutbox(request, env, url);
    }
    if (request.method === 'POST' && path === '/api/v1/relay/ack') {
      return handleAckOutbox(request, env);
    }

    return jsonResponse({ ok: false, error: 'Endpoint tidak ditemukan.' }, 404);
  },
};
