import SwiftUI
import EventKit

final class CalendarService: ObservableObject {
    @Published private(set) var events: [EKEvent] = []
    @Published private(set) var status = EKEventStore.authorizationStatus(for: .event)
    private let store = EKEventStore()

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) {
            [weak self] _ in self?.refresh()
        }
        refresh()
    }

    func requestAccess() {
        NSApp.activate(ignoringOtherApps: true)
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    /// Events still to come between now and the end of tomorrow.
    func refresh() {
        status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess,
              let end = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: .now))
        else { events = []; return }
        let predicate = store.predicateForEvents(withStart: .now, end: end, calendars: nil)
        events = Array(store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.prefix(6))
    }
}

struct CalendarView: View {
    @ObservedObject var service: CalendarService
    @Environment(\.cornerScale) private var cornerScale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(Date.now.formatted(.dateTime.day()))
                    .font(Theme.font(30, .bold))
                VStack(alignment: .leading, spacing: -1) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide)).uppercased())
                        .font(Theme.font(10, .bold)).foregroundStyle(Theme.pink)
                    Text(Date.now.formatted(.dateTime.month(.wide)))
                        .font(Theme.font(11, .medium)).foregroundStyle(Theme.secondary)
                }
            }
            if service.status == .notDetermined {
                Button("Show my events", action: service.requestAccess).buttonStyle(ChipButtonStyle())
            } else if service.status != .fullAccess {
                note("Allow calendar access in System Settings")
            } else if service.events.isEmpty {
                note("Nothing else until tomorrow night")
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(service.events, id: \.self) { row($0) }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Rounded(radius: 18, scale: cornerScale).fill(Theme.card))
        .overlay(Rounded(radius: 18, scale: cornerScale).strokeBorder(Theme.stroke))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.font(11)).foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ event: EKEvent) -> some View {
        HStack(spacing: 7) {
            Capsule().fill(Color(nsColor: event.calendar.color)).frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title ?? "Untitled").font(Theme.font(11, .semibold)).lineLimit(1)
                Text(when(event)).font(Theme.font(10)).foregroundStyle(Theme.secondary)
            }
        }
    }

    private func when(_ event: EKEvent) -> String {
        let day = Calendar.current.isDateInTomorrow(event.startDate) ? "Tomorrow, " : ""
        if event.isAllDay { return day + "All day" }
        return day + event.startDate.formatted(date: .omitted, time: .shortened)
    }
}
