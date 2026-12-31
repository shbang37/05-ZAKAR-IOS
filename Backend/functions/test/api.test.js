import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { after, before, beforeEach, test } from 'node:test';
import { createApi } from '../src/api.js';

const ROOT = 'root-folder-0001';
const users = {
  songdo: { status: 'approved', department: '송도청', role: 'member' },
  pending: { status: 'pending', department: '송도청', role: 'member' },
  middle: { status: 'approved', department: '미들청', role: 'member' },
  admin: { status: 'approved', role: 'admin' },
  leader: { status: 'approved', department: '송도청', role: 'member' },
  chief: { status: 'approved', department: '송도청', role: 'admin' },
};

class FakeDrive {
  constructor() { this.files = new Map(); this.next = 0; this.public = false; this.uploads = []; }
  add(f) { this.files.set(f.id, { trashed: false, appProperties: {}, createdTime: '2026-12-27T00:00:00Z', ...f }); }
  async generateId() { this.next += 1; return `generated-${String(this.next).padStart(4, '0')}`; }
  async getFile(id) { await null; return this.files.get(id) ?? null; }
  async isPublic() { return this.public; }
  async createFolder({ id, name, parent, appProperties }) {
    await null;
    if (this.files.has(id)) return false;
    this.add({ id, name, parents: [parent], appProperties }); return true;
  }
  async list({ query }) {
    const parent = /^'([^']+)' in parents/.exec(query)?.[1];
    const name = /name='((?:\\.|[^'])*)'/.exec(query)?.[1]?.replace(/\\(.)/g, '$1');
    return { files: [...this.files.values()].filter((f) => !f.trashed
      && (parent ? f.parents?.[0] === parent : f.appProperties.kind === 'event') && (name === undefined || f.name === name)) };
  }
  async startUpload(u) { this.uploads.push(u); return 'https://upload.example/session'; }
  async trash(id) { this.files.get(id).trashed = true; }
  async thumbnail() { return new Response('thumb', { headers: { 'content-type': 'image/jpeg' } }); }
  async content(id, range) {
    return range ? new Response('ell', { status: 206, headers: { 'content-range': 'bytes 1-3/5' } }) : new Response('hello');
  }
}
class FakeStore {
  map = new Map();
  async get(k) { await null; return this.map.get(k) ?? null; }
  async replace(k, expected, next) {
    const current = this.map.get(k) ?? null;
    if (current !== expected) return current;
    this.map.set(k, next); return next;
  }
}

let server; let base; let drive; let handler;
before(async () => {
  server = createServer(async (req, res) => {
    const url = new URL(req.url, 'http://x');
    let raw = ''; for await (const c of req) raw += c;
    Object.assign(req, { path: url.pathname, query: Object.fromEntries(url.searchParams), body: raw ? JSON.parse(raw) : undefined });
    res.status = (s) => { res.statusCode = s; return res; };
    res.set = (k, v) => { Object.entries(typeof k === 'object' ? k : { [k]: v }).forEach(([a, b]) => res.setHeader(a, b)); return res; };
    res.json = (b) => { res.setHeader('content-type', 'application/json'); res.end(JSON.stringify(b)); };
    await handler(req, res);
  });
  await new Promise((r) => { server.listen(0, '127.0.0.1', r); });
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());
beforeEach(() => {
  drive = new FakeDrive();
  handler = createApi({
    drive, store: new FakeStore(), rootFolderId: ROOT, now: () => new Date('2026-12-27'),
    verifyToken: async (t) => { if (!(t in users) && t !== 'ghost') throw new Error('bad'); return { uid: t }; },
    getUser: async (uid) => users[uid],
  });
});

const call = (path, { as = 'songdo', method = 'GET', body, headers } = {}) => fetch(base + path, {
  method, headers: { ...(as && { Authorization: `Bearer ${as}` }), ...headers }, body: body && JSON.stringify(body),
});
const post = (path, body, as) => call(path, { method: 'POST', body, as });
const newEvent = async (name = '여름 수련회') => (await (await post('/events', { name, year: 2026 })).json()).event;
const photo = (eventId, extra) => ({ eventId, filename: 'IMG_1.HEIC', contentType: 'image/heic', size: 100, ...extra });

test('승인된 송도청 사용자만 모든 주소를 쓸 수 있다', async () => {
  const paths = [['GET', '/events'], ['POST', '/events'], ['GET', '/files'], ['POST', '/uploads'],
    ['GET', '/files/abcdefghijkl/content'], ['GET', '/files/abcdefghijkl/thumbnail'], ['DELETE', '/files/abcdefghijkl']];
  for (const [method, path] of paths) {
    for (const [as, status] of [[null, 401], ['forged', 401], ['ghost', 403], ['pending', 403], ['middle', 403], ['admin', 403]]) {
      const res = await call(path, { as, method, body: method === 'POST' ? { department: '송도청' } : undefined });
      assert.equal(res.status, status, `${method} ${path} as ${as}`);
    }
  }
  assert.equal((await call('/events')).status, 200);
});

test('연도/행사 폴더를 만들고 다시 요청하면 같은 폴더를 준다', async () => {
  const a = await newEvent(); const b = await newEvent();
  assert.equal(a.id, b.id);
  const event = drive.files.get(a.id); const year = drive.files.get(event.parents[0]);
  assert.deepEqual([year.name, year.parents[0], event.name], ['2026', ROOT, '여름 수련회']);
  assert.deepEqual((await (await call('/events')).json()).events, [a]);
});

test('여러 명이 동시에 만들어도 폴더는 하나다', async () => {
  const ids = await Promise.all(Array.from({ length: 12 }, () => newEvent().then((e) => e.id)));
  assert.equal(new Set(ids).size, 1);
  assert.equal(drive.files.size, 2);
});

test('휴지통에 버린 행사 폴더는 새로 만든다', async () => {
  const old = await newEvent(); drive.files.get(old.id).trashed = true;
  assert.notEqual((await newEvent()).id, old.id);
});

test('사진 폴더가 공개 상태면 업로드를 막는다', async () => {
  drive.public = true;
  const res = await post('/events', { name: '수련회', year: 2026 });
  assert.equal(res.status, 503); assert.equal((await res.json()).error, 'folder_public');
  assert.equal(drive.files.size, 0);
});

test('업로드 주소를 발급하고 올린 사람을 서버가 기록한다', async () => {
  const e = await newEvent();
  const res = await post('/uploads', photo(e.id, { takenAt: '2026-08-01T01:02:03Z', uploader: 'someone-else' }));
  assert.equal((await res.json()).uploadUrl, 'https://upload.example/session');
  assert.deepEqual(drive.uploads[0].appProperties, {
    kind: 'file', department: 'songdo', uploader: 'songdo', takenAt: '2026-08-01T01:02:03.000Z',
  });
});

test('이미 올라간 같은 파일은 다시 올리지 않는다', async () => {
  const e = await newEvent();
  drive.add({ id: 'existing-file-1', name: 'IMG_1.HEIC', size: '100', parents: [e.id], appProperties: { kind: 'file', department: 'songdo' } });
  const same = await (await post('/uploads', photo(e.id))).json();
  assert.equal(same.uploadUrl, null); assert.equal(same.file.id, 'existing-file-1');
  assert.ok((await (await post('/uploads', photo(e.id, { size: 101 }))).json()).uploadUrl);
});

test('이름과 크기가 같은 문서는 고친 것일 수 있어 다시 올린다', async () => {
  const e = await newEvent();
  drive.add({ id: 'existing-file-2', name: '순서지.pdf', size: '100', parents: [e.id], appProperties: { kind: 'file', department: 'songdo' } });
  const res = await (await post('/uploads', photo(e.id, { filename: '순서지.pdf', contentType: 'application/pdf' }))).json();
  assert.ok(res.uploadUrl);
});

test('잘못된 입력을 거절한다', async () => {
  const e = await newEvent();
  for (const b of [{ name: '', year: 2026 }, { name: '..', year: 2026 }, { name: 'a'.repeat(61), year: 2026 }, { name: '수련회', year: 1999 }, { name: '수련회', year: 2030 }, {}]) {
    assert.equal((await post('/events', b)).status, 400, JSON.stringify(b));
  }
  for (const x of [{ size: 0 }, { size: -1 }, { size: '100' }, { size: 1e15 }, { filename: null }, { takenAt: 'x' }]) {
    assert.equal((await post('/uploads', photo(e.id, x))).status, 400, JSON.stringify(x));
  }
  for (const contentType of ['text/html', 'image/svg+xml', 'application/javascript', '']) {
    assert.equal((await post('/uploads', photo(e.id, { contentType }))).status, 415, contentType);
  }
  assert.equal((await post('/uploads', photo(ROOT))).status, 404);
  assert.equal((await post('/uploads', photo("x' or '1'='1"))).status, 404);
});

test('이름의 경로 문자는 폴더를 벗어나지 못한다', async () => {
  assert.equal((await newEvent('../a/b')).name, '..-a-b');
});

test('사진을 보고 내려받을 수 있고 다른 부서 자료는 숨긴다', async () => {
  const mine = { kind: 'file', department: 'songdo' };
  drive.add({ id: 'file-of-songdo', name: '사진 1.jpg', mimeType: 'image/jpeg', size: '5', thumbnailLink: 'https://t/x=s220', appProperties: mine });
  drive.add({ id: 'file-of-middle', name: 'x.jpg', mimeType: 'image/jpeg', appProperties: { kind: 'file', department: 'middle' } });
  const res = await call('/files/file-of-songdo/content');
  assert.equal(await res.text(), 'hello');
  assert.equal(res.headers.get('x-file-size'), '5');
  assert.match(res.headers.get('content-disposition'), /%EC%82%AC%EC%A7%84%201\.jpg/);
  const part = await call('/files/file-of-songdo/content', { headers: { Range: 'bytes=1-3' } });
  assert.deepEqual([part.status, part.headers.get('content-range')], [206, 'bytes 1-3/5']);
  assert.equal(await (await call('/files/file-of-songdo/thumbnail')).text(), 'thumb');
  assert.equal((await call('/files/file-of-middle/content')).status, 404);
});

test('올린 사람과 관리자만 지울 수 있고, 지운 자료는 휴지통으로 간다', async () => {
  const e = await newEvent();
  const add = (id, extra) => drive.add({ id, name: `${id}.jpg`, mimeType: 'image/jpeg', parents: [e.id],
    appProperties: { kind: 'file', department: 'songdo', uploader: 'songdo', ...extra } });
  add('photo-of-songdo-1'); add('photo-of-songdo-2'); add('photo-no-uploader', { uploader: undefined });
  add('photo-of-middle', { department: 'middle' });
  const list = async (as) => Object.fromEntries((await (await call(`/files?eventId=${e.id}`, { as })).json()).files.map((f) => [f.id, f.canDelete]));
  const remove = async (id, as) => (await call(`/files/${id}`, { method: 'DELETE', as })).status;

  assert.equal((await list('songdo'))['photo-of-songdo-1'], true);
  assert.deepEqual([(await list('songdo'))['photo-no-uploader'], (await list('leader'))['photo-of-songdo-1']], [false, false]);
  assert.deepEqual([(await list('chief'))['photo-of-songdo-1'], (await list('chief'))['photo-no-uploader']], [true, true]);

  assert.equal(await remove('photo-of-songdo-1', 'leader'), 403);
  assert.equal(await remove('photo-no-uploader', 'songdo'), 403);
  assert.equal(drive.files.get('photo-of-songdo-1').trashed, false);
  assert.equal(await remove('photo-of-songdo-1', 'songdo'), 200);
  assert.equal(drive.files.get('photo-of-songdo-1').trashed, true);
  assert.equal(await remove('photo-of-songdo-1', 'songdo'), 404);
  assert.equal(await remove('photo-of-songdo-2', 'chief'), 200);
  assert.equal(await remove('photo-of-middle', 'chief'), 404);
  assert.equal(await remove(e.id, 'chief'), 404);
  assert.equal(drive.files.get(e.id).trashed, false);
});
