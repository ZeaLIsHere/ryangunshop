import { isDeepStrictEqual } from 'node:util';
import { pathToFileURL } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';
import { buildDataset } from '../mobile/tool/seed_firestore_november.mjs';

const PROJECT = 'iyangunshop';
const BATCH = 'RG-CATALOG-20261203-v1';
const API = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents`;
const retryable = new Set([408, 429, 500, 502, 503, 504]);

export class SeedStoreError extends Error {}

function segment(value) {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(value);
}

function tokenFrom(env) {
  const token = (env.FIRESTORE_ACCESS_TOKEN || env.GOOGLE_OAUTH_ACCESS_TOKEN || '').trim();
  if (!token || !/^[A-Za-z0-9._~+/-]+=*$/.test(token) || token.length > 8192) {
    throw new SeedStoreError('Apply memerlukan access token OAuth lokal yang valid.');
  }
  return token;
}

function toValue(value) {
  if (value === null) return { nullValue: null };
  if (typeof value === 'string') return { stringValue: value };
  if (typeof value === 'boolean') return { booleanValue: value };
  if (Number.isSafeInteger(value)) return { integerValue: String(value) };
  throw new SeedStoreError('Bentuk data produk tidak didukung.');
}

function toFields(data) {
  return Object.fromEntries(Object.entries(data).map(([key, value]) => [key, toValue(value)]));
}

function fromFields(fields) {
  if (!fields || typeof fields !== 'object') throw new SeedStoreError('Dokumen Firestore tidak valid.');
  return Object.fromEntries(Object.entries(fields).map(([key, value]) => {
    if ('nullValue' in value) return [key, null];
    if ('stringValue' in value) return [key, value.stringValue];
    if ('booleanValue' in value) return [key, value.booleanValue];
    if ('timestampValue' in value) return [key, value.timestampValue];
    if ('integerValue' in value) {
      const number = Number(value.integerValue);
      if (!Number.isSafeInteger(number)) throw new SeedStoreError('Angka Firestore tidak valid.');
      return [key, number];
    }
    throw new SeedStoreError('Bentuk nilai Firestore tidak didukung.');
  }));
}

export function plannedProducts() {
  return buildDataset().filter(({ collection }) => collection === 'products').map(({ id, data }) => {
    const { seedOpeningStock, seedUnitsSold, ...product } = data;
    return { id, data: { ...product, seedBatchId: BATCH } };
  });
}

export function parseArgs(args) {
  if (args.length === 1 && args[0] === '--help') return { help: true };
  const options = {};
  for (const arg of args) {
    if (arg === '--apply' && options.apply === undefined) options.apply = true;
    else if (arg.startsWith('--store-id=') && options.storeId === undefined) options.storeId = arg.slice(11);
    else if (arg.startsWith('--owner-uid=') && options.ownerUid === undefined) options.ownerUid = arg.slice(12);
    else throw new SeedStoreError('Opsi tidak dikenal atau duplikat. Gunakan --help.');
  }
  if (!segment(options.storeId) || !segment(options.ownerUid)) {
    throw new SeedStoreError('Isi --store-id dan --owner-uid dengan ID Firestore yang valid.');
  }
  return options;
}

export async function seedStore({ storeId, ownerUid, env = process.env,
  fetchImpl = globalThis.fetch, sleep = delay } = {}) {
  if (!segment(storeId) || !segment(ownerUid)) throw new SeedStoreError('ID toko/pemilik tidak valid.');
  const token = tokenFrom(env);
  const products = plannedProducts();
  const names = new Map(products.map((item) => [item.id, `stores/${storeId}/products/${item.id}`]));
  const request = async (path, body) => {
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        const response = await fetchImpl(path === ':commit' ? `${API}:commit` : `${API}/${path}`, {
          method: body ? 'POST' : 'GET', redirect: 'error', signal: AbortSignal.timeout(10000),
          headers: { Authorization: `Bearer ${token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
          ...(body ? { body: JSON.stringify(body) } : {}),
        });
        if (response.status === 401 || response.status === 403) {
          throw new SeedStoreError(`Firestore HTTP ${response.status}: akses ditolak.`);
        }
        if (retryable.has(response.status)) {
          await response.body?.cancel();
          if (attempt === 2) throw new SeedStoreError('Firestore gagal setelah 3 percobaan; hasil belum terverifikasi.');
        } else {
          let data;
          try { data = await response.json(); } catch {
            throw new SeedStoreError('Respons Firestore tidak valid; hasil belum terverifikasi.');
          }
          return { status: response.status, data };
        }
      } catch (error) {
        if (error instanceof SeedStoreError) throw error;
        if (attempt === 2) throw new SeedStoreError('Jaringan Firestore gagal setelah 3 percobaan; hasil belum terverifikasi.');
      }
      await sleep(250 * (attempt + 1));
    }
  };
  const read = async (path) => {
    const result = await request(path);
    if (result.status !== 200 || result.data?.name !== `projects/${PROJECT}/databases/(default)/documents/${path}`) {
      throw new SeedStoreError('Dokumen identitas toko tidak terbaca; tidak ada penulisan.');
    }
    return fromFields(result.data.fields);
  };

  // Verifikasi tiga dokumen relasi sebelum melihat atau mengubah katalog.
  const user = await read(`users/${ownerUid}`);
  const store = await read(`stores/${storeId}`);
  const member = await read(`stores/${storeId}/members/${ownerUid}`);
  if (user.id !== ownerUid || user.role !== 'owner' || user.activeStoreId !== storeId
    || store.id !== storeId || store.ownerId !== ownerUid
    || member.userId !== ownerUid || member.storeId !== storeId
    || member.role !== 'owner' || member.isActive !== true) {
    throw new SeedStoreError('Relasi owner, toko, dan anggota tidak cocok; tidak ada penulisan.');
  }

  // Tolak katalog yang sudah berisi produk nyata atau seed lain, termasuk di halaman berikutnya.
  const existing = new Map();
  let pageToken;
  do {
    const query = new URLSearchParams({ pageSize: '100', ...(pageToken ? { pageToken } : {}) });
    const result = await request(`stores/${storeId}/products?${query}`);
    if (result.status !== 200 || !Array.isArray(result.data?.documents ?? [])) {
      throw new SeedStoreError('Daftar produk tidak terbaca; tidak ada penulisan.');
    }
    for (const doc of result.data.documents ?? []) {
      const id = doc.name?.split('/').at(-1);
      if (!names.has(id) || doc.name !== `projects/${PROJECT}/databases/(default)/documents/${names.get(id)}`) {
        throw new SeedStoreError('Toko berisi produk di luar seed ini; tidak ada penulisan.');
      }
      const data = fromFields(doc.fields);
      if (!isDeepStrictEqual(data, products.find((item) => item.id === id).data)) {
        throw new SeedStoreError('Produk lama berbeda dari seed ini; tidak ada penulisan.');
      }
      existing.set(id, data);
    }
    pageToken = result.data.nextPageToken;
    if (existing.size > products.length) throw new SeedStoreError('Katalog melebihi batas seed.');
  } while (pageToken);

  let created = 0;
  for (const item of products) {
    if (existing.has(item.id)) continue;
    const name = `projects/${PROJECT}/databases/(default)/documents/${names.get(item.id)}`;
    const result = await request(':commit', { writes: [{
      update: { name, fields: toFields(item.data) }, currentDocument: { exists: false },
    }] });
    if (result.status === 200 && result.data?.writeResults?.length === 1) created++;
    else if (result.status !== 409 || !['ALREADY_EXISTS', 'FAILED_PRECONDITION'].includes(result.data?.error?.status)) {
      throw new SeedStoreError('Create-only gagal; hasil belum terverifikasi.');
    }
  }
  for (const item of products) {
    const data = await read(names.get(item.id));
    if (!isDeepStrictEqual(data, item.data)) {
      throw new SeedStoreError('Read-back produk berbeda; hasil belum terverifikasi.');
    }
  }
  return { project: PROJECT, storeId, ownerUid, created, existing: products.length - created,
    verified: products.length, transactionsCreated: 0, seedBatchId: BATCH };
}

export async function runCli(args, { env = process.env, fetchImpl = globalThis.fetch,
  sleep = delay, log = console.log } = {}) {
  const options = parseArgs(args);
  if (options.help) {
    log('node backend/seed_store.mjs --store-id=ID --owner-uid=UID [--apply]');
    log('Default: rencana lokal. --apply: verifikasi owner/toko/anggota, create-only, read-back.');
    return;
  }
  const plan = { mode: options.apply ? 'apply' : 'dry-run', project: PROJECT,
    storeId: options.storeId, ownerUid: options.ownerUid, products: plannedProducts().length,
    transactions: 0, seedBatchId: BATCH };
  if (!options.apply) { log(JSON.stringify(plan, null, 2)); return plan; }
  const result = await seedStore({ ...options, env, fetchImpl, sleep });
  log(JSON.stringify({ status: 'read-back-verified', ...result }, null, 2));
  return result;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  runCli(process.argv.slice(2)).catch((error) => {
    console.error(error instanceof SeedStoreError ? error.message
      : 'Seed gagal; detail eksternal disembunyikan untuk melindungi kredensial.');
    process.exitCode = 1;
  });
}
