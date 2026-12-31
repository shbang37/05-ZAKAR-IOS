# ZAKAR Windows

ZAKAR Mac과 같은 일을 하는 Windows 앱 (Flutter): 고른 폴더의 사진 정리(리뷰·유사 그룹·앨범·휴지통)와 송도청 아카이브.
서버는 `Backend/`를 iOS·Mac과 함께 쓴다.

## 개발

```bash
cd Windows
flutter analyze && flutter test                      # 맥에서도 된다 (가짜 서버 사용)
ZAKAR_SHOTS=1 flutter test --update-goldens test/ui_test.dart   # 화면 그림 → test/shots/ (맥 전용)
```

설치 파일은 GitHub Actions(`.github/workflows/windows.yml`)가 Windows에서 만들고, 직접 설치·실행·제거까지 해 본다.
결과물은 실행 기록의 `ZAKAR-Windows`에서 받는다. 버전은 `pubspec.yaml`의 `version`에서 올린다.

로그인·업로드 규칙은 `ZAKARMac/MacAuthService.swift`, `ZAKARShared/ChurchArchive.swift`와 같게 유지한다.

## 정리 기능의 약속

- 사진 파일은 **휴지통을 비울 때만** 건드린다. 그때도 Windows 휴지통으로 보내고, 휴지통이 없는 곳(USB 등)이면 지우지 않는다.
- 지우기 직전에 크기와 수정 시각을 다시 확인한다. 바뀐 파일은 건너뛴다.
- 정리 기록은 `%APPDATA%\ZAKAR\library.json`. 앨범·즐겨찾기는 앱 안에서만 묶이고 파일을 옮기지 않는다.
- 유사 판별 값은 Android와 같은 계약(`PARITY_SPEC` §2·§3)이다. 얼굴·눈 감음 판별과 미학 점수는 없다(Mac·iPhone에만 있음).
- 같은 이름의 RAW는 JPG·HEIC와 한 장으로 다루고 함께 보낸다.

## 동역자용 설치 안내

**필요 사양**: Windows 10 또는 11 (64비트)

1. 받으신 `ZAKAR-Windows-1.2.0.exe`를 더블클릭합니다.
2. **"Windows의 PC 보호"** 창이 뜨면 **추가 정보 → 실행**을 누릅니다.
   - 유료 서명을 하지 않은 앱이라 나오는 안내입니다. ZAKAR 관리자에게 직접 받은 파일일 때만 실행하세요.
   - 회사 PC는 설치가 막혀 있을 수 있습니다.
3. 설치가 끝나면 ZAKAR를 열고 iPhone ZAKAR와 **같은 계정으로 로그인**합니다. 계정이 없으면 "동역자 등록"을 신청하세요.
4. 사진·영상·문서나 폴더를 창으로 끌어다 놓고, 행사 이름과 연도를 정해 올립니다.

- 올리는 동안 앱을 끄지 말고 노트북 덮개를 열어 두세요.
- 폴더를 올리면 안쪽 폴더의 파일까지 한 행사에 함께 들어갑니다. 안쪽 폴더 구분은 남지 않습니다.
- 아이폰 사진(HEIC)·영상·문서는 앱에서 작은 미리보기만 보이고, "기본 앱으로 열기"로 원본을 봅니다.
- 올린 자료를 지우는 기능은 앱에 없습니다. 잘못 올렸으면 관리자에게 알려 주세요.

**사진 정리**

1. **모든 사진**에서 정리할 폴더를 고릅니다. 사진은 지금 자리에 그대로 있습니다.
2. **유사 그룹**: 비슷한 사진 가운데 대표만 남깁니다. `Enter` 정리 · `R` 대표 바꾸기 · `↓` 유지
3. **리뷰**(사진 더블클릭): `↑` 휴지통 · `↓` 살리기 · `F` 즐겨찾기 · `Ctrl+1~9` 앨범 · `Ctrl+Z` 되돌리기
4. **휴지통 → 비우기**를 해야 파일이 Windows 휴지통으로 갑니다.

- OneDrive 폴더의 사진을 비우면 OneDrive와 다른 기기에서도 함께 지워집니다.
- OneDrive에만 있고 PC에 없는 사진은 유사 그룹에서 빠집니다.
