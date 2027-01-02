#!/usr/bin/env node
// 새 폴더 방식을 실제 드라이브에서 확인하고, 예전 'ZAKAR 사진' 폴더의 자료를 옮긴다.
//
//   node scripts/drive-library.mjs list                       분류와 행사 보기 (읽기만)
//   node scripts/drive-library.mjs trial                      내 드라이브에 시험 폴더를 만들어 써 보고 휴지통으로
//   node scripts/drive-library.mjs plan <ZAKAR 사진 id>        무엇이 어디로 갈지 보기 (읽기만)
//   node scripts/drive-library.mjs move <ZAKAR 사진 id> --apply [--year 2027 --name '신년 세미나']  모두 한 행사로
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { DriveClient } from '../functions/src/drive.js';
import { createLibrary } from '../functions/src/library.js';

const { values, positionals: [command, source] } = parseArgs({
  allowPositionals: true, options: { apply: { type: 'boolean' }, year: { type: 'string' }, name: { type: 'string' } },
});
const secret = execFileSync('npx', ['-y', 'firebase-tools@15.19.0', 'functions:secrets:access', 'DRIVE_LIBRARY'], {
  cwd: fileURLToPath(new URL('..', import.meta.url)), encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'],
});
const connection = JSON.parse(secret.slice(secret.indexOf('{'), secret.lastIndexOf('}') + 1));
const drive = new DriveClient(connection);
const FOLDER = 'application/vnd.google-apps.folder';

/** 이 도구는 한 사람이 한 번씩 쓰므로 예약 기록을 메모리에만 둔다. */
const memoryStore = () => {
  const map = new Map();
  return { get: async (k) => map.get(k) ?? null, replace: async (k, _, id) => { map.set(k, id); return id; } };
};
const libraryAt = (rootFolderId) => createLibrary({ drive, store: memoryStore(), rootFolderId });
async function children(id) {
  const all = []; let pageToken;
  do {
    const page = await drive.list({ query: `'${id}' in parents and trashed=false`, orderBy: 'name', pageToken, pageSize: 1000 });
    all.push(...page.files); pageToken = page.nextPageToken;
  } while (pageToken);
  return all;
}

if (command === 'list') {
  const library = libraryAt(connection.rootFolderId);
  console.log('분류:', (await library.categories()).map((c) => c.name).join(' / '));
  for (const e of await library.events()) console.log(`  ${e.year}  ${e.category} → ${e.name}`);
} else if (command === 'trial') {
  const folder = async (name, parent) => { const id = await drive.generateId(); await drive.createFolder({ id, name, parent }); return id; };
  const root = await folder(`ZAKAR 시험 ${new Date().toISOString().slice(0, 16)}`, 'root');
  try {
    const category = await folder('011. 신년 세미나', root);
    await folder('02. 2026년', category);
    const library = libraryAt(root);
    const event = await library.ensureEvent({ name: '신년세미나', year: 2027 });
    const again = await library.ensureEvent({ name: '신년 세미나', year: 2027 });
    const parent = await library.ensureMediaFolder(event);
    const body = new TextEncoder().encode('ZAKAR 시험');
    const url = await drive.startUpload({ name: '시험.txt', parent, contentType: 'text/plain', size: body.length, appProperties: { kind: 'file' } });
    const sent = await fetch(url, { method: 'PUT', body });
    const { id } = await sent.json();
    const file = await library.getFile(id);
    const listed = (await library.files(event)).files.map((f) => f.name);
    const text = await (await drive.content(id)).text();
    console.log({ 만든폴더: (await children(category)).map((f) => f.name), 같은폴더: event.id === again.id, 올림: sent.ok, 목록: listed, 내용같음: text === 'ZAKAR 시험', 표시: file.appProperties });
  } finally {
    await drive.trash(root);
    console.log('시험 폴더를 휴지통으로 보냈습니다.');
  }
} else if (command === 'plan' || command === 'move') {
  const old = await drive.getFile(source);
  if (old?.name !== 'ZAKAR 사진' || old.mimeType !== FOLDER) throw new Error("'ZAKAR 사진' 폴더의 id를 적어 주세요.");
  const seen = new Map();
  const library = libraryAt(connection.rootFolderId);
  let moved = 0;
  for (const yearFolder of await children(source)) {
    for (const event of await children(yearFolder.id)) {
      const files = await children(event.id);
      const year = Number(values.year ?? yearFolder.name);
      const media = files.filter((f) => /^(image|video)\//.test(f.mimeType));
      const taken = [...new Set(media.map((f) => f.appProperties?.takenAt?.slice(0, 10)).filter(Boolean))].sort();
      console.log(`${yearFolder.name}/${event.name} (${event.id}) → ${year} | 사진·영상 ${media.length}, 문서 ${files.length - media.length} | 촬영 ${taken[0] ?? '-'} ~ ${taken.at(-1) ?? '-'}`);
      for (const f of files) {
        const twin = seen.get(`${f.name}/${f.size}`);
        if (twin) console.log(`  겹침: ${f.name} (${twin})`);
        seen.set(`${f.name}/${f.size}`, `${yearFolder.name}/${event.name}`);
      }
      if (command !== 'move' || !values.apply) continue;
      const target = await library.ensureEvent({ name: values.name ?? event.name, year });
      for (const f of files) {
        if (f.mimeType === FOLDER) { console.log(`  건너뜀(폴더): ${f.name}`); continue; }
        await drive.move(f.id, event.id, media.includes(f) ? await library.ensureMediaFolder(target) : target.id);
        moved += 1;
      }
      console.log(`  옮김: ${target.category} → ${target.year} ${target.name}, 남은 것 ${(await children(event.id)).length}`);
    }
  }
  if (command === 'move') console.log(`모두 ${moved}개를 옮겼습니다. 빈 폴더는 그대로 둡니다.`);
} else {
  console.error('list, trial, plan, move 가운데 하나를 적어 주세요.'); process.exit(1);
}
