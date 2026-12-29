import Foundation
import AppKit

// MARK: - Modelos (o que o motor em Python devolve)

struct Photo: Codable, Identifiable, Hashable {
    let id: Int
    let folder: String?
    let filename: String?
    let width: Double?
    let height: Double?
    let taken_at: String?
    let score: Double?
    var duration: Double? = nil   // segundos; vazio = foto

    var isVideo: Bool { duration != nil }
    var ratio: Double { (width ?? 3) / max(height ?? 2, 1) }
}

struct Detail: Codable {
    let id: Int
    let folder: String?
    let filename: String?
    let width: Double?
    let height: Double?
    let taken_at: String?
    let camera: String?
    let lens: String?
    let iso: Double?
    let fnumber: Double?
    let exposure: Double?
    let focal: Double?
    let size: Double?
    let duration: Double?
    let tags: [String]
    let copies: [String]

    var photo: Photo { Photo(id: id, folder: folder, filename: filename, width: width, height: height, taken_at: taken_at, score: nil, duration: duration) }
}

struct Page: Codable { let total: Int; let items: [Photo] }

struct Meta: Codable {
    struct Folder: Codable, Hashable { let folder: String; let n: Int; let years: [String]? }
    struct Year: Codable, Hashable { let y: String?; let n: Int }
    let total: Int
    let folders: [Folder]
    let years: [Year]
}

struct Session: Codable, Equatable {
    let folder: String
    let day: String
    let n: Int
    let days_ago: Int
    let key: String
}

struct Rediscover: Codable { let session: Session?; let items: [Photo] }

struct ReindexState: Codable {
    let fase: String
    let novas: Int?
    let removidas: Int?
    let movidas: Int?
    let feitas: Int?
    let total: Int?
    let erro: String?
}

// MARK: - Motor local (Python: busca SigLIP, índice, miniaturas). Só em 127.0.0.1.

@MainActor
final class Backend {
    static let shared = Backend()
    /// RETROUVE_PORT: outra porta só para testes, como no motor.
    static let base = URL(string: "http://127.0.0.1:\(ProcessInfo.processInfo.environment["RETROUVE_PORT"] ?? "8790")")!
    static let project = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Projetos/retrouve")

    private var process: Process?
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 120
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    func isUp() async -> Bool {
        var r = URLRequest(url: Self.base.appending(path: "api/meta"))
        r.timeoutInterval = 1.5
        guard let (_, resp) = try? await session.data(for: r) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    /// Liga o motor se ainda não estiver ligado (o app desliga ao fechar; um motor ligado por outro, como o MCP, fica).
    func start() async throws {
        if await isUp() { return }
        let exe = Self.project.appending(path: ".venv/bin/retrouve")
        guard FileManager.default.isExecutableFile(atPath: exe.path) else {
            throw NSError(domain: "Retrouve", code: 1, userInfo: [NSLocalizedDescriptionKey: "Não achei o motor em \(exe.path)"])
        }
        let p = Process()
        p.executableURL = exe
        // Fecha sozinho depois de 30 min parado: se o app travar ou for forçado a sair,
        // o motor não fica ocupando memória para sempre. Volta sozinho no próximo pedido.
        p.arguments = ["serve", "--fechar-apos", "30"]
        p.currentDirectoryURL = Self.project
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["HF_HUB_OFFLINE"] = "1"
        p.environment = env
        let logs = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Logs/Retrouve")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let logURL = logs.appending(path: "serve.log")
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); p.standardOutput = h; p.standardError = h }
        try p.run()
        process = p
        for _ in 0..<160 {
            try await Task.sleep(for: .milliseconds(250))
            if await isUp() { return }
            if !p.isRunning { break }
        }
        throw NSError(domain: "Retrouve", code: 2, userInfo: [NSLocalizedDescriptionKey: "O motor de busca não respondeu. Veja ~/Library/Logs/Retrouve/serve.log"])
    }

    /// Desliga só o motor que este app ligou.
    func stop() {
        if let p = process, p.isRunning { p.terminate() }
        process = nil
    }

    // MARK: API

    /// Manda o pedido, confere a resposta e, se o motor tiver fechado por inatividade, religa e tenta de novo.
    private func pedir(_ r: URLRequest, religar: Bool = true) async throws -> Data {
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await session.data(for: r)
        } catch let e as URLError where religar && (e.code == .cannotConnectToHost || e.code == .networkConnectionLost) {
            try await start()
            return try await pedir(r, religar: false)
        }
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            // sem isto, um erro do motor chegava como "não consegui ler a resposta"
            var msg = "O motor respondeu \(h.statusCode)."
            if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let e = o["erro"] as? String { msg = e }
            throw NSError(domain: "Retrouve", code: h.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return data
    }

    func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        var c = URLComponents(url: Self.base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return try JSONDecoder().decode(T.self, from: try await pedir(URLRequest(url: c.url!)))
    }

    @discardableResult
    func post<T: Decodable>(_ path: String) async throws -> T {
        return try await post(path, json: [:])
    }

    /// POST com corpo JSON (ex.: corrigir as tags de uma foto).
    func post<T: Decodable>(_ path: String, json body: [String: Any]) async throws -> T {
        var r = URLRequest(url: Self.base.appending(path: path))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try JSONDecoder().decode(T.self, from: try await pedir(r))
    }

    func data(_ path: String) async -> Data? {
        // o caminho pode ter "?max=…" (foto média para a grade com zoom)
        guard let url = URL(string: path, relativeTo: Self.base)?.absoluteURL else { return nil }
        return try? await pedir(URLRequest(url: url))
    }
}

struct OK: Codable { let ok: Bool? }

// MARK: - Imagens (miniaturas e fotos inteiras), com cache em memória

@MainActor
final class ImageStore {
    static let shared = ImageStore()
    private let cache = NSCache<NSString, NSImage>()
    private var inflight: [String: Task<NSImage?, Never>] = [:]

    init() {
        cache.countLimit = 900
        cache.totalCostLimit = 700_000_000   // ~700 MB de imagens decodificadas, no máximo
    }

    func cached(_ path: String) -> NSImage? { cache.object(forKey: path as NSString) }

    func image(_ path: String) async -> NSImage? {
        if let i = cached(path) { return i }
        if let t = inflight[path] { return await t.value }
        let t = Task<NSImage?, Never> {
            guard let d = await Backend.shared.data(path) else { return nil }
            return await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let img = NSImage(data: d) else { return nil }
                // decodifica fora da thread principal para a rolagem não engasgar
                _ = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
                return img
            }.value
        }
        inflight[path] = t
        let img = await t.value
        inflight[path] = nil
        if let img {
            let px = img.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
            cache.setObject(img, forKey: path as NSString, cost: max(px, 1) * 4)
        }
        return img
    }
}
