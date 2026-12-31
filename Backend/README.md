# ZAKAR 서버

송도청 드라이브 업로드·보기 서버와 Firestore 보안 규칙. Firebase 프로젝트는 `zakar-c99ab`.

사용자는 구글에 로그인하지 않는다. 서버가 ZAKAR 로그인, 관리자 승인, 송도청 부서를 확인한 뒤 송도청 계정 권한으로 처리한다.

| 주소 | 하는 일 |
|---|---|
| `GET /events` | 행사 목록 |
| `POST /events` | `ZAKAR 사진/연도/행사` 폴더 준비 |
| `POST /uploads` | 원본을 구글에 직접 올릴 일회용 주소 발급 |
| `GET /files?eventId=` | 행사 안의 자료 목록 |
| `GET /files/:id/thumbnail`, `/content` | 미리보기, 원본 |
| `DELETE /files/:id` | 드라이브 휴지통으로 보내기 (올린 사람과 관리자만) |

- 구글 권한은 `drive.file`이다. ZAKAR가 만든 파일만 다룰 수 있고, 드라이브에서 직접 넣은 파일은 앱에 보이지 않는다.
- 사진 폴더가 링크 공개 상태면 업로드를 거절한다 (`folder_public`).

## 시험

```bash
cd functions && npm ci && npm test
```

```bash
cd functions && npm run test:rules
```

## 구글 계정 연결 (처음 한 번)

Google Cloud의 `zakar-c99ab`에서 Drive API를 켜고 '데스크톱 앱' OAuth 클라이언트를 만든다. 동의 화면은 '프로덕션' 상태여야 연결이 7일 뒤 끊기지 않는다. 내려받은 JSON은 저장소 밖에 둔다.

```bash
node scripts/connect-drive.mjs --client <client_secret.json 경로> --account <구글 이메일>
```

연결 정보는 Firebase 비밀 저장소의 `DRIVE_CONNECTION`에만 저장된다.

## 배포

```bash
firebase deploy --only firestore:rules
```

```bash
firebase deploy --only functions
```
