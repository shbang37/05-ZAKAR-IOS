import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { authorize } from './access.js';
import { escapeQuery } from './drive.js';
import { ApiError } from './errors.js';
import { ensureFolder } from './folders.js';

const MAX_SIZE = 20 * 1024 ** 3;
const ID = /^[\w-]{10,128}$/;
const TYPES = /^(text\/plain|image\/(?!svg)[\w.+-]+|video\/[\w.+-]+|application\/(pdf|msword|zip|haansofthwp|x-hwp|vnd\.hancom\.[\w.+-]+|vnd\.(ms-|openxmlformats-officedocument\.)[\w.+-]+))$/;

const bad = (message) => new ApiError(400, 'bad_request', message);

function cleanName(value, label, max) {
  if (typeof value !== 'string') throw bad(`${label}을(를) 입력해 주세요.`);
  const name = value.normalize('NFC').replace(/[\p{Cc}\u202A-\u202E\u2066-\u2069]/gu, '').replace(/[/\\]/g, '-').trim();
  if (!name || /^\.+$/.test(name)) throw bad(`${label}을(를) 입력해 주세요.`);
  if ([...name].length > max) throw bad(`${label}은(는) ${max}자까지 쓸 수 있습니다.`);
  return name;
}

const toEvent = (f) => ({ id: f.id, name: f.name, year: Number(f.appProperties.year) });
/** 올린 사람과 관리자만 지울 수 있다. */
const canDelete = (f, user) => user.isAdmin || f.appProperties?.uploader === user.uid;
const toFile = (f, user) => ({
  id: f.id, name: f.name, contentType: f.mimeType, size: Number(f.size ?? 0),
  takenAt: f.appProperties?.takenAt ?? null, uploadedAt: f.createdTime, hasThumbnail: Boolean(f.thumbnailLink),
  canDelete: canDelete(f, user),
});

export function createApi({ verifyToken, getUser, store, drive, rootFolderId, now = () => new Date() }) {
  let privateUntil = 0;

  // 상위 공유 폴더의 링크 공개가 사진 폴더로 이어지면 업로드를 멈춘다.
  async function requirePrivateRoot() {
    if (Date.now() < privateUntil) return;
    if (await drive.isPublic(rootFolderId)) {
      throw new ApiError(503, 'folder_public', '사진 폴더가 외부에 공개되어 있어 업로드를 멈췄습니다. 관리자에게 알려 주세요.');
    }
    privateUntil = Date.now() + 60_000;
  }

  async function owned(id, kind, user) {
    const file = ID.test(id ?? '') ? await drive.getFile(id) : null;
    const p = file?.appProperties;
    if (!file || file.trashed || p?.kind !== kind || p?.department !== user.department) {
      throw new ApiError(404, 'not_found', '자료를 찾을 수 없습니다.');
    }
    return file;
  }

  async function createEvent(user, body) {
    const name = cleanName(body.name, '행사 이름', 60);
    const year = Number(body.year);
    if (!Number.isInteger(year) || year < 2000 || year > now().getFullYear() + 1) throw bad('연도를 확인해 주세요.');
    await requirePrivateRoot();
    const { department } = user;
    const yearId = await ensureFolder({ drive, store }, {
      name: String(year), parent: rootFolderId, appProperties: { kind: 'year', department },
    });
    const id = await ensureFolder({ drive, store }, {
      name, parent: yearId, appProperties: { kind: 'event', department, year: String(year) },
    });
    return { event: { id, name, year } };
  }

  async function createUpload(user, body) {
    const name = cleanName(body.filename, '파일 이름', 150);
    const contentType = String(body.contentType ?? '').toLowerCase();
    if (!TYPES.test(contentType)) throw new ApiError(415, 'unsupported_type', '올릴 수 없는 파일 형식입니다.');
    const { size } = body;
    if (!Number.isSafeInteger(size) || size <= 0 || size > MAX_SIZE) throw bad('파일 크기를 확인해 주세요.');
    const takenAt = body.takenAt == null ? null : new Date(body.takenAt);
    if (takenAt && Number.isNaN(takenAt.getTime())) throw bad('촬영 시각을 확인해 주세요.');

    await requirePrivateRoot();
    const event = await owned(body.eventId, 'event', user);
    // 응답을 못 받아 다시 올리는 경우 같은 파일을 두 번 쌓지 않는다.
    // 촬영 시각이 없는 문서는 고친 뒤에도 이름과 크기가 같을 수 있어, 두 번 쌓이더라도 빠뜨리지 않는다.
    const comparable = takenAt || /^(image|video)\//.test(contentType);
    const same = !comparable ? { files: [] } : await drive.list({
      query: `'${event.id}' in parents and trashed=false and name='${escapeQuery(name)}'`, orderBy: 'createdTime',
    });
    const existing = same.files.find((f) => Number(f.size) === size
      && (f.appProperties?.takenAt ?? null) === (takenAt?.toISOString() ?? null));
    if (existing) return { file: toFile(existing, user), uploadUrl: null };

    const uploadUrl = await drive.startUpload({
      name, parent: event.id, contentType, size,
      appProperties: {
        kind: 'file', department: user.department, uploader: user.uid,
        ...(takenAt && { takenAt: takenAt.toISOString() }),
      },
    });
    return { file: null, uploadUrl };
  }

  async function listEvents(user) {
    const events = [];
    let pageToken;
    do {
      const page = await drive.list({
        query: `appProperties has { key='kind' and value='event' } and appProperties has { key='department' and value='${user.department}' } and trashed=false`,
        orderBy: 'name', pageToken, pageSize: 1000,
      });
      events.push(...page.files.map(toEvent));
      pageToken = page.nextPageToken;
    } while (pageToken);
    return { events: events.sort((a, b) => b.year - a.year || a.name.localeCompare(b.name, 'ko')) };
  }

  async function listFiles(user, query) {
    const event = await owned(query.eventId, 'event', user);
    const page = await drive.list({
      query: `'${event.id}' in parents and trashed=false`, orderBy: 'name',
      pageToken: typeof query.pageToken === 'string' ? query.pageToken : undefined,
    });
    return { files: page.files.map((f) => toFile(f, user)), nextPageToken: page.nextPageToken ?? null };
  }

  async function deleteFile(user, id) {
    const file = await owned(id, 'file', user);
    if (!canDelete(file, user)) {
      throw new ApiError(403, 'not_uploader', '올린 사람과 관리자만 지울 수 있습니다.');
    }
    await drive.trash(file.id);
    console.info('file trashed', file.id, 'by', user.uid);
    return { deleted: true };
  }

  async function sendStream(res, upstream, headers) {
    res.status(upstream.status);
    res.set({ 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff', ...headers });
    if (!upstream.body) return res.end();
    return pipeline(Readable.fromWeb(upstream.body), res);
  }

  async function sendThumbnail(user, id, res) {
    const file = await owned(id, 'file', user);
    if (!file.thumbnailLink) throw new ApiError(404, 'no_thumbnail', '미리보기를 아직 만들지 못했습니다.');
    const upstream = await drive.thumbnail(file.thumbnailLink);
    return sendStream(res, upstream, { 'Content-Type': upstream.headers.get('content-type') ?? 'image/jpeg' });
  }

  async function sendContent(user, id, range, res) {
    const file = await owned(id, 'file', user);
    const upstream = await drive.content(file.id, /^bytes=\d*-\d*$/.test(range ?? '') ? range : undefined);
    const headers = {
      'Content-Type': file.mimeType, 'Accept-Ranges': 'bytes', 'X-File-Size': String(file.size ?? 0),
      'Content-Disposition': `attachment; filename*=UTF-8''${encodeURIComponent(file.name)}`,
    };
    const contentRange = upstream.headers.get('content-range');
    if (contentRange) headers['Content-Range'] = contentRange;
    return sendStream(res, upstream, headers);
  }

  return async function handle(req, res) {
    try {
      const user = await authorize(req.headers.authorization, { verifyToken, getUser });
      const route = `${req.method} ${req.path.replace(/\/+$/, '')}`;
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      const file = /^GET \/files\/([\w-]+)\/(thumbnail|content)$/.exec(route);
      if (file?.[2] === 'thumbnail') return await sendThumbnail(user, file[1], res);
      if (file) return await sendContent(user, file[1], req.headers.range, res);

      let result;
      const removal = /^DELETE \/files\/([\w-]+)$/.exec(route);
      if (removal) result = await deleteFile(user, removal[1]);
      else if (route === 'GET /events') result = await listEvents(user);
      else if (route === 'POST /events') result = await createEvent(user, body);
      else if (route === 'GET /files') result = await listFiles(user, req.query);
      else if (route === 'POST /uploads') result = await createUpload(user, body);
      else throw new ApiError(404, 'not_found', '없는 주소입니다.');
      return res.set('Cache-Control', 'no-store').status(200).json(result);
    } catch (error) {
      if (res.headersSent) return res.destroy();
      if (error instanceof ApiError) return res.status(error.status).json({ error: error.code, message: error.message });
      console.error('unexpected error', error);
      return res.status(500).json({ error: 'internal', message: '서버 오류가 발생했습니다.' });
    }
  };
}
