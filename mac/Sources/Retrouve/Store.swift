import SwiftUI
import Observation

/// Foto aberta: a lista em que ela está (para ← →) e de onde veio (para a animação de abrir).
struct ViewerState: Equatable {
    var list: [Photo]
    var index: Int
    var origin: String
    var openedId: Int          // a foto que foi clicada (só ela volta voando para o lugar)
    var dir = 0                // última direção (← -1, → 1), para deslizar a troca
    var current: Photo { list[index] }
    static func == (a: Self, b: Self) -> Bool { a.origin == b.origin && a.current.id == b.current.id && a.list.count == b.list.count }
}

@MainActor @Observable
final class Store {
    // motor
    var ready = false
    var readyAt: Date?
    var bootError: String?

    // arquivo
    var meta: Meta?
    var items: [Photo] = []
    var total = 0
    var loading = false
    var refreshing = false     // nova busca a caminho: a grade antiga fica esmaecida até chegar a nova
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
    var metrics: Metrics { Metrics(w: viewport.width, h: viewport.height, z: Zoom.shared.scale) }

    /// A foto some do lugar enquanto está aberta (ela "voa" para a foto aberta e volta).
    func isHidden(_ id: Int, _ origin: String) -> Bool {
        guard let v = viewer else { return false }
        return v.origin == origin && v.openedId == id && v.current.id == id
    }

    private var seq = 0
    private var searchTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private let api = Backend.shared

    // MARK: início

    func boot() async {
        let start = Date()
        do {
            try await api.start()
            await loadMeta()
            await rediscover()
            await reset()
            // o nome leva ~2,5 s para assentar; o app só abre depois disso, mesmo se o motor já estava ligado
            let wait = 2.6 - Date().timeIntervalSince(start)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            readyAt = Date()
            withAnimation(Theme.glide(1.1)) { ready = true }
        } catch {
            bootError = error.localizedDescription
        }
    }

    func loadMeta() async {
        meta = try? await api.get("api/meta")
        if let year, !years(of: folder).contains(year) { self.year = nil }
    }

    // MARK: redescobrir

    func rediscover() async {
        var q: [String: String] = [:]
        if let k = session?.key { q["skip"] = k }
        guard let r: Rediscover = try? await api.get("api/rediscover", q), let s = r.session else { return }
        let hero = r.items.first(where: { $0.ratio > 1 }) ?? r.items.first
        if let hero { _ = await ImageStore.shared.image("thumb/\(hero.id).jpg") }
        withAnimation(Theme.expo(1.0)) {
            session = s
            sessionItems = r.items
            self.hero = hero
            rediscoverTick += 1
        }
    }

    // MARK: arquivo (busca, pastas, anos, parecidas)

    /// Nova busca: a grade antiga fica (esmaecida) até a nova chegar, e aí uma troca pela outra.
    func reset() async {
        seq += 1
        done = false; loading = false
        await more(replace: true)
    }

    func more(replace: Bool = false) async {
        guard !loading, replace || !done else { return }
        loading = true
        withAnimation(Theme.expo(0.5)) { refreshing = replace }
        let s = seq
        let offset = replace ? 0 : items.count
        var page: Page?
        if let sim = similarTo {
            page = offset == 0 ? try? await api.get("api/similar/\(sim.id)") : Page(total: total, items: [])
        } else {
            var q = ["q": query.trimmingCharacters(in: .whitespaces), "offset": "\(offset)", "limit": "120"]
            if let folder { q["folder"] = folder }
            if let year { q["year"] = year }
            page = try? await api.get("api/search", q)
        }
        guard s == seq else { return }   // resposta de uma busca antiga
        loading = false
        guard let page else { done = true; withAnimation(Theme.expo(0.5)) { refreshing = false }; return }
        withAnimation(Theme.expo(0.9)) {
            refreshing = false
            total = page.total
            if replace { items = page.items } else { items.append(contentsOf: page.items) }
        }
        if page.items.isEmpty || items.count >= total { done = true }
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

    /// Só os anos que o álbum tem (sem álbum: os da biblioteca toda).
    func years(of folder: String?) -> [String] {
        let all = (meta?.years ?? []).compactMap(\.y)
        guard let folder else { return all }
        return meta?.folders.first { $0.folder == folder }?.years ?? all
    }

    func pick(folder: String?) {
        withAnimation(Theme.expo(0.7)) {
            self.folder = folder
            if let year, !years(of: folder).contains(year) { self.year = nil }   // o ano escolhido não existe neste álbum
        }
        similarTo = nil
        Task { await reset() }
    }
    func pick(year: String?) { self.year = year; similarTo = nil; Task { await reset() } }

    func showSimilar(_ d: Detail) {
        closeViewer()
        similarTo = d
        query = ""
        Task { await reset(); scrollTarget = "archive" }
    }

    func clearSimilar() { similarTo = nil; Task { await reset() } }

    var statusLine: String {
        if let s = similarTo { return "Parecidas com \(s.filename ?? "este arquivo")" }
        if refreshing && !query.isEmpty { return "Procurando…" }
        if !query.isEmpty { return "\(fmt(total)) encontradas para “\(query)”" }
        if folder != nil || year != nil { return "\(fmt(total)) fotografias" }
        return ""
    }

    // MARK: foto aberta

    func open(_ list: [Photo], _ index: Int, origin: String) {
        withAnimation(Theme.expo(0.75)) { viewer = ViewerState(list: list, index: index, origin: origin, openedId: list[index].id) }
    }

    func step(_ d: Int) {
        guard var v = viewer else { return }
        let j = v.index + d
        guard j >= 0, j < v.list.count else { return }
        v.index = j
        v.dir = d
        withAnimation(Theme.expo(0.6)) { viewer = v }
        if v.origin == "grid", j > items.count - 8 { Task { await more() } }
    }

    func closeViewer() {
        // volta rápida: a foto voa inteira para o lugar e só o fundo some
        withAnimation(.spring(response: 0.55, dampingFraction: 0.9)) { viewer = nil }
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
                show("Lendo arquivos novos: \(s.feitas ?? 0) de \(t)", hold: true)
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
        withAnimation(Theme.expo(0.8)) { toast = msg }
        guard !hold else { return }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.expo(0.8)) { toast = nil }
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
