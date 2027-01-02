import { ApiError } from './errors.js';
import { ensureFolder } from './folders.js';

const FOLDER = 'application/vnd.google-apps.folder';
const ID = /^[\w-]{10,128}$/;
const YEAR = /(20\d\d)\s*년?/;
/** 앱에 보이지 않고 올릴 수도 없는 분류. 번호가 없는 폴더도 분류로 보지 않는다. */
const HIDDEN = new Set(['회계']);
const FALLBACK = '기타사역';
const MAX_DEPTH = 8;

const isFolder = (f) => f.mimeType === FOLDER;
const numberOf = (name) => Number(/^\s*(\d+)\./.exec(name)?.[1] ?? 0);
const plain = (name) => name.normalize('NFC').replace(/^\s*\d+\.\s*/, '').trim();
/** 번호·띄어쓰기·괄호 설명을 빼고 비교한다: '003. 한영혼 대축제 (+온비)' → '한영혼대축제' */
const key = (name) => plain(name).replace(/\([^)]*\)/g, '').replace(/[^\p{L}]/gu, '').toLowerCase();
/** 행사는 숫자와 괄호까지 같아야 같은 행사다: '1차 모임' ≠ '2차 모임' */
const eventKey = (name) => plain(name).replace(/[^\p{L}\p{N}]/gu, '').toLowerCase();
const yearOf = (name) => Number(YEAR.exec(plain(name))?.[1] ?? 0);
const isMedia = (f) => isFolder(f) && key(f.name).includes('사진');

const notFound = () => new ApiError(404, 'not_found', '자료를 찾을 수 없습니다.');

/**
 * 송도청 공유 폴더의 `분류 / 연도별 행사 / 자료` 구조를 읽고 쓴다.
 * 구글 권한은 드라이브 전체지만, 여기를 거치지 않은 폴더와 파일은 다루지 않는다.
 */
export function createLibrary({ drive, store, rootFolderId }) {
  const isCategory = (f) => isFolder(f) && !f.trashed && f.parents?.[0] === rootFolderId
    && numberOf(f.name) > 0 && !HIDDEN.has(key(f.name));

  async function folders(parents) {
    const found = [];
    let pageToken;
    if (!parents.length) return found;
    do {
      const page = await drive.list({
        query: `mimeType='${FOLDER}' and trashed=false and (${parents.map((id) => `'${id}' in parents`).join(' or ')})`,
        orderBy: 'name', pageToken, pageSize: 1000,
      });
      found.push(...page.files);
      pageToken = page.nextPageToken;
    } while (pageToken);
    return found;
  }

  const categories = async () => (await folders([rootFolderId])).filter(isCategory);

  function toEvent(folder, category) {
    const year = yearOf(folder.name);
    const name = plain(folder.name).replace(YEAR, '').replace(/\s+/g, ' ').trim() || plain(category.name);
    return { id: folder.id, name, year, category: plain(category.name) };
  }

  async function events() {
    const all = new Map((await categories()).map((c) => [c.id, c]));
    return (await folders([...all.keys()])).filter((f) => yearOf(f.name))
      .map((f) => toEvent(f, all.get(f.parents[0])))
      .sort((a, b) => b.year - a.year || a.name.localeCompare(b.name, 'ko'));
  }

  /** 분류를 보내지 않는 앱에서는 행사 이름으로 찾고, 없으면 기타 사역에 넣는다. */
  async function chooseCategory(name, categoryId) {
    const all = await categories();
    const wanted = key(name);
    const found = categoryId ? all.find((c) => c.id === categoryId)
      : all.find((c) => key(c.name) === wanted)
        ?? all.find((c) => key(c.name).length > 1 && wanted.includes(key(c.name)))
        ?? all.find((c) => key(c.name) === FALLBACK);
    if (!found) throw new ApiError(404, 'no_category', '올릴 분류 폴더를 찾을 수 없습니다. 목록을 새로고침해 주세요.');
    return found;
  }

  async function ensureEvent({ name, year, categoryId }) {
    const category = await chooseCategory(name, categoryId);
    const siblings = await folders([category.id]);
    // 분류 이름 그대로인 해마다의 행사는 괄호 설명이 붙어도 같은 행사다: '여름 수련회' = '여름수련회(연합수련회)'
    const yearly = key(name) === key(category.name) ? key : eventKey;
    const same = siblings.filter((f) => yearOf(f.name) && yearly(toEvent(f, category).name) === yearly(name));
    const existing = same.find((f) => yearOf(f.name) === year);
    if (existing) return toEvent(existing, category);

    // '99. 사역 자료'처럼 뒤에 몰아 둔 번호는 세지 않는다.
    const next = Math.max(0, ...siblings.map((f) => numberOf(f.name)).filter((n) => n < 90)) + 1;
    // 지난해 폴더의 이름 짓는 방식을 따른다: '02. 2026년' → '03. 2027년'
    const last = same.sort((a, b) => yearOf(b.name) - yearOf(a.name))[0];
    const title = last ? plain(last.name).replace(/\([^)]*\)/g, '').replace(/20\d\d/, String(year)).trim() : `${year}년 ${name}`;
    const folderName = `${String(next).padStart(2, '0')}. ${title}`;
    const id = await ensureFolder({ drive, store }, { name: folderName, parent: category.id });
    return toEvent({ id, name: folderName }, category);
  }

  /** 분류 바로 아래의 연도별 행사 폴더만 인정한다. */
  async function getEvent(id) {
    const folder = ID.test(id ?? '') ? await drive.getFile(id) : null;
    if (!folder || folder.trashed || !isFolder(folder) || !yearOf(folder.name) || !folder.parents) throw notFound();
    const category = await drive.getFile(folder.parents[0]);
    if (!category || !isCategory(category)) throw notFound();
    return toEvent(folder, category);
  }

  const mediaFolders = async (event) => (await folders([event.id])).filter(isMedia);

  async function ensureMediaFolder(event) {
    const media = await mediaFolders(event);
    return (media.find((f) => key(f.name).startsWith('사진및영상')) ?? media[0])?.id
      ?? ensureFolder({ drive, store }, { name: `사진 및 영상 ${event.year}`, parent: event.id });
  }

  /** 행사 폴더와 그 안의 사진 폴더에 있는 파일. 구글 문서는 원본 파일이 없어 뺀다. */
  async function files(event, pageToken) {
    const parents = [event.id, ...(await mediaFolders(event)).map((f) => f.id)];
    return drive.list({
      query: `(${parents.map((id) => `'${id}' in parents`).join(' or ')}) and trashed=false and not mimeType contains 'application/vnd.google-apps'`,
      orderBy: 'name', pageToken,
    });
  }

  // 미리보기를 한꺼번에 많이 부르므로 안쪽 폴더인지 확인한 결과를 잠깐 기억한다.
  const inside = new Map();

  async function isInside(folderId) {
    const known = inside.get(folderId);
    if (known > Date.now()) return true;
    let id = folderId;
    for (let depth = 0; id && depth < MAX_DEPTH; depth += 1) {
      const folder = await drive.getFile(id);
      if (!folder || folder.trashed) return false;
      if (isCategory(folder)) {
        if (inside.size > 1000) inside.clear();
        inside.set(folderId, Date.now() + 60_000);
        return true;
      }
      id = folder.parents?.[0];
    }
    return false;
  }

  async function getFile(id) {
    const file = ID.test(id ?? '') ? await drive.getFile(id) : null;
    if (!file || file.trashed || file.mimeType?.startsWith('application/vnd.google-apps')
      || !(await isInside(file.parents?.[0]))) throw notFound();
    return file;
  }

  return {
    categories: async () => (await categories()).map((c) => ({ id: c.id, name: plain(c.name) })),
    events, ensureEvent, getEvent, ensureMediaFolder, files, getFile,
  };
}
