import SwiftUI
import Photos

/// 손이 닿는 순간의 모습. 앱 안의 모든 버튼이 같은 느낌으로 눌린다.
/// 그림자나 빛 번짐 대신 밝기와 크기만 바꾸고, '동작 줄이기'에서는 크기를 바꾸지 않는다.
struct PressStyle: ButtonStyle {
    enum Kind {
        /// 면이 있는 버튼과 카드 — 살짝 밝아지며 작아진다
        case face
        /// 사진 칸 — 살짝 어두워지며 작아진다 (밝기 효과는 사진이 많은 화면에서 무겁다)
        case photo
        /// 카드 안의 한 줄 — 그 줄의 면만 한 단계 밝아진다
        case row
    }

    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        Group {
            switch kind {
            case .face: configuration.label.brightness(pressed ? 0.08 : 0)
            case .photo: configuration.label.opacity(pressed ? 0.7 : 1)
            case .row: configuration.label.background(pressed ? AppTheme.elevated : .clear)
            }
        }
        .scaleEffect(pressed && kind != .row && !reduceMotion ? 0.97 : 1)
        .animation(reduceMotion ? nil : AppTheme.Motion.quick, value: pressed)
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle(kind: .face) }
    static var pressPhoto: PressStyle { PressStyle(kind: .photo) }
    static var pressRow: PressStyle { PressStyle(kind: .row) }
}

extension PHAsset {
    /// VoiceOver가 사진 칸을 읽는 이름
    var spokenName: String {
        let kind = mediaType == .video ? "영상" : "사진"
        return creationDate.map { "\($0.formatted(date: .long, time: .shortened)) \(kind)" } ?? kind
    }
}
