import assert from 'node:assert/strict';
import { test } from 'node:test';
import { DriveClient, escapeQuery } from '../src/drive.js';

const conn = { clientId: 'c', clientSecret: 's', refreshToken: 'r' };
function client(respond) {
  const calls = [];
  const drive = new DriveClient(conn, async (url, init) => {
    calls.push({ url: String(url), init });
    if (String(url).includes('oauth2')) return Response.json({ access_token: 'at', expires_in: 3600 });
    return respond(String(url), init);
  });
  return { drive, calls };
}

test('접근 토큰을 다시 쓰고 업로드 주소를 돌려준다', async () => {
  const { drive, calls } = client(() => new Response(null, { headers: { location: 'https://up' } }));
  const u = { name: 'a.heic', parent: 'p', contentType: 'image/heic', size: 7, appProperties: {} };
  assert.equal(await drive.startUpload(u), 'https://up'); await drive.startUpload(u);
  assert.equal(calls.filter((c) => c.url.includes('oauth2')).length, 1);
  assert.equal(calls[1].init.headers['X-Upload-Content-Length'], '7');
  assert.equal(calls[1].init.headers.Authorization, 'Bearer at');
});

test('링크 공개 여부를 알아낸다', async () => {
  const of = (types) => client(() => Response.json({ permissions: types.map((type) => ({ type })) })).drive.isPublic('x');
  assert.equal(await of(['user', 'anyone']), true); assert.equal(await of(['user']), false);
  const only = (p) => client(() => Response.json({ permissions: [p] })).drive.isPublic('x');
  assert.equal(await only({ type: 'anyone', role: 'reader', view: 'metadata' }), false);
  assert.equal(await only({ type: 'anyone', role: 'reader', view: 'published' }), true);
});

test('드라이브 오류를 구분하고 비밀 정보를 드러내지 않는다', async () => {
  const full = client(() => Response.json({ error: { errors: [{ reason: 'storageQuotaExceeded' }] } }, { status: 403 }));
  await assert.rejects(full.drive.generateId(), { status: 507, code: 'drive_full' });
  assert.equal(await client(() => new Response('{}', { status: 404 })).drive.getFile('x'), null);
  const off = new DriveClient(conn, async () => Response.json({ error: 'invalid_grant' }, { status: 400 }));
  await assert.rejects(off.generateId(), { status: 503, code: 'drive_disconnected' });
});

test('검색어의 따옴표를 처리한다', () => assert.equal(escapeQuery("a'b\\c"), "a\\'b\\\\c"));

test('지우기는 영구 삭제가 아니라 휴지통으로 보낸다', async () => {
  const { drive, calls } = client(() => Response.json({ id: 'x' }));
  await drive.trash('file-1');
  assert.equal(calls[1].init.method, 'PATCH');
  assert.match(calls[1].url, /\/files\/file-1\?/);
  assert.deepEqual(JSON.parse(calls[1].init.body), { trashed: true });
});
