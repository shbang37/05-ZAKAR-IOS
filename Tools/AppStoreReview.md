# ZAKAR iPhone 앱스토어 제출 자료

버전 1.16 (17) 기준. 링크로만 설치하는 배포(Unlisted)로 신청한다.

## 1. 앱 심사 메모 (App Review Information → Notes에 붙여 넣기)

```
ZAKAR is a private tool for ministry staff of Grace Church (은혜의 교회) in Korea.
It helps staff tidy up event photos and store the originals in the church's shared archive.
We are requesting unlisted distribution because the app is not intended for the general public.

SIGN-IN
Accounts are approved by an administrator. Please use the demo account provided above.
It is already approved, so no waiting is needed.

HOW TO TEST
1. Sign in with the demo account and allow access to photos.
2. Home: open "All photos" or "Similar photos". Similar photos are found on the device only.
   Swipe a photo up to move it to the in-app trash, down to mark it as a favorite.
   Photos are deleted from the library only after emptying the trash and confirming.
3. Archive tab: choose a photo, enter an event name and upload it.
   The original file is saved to the church's own Google Drive through our server.
   Users never sign in to Google and the app does not access their personal Drive.
4. Profile tab: the account can be deleted in the app ("계정 삭제").

There are no purchases, ads, or tracking.
```

## 2. Unlisted 배포 신청 사유 (Apple 신청 양식용)

```
ZAKAR is used only by approved ministry staff of Grace Church in Korea to organize event photos
and store them in the church's shared archive. Every account must be approved by an administrator,
so the app is of no use to the general public. We will share the link directly with our staff.
```

신청 주소: https://developer.apple.com/support/unlisted-app-distribution/

## 3. App Store Connect → 앱이 수집하는 개인정보

모두 "사용자와 연결됨", 용도는 "앱 기능", 추적에는 "사용 안 함"을 고른다.

| 종류 | 이유 |
|---|---|
| 연락처 정보 → 이름 | 동역자 확인 |
| 연락처 정보 → 이메일 주소 | 로그인 |
| 식별자 → 사용자 ID | 계정 구분 |
| 사용자 콘텐츠 → 사진 또는 비디오 | 고른 사진·영상을 드라이브에 보관 |
| 사용자 콘텐츠 → 기타 사용자 콘텐츠 | 고른 문서를 드라이브에 보관 |

## 4. 주소

- 개인정보 처리방침: https://github.com/shbang37/05-ZAKAR-IOS/blob/main/PRIVACY_POLICY.md
- 지원 페이지: https://shbang37.github.io/05.2-zakar--support/ (App Store Connect에 등록된 주소와 같은지 확인한다)

## 5. 제출 순서

1. 심사용 계정을 새로 만들고 관리자 앱에서 승인한다. 실제 동역자의 계정은 쓰지 않는다.
   부서를 송도청으로 하면 심사자가 송도청 드라이브의 모든 행사 자료를 볼 수 있다. 심사 기간에만 승인해 둔다.
2. 새 화면으로 캡처를 바꾼다 (디자인이 10월에 바뀌었다). 실제 교인의 얼굴이 보이지 않는 사진을 쓴다.
3. 빌드 1.16 (17)을 올리고 위 내용을 붙여 넣는다.
4. 심사를 제출하고 Unlisted 배포를 신청한다.
5. 심사가 끝나면 심사용 계정의 승인을 취소한다.
