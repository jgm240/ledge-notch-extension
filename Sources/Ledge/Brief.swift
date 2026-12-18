import EventKit
import SwiftUI

/// The first look at the day: sleep, readiness, weather and what's next.
struct BriefView: View {
    @ObservedObject var watch: WatchService
    @ObservedObject var calendar: CalendarService
    @Environment(\.cornerScale) private var cornerScale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(greeting).font(Theme.font(20, .bold))
            HStack(spacing: 10) {
                card("Sleep", "moon.zzz.fill", Theme.violet, sleep, watch.widget?.sleepMinutes == nil ? "Not recorded" : "Last night")
                card("Readiness", "bolt.heart.fill", Theme.pink, watch.widget?.readinessScore.map { "\($0)" } ?? "–",
                     watch.widget?.readinessLabel ?? "No score yet")
                card("Weather", watch.widget?.weatherSymbol ?? "cloud.sun.fill", Theme.cyan,
                     watch.widget?.temperatureC.map { "\($0)°" } ?? "–", watch.widget?.weatherTitle ?? "Unknown")
                card("Next", "calendar", .orange, next.map { $0.isAllDay ? "All day" : $0.startDate.formatted(date: .omitted, time: .shortened) } ?? "–",
                     next?.title ?? (calendar.status == .fullAccess ? "Nothing planned" : "No calendar access"))
            }
        }
        .onAppear { watch.refresh(); calendar.refresh() }
    }

    private var next: EKEvent? { calendar.events.first }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        return hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
    }

    private var sleep: String {
        guard let minutes = watch.widget?.sleepMinutes, minutes > 0 else { return "–" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    private func card(_ title: String, _ symbol: String, _ tint: Color, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(Theme.font(10, .bold)).foregroundStyle(tint)
            Text(value).font(Theme.font(20, .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(detail).font(Theme.font(10)).foregroundStyle(Theme.secondary).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Rounded(radius: 18, scale: cornerScale).fill(Theme.card))
    }
}
