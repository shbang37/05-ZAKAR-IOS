#!/usr/bin/env node
// 송도청 구글 계정을 한 번 연결하고 연결 열쇠를 Firebase 비밀 저장소에 넣는다.
// 열쇠는 화면이나 파일에 남기지 않는다.
//
//   node scripts/connect-drive.mjs --client <client_secret.json> --account <구글 이메일> --root <송도청 공유 폴더 id>
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const { values } = parseArgs({ options: { client: { type: 'string' }, account: { type: 'string' }, root: { type: 'string' } } });
if (!values.client || !values.account || !values.root) {
  console.error('사용법: node scripts/connect-drive.mjs --client <client_secret.json> --account <구글 이메일> --root <송도청 공유 폴더 id>');
  process.exit(1);
}
const { installed } = JSON.parse(readFileSync(values.client, 'utf8'));
if (!installed) throw new Error("OAuth 클라이언트 유형이 '데스크톱 앱'이어야 합니다.");

const verifier = randomBytes(48).toString('base64url');
const state = randomBytes(24).toString('base64url');
const server = createServer();
await new Promise((r) => { server.listen(0, '127.0.0.1', r); });
const redirect = `http://127.0.0.1:${server.address().port}`;

const code = await new Promise((resolve, reject) => {
  setTimeout(() => reject(new Error('30분 동안 허용이 없어 중단했습니다.')), 1_800_000).unref();
  server.on('request', (req, res) => {
    const q = new URL(req.url, redirect).searchParams;
    if (q.get('state') !== state) { res.writeHead(404).end(); return; }
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }).end('<p>이 창을 닫고 터미널로 돌아가세요.</p>');
    if (q.get('code')) resolve(q.get('code')); else reject(new Error('연결이 허용되지 않았습니다.'));
  });
  const url = `https://accounts.google.com/o/oauth2/v2/auth?${new URLSearchParams({
    client_id: installed.client_id, redirect_uri: redirect, response_type: 'code', state,
    scope: 'https://www.googleapis.com/auth/drive', access_type: 'offline', prompt: 'consent',
    login_hint: values.account, code_challenge_method: 'S256',
    code_challenge: createHash('sha256').update(verifier).digest('base64url'),
  })}`;
  console.log('브라우저에서 송도청 계정으로 로그인해 허용해 주세요.');
  execFileSync('open', [url]);
});
server.close(); server.closeAllConnections();

const tokenRes = await fetch('https://oauth2.googleapis.com/token', {
  method: 'POST',
  body: new URLSearchParams({
    code, client_id: installed.client_id, client_secret: installed.client_secret,
    redirect_uri: redirect, grant_type: 'authorization_code', code_verifier: verifier,
  }),
});
const tokens = await tokenRes.json();
if (tokenRes.ok && !tokens.scope?.split(' ').includes('https://www.googleapis.com/auth/drive')) throw new Error('드라이브 권한에 체크하지 않았습니다. 다시 실행해 주세요.');
if (!tokenRes.ok || !tokens.refresh_token) throw new Error(`연결 실패: ${tokens.error ?? 'refresh token 없음'}`);

async function api(path, init = {}, retries = 20) {
  const res = await fetch(`https://www.googleapis.com/drive/v3/${path}`, {
    ...init, headers: { Authorization: `Bearer ${tokens.access_token}`, 'Content-Type': 'application/json' },
  });
  const body = await res.json();
  if (!res.ok) {
    // Drive API를 막 켠 직후에는 몇 분 동안 꺼진 것으로 나온다.
    if (body.error?.errors?.[0]?.reason === 'accessNotConfigured' && retries > 0) {
      console.log('Drive API가 적용되기를 기다리는 중...');
      await new Promise((r) => { setTimeout(r, 15_000); });
      return api(path, init, retries - 1);
    }
    throw new Error(`드라이브 오류 ${res.status}: ${body.error?.message}`);
  }
  return body;
}

const { user, storageQuota } = await api('about?fields=user(emailAddress),storageQuota');
if (user.emailAddress.toLowerCase() !== values.account.toLowerCase()) throw new Error('다른 구글 계정으로 로그인했습니다. 다시 실행해 주세요.');
const gb = (n) => (Number(n) / 1024 ** 3).toFixed(1);
console.log(`저장 공간: ${gb(storageQuota.usage)}GB 사용 / ${storageQuota.limit ? `${gb(storageQuota.limit)}GB` : '무제한'}`);

// 읽기만 한다. 공유 폴더의 공개 설정은 건드리지 않는다.
const root = await api(`files/${values.root}?fields=id,name,mimeType`);
if (root.mimeType !== 'application/vnd.google-apps.folder') throw new Error('폴더가 아닙니다.');

// --force를 쓰면 배포된 서버까지 곧바로 바뀐다. 시험한 뒤 따로 배포하도록 저장만 한다.
const saved = spawnSync('firebase', ['functions:secrets:set', 'DRIVE_LIBRARY', '--data-file', '-', '--non-interactive'], {
  cwd: fileURLToPath(new URL('..', import.meta.url)), stdio: ['pipe', 'inherit', 'inherit'],
  input: JSON.stringify({ clientId: installed.client_id, clientSecret: installed.client_secret, refreshToken: tokens.refresh_token, rootFolderId: root.id }),
});
if (saved.status !== 0) throw new Error('비밀 저장소에 저장하지 못했습니다.');
console.log(`완료. 올릴 곳: ${root.name}`);
