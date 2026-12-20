import AppKit
import NotchIslandCore
import SwiftUI

/// Remembers what Spotify and Music played (Application Support/NotchIsland/listening.json).
/// Browser videos are left out: their titles are rarely songs.
@MainActor
final class MusicDiary: ObservableObject {
    static let shared = MusicDiary()
    private(set) var log = ListeningLog()
    private var meter = ListeningMeter()
    /// Filled with samples for pictures: never written.
    private var isSample = false
    private var saving: DispatchWorkItem?
    private static var fileURL: URL { AppSettings.supportDir.appendingPathComponent("listening.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL), let saved = try? JSONDecoder().decode(ListeningLog.self, from: data) { log = saved }
        log.prune()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MusicDiary.shared.save() }
        }
    }

    func heard(_ np: NowPlaying?) {
        let np = AppSettings.shared.musicDiary && np?.source != .youtube ? np : nil
        let last = log.plays.last, count = log.plays.count
        meter.report(np.map { .init(title: $0.title, artist: $0.artist, length: $0.duration, position: $0.position(at: Date()), isPlaying: $0.isPlaying) },
                     at: Date(), into: &log)
        guard log.plays.last != last || log.plays.count != count, saving == nil else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        saving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: work)
    }

    func macWoke() { meter.skip(to: Date()) }

    func clear() {
        log = ListeningLog()
        save()
        objectWillChange.send()
    }

    private func save() {
        saving?.cancel()
        saving = nil
        guard !isSample else { return }
        log.prune()
        if let data = try? JSONEncoder().encode(log) { try? data.write(to: Self.fileURL, options: .atomic) }
    }

    func fillForSnapshots() {
        isSample = true
        log = ListeningLog()
        let songs = [("Midnight City", "M83", 7), ("Замок", "Thomas Mraz", 5), ("Instant Crush", "Daft Punk", 4), ("Очень длинное название трека, которое не влезет в строку", "Исполнитель", 3), ("Nights", "Frank Ocean", 2), ("Intro", "M83", 2)]
        for (i, song) in songs.enumerated() {
            for n in 0..<song.2 {
                log.add(title: song.0, artist: song.1, length: 240, seconds: 240,
                        at: Date().addingTimeInterval(-Double((n * 2 + i) % 7) * 86400 - Double(n * 600)), sameAsLast: false)
            }
        }
        log.add(title: "x", artist: "y", length: 240, seconds: 4000, at: Date().addingTimeInterval(-9 * 86400), sameAsLast: false)
    }
}

/// Under the Home card: what played in the last seven days.
struct MusicWeekPanel: View {
    let accent: Color
    @ObservedObject private var diary = MusicDiary.shared

    var body: some View {
        let week = diary.log.week()
        HStack(alignment: .top, spacing: 10) {
            summary(week).frame(width: 222)
            if week.tracks.isEmpty {
                Text("Включи музыку в Spotify или «Музыке», и здесь появятся любимые треки и артисты")
                    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .islandCard()
            } else {
                list("Треки", week.tracks) { "\($0.times)" }
                list("Артисты", week.artists) { Self.time($0.seconds) }
            }
        }
    }

    private func summary(_ week: ListeningLog.Week) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("За неделю").font(.system(size: 13, weight: .semibold))
            Text(Self.time(week.seconds)).font(.system(size: 26, weight: .semibold).monospacedDigit()).padding(.top, 10)
            Text(note(week)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).lineLimit(2).padding(.top, 2)
            Spacer(minLength: 8)
            let most = max(week.days.map(\.seconds).max() ?? 0, 1)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(week.days, id: \.date) { day in
                    let today = day.date == week.days.last?.date
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(today ? accent : .white.opacity(day.seconds > 0 ? 0.35 : 0.12))
                            .frame(height: max(4, 58 * day.seconds / most))
                        Text(Self.weekday.string(from: day.date)).font(.system(size: 10)).foregroundStyle(.white.opacity(today ? 0.9 : 0.5))
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(Self.time(day.seconds))")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.weekday.string(from: day.date))
                    .accessibilityValue(Self.time(day.seconds))
                }
            }
            .frame(height: 76, alignment: .bottom)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .islandCard()
    }

    private func list(_ title: String, _ items: [ListeningLog.Week.Item], value: @escaping (ListeningLog.Week.Item) -> String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.bottom, 8)
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                HStack(spacing: 8) {
                    Text("\(i + 1)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.45)).frame(width: 12, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title).font(.system(size: 12.5)).lineLimit(1)
                        if !item.artist.isEmpty {
                            Text(item.artist).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 6)
                    Text(value(item)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.6)).fixedSize()
                }
                .frame(height: 33)
                .help(item.artist.isEmpty ? item.title : "\(item.title) · \(item.artist)")
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .islandCard()
    }

    private func note(_ week: ListeningLog.Week) -> String {
        var parts: [String] = []
        switch week.favouritePart {
        case .night?: parts.append("чаще ночью")
        case .morning?: parts.append("чаще утром")
        case .day?: parts.append("чаще днём")
        case .evening?: parts.append("чаще вечером")
        case nil: return "Пока ничего не играло"
        }
        if let before = week.before, abs(week.seconds - before) >= 600 {
            parts.append("на \(Self.time(abs(week.seconds - before))) \(week.seconds > before ? "больше" : "меньше"), чем до этого")
        }
        return parts.joined(separator: ", ")
    }

    static func time(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) мин" }
        return minutes % 60 == 0 ? "\(minutes / 60) ч" : "\(minutes / 60) ч \(minutes % 60) мин"
    }

    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EEEEEE"
        return f
    }()
}
