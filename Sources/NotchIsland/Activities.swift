import AppKit
import NotchIslandCore
import SwiftUI

/// What an activity shows in the collapsed island. Existing activities have their own views;
/// new ones can use `.notice` and get a consistent look without writing a view.
enum IslandActivity: Equatable {
    // Live
    case music
    case agent
    // Alerts
    case charging(Battery)
    case device(DeviceEvent)
    case color(String)
    case agentPeek(AgentPeek)
    case notice(Notice)

    var state: IslandState {
        switch self {
        case .music: return .music
        case .agent: return .agent
        case .charging: return .charging
        case .device: return .device
        case .color: return .color
        case .agentPeek: return .agentPeek
        case .notice: return .notice
        }
    }
}

/// Generic compact content: an icon on the left, a short value / clock / progress on the right, the title below.
struct Notice: Equatable {
    enum Tint: Equatable {
        case white, green, red, yellow, blue

        var color: Color {
            switch self {
            case .white: return .white
            case .green: return Color(nsColor: .systemGreen)
            case .red: return Color(nsColor: .systemRed)
            case .yellow: return IslandColor.yellow
            case .blue: return Color(nsColor: .systemBlue)
            }
        }
    }

    var symbol: String
    var tint: Tint = .white
    var title: String
    var detail: String?
    /// Shows a running clock on the right (live tasks).
    var startedAt: Date?
    var progress: Double?
    /// Shows an activity indicator instead of the symbol.
    var spinning = false
    /// Tab to open when the island is clicked while this is shown.
    var tab: IslandTab?
    /// The pet's offer: a click opens the pet with this request (and its face replaces the symbol).
    var petRequest: String?
    /// A received file (Portal): its thumbnail is shown on the right, a click opens it.
    var file: URL?
    /// About an AI agent: its icon replaces the symbol.
    var agent: CodingAgent?

    /// A short value ("10%", "0:42") fits beside the notch; longer details join the title below it.
    var shortDetail: String? { detail.flatMap { $0.count <= 6 ? $0 : nil } }
    var line: String {
        guard let detail, shortDetail == nil else { return title }
        return "\(title) · \(detail)"
    }
}

typealias IslandActivities = ActivityCoordinator<IslandActivity>

extension IslandActivities {
    /// Coordinator whose timed changes (alerts expiring) animate like every other island change.
    static func live() -> IslandActivities {
        IslandActivities(scheduler: { delay, action in
            let work = DispatchWorkItem { MainActor.assumeIsolated { withAnimation(IslandModel.spring) { action() } } }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: work)
            return { work.cancel() }
        })
    }
}

// MARK: - Generic compact view

/// Short alerts: an icon at the left edge, a value at the right one (the words go below, see `compactLine`).
struct AlertEars<Left: View, Right: View>: View {
    @ObservedObject var model: IslandModel
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right

    var body: some View {
        EarsLayout(notchWidth: model.notchSize.width, height: model.notchSize.height, ears: model.ears(for: model.state)) {
            left.padding(.leading, 18).frame(maxWidth: .infinity, alignment: .leading)
        } right: {
            right.padding(.trailing, 18).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct NoticeView: View {
    @ObservedObject var model: IslandModel
    let notice: Notice

    var body: some View {
        AlertEars(model: model) {
            if notice.spinning {
                SpinnerView(color: notice.tint.color).frame(width: 15, height: 15)
            } else if notice.petRequest != nil {
                PetView(mood: .attention, size: 14)
            } else if let agent = notice.agent {
                AgentIcon(agent: agent, size: 20)
            } else {
                Image(systemName: notice.symbol).font(.system(size: 14)).foregroundStyle(notice.tint.color)
            }
        } right: {
            right.font(.system(size: 13, weight: .medium).monospacedDigit()).lineLimit(1)
        }
    }

    @ViewBuilder private var right: some View {
        if let file = notice.file {
            FileThumbnailView(url: file, side: 20)
        } else if let start = notice.startedAt {
            // Updates once a second only while it's on screen.
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(formatElapsed(ctx.date.timeIntervalSince(start))).foregroundStyle(.white.opacity(0.9))
            }
        } else if let progress = notice.progress {
            ProgressRing(progress: progress, color: notice.tint.color, lineWidth: 2.5).frame(width: 15, height: 15)
        } else if let detail = notice.shortDetail {
            Text(detail).foregroundStyle(.white.opacity(0.9))
        }
    }
}

func formatElapsed(_ t: TimeInterval) -> String {
    let s = max(0, Int(t))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}

/// Small rotating arc on Core Animation (a SwiftUI rotation would re-render every frame).
struct SpinnerView: NSViewRepresentable {
    let color: Color

    func makeNSView(context: Context) -> SpinnerNSView { SpinnerNSView() }
    func updateNSView(_ view: SpinnerNSView, context: Context) { view.color = NSColor(color).cgColor }
}

final class SpinnerNSView: NSView {
    private let arc = CAShapeLayer()
    var color: CGColor = .white { didSet { arc.strokeColor = color } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        arc.fillColor = nil
        arc.lineWidth = 2
        arc.lineCap = .round
        arc.strokeStart = 0
        arc.strokeEnd = 0.7
        layer?.addSublayer(arc)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.frame = bounds
        arc.path = CGPath(ellipseIn: bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        CATransaction.commit()
        guard arc.animation(forKey: "spin") == nil else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            arc.strokeEnd = 1
            arc.opacity = 0.6
            return
        }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -2 * Double.pi
        spin.duration = 0.9
        spin.repeatCount = .infinity
        arc.add(spin, forKey: "spin")
    }
}

/// Thin determinate ring: progress of a running task.
struct ProgressRing: View {
    let progress: Double
    let color: Color
    var lineWidth: CGFloat = 4

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
