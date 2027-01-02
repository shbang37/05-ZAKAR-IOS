import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { after, before, beforeEach, test } from 'node:test';
import { createApi } from '../src/api.js';

const ROOT = 'root-folder-0001';
const FOLDER = 'application/vnd.google-apps.folder';
const users = {
  songdo: { status: 'approved', department: '송도청', role: 'member' },
  pending: { status: 'pending', department: '송도청', role: 'member' },
  middle: { status: 'approved', department: '미들청', role: 'member' },
  admin: { status: 'approved', role: 'admin' },
  leader: { status: 'approved', department: '송도청', role: 'member' },
  chief: { status: 'approved', department: '송도청', role: 'admin' },
};

class FakeDrive {
  constructor() { this.files = new Map(); this.next = 0; this.uploads = []; }
  add(f) { this.files.set(f.id, { trashed: false, appProperties: {}, createdTime: '2026-12-27T00:00:00Z', ...f }); }
  async generateId() { this.next += 1; return `generated-${String(this.next).padStart(4, '0')}`; }
  async getFile(id) { await null; return this.files.get(id) ?? null; }
  async createFolder({ id, name, parent }) {
    await null;
    if (this.files.has(id)) return false;
    this.add({ id, name, parents: [parent], mimeType: FOLDER }); return true;
  }
  async list({ query }) {
    const parents = [...query.matchAll(/'([^']+)' in parents/g)].map((m) => m[1]);
    const name = /name='((?:\\.|[^'])*)'/.exec(query)?.[1]?.replace(/\\(.)/g, '$1');
    const onlyFolders = query.startsWith('mimeType='); const noFolders = query.includes('not mimeType');
    assert.ok(parents.length && query.includes('trashed=false'), query);
    return { files: [...this.files.values()].filter((f) => !f.trashed && parents.includes(f.parents?.[0])
      && (!onlyFolders || f.mimeType === FOLDER) && (!noFolders || !f.mimeType?.startsWith('application/vnd.google-apps'))
      && (name === undefined || f.name === name)) };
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
  const dir = (id, name, parent) => drive.add({ id, name, parents: [parent], mimeType: FOLDER });
  dir(ROOT, '001. 송도청 공유', 'my-drive-root');
  dir('cat-winter-01', '001. 겨울 수련회', ROOT); dir('cat-summer-01', '002. 여름 수련회', ROOT);
  dir('cat-festival', '003. 한영혼 대축제 (+온비)', ROOT); dir('cat-goodbye-1', '009. 굿바이 202*', ROOT);
  dir('cat-leader-01', '010. 리더 훈련반', ROOT); dir('cat-seminar-1', '011. 신년 세미나', ROOT);
  dir('cat-sun-0001', '013. 순', ROOT); dir('cat-money-01', '014. 회계', ROOT); dir('cat-etc-0001', '099. 기타 사역', ROOT);
  dir('old-zakar-01', 'ZAKAR 사진', ROOT); dir('old-year-001', '2026', 'old-zakar-01'); dir('old-event-01', '2026 시험', 'old-year-001');
  dir('winter-2026-1', '06. 2026년 겨울 수련회', 'cat-winter-01'); dir('winter-2026-p', '03. 사진 및 영상 2026', 'winter-2026-1');
  dir('winter-2026-t', '02. 시간표 2026', 'winter-2026-1');
  dir('winter-2027-1', '07. 2027년 겨울 수련회', 'cat-winter-01');
  dir('seminar-2025', '01. 2025년', 'cat-seminar-1'); dir('seminar-2026', '02. 2026년', 'cat-seminar-1');
  dir('leader-2025-1', '01. 2025 상반기 리더 엠티', 'cat-leader-01'); dir('leader-data-1', '99. 사역 자료', 'cat-leader-01');
  dir('money-2026-1', '01. 2026년', 'cat-money-01');
  dir('outside-00001', '002. 다른 폴더', 'my-drive-root'); dir('outside-2026', '01. 2026년', 'outside-00001');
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
  const paths = [['GET', '/events'], ['POST', '/events'], ['GET', '/categories'], ['GET', '/files'], ['POST', '/uploads'],
    ['GET', '/files/abcdefghijkl/content'], ['GET', '/files/abcdefghijkl/thumbnail'], ['DELETE', '/files/abcdefghijkl']];
  for (const [method, path] of paths) {
    for (const [as, status] of [[null, 401], ['forged', 401], ['ghost', 403], ['pending', 403], ['middle', 403], ['admin', 403]]) {
      const res = await call(path, { as, method, body: method === 'POST' ? { department: '송도청' } : undefined });
      assert.equal(res.status, status, `${method} ${path} as ${as}`);
    }
  }
  assert.equal((await call('/events')).status, 200);
});

const made = async (body) => (await (await post('/events', body)).json()).event;
const nameOf = (id) => drive.files.get(id).name;

test('분류 폴더와 연도별 행사만 보이고 회계와 예전 폴더는 숨긴다', async () => {
  const { categories } = await (await call('/categories')).json();
  assert.deepEqual(categories.map((c) => c.name), ['겨울 수련회', '여름 수련회', '한영혼 대축제 (+온비)', '굿바이 202*', '리더 훈련반', '신년 세미나', '순', '기타 사역']);
  const { events } = await (await call('/events')).json();
  assert.deepEqual(events.map((e) => `${e.year} ${e.name}`), ['2027 겨울 수련회', '2026 겨울 수련회', '2026 신년 세미나', '2025 상반기 리더 엠티', '2025 신년 세미나']);
  assert.equal(events[3].category, '리더 훈련반');
});

test('이미 있는 행사 폴더를 찾아 쓰고 새로 만들지 않는다', async () => {
  const before = drive.files.size;
  assert.equal((await made({ name: '겨울수련회', year: 2027 })).id, 'winter-2027-1');
  assert.equal((await made({ name: '신년세미나', year: 2026 })).id, 'seminar-2026');
  assert.equal((await made({ name: '상반기 리더 엠티', year: 2025, categoryId: 'cat-leader-01' })).id, 'leader-2025-1');
  assert.equal(drive.files.size, before);
});

test('없으면 기존 번호와 이름 방식에 이어서 만든다', async () => {
  const seminar = await made({ name: '신년세미나', year: 2027 });
  assert.deepEqual([nameOf(seminar.id), drive.files.get(seminar.id).parents[0], seminar.name], ['03. 2027년', 'cat-seminar-1', '신년 세미나']);
  assert.equal(nameOf((await made({ name: '굿바이', year: 2026 })).id), '01. 2026년 굿바이');
  const camp = await made({ name: '하반기 엠티', year: 2026, categoryId: 'cat-leader-01' });
  assert.deepEqual([nameOf(camp.id), camp.name], ['02. 2026년 하반기 엠티', '하반기 엠티']);
});

test('해마다 하는 행사는 괄호 설명이 붙어도 같은 폴더를 쓴다', async () => {
  drive.add({ id: 'summer-2026-1', name: '06. 2026년 여름수련회(연합수련회)', parents: ['cat-summer-01'], mimeType: FOLDER });
  assert.equal((await made({ name: '여름 수련회', year: 2026 })).id, 'summer-2026-1');
  assert.equal(nameOf((await made({ name: '여름 수련회', year: 2027 })).id), '07. 2027년 여름수련회');
});

test('분류를 안 보내면 이름으로 찾고, 없으면 기타 사역에 넣는다', async () => {
  const parentOf = async (name) => drive.files.get((await made({ name, year: 2026 })).id).parents[0];
  assert.equal(await parentOf('리더 신년세미나'), 'cat-seminar-1');
  assert.equal(await parentOf('순장 모임'), 'cat-etc-0001');
  assert.equal(await parentOf('회계'), 'cat-etc-0001');
});

test('숫자만 다른 행사는 서로 다른 폴더다', async () => {
  const [a, b] = [await made({ name: '1차 특강', year: 2026 }), await made({ name: '2차 특강', year: 2026 })];
  assert.notEqual(a.id, b.id);
});

test('여러 명이 동시에 만들어도 폴더는 하나다', async () => {
  const before = drive.files.size;
  const ids = await Promise.all(Array.from({ length: 12 }, () => newEvent().then((e) => e.id)));
  assert.equal(new Set(ids).size, 1);
  await Promise.all(Array.from({ length: 12 }, () => post('/uploads', photo(ids[0]))));
  assert.equal(drive.files.size, before + 2);
});

test('휴지통에 버린 행사 폴더는 새로 만든다', async () => {
  const old = await newEvent(); drive.files.get(old.id).trashed = true;
  assert.notEqual((await newEvent()).id, old.id);
});

test('사진은 사진 폴더에, 문서는 행사 폴더에 넣는다', async () => {
  const pdf = { filename: '순서지.pdf', contentType: 'application/pdf' };
  await post('/uploads', photo('winter-2026-1')); await post('/uploads', photo('winter-2026-1', pdf));
  assert.deepEqual(drive.uploads.map((u) => u.parent), ['winter-2026-p', 'winter-2026-1']);
  await post('/uploads', photo('seminar-2026', { contentType: 'video/mp4' }));
  const media = drive.files.get(drive.uploads[2].parent);
  assert.deepEqual([media.name, media.parents[0]], ['사진 및 영상 2026', 'seminar-2026']);
});

test('송도청 공유 폴더 밖, 회계, 행사가 아닌 폴더는 다룰 수 없다', async () => {
  const at = (id, parent) => drive.add({ id, name: 'x.jpg', mimeType: 'image/jpeg', size: '5', parents: [parent], appProperties: { kind: 'file', department: 'songdo', uploader: 'chief' } });
  at('file-outside-1', 'outside-2026'); at('file-money-001', 'money-2026-1'); at('file-old-0001', 'old-event-01');
  at('file-at-root-1', ROOT); at('file-trashed-1', 'seminar-2025'); drive.files.get('seminar-2025').trashed = true;
  for (const id of ['file-outside-1', 'file-money-001', 'file-old-0001', 'file-at-root-1', 'file-trashed-1', 'seminar-2026', ROOT]) {
    assert.equal((await call(`/files/${id}/content`, { as: 'chief' })).status, 404, id);
    assert.equal((await call(`/files/${id}`, { as: 'chief', method: 'DELETE' })).status, 404, id);
  }
  for (const id of ['outside-2026', 'money-2026-1', 'old-event-01', 'old-year-001', 'cat-winter-01', 'winter-2026-p', 'leader-data-1', ROOT]) {
    assert.equal((await post('/uploads', photo(id))).status, 404, id);
    assert.equal((await call(`/files?eventId=${id}`)).status, 404, id);
  }
  for (const categoryId of ['cat-money-01', 'outside-00001', 'old-zakar-01', ROOT]) {
    assert.equal((await post('/events', { name: '수련회', year: 2026, categoryId })).status, 404, categoryId);
  }
  assert.equal(drive.uploads.length, 0);
});

test('드라이브에서 직접 넣은 자료도 보이지만 앱에서 지울 수 없다', async () => {
  drive.add({ id: 'manual-photo-1', name: 'a.jpg', mimeType: 'image/jpeg', size: '5', parents: ['winter-2026-p'] });
  drive.add({ id: 'manual-docs-01', name: '회의', mimeType: 'application/vnd.google-apps.document', parents: ['winter-2026-1'] });
  const { files } = await (await call('/files?eventId=winter-2026-1', { as: 'chief' })).json();
  assert.deepEqual(files.map((f) => [f.id, f.canDelete]), [['manual-photo-1', false]]);
  assert.equal((await call('/files/manual-photo-1/content')).status, 200);
  assert.equal((await call('/files/manual-photo-1', { as: 'chief', method: 'DELETE' })).status, 403);
  assert.equal(drive.files.get('manual-photo-1').trashed, false);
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
  const e = { id: 'winter-2026-1' };
  drive.add({ id: 'existing-file-1', name: 'IMG_1.HEIC', size: '100', parents: ['winter-2026-p'], appProperties: { kind: 'file', department: 'songdo' } });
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

test('사진을 보고 내려받을 수 있다', async () => {
  const mine = { kind: 'file', department: 'songdo' };
  drive.add({ id: 'file-of-songdo', name: '사진 1.jpg', mimeType: 'image/jpeg', size: '5', thumbnailLink: 'https://t/x=s220', appProperties: mine, parents: ['winter-2026-p'] });
  const res = await call('/files/file-of-songdo/content');
  assert.equal(await res.text(), 'hello');
  assert.equal(res.headers.get('x-file-size'), '5');
  assert.match(res.headers.get('content-disposition'), /%EC%82%AC%EC%A7%84%201\.jpg/);
  const part = await call('/files/file-of-songdo/content', { headers: { Range: 'bytes=1-3' } });
  assert.deepEqual([part.status, part.headers.get('content-range')], [206, 'bytes 1-3/5']);
  assert.equal(await (await call('/files/file-of-songdo/thumbnail')).text(), 'thumb');
});

test('올린 사람과 관리자만 지울 수 있고, 지운 자료는 휴지통으로 간다', async () => {
  const e = await newEvent();
  const add = (id, extra) => drive.add({ id, name: `${id}.jpg`, mimeType: 'image/jpeg', parents: [e.id],
    appProperties: { kind: 'file', department: 'songdo', uploader: 'songdo', ...extra } });
  add('photo-of-songdo-1'); add('photo-of-songdo-2'); add('photo-no-uploader', { uploader: undefined });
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
  assert.equal(await remove(e.id, 'chief'), 404);
  assert.equal(drive.files.get(e.id).trashed, false);
});
