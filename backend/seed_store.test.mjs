import test from 'node:test';
import assert from 'node:assert/strict';
import { parseArgs, plannedProducts, runCli, seedStore } from './seed_store.mjs';

const env = { FIRESTORE_ACCESS_TOKEN: 'test-token-not-real' };
const storeId = 'str-owner-a';
const ownerUid = 'uid-owner-a';
const root = 'projects/iyangunshop/databases/(default)/documents';
const api = `https://firestore.googleapis.com/v1/${root}`;
const document = (name, data) => ({ name: `${root}/${name}`, fields: Object.fromEntries(
  Object.entries(data).map(([key, value]) => [key, value === null ? { nullValue: null }
    : typeof value === 'boolean' ? { booleanValue: value }
      : Number.isSafeInteger(value) ? { integerValue: String(value) } : { stringValue: value }])) });
const json = (status, data) => new Response(JSON.stringify(data), { status });

function fakeFirestore() {
  const docs = new Map([
    [`users/${ownerUid}`, document(`users/${ownerUid}`, { id: ownerUid, role: 'owner', activeStoreId: storeId })],
    [`stores/${storeId}`, document(`stores/${storeId}`, { id: storeId, ownerId: ownerUid })],
    [`stores/${storeId}/members/${ownerUid}`, document(`stores/${storeId}/members/${ownerUid}`,
      { userId: ownerUid, storeId, role: 'owner', isActive: true })],
  ]);
  docs.get(`users/${ownerUid}`).fields.createdAt = { timestampValue: '2026-12-01T00:00:00Z' };
  docs.get(`stores/${storeId}`).fields.createdAt = { timestampValue: '2026-12-01T00:00:00Z' };
  docs.get(`stores/${storeId}/members/${ownerUid}`).fields.joinedAt = { timestampValue: '2026-12-01T00:00:00Z' };
  let writes = 0;
  const fetchImpl = async (url, options) => {
    assert.equal(options.headers.Authorization, `Bearer ${env.FIRESTORE_ACCESS_TOKEN}`);
    assert.equal(options.redirect, 'error');
    assert.ok(options.signal instanceof AbortSignal);
    if (url === `${api}:commit`) {
      writes++;
      const write = JSON.parse(options.body).writes[0];
      assert.deepEqual(write.currentDocument, { exists: false });
      const path = write.update.name.slice(`${root}/`.length);
      if (docs.has(path)) return json(409, { error: { status: 'ALREADY_EXISTS' } });
      docs.set(path, write.update);
      return json(200, { writeResults: [{}] });
    }
    const path = url.slice(`${api}/`.length);
    if (path.startsWith(`stores/${storeId}/products?`)) {
      const query = new URLSearchParams(path.split('?')[1]);
      const all = [...docs.entries()].filter(([key]) => key.startsWith(`stores/${storeId}/products/`))
        .map(([, value]) => value);
      const start = Number(query.get('pageToken') ?? 0);
      const size = Number(query.get('pageSize'));
      return json(200, { documents: all.slice(start, start + size),
        ...(start + size < all.length ? { nextPageToken: String(start + size) } : {}) });
    }
    return docs.has(path) ? json(200, docs.get(path)) : json(404, { error: { status: 'NOT_FOUND' } });
  };
  return { docs, fetchImpl, get writes() { return writes; } };
}

test('rencana memuat produk saja, tanpa nota atau jaringan', async () => {
  assert.equal(plannedProducts().length, 24);
  assert.ok(plannedProducts().every(({ data }) => data.origin === 'synthetic'
    && !('seedUnitsSold' in data) && !('seedOpeningStock' in data)));
  const lines = [];
  await runCli([`--store-id=${storeId}`, `--owner-uid=${ownerUid}`], {
    env: {}, fetchImpl: () => assert.fail('dry-run tidak boleh ke jaringan'), log: (line) => lines.push(line),
  });
  assert.equal(JSON.parse(lines[0]).transactions, 0);
  assert.equal(JSON.parse(lines[0]).products, 24);
});

test('opsi duplikat, target tidak valid, dan token hilang ditolak', async () => {
  for (const args of [[], ['--apply'], [`--store-id=${storeId}`, '--owner-uid=../other'],
    [`--store-id=${storeId}`, `--store-id=${storeId}`, `--owner-uid=${ownerUid}`],
    [`--store-id=${storeId}`, `--owner-uid=${ownerUid}`, '--project=other']]) {
    assert.throws(() => parseArgs(args));
  }
  await assert.rejects(seedStore({ storeId, ownerUid, env: {}, fetchImpl: () => assert.fail() }));
});

test('relasi akun, toko, dan keanggotaan harus cocok sebelum penulisan', async () => {
  for (const [path, field, value] of [
    [`users/${ownerUid}`, 'activeStoreId', 'str-other'],
    [`users/${ownerUid}`, 'role', 'cashier'],
    [`stores/${storeId}`, 'ownerId', 'other'],
    [`stores/${storeId}/members/${ownerUid}`, 'isActive', false],
  ]) {
    const server = fakeFirestore();
    server.docs.get(path).fields[field] = typeof value === 'boolean'
      ? { booleanValue: value } : { stringValue: value };
    await assert.rejects(seedStore({ storeId, ownerUid, env, fetchImpl: server.fetchImpl }));
    assert.equal(server.writes, 0);
  }
});

test('katalog asing atau produk dengan isi berbeda menggagalkan seluruh seed', async () => {
  for (const foreign of [true, false]) {
    const server = fakeFirestore();
    const path = `stores/${storeId}/products/${foreign ? 'real-product' : plannedProducts()[0].id}`;
    server.docs.set(path, document(path, { name: 'Produk nyata', stock: 1 }));
    await assert.rejects(seedStore({ storeId, ownerUid, env, fetchImpl: server.fetchImpl }));
    assert.equal(server.writes, 0);
  }
});

test('create-only, read-back dan rerun idempoten per toko', async () => {
  const server = fakeFirestore();
  const first = await seedStore({ storeId, ownerUid, env, fetchImpl: server.fetchImpl });
  assert.equal(first.created, 24);
  assert.equal(first.verified, 24);
  assert.equal(first.transactionsCreated, 0);
  assert.equal(server.writes, 24);
  const second = await seedStore({ storeId, ownerUid, env, fetchImpl: server.fetchImpl });
  assert.equal(second.created, 0);
  assert.equal(second.existing, 24);
  assert.equal(server.writes, 24);
  assert.equal([...server.docs.keys()].filter((key) => key.includes('/transactions/')).length, 0);
});

test('read-back berbeda tidak dilaporkan sebagai sukses', async () => {
  const server = fakeFirestore();
  const firstId = plannedProducts()[0].id;
  let mutated = false;
  await assert.rejects(seedStore({ storeId, ownerUid, env, fetchImpl: async (url, options) => {
    if (!mutated && server.writes === 24 && options.method === 'GET'
      && url.endsWith(`/products/${firstId}`)) {
      mutated = true;
      const data = structuredClone(server.docs.get(`stores/${storeId}/products/${firstId}`));
      data.fields.stock = { integerValue: '999' };
      return json(200, data);
    }
    return server.fetchImpl(url, options);
  } }));
  assert.equal(mutated, true);
});
