//
//  VisionBridge.swift
//  VoiceAction
//
//  Client HTTP du serveur Python local (127.0.0.1:8765). URLSession natif,
//  async/await, zéro dépendance. Le serveur ne renvoie que des coordonnées
//  et des verdicts — jamais d'action.
//

import Foundation

struct VisionBridge: Sendable {

    // Constante littérale valide : le serveur écoute toujours sur ce port local.
    static let defaultURL = URL(string: "http://127.0.0.1:8765")!

    let baseURL: URL
    let session: URLSession

    init(baseURL: URL = VisionBridge.defaultURL, requestTimeout: TimeInterval = 180) {
        self.baseURL = baseURL
        let configuration = URLSessionConfiguration.default
        // La 1re résolution charge le modèle (cold start ~6-10 s).
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout + 60
        self.session = URLSession(configuration: configuration)
    }

    // MARK: - Endpoints

    func health() async throws -> HealthResponse {
        try await get("health")
    }

    func resolve(_ request: ResolveRequest) async throws -> ResolveResponse {
        try await post("resolve", body: request)
    }

    func verify(_ request: VerifyRequest) async throws -> VerifyResponse {
        try await post("verify", body: request)
    }

    /// Boucle d'apprentissage : report du verdict RÉEL d'un clic (post-humain).
    /// Échec silencieux assumé : un feedback perdu n'affecte que l'apprentissage,
    /// jamais l'action en cours.
    func feedback(resolutionId: Int, outcome: String) async {
        struct FeedbackBody: Encodable {
            let resolution_id: Int
            let outcome: String
        }
        var request = URLRequest(url: baseURL.appending(path: "feedback"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(FeedbackBody(resolution_id: resolutionId, outcome: outcome))
        _ = try? await session.data(for: request)
    }

    // MARK: - Transport

    private func get<Response: Decodable>(_ path: String) async throws -> Response {
        let (data, _) = try await session.data(from: baseURL.appending(path: path))
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private func post<Body: Encodable, Response: Decodable>(
        _ path: String,
        body: Body
    ) async throws -> Response {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw BridgeError.http(status)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}

enum BridgeError: LocalizedError {
    case http(Int)
    case serverUnreachable

    var errorDescription: String? {
        switch self {
        case .http(let status):
            "Le serveur vision a répondu HTTP \(status)."
        case .serverUnreachable:
            "Serveur vision injoignable sur 127.0.0.1:8765 — lance-le avant d'utiliser VoiceAction."
        }
    }
}
