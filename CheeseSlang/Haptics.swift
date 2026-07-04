import UIKit

enum Haptics {
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)

    static func grab() {
        soft.impactOccurred(intensity: 0.7)
        soft.prepare()
    }

    static func stretch(_ intensity: CGFloat) {
        rigid.impactOccurred(intensity: min(1, 0.35 + intensity * 0.65))
        rigid.prepare()
    }

    static func release() {
        light.impactOccurred(intensity: 0.8)
        light.prepare()
    }
}
