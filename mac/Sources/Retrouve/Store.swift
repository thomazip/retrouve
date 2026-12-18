import SwiftUI
import Observation

/// Foto aberta: a lista em que ela está (para ← →) e de onde veio (para a animação de abrir).
struct ViewerState: Equatable {
    var list: [Photo]
    var index: Int
    var origin: String
    var current: Photo { list[index] }
    static func == (a: Self, b: Self) -> Bool { a.origin == b.origin && a.current.id == b.current.id && a.list.count == b.list.count }
}

@MainActor @Observable
final class Store {
    // motor
    var ready = false
    var bootError: String?

    // arquivo
    var meta: Meta?
    var items: [Photo] = []
    var total = 0
    var loading = false
    var done = false
    var query = ""
    var folder: String?
    var year: String?
    var similarTo: Detail?

    // redescobrir
    var session: Session?
    var sessionItems: [Photo] = []
    var hero: Photo?

    // foto aberta, avisos, atualização do índice
    var viewer: ViewerState?
    var toast: String?
    var reindexing = false
    var rediscoverTick = 0
    var focusSearchTick = 0
    var scrollTarget: String?
    var viewport = CGSize(width: 1440, height: 900)

    private var seq = 0
    private var searchTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private let api = Backend.shared

    // MARK: início

    func boot() async {
        do {
            try await api.start()
            await loadMeta()
            await rediscover()
            await reset()
            withAnimation(Theme.softSpring) { ready = true }
        } catch {
            bootError = error.localizedDescription
        }
    }

    func loadMeta() async {
        meta = try? await api.get("api/meta")
    }

    // MARK: redescobrir

    func rediscover() async {
        var q: [String: String] = [:]
        if let k = session?.key { q["skip"] = k }
        guard let r: Rediscover = try? await api.get("api/rediscover", q), let s = r.session else { return }
        let hero = r.items.first(where: { $0.ratio > 1 }) ?? r.items.first
        if let hero { _ = await ImageStore.shared.image("thumb/\(hero.id).jpg") }
        withAnimation(Theme.softSpring) {
            session = s
            sessionItems = r.items
            self.hero = hero
            rediscoverTick += 1
        }
    }

    // MARK: arquivo (busca, pastas, anos, parecidas)

    func reset() async {
        seq += 1
        items = []; total = 0; done = false; loading = false
        await more()
    }

    func more() async {
        guard !loading, !done else { return }
        loading = true
        let s = seq
        var page: Page?
        if let sim = similarTo {
            page = items.isEmpty ? try? await api.get("api/similar/\(sim.id)") : Page(total: total, items: [])
        } else {
            var q = ["q": query.trimmingCharacters(in: .whitespaces), "offset": "\(items.count)", "limit": "120"]
            if let folder { q["folder"] = folder }
            if let year { q["year"] = year }
            page = try? await api.get("api/search", q)
        }
        guard s == seq else { return }   // resposta de uma busca antiga
        loading = false
        guard let page else { done = true; return }
        total = page.total
        if page.items.isEmpty { done = true }
        items.append(contentsOf: page.items)
        if items.count >= total { done = true }
    }

    func queryChanged() {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            similarTo = nil
            await reset()
        }
    }

    func pick(folder: String?) { self.folder = folder; similarTo = nil; Task { await reset() } }
    func pick(year: String?) { self.year = year; similarTo = nil; Task { await reset() } }

    func showSimilar(_ d: Detail) {
        closeViewer()
        similarTo = d
        query = ""
        Task { await reset(); scrollTarget = "archive" }
    }

    func clearSimilar() { similarTo = nil; Task { await reset() } }

    var statusLine: String {
        if let s = similarTo { return "Parecidas com \(s.filename ?? "esta foto")" }
        if loading && items.isEmpty && !query.isEmpty { return "Procurando…" }
        if !query.isEmpty { return "\(fmt(total)) encontradas para “\(query)”" }
        if folder != nil || year != nil { return "\(fmt(total)) fotografias" }
        return ""
    }

    // MARK: foto aberta

    func open(_ list: [Photo], _ index: Int, origin: String) {
        withAnimation(Theme.spring) { viewer = ViewerState(list: list, index: index, origin: origin) }
    }

    func step(_ d: Int) {
        guard var v = viewer else { return }
        let j = v.index + d
        guard j >= 0, j < v.list.count else { return }
        v.index = j
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { viewer = v }
        if v.origin == "grid", j > items.count - 8 { Task { await more() } }
    }

    func closeViewer() {
        withAnimation(Theme.spring) { viewer = nil }
    }

    func reveal(_ id: Int) { Task { let _: OK? = try? await api.post("api/reveal/\(id)") } }

    // MARK: atualizar o índice

    func refreshIndex() async {
        guard !reindexing else { return }
        reindexing = true
        show("Procurando mudanças na pasta Photos…", hold: true)
        var st: ReindexState? = try? await api.post("api/reindex")
        while let s = st, s.fase == "procurando" || s.fase == "indexando" {
            try? await Task.sleep(for: .milliseconds(800))
            st = try? await api.get("api/reindex")
            if let s = st, s.fase == "indexando", let t = s.total, t > 0 {
                show("Lendo fotos novas: \(s.feitas ?? 0) de \(t)", hold: true)
            }
        }
        reindexing = false
        guard let s = st, s.fase != "erro" else {
            show("Não consegui atualizar (\(st?.erro ?? "o motor parou de responder")). Tente de novo.")
            return
        }
        var parts: [String] = []
        if let n = s.novas, n > 0 { parts.append(n == 1 ? "1 nova" : "\(n) novas") }
        if let n = s.movidas, n > 0 { parts.append(n == 1 ? "1 mudou de pasta" : "\(n) mudaram de pasta") }
        if let n = s.removidas, n > 0 { parts.append(n == 1 ? "1 removida" : "\(n) removidas") }
        show(parts.isEmpty ? "Tudo em dia: nenhuma mudança na pasta." : "Índice atualizado: \(parts.joined(separator: ", ")).")
        if !parts.isEmpty { await loadMeta(); await reset() }
    }

    func show(_ msg: String, hold: Bool = false) {
        toastTask?.cancel()
        withAnimation(Theme.spring) { toast = msg }
        guard !hold else { return }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.spring) { toast = nil }
        }
    }

    // MARK: links retrouve://abrir?q=…&foto=… (vindos do MCP)

    func handle(url: URL) {
        guard url.scheme == "retrouve" else { return }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let text = q.first(where: { $0.name == "q" })?.value, !text.isEmpty {
            query = text; similarTo = nil
            Task { await reset(); scrollTarget = "archive" }
        }
        if let f = q.first(where: { $0.name == "foto" })?.value, let id = Int(f) {
            Task {
                if let d: Detail = try? await api.get("api/photo/\(id)") { open([d.photo], 0, origin: "link") }
            }
        }
    }
}

// MARK: - Formatação em português

let MONTHS = ["janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro"]

func fmt(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "pt_BR"))) }

func parseDate(_ s: String?) -> DateComponents? {
    guard let s, s.count >= 10 else { return nil }
    let p = s.prefix(10).split(separator: "-").compactMap { Int($0) }
    guard p.count == 3 else { return nil }
    var c = DateComponents(year: p[0], month: p[1], day: p[2])
    if s.count >= 16 {
        let t = s.dropFirst(11).prefix(5).split(separator: ":").compactMap { Int($0) }
        if t.count == 2 { c.hour = t[0]; c.minute = t[1] }
    }
    return c
}

func dayMonth(_ s: String?) -> String {
    guard let c = parseDate(s), let d = c.day, let m = c.month else { return "" }
    return "\(d) de \(MONTHS[m - 1])"
}

func fullDate(_ s: String?) -> String {
    guard let c = parseDate(s), let y = c.year else { return "sem data" }
    return "\(dayMonth(s)) de \(y)"
}

func shortDate(_ s: String?) -> String {
    guard let c = parseDate(s), let d = c.day, let m = c.month, let y = c.year else { return "" }
    return String(format: "%02d.%02d.%d", d, m, y)
}

func timeOf(_ s: String?) -> String {
    guard let c = parseDate(s), let h = c.hour, let m = c.minute else { return "" }
    return String(format: "%02d:%02d", h, m)
}

func ago(_ d: Int) -> String {
    if d == 0 { return "hoje" }
    if d == 1 { return "ontem" }
    if d < 60 { return "há \(d) dias" }
    if d < 730 { return "há \(Int((Double(d) / 30).rounded())) meses" }
    return "há \(Int((Double(d) / 365).rounded())) anos"
}

func cleanFolder(_ f: String?) -> String {
    guard let f, !f.isEmpty else { return "Sem pasta" }
    return f.replacingOccurrences(of: #"^\d+\s*-\s*"#, with: "", options: .regularExpression)
}

func exposureText(_ e: Double?) -> String? {
    guard let e, e > 0 else { return nil }
    return e >= 1 ? "\(e.formatted()) s" : "1/\(Int((1 / e).rounded()))"
}
