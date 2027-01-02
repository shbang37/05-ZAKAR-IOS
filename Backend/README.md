# ZAKAR 서버

송도청 드라이브 업로드·보기 서버와 Firestore 보안 규칙. Firebase 프로젝트는 `zakar-c99ab`.

사용자는 구글에 로그인하지 않는다. 서버가 ZAKAR 로그인, 관리자 승인, 송도청 부서를 확인한 뒤 송도청 계정 권한으로 처리한다.

| 주소 | 하는 일 |
|---|---|
| `GET /events` | 행사 목록 |
| `GET /categories` | 분류 폴더 목록 (예: 신년 세미나) |
| `POST /events` | 연도별 행사 폴더 찾기, 없으면 만들기 |
| `POST /uploads` | 원본을 구글에 직접 올릴 일회용 주소 발급 |
| `GET /files?eventId=` | 행사 안의 자료 목록 |
| `GET /files/:id/thumbnail`, `/content` | 미리보기, 원본 |
| `DELETE /files/:id` | 드라이브 휴지통으로 보내기 (올린 사람과 관리자만) |

- 자료는 기존 "001. 송도청 공유" 폴더의 `번호. 분류 / 번호. 연도 행사`에 들어간다. 사진과 영상은 그 안의 `사진 및 영상 연도` 폴더에, 문서는 행사 폴더에 바로 넣는다.
- 분류를 보내지 않는 앱에서는 행사 이름으로 분류를 찾고, 없으면 `099. 기타 사역`에 넣는다.
- 구글 권한은 드라이브 전체(`drive`)다. `library.js`가 공유 폴더의 분류 안쪽인지 매번 확인하고, `회계`와 번호 없는 폴더는 다루지 않는다.
- 드라이브에서 직접 넣은 파일도 보이지만, 앱에서는 ZAKAR로 올린 것만 지울 수 있다.
- 공유 폴더는 링크로 열리므로 올린 사진도 링크가 있으면 볼 수 있다 (2027-01-02 결정).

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
node scripts/connect-drive.mjs --client <client_secret.json 경로> --account <구글 이메일> --root <송도청 공유 폴더 id>
```

연결한 뒤 `node scripts/drive-library.mjs list`(읽기만)와 `trial`(시험 폴더)로 확인하고 배포한다.

연결 정보는 Firebase 비밀 저장소의 `DRIVE_LIBRARY`에만 저장된다.

## 배포

```bash
firebase deploy --only firestore:rules
```

```bash
firebase deploy --only functions
```
