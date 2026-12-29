import UIKit

/// Plays feedback with UIKit's feedback generators. Imperative generators rather than SwiftUI's
/// `sensoryFeedback` so feedback still plays when its view disappears, such as a sheet that dismisses on save.
@MainActor
final class UIKitHapticsGateway: HapticsGateway {
    private var throttle = HapticThrottle()
    private lazy var notification = UINotificationFeedbackGenerator()
    private lazy var selection = UISelectionFeedbackGenerator()
    private lazy var burst = UIImpactFeedbackGenerator(style: .heavy)
    private lazy var softImpact = UIImpactFeedbackGenerator(style: .soft)

    func play(_ feedback: HapticFeedback) {
        guard throttle.shouldPlay(feedback, at: ProcessInfo.processInfo.systemUptime) else { return }
        switch feedback {
        case .success: notification.notificationOccurred(.success)
        case .warning: notification.notificationOccurred(.warning)
        case .error: notification.notificationOccurred(.error)
        case .selection: selection.selectionChanged()
        case .softImpact: softImpact.impactOccurred(intensity: 0.5)
        case .burst: burst.impactOccurred()
        }
    }
}
