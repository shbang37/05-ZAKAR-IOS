import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { authorize } from './access.js';
import { escapeQuery } from './drive.js';
import { ApiError } from './errors.js';
import { createLibrary } from './library.js';

const MAX_SIZE = 20 * 1024 ** 3;
const TYPES = /^(text\/plain|image\/(?!svg)[\w.+-]+|video\/[\w.+-]+|application\/(pdf|msword|zip|haansofthwp|x-hwp|vnd\.hancom\.[\w.+-]+|vnd\.(ms-|openxmlformats-officedocument\.)[\w.+-]+))$/;

const bad = (message) => new ApiError(400, 'bad_request', message);

function cleanName(value, label, max) {
  if (typeof value !== 'string') throw bad(`${label}을(를) 입력해 주세요.`);
  const name = value.normalize('NFC').replace(/[\p{Cc}\u202A-\u202E\u2066-\u2069]/gu, '').replace(/[/\\]/g, '-').trim();
  if (!name || /^\.+$/.test(name)) throw bad(`${label}을(를) 입력해 주세요.`);
  if ([...name].length > max) throw bad(`${label}은(는) ${max}자까지 쓸 수 있습니다.`);
  return name;
}

/** ZAKAR로 올린 자료만, 올린 사람과 관리자만 지울 수 있다. 드라이브에서 직접 넣은 자료는 앱에서 지우지 않는다. */
const canDelete = (f, user) => f.appProperties?.kind === 'file' && (user.isAdmin || f.appProperties.uploader === user.uid);
const toFile = (f, user) => ({
  id: f.id, name: f.name, contentType: f.mimeType, size: Number(f.size ?? 0),
  takenAt: f.appProperties?.takenAt ?? null, uploadedAt: f.createdTime, hasThumbnail: Boolean(f.thumbnailLink),
  canDelete: canDelete(f, user),
});

export function createApi({ verifyToken, getUser, store, drive, rootFolderId, now = () => new Date() }) {
  const library = createLibrary({ drive, store, rootFolderId });

  async function createEvent(body) {
    const name = cleanName(body.name, '행사 이름', 60);
    const year = Number(body.year);
    if (!Number.isInteger(year) || year < 2000 || year > now().getFullYear() + 1) throw bad('연도를 확인해 주세요.');
    return { event: await library.ensureEvent({ name, year, categoryId: body.categoryId }) };
  }

  async function createUpload(user, body) {
    const name = cleanName(body.filename, '파일 이름', 150);
    const contentType = String(body.contentType ?? '').toLowerCase();
    if (!TYPES.test(contentType)) throw new ApiError(415, 'unsupported_type', '올릴 수 없는 파일 형식입니다.');
    const { size } = body;
    if (!Number.isSafeInteger(size) || size <= 0 || size > MAX_SIZE) throw bad('파일 크기를 확인해 주세요.');
    const takenAt = body.takenAt == null ? null : new Date(body.takenAt);
    if (takenAt && Number.isNaN(takenAt.getTime())) throw bad('촬영 시각을 확인해 주세요.');

    const event = await library.getEvent(body.eventId);
    const isMedia = /^(image|video)\//.test(contentType);
    const parent = isMedia ? await library.ensureMediaFolder(event) : event.id;
    // 응답을 못 받아 다시 올리는 경우 같은 파일을 두 번 쌓지 않는다.
    // 촬영 시각이 없는 문서는 고친 뒤에도 이름과 크기가 같을 수 있어, 두 번 쌓이더라도 빠뜨리지 않는다.
    const comparable = takenAt || isMedia;
    const same = !comparable ? { files: [] } : await drive.list({
      query: `'${parent}' in parents and trashed=false and name='${escapeQuery(name)}'`, orderBy: 'createdTime',
    });
    const existing = same.files.find((f) => Number(f.size) === size
      && (f.appProperties?.takenAt ?? null) === (takenAt?.toISOString() ?? null));
    if (existing) return { file: toFile(existing, user), uploadUrl: null };

    const uploadUrl = await drive.startUpload({
      name, parent, contentType, size,
      appProperties: {
        kind: 'file', department: user.department, uploader: user.uid,
        ...(takenAt && { takenAt: takenAt.toISOString() }),
      },
    });
    return { file: null, uploadUrl };
  }

  async function listFiles(user, query) {
    const event = await library.getEvent(query.eventId);
    const page = await library.files(event, typeof query.pageToken === 'string' ? query.pageToken : undefined);
    return { files: page.files.map((f) => toFile(f, user)), nextPageToken: page.nextPageToken ?? null };
  }

  async function deleteFile(user, id) {
    const file = await library.getFile(id);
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

  async function sendThumbnail(id, res) {
    const file = await library.getFile(id);
    if (!file.thumbnailLink) throw new ApiError(404, 'no_thumbnail', '미리보기를 아직 만들지 못했습니다.');
    const upstream = await drive.thumbnail(file.thumbnailLink);
    return sendStream(res, upstream, { 'Content-Type': upstream.headers.get('content-type') ?? 'image/jpeg' });
  }

  async function sendContent(id, range, res) {
    const file = await library.getFile(id);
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
      if (file?.[2] === 'thumbnail') return await sendThumbnail(file[1], res);
      if (file) return await sendContent(file[1], req.headers.range, res);

      let result;
      const removal = /^DELETE \/files\/([\w-]+)$/.exec(route);
      if (removal) result = await deleteFile(user, removal[1]);
      else if (route === 'GET /events') result = { events: await library.events() };
      else if (route === 'GET /categories') result = { categories: await library.categories() };
      else if (route === 'POST /events') result = await createEvent(body);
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
