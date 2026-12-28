import SwiftUI

/// 은혜의교회 테마
/// "Scars into Stars" - 프리미엄 Liquid Glass 디자인 시스템
struct AppTheme {
    
    // MARK: - Primary Colors
    
    /// 은혜로운 골드 - 주요 강조색
    static let gracefulGold = Color(red: 0.83, green: 0.69, blue: 0.22)  // #D4AF37
    
    /// 골든 로즈 - 따뜻한 골드 변형
    static let goldenRose = Color(red: 0.85, green: 0.65, blue: 0.45)  // #D9A673
    
    /// 라벤더 - 부드러운 퍼플 악센트
    static let lavender = Color(red: 0.70, green: 0.65, blue: 0.85)  // #B3A6D9
    
    /// 퓨어 화이트 - 주요 텍스트
    static let pureWhite = Color(red: 0.99, green: 0.99, blue: 0.95)  // #FDFDF1
    
    // MARK: - Background Colors
    
    /// 딥 퍼플 - 깊은 배경 (그라디언트 시작)
    static let deepPurple = Color(red: 0.16, green: 0.12, blue: 0.24)  // #2A1F3D
    
    /// 미드 퍼플 - 배경 중간톤
    static let midPurple = Color(red: 0.27, green: 0.22, blue: 0.36)  // #46385C
    
    /// 다크 퍼플 - 카드 배경용
    static let darkPurple = Color(red: 0.25, green: 0.22, blue: 0.35)  // #403858
    
    /// 라이트 퍼플 - 강조 요소용
    static let lightPurple = Color(red: 0.50, green: 0.45, blue: 0.60)  // #807299
    
    // MARK: - Accent Colors
    
    /// 서브 텍스트 - 흰색 70% 투명도
    static let subText = Color.white.opacity(0.7)
    
    /// 디바이더 - 흰색 20% 투명도
    static let divider = Color.white.opacity(0.2)
    
    // MARK: - Premium Gradients
    
    /// 메인 배경 그라디언트 (깊이감 있는 퍼플)
    static var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [deepPurple, midPurple],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    
    /// 골든 퍼플 그라디언트 (따뜻한 악센트)
    static var goldenPurpleGradient: LinearGradient {
        LinearGradient(
            colors: [gracefulGold, goldenRose],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
    
    /// 퍼플 라벤더 그라디언트 (부드러운 악센트)
    static var purpleLavenderGradient: LinearGradient {
        LinearGradient(
            colors: [lightPurple, lavender],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    
    /// 글라스 테두리 그라디언트 (골든-퍼플)
    static var glassBorderGradient: LinearGradient {
        LinearGradient(
            colors: [
                gracefulGold.opacity(0.5),
                goldenRose.opacity(0.4),
                lavender.opacity(0.3)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    
    // MARK: - Legacy Compatibility
    
    /// 골든 컬러
    static var goldenGradient: some ShapeStyle {
        gracefulGold
    }
    
    /// 퍼플 컬러
    static var purpleGradient: some ShapeStyle {
        lightPurple
    }
    
    /// 듀얼 컬러
    static var dualGradient: LinearGradient {
        goldenPurpleGradient
    }
    
    // MARK: - Shadow & Glow Colors
    
    /// 골든 그림자
    static func goldenShadow(opacity: Double = 0.4) -> Color {
        gracefulGold.opacity(opacity)
    }
    
    /// 골든 로즈 그림자
    static func goldenRoseShadow(opacity: Double = 0.3) -> Color {
        goldenRose.opacity(opacity)
    }
    
    /// 퍼플 그림자
    static func purpleShadow(opacity: Double = 0.3) -> Color {
        midPurple.opacity(opacity)
    }
    
    /// 라벤더 그림자
    static func lavenderShadow(opacity: Double = 0.2) -> Color {
        lavender.opacity(opacity)
    }
}

// MARK: - 디자인 규칙 v2 (차콜 + 골드 다크)

/// 2026-10-19 승인 시안의 기초 규칙. 새로 만들거나 고치는 화면은 이 값만 쓴다.
/// 위의 퍼플 계열 값은 화면을 옮기는 동안만 남겨 두는 이전 규칙이다.
/// 규칙: 순수 검정 금지, 강조는 골드 하나, 그림자·글로우 대신 바탕→카드→떠 있는 면 밝기 단계,
/// 파랑·초록·노랑은 앱 화면에서 쓰지 않는다.
extension AppTheme {

    // MARK: 색 — 의미 하나에 색 하나

    /// 바탕 — 화면 전체 (아주 살짝 밝은 검정)
    static let background = Color(red: 0x12 / 255, green: 0x11 / 255, blue: 0x15 / 255)  // #121115

    /// 카드 — 카드 · 목록 · 탭바
    static let card = Color(red: 0x1C / 255, green: 0x1A / 255, blue: 0x20 / 255)  // #1C1A20

    /// 떠 있는 면 — 선택 · 눌림 · 시트
    static let elevated = Color(red: 0x26 / 255, green: 0x23 / 255, blue: 0x2B / 255)  // #26232B

    /// 글자 — 제목 · 본문 (따뜻한 흰색)
    static let textPrimary = Color(red: 0xF2 / 255, green: 0xEF / 255, blue: 0xE8 / 255)  // #F2EFE8

    /// 보조 글자 — 설명 · 날짜
    static let textSecondary = Color(red: 0xA9 / 255, green: 0xA4 / 255, blue: 0xAE / 255)  // #A9A4AE

    /// 약한 글자 — 힌트 · 개수
    static let textTertiary = Color(red: 0x91 / 255, green: 0x8D / 255, blue: 0x97 / 255)  // #918D97

    /// 골드 — 강조 · 선택 · 즐겨찾기 · 대표 전용
    static let accent = gracefulGold  // #D4AF37

    /// 삭제 — 휴지통 · 삭제 예정
    static let destructive = Color(red: 0xE5 / 255, green: 0x67 / 255, blue: 0x5F / 255)  // #E5675F

    /// 골드 위 글자 — 골드 버튼·배지 안의 글자
    static let onAccent = Color(red: 0x1A / 255, green: 0x15 / 255, blue: 0x08 / 255)  // #1A1508

    /// 테두리 — 카드 가장자리 1pt 선
    static let hairline = Color.white.opacity(0.10)

    // MARK: 글자 — 6단계

    /// iOS 텍스트 스타일에 맞춰 두어 글자 크기 설정(Dynamic Type)을 따른다.
    /// iOS 기본 크기 기준 28 / 20 / 17 / 15 / 13 / 11. macOS는 같은 스타일의 Mac 기본 크기로 나온다.
    enum Typography {
        /// 큰 제목 28 · 굵게
        static let largeTitle = Font.title.weight(.bold)
        /// 화면 제목 20 · 굵게
        static let title = Font.title3.weight(.bold)
        /// 카드 제목 17 · 중간
        static let headline = Font.body.weight(.medium)
        /// 본문과 버튼 15 · 보통
        static let body = Font.subheadline
        /// 설명 · 부제목 13 · 중간
        static let caption = Font.footnote.weight(.medium)
        /// 배지 · 작은 라벨 11 · 중간
        static let badge = Font.caption2.weight(.medium)
    }

    // MARK: 모서리 — 5단계

    enum Radius {
        /// 사진
        static let photo: CGFloat = 4
        /// 썸네일
        static let thumbnail: CGFloat = 8
        /// 버튼
        static let button: CGFloat = 12
        /// 카드
        static let card: CGFloat = 16
        /// 정리 카드
        static let cleanCard: CGFloat = 24
    }

    // MARK: 움직임 — 이름 붙인 4가지

    enum Motion {
        /// 빠른 반응 — 버튼 · 선택 · 임계 도달
        static let quick = Animation.spring(response: 0.25, dampingFraction: 0.7)
        /// 카드 이동 — 원위치 · 다음 카드 등장
        static let cardMove = Animation.spring(response: 0.38, dampingFraction: 0.75)
        /// 등장 — 화면 요소가 순서대로 나타날 때
        static let appear = Animation.spring(response: 0.5, dampingFraction: 0.85)

        /// 흡입 — 휴지통으로 (기존 값 240 / 26 그대로)
        /// initialVelocity는 (초당 이동량 / 전체 거리) 정규화 단위
        static func flyToTrash(initialVelocity: Double = 0) -> Animation {
            .interpolatingSpring(stiffness: 240, damping: 26, initialVelocity: initialVelocity)
        }
        /// 흡입 도착 대기 0.34초
        static let flyToTrashArrival: Duration = .milliseconds(340)
    }
}

// MARK: - Upload Mode Theme Extension

extension AppTheme {
    
    /// 업로드 모드별 테마
    enum UploadModeTheme {
        case folder     // 폴더 업로드
        case album      // 앨범 선택
        case photos     // 개별 사진
        case videos     // 영상
        case documents  // 문서

        /// 모드별 액센트 컬러
        var accentColor: Color {
            switch self {
            case .folder, .album:  return AppTheme.lightPurple
            case .photos:          return AppTheme.gracefulGold
            case .videos:          return AppTheme.goldenRose
            case .documents:       return AppTheme.lavender
            }
        }

        /// 모드별 그라디언트
        var gradient: Color {
            accentColor
        }

        /// 모드별 글로우 색상
        var glowColor: Color {
            accentColor.opacity(0.4)
        }

        /// ArchiveView.UploadMode에서 변환하는 헬퍼 메서드
        static func from<T>(_ mode: T) -> UploadModeTheme {
            let modeString = String(describing: mode)
            switch modeString {
            case "folder":    return .folder
            case "album":     return .album
            case "photos":    return .photos
            case "videos":    return .videos
            case "documents": return .documents
            default:          return .album
            }
        }
    }
}

// MARK: - View Extensions for Easy Access

extension View {

    /// 골든 전경색 적용
    func goldenForeground() -> some View {
        self.foregroundStyle(AppTheme.gracefulGold)
    }
    
    /// 화이트 전경색 적용
    func whiteForeground() -> some View {
        self.foregroundStyle(AppTheme.pureWhite)
    }
    
    /// 골든 글로우 적용
    func goldenGlow(radius: CGFloat = 15, opacity: Double = 0.4) -> some View {
        self.shadow(color: AppTheme.goldenShadow(opacity: opacity), radius: radius)
    }
    
    /// 퍼플 글로우 적용
    func purpleGlow(radius: CGFloat = 20, opacity: Double = 0.3) -> some View {
        self.shadow(color: AppTheme.purpleShadow(opacity: opacity), radius: radius)
    }
}
