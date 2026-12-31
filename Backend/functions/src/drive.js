import { ApiError } from './errors.js';

const API = 'https://www.googleapis.com/drive/v3';
const UPLOAD = 'https://www.googleapis.com/upload/drive/v3/files';
const FILE_FIELDS = 'id,name,mimeType,size,createdTime,trashed,parents,appProperties,thumbnailLink';
const FOLDER = 'application/vnd.google-apps.folder';

export const escapeQuery = (s) => s.replace(/\\/g, '\\\\').replace(/'/g, "\\'");

/** 송도청 계정의 drive.file 권한만 쓰는 최소 클라이언트. ZAKAR가 만든 파일만 보인다. */
export class DriveClient {
  #token = null;
  #tokenUntil = 0;

  constructor(connection, fetchImpl = fetch) {
    this.connection = connection;
    this.fetch = fetchImpl;
  }

  async #accessToken() {
    if (this.#token && Date.now() < this.#tokenUntil) return this.#token;
    const { clientId, clientSecret, refreshToken } = this.connection;
    const res = await this.fetch('https://oauth2.googleapis.com/token', {
      method: 'POST',
      body: new URLSearchParams({
        client_id: clientId, client_secret: clientSecret,
        refresh_token: refreshToken, grant_type: 'refresh_token',
      }),
    });
    if (!res.ok) {
      const { error } = await res.json().catch(() => ({}));
      console.error('drive token refresh failed', res.status, error);
      throw new ApiError(503, 'drive_disconnected', '드라이브 연결이 끊어졌습니다. 관리자에게 알려 주세요.');
    }
    const body = await res.json();
    this.#token = body.access_token;
    this.#tokenUntil = Date.now() + (body.expires_in - 120) * 1000;
    return this.#token;
  }

  async #send(url, { allow = [], ...init } = {}) {
    const token = await this.#accessToken();
    const res = await this.fetch(url, {
      ...init, headers: { ...init.headers, Authorization: `Bearer ${token}` },
    });
    if (res.ok || allow.includes(res.status)) return res;
    const body = await res.json().catch(() => ({}));
    const reason = body.error?.errors?.[0]?.reason;
    console.error('drive request failed', res.status, reason);
    if (reason === 'storageQuotaExceeded') {
      throw new ApiError(507, 'drive_full', '송도청 드라이브의 저장 공간이 부족합니다.');
    }
    throw new ApiError(502, 'drive_error', '드라이브가 응답하지 않습니다. 잠시 후 다시 시도해 주세요.');
  }

  #json(method, body) {
    return { method, headers: { 'Content-Type': 'application/json; charset=UTF-8' }, body: JSON.stringify(body) };
  }

  async generateId() {
    const res = await this.#send(`${API}/files/generateIds?count=1&space=drive&type=files`);
    return (await res.json()).ids[0];
  }

  async getFile(id) {
    const res = await this.#send(`${API}/files/${id}?fields=${FILE_FIELDS}`, { allow: [404] });
    return res.status === 404 ? null : res.json();
  }

  /**
   * 내용이 링크로 열리는지 본다. 접근 제한 폴더가 공개 폴더 안에 있으면 view가 metadata인 권한이
   * 함께 나오는데, 이것은 폴더 이름만 보이고 안의 파일은 열 수 없으므로 공개가 아니다.
   */
  async isPublic(id) {
    const res = await this.#send(`${API}/files/${id}/permissions?fields=permissions(type,role,view)&pageSize=100`);
    const { permissions = [] } = await res.json();
    const open = permissions.filter((p) => (p.type === 'anyone' || p.type === 'domain') && p.view !== 'metadata');
    if (open.length) console.warn('root folder is public', JSON.stringify(open));
    return open.length > 0;
  }

  /** 이미 같은 id가 있으면(동시 요청) false */
  async createFolder({ id, name, parent, appProperties }) {
    const res = await this.#send(`${API}/files?fields=id`, {
      ...this.#json('POST', { id, name, mimeType: FOLDER, parents: [parent], appProperties }), allow: [409],
    });
    return res.status !== 409;
  }

  async list({ query, orderBy, pageToken, pageSize = 100 }) {
    const params = new URLSearchParams({
      q: query, orderBy, pageSize: String(pageSize), spaces: 'drive',
      fields: `nextPageToken,files(${FILE_FIELDS})`,
    });
    if (pageToken) params.set('pageToken', pageToken);
    return (await this.#send(`${API}/files?${params}`)).json();
  }

  /** 앱이 원본을 구글에 직접 올릴 일회용 주소를 만든다. */
  async startUpload({ name, parent, contentType, size, appProperties }) {
    const init = this.#json('POST', { name, parents: [parent], appProperties });
    init.headers['X-Upload-Content-Type'] = contentType;
    init.headers['X-Upload-Content-Length'] = String(size);
    const res = await this.#send(`${UPLOAD}?uploadType=resumable&fields=id,name,size`, init);
    const url = res.headers.get('location');
    if (!url) throw new ApiError(502, 'drive_error', '업로드를 시작하지 못했습니다.');
    return url;
  }

  /** 드라이브 휴지통으로 보낸다. 30일 안에는 드라이브에서 되살릴 수 있다. */
  async trash(id) {
    await this.#send(`${API}/files/${id}?fields=id`, this.#json('PATCH', { trashed: true }));
  }

  thumbnail(link) {
    return this.#send(link.replace(/=s\d+$/, '=s480'));
  }

  content(id, range) {
    return this.#send(`${API}/files/${id}?alt=media`, { headers: range ? { Range: range } : {}, allow: [416] });
  }
}
