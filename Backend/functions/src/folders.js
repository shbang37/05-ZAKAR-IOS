import { createHash } from 'node:crypto';
import { ApiError } from './errors.js';

/**
 * 같은 이름의 폴더가 두 개 생기지 않게 한다.
 * 드라이브 id를 먼저 저장소에 예약하고 그 id로 만들기 때문에, 여러 명이 동시에 요청해도 하나만 생긴다.
 */
export async function ensureFolder({ drive, store }, { name, parent, appProperties }) {
  const key = createHash('sha256').update(`${parent}/${name}`).digest('hex');
  let id = (await store.get(key)) ?? (await store.replace(key, null, await drive.generateId()));

  for (let attempt = 0; attempt < 3; attempt += 1) {
    const found = await drive.getFile(id);
    if (found && !found.trashed) return id;
    if (!found) {
      if (await drive.createFolder({ id, name, parent, appProperties })) return id;
      const created = await drive.getFile(id);
      if (created && !created.trashed) return id;
    }
    // 휴지통에 있거나 영구 삭제된 폴더는 새로 만든다.
    id = await store.replace(key, id, await drive.generateId());
  }
  throw new ApiError(502, 'drive_error', '폴더를 만들지 못했습니다.');
}

/** replace는 현재 값이 expected일 때만 바꾸고, 최종 값을 돌려준다. */
export function firestoreFolderStore(db) {
  const ref = (key) => db.collection('driveFolders').doc(key);
  return {
    async get(key) {
      return (await ref(key).get()).data()?.id ?? null;
    },
    replace(key, expected, next) {
      return db.runTransaction(async (tx) => {
        const current = (await tx.get(ref(key))).data()?.id ?? null;
        if (current !== expected) return current;
        tx.set(ref(key), { id: next });
        return next;
      });
    },
  };
}
