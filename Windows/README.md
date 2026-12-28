# ZAKAR Windows

송도청 아카이브 전용 Windows 앱 (Flutter). 로그인, 사진·영상·문서·폴더 올리기, 행사별 보기와 저장을 한다.
사진 정리(유사 사진·휴지통)는 아직 없다. 서버는 `Backend/`를 iOS·Mac과 함께 쓴다.

## 개발

```bash
cd Windows
flutter analyze && flutter test                      # 맥에서도 된다 (가짜 서버 사용)
ZAKAR_SHOTS=1 flutter test --update-goldens test/ui_test.dart   # 화면 그림 → test/shots/ (맥 전용)
```

설치 파일은 GitHub Actions(`.github/workflows/windows.yml`)가 Windows에서 만들고, 직접 설치·실행·제거까지 해 본다.
결과물은 실행 기록의 `ZAKAR-Windows`에서 받는다. 버전은 `pubspec.yaml`의 `version`에서 올린다.

로그인·업로드 규칙은 `ZAKARMac/MacAuthService.swift`, `ZAKARShared/ChurchArchive.swift`와 같게 유지한다.

## 동역자용 설치 안내

**필요 사양**: Windows 10 또는 11 (64비트)

1. 받으신 `ZAKAR-Windows-1.0.0.exe`를 더블클릭합니다.
2. **"Windows의 PC 보호"** 창이 뜨면 **추가 정보 → 실행**을 누릅니다.
   - 유료 서명을 하지 않은 앱이라 나오는 안내입니다. ZAKAR 관리자에게 직접 받은 파일일 때만 실행하세요.
   - 회사 PC는 설치가 막혀 있을 수 있습니다.
3. 설치가 끝나면 ZAKAR를 열고 iPhone ZAKAR와 **같은 계정으로 로그인**합니다. 계정이 없으면 "동역자 등록"을 신청하세요.
4. 사진·영상·문서나 폴더를 창으로 끌어다 놓고, 행사 이름과 연도를 정해 올립니다.

- 올리는 동안 앱을 끄지 말고 노트북 덮개를 열어 두세요.
- 폴더를 올리면 안쪽 폴더의 파일까지 한 행사에 함께 들어갑니다. 안쪽 폴더 구분은 남지 않습니다.
- 아이폰 사진(HEIC)·영상·문서는 앱에서 작은 미리보기만 보이고, "기본 앱으로 열기"로 원본을 봅니다.
- 올린 자료를 지우는 기능은 앱에 없습니다. 잘못 올렸으면 관리자에게 알려 주세요.
