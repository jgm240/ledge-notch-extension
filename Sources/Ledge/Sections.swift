import SwiftUI

/// Everything that can be put in a section. The first group is built in; the rest are set up by you.
enum WidgetKind: String, Codable, CaseIterable {
    case nowPlaying, calendar, assistant, watch, focus, shelf, mirror, nextcloud
    case apps, shortcut, value, link, note, clock

    var isCustom: Bool { [.apps, .shortcut, .value, .link, .note, .clock].contains(self) }

    var title: String {
        switch self {
        case .nowPlaying: "Now Playing"
        case .calendar: "Calendar"
        case .assistant: "OpenVA"
        case .watch: "Garmin watch"
        case .focus: "Focus timer"
        case .shelf: "File shelf"
        case .mirror: "Mirror"
        case .nextcloud: "Nextcloud drop"
        case .apps: "App launcher"
        case .shortcut: "Shortcut button"
        case .value: "Shortcut result"
        case .link: "Link, file or folder"
        case .note: "Note"
        case .clock: "Clock"
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: "music.note"
        case .calendar: "calendar"
        case .assistant: "waveform"
        case .watch: "heart.fill"
        case .focus: "target"
        case .shelf: "tray.full.fill"
        case .mirror: "web.camera.fill"
        case .nextcloud: "cloud.fill"
        case .apps: "square.grid.2x2.fill"
        case .shortcut: "bolt.fill"
        case .value: "text.viewfinder"
        case .link: "link"
        case .note: "note.text"
        case .clock: "clock.fill"
        }
    }

    /// The narrowest this widget stays usable. A section holds as many as fit side by side.
    var minWidth: CGFloat {
        switch self {
        case .assistant, .watch: 420
        case .nowPlaying, .focus: 370
        case .shelf: 300
        case .mirror, .nextcloud: 220
        case .calendar: 150
        case .apps, .note: 130
        case .clock: 120
        case .value: 110
        case .shortcut, .link: 90
        }
    }

    /// Fixed width when sharing a section with something that stretches.
    var fixedWidth: CGFloat? {
        switch self {
        case .calendar: 196
        case .apps: 180
        case .note: 160
        case .clock: 130
        case .value: 120
        case .shortcut, .link: 90
        default: nil
        }
    }
}

struct Widget: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: WidgetKind
    /// Label under a button or above a value.
    var title = ""
    /// Any SF Symbol name; empty uses the kind's own.
    var symbol = ""
    /// The Shortcut's name, the link or path, or the note's text.
    var text = ""
    var apps: [String] = []
    /// How often a Shortcut result is fetched again.
    var minutes = 15

    var icon: String { Symbols.valid(symbol) ? symbol : kind.symbol }
}

extension Widget {
    /// Fields missing from saved data keep their defaults, so adding one later doesn't discard anyone's sections.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decode(WidgetKind.self, forKey: .kind))
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? id
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes) ?? 15
    }
}

struct PanelSection: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var symbol: String
    var widgets: [Widget]

    var icon: String { Symbols.valid(symbol) ? symbol : widgets.first?.kind.symbol ?? "square.dashed" }
    func contains(_ kind: WidgetKind) -> Bool { widgets.contains { $0.kind == kind } }

    static let width: CGFloat = 576, spacing: CGFloat = 12

    func hasRoom(for kind: WidgetKind) -> Bool {
        let used = widgets.reduce(0) { $0 + $1.kind.minWidth + Self.spacing }
        return used + kind.minWidth <= Self.width && (kind.isCustom || !contains(kind))
    }

    static var defaults: [PanelSection] {
        func section(_ name: String, _ symbol: String, _ kinds: [WidgetKind]) -> PanelSection {
            PanelSection(name: name, symbol: symbol, widgets: kinds.map { Widget(kind: $0) })
        }
        return [section("Home", "house.fill", [.nowPlaying, .calendar]),
                section("OpenVA", "waveform", [.assistant]),
                section("Watch", "heart.fill", [.watch]),
                section("Focus", "target", [.focus]),
                section("Shelf", "tray.full.fill", [.shelf]),
                section("Cloud", "cloud.fill", [.nextcloud]),
                section("Mirror", "web.camera.fill", [.mirror])]
    }
}

final class SectionStore: ObservableObject {
    static let key = "sections"

    @Published var sections: [PanelSection] {
        didSet {
            if let data = try? JSONEncoder().encode(sections) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }

    init() {
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([PanelSection].self, from: $0) }
        sections = saved.flatMap { $0.isEmpty ? nil : $0 } ?? PanelSection.defaults
    }
}

enum Symbols {
    /// Symbols that may only stand for the maker's own hardware, services or logo, so Ledge doesn't offer them.
    private static let reserved = ["applewatch", "watchface", "airpod", "airtag", "airplay", "homepod", "iphone", "ipad",
                                   "ipod", "macbook", "macmini", "macpro", "macstudio", "desktopcomputer", "laptopcomputer",
                                   "appletv", "apple.", "visionpro", "vision.pro", "beats.", "icloud", "faceid", "touchid",
                                   "message", "facetime", "safari", "airdrop", "magsafe", "applepencil", "magicmouse"]

    static func isReserved(_ name: String) -> Bool { reserved.contains { name.hasPrefix($0) } }

    static func valid(_ name: String) -> Bool {
        !name.isEmpty && !isReserved(name) && NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }

    static let common = ["house.fill", "star.fill", "heart.fill", "bolt.fill", "flame.fill", "leaf.fill", "moon.fill",
                         "sun.max.fill", "cloud.fill", "tray.full.fill", "folder.fill", "doc.fill", "paperclip", "link",
                         "globe", "network", "server.rack", "terminal.fill", "hammer.fill", "wrench.and.screwdriver.fill",
                         "gearshape.fill", "cpu", "memorychip", "gamecontroller.fill", "music.note", "headphones",
                         "film.fill", "camera.fill", "photo.fill", "paintbrush.fill", "book.fill", "graduationcap.fill",
                         "briefcase.fill", "cart.fill", "creditcard.fill", "chart.bar.fill", "calendar", "clock.fill",
                         "timer", "bell.fill", "envelope.fill", "bubble.left.fill", "person.fill", "lightbulb.fill",
                         "lock.fill", "key.fill", "map.fill", "airplane", "car.fill", "bicycle", "figure.run",
                         "cup.and.saucer.fill", "fork.knife", "pawprint.fill", "gift.fill", "flag.fill", "target",
                         "square.grid.2x2.fill", "waveform", "sparkles", "wand.and.stars", "power"]
}
