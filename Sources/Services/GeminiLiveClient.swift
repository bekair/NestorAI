import Foundation

/// Minimal raw-WebSocket client for the Gemini Live API (BidiGenerateContent).
///
/// Events are delivered on the main queue, in the order they arrive.
final class GeminiLiveClient: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    enum Event {
        case setupComplete
        case audio(Data)                 // 24 kHz, 16-bit little-endian mono PCM
        case inputTranscript(String)     // what the user said (incremental)
        case outputTranscript(String)    // what the model says (incremental)
        case interrupted                 // user spoke over the model: stop playback
        case turnComplete
        case goAway(timeLeft: String?)   // server will close soon: reconnect with the handle
        case resumptionHandle(String)
        case toolCall([[String: Any]])
        case closed(reason: String?)     // nil reason = closed by us
    }

    var onEvent: ((Event) -> Void)?

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private let stateLock = NSLock()
    private var closedByClient = false
    private var didReportClose = false
    private var pendingSetup: [String: Any]?

    // MARK: - Connection

    func connect(apiKey: String, setup: [String: Any]) {
        guard var components = URLComponents(string: AppConfig.liveEndpoint) else { return }
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = components.url else { return }

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = 16 * 1024 * 1024
        self.session = session
        self.task = task
        pendingSetup = setup
        task.resume()
        receiveNext()
    }

    func close() {
        stateLock.lock()
        closedByClient = true
        stateLock.unlock()
        task?.cancel(with: .normalClosure, reason: nil)
        session?.finishTasksAndInvalidate()
    }

    // MARK: - Sending

    /// `pcm` must be 16 kHz, 16-bit little-endian mono.
    func sendAudio(_ pcm: Data) {
        send([
            "realtimeInput": [
                "audio": [
                    "data": pcm.base64EncodedString(),
                    "mimeType": "audio/pcm;rate=16000",
                ],
            ],
        ])
    }

    func sendText(_ text: String) {
        send([
            "clientContent": [
                "turns": [["role": "user", "parts": [["text": text]]]],
                "turnComplete": true,
            ],
        ])
    }

    func sendToolResponses(_ responses: [[String: Any]]) {
        send(["toolResponse": ["functionResponses": responses]])
    }

    private func send(_ message: [String: Any]) {
        guard let task,
              let data = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in
            // Failures surface through the receive loop / close callback.
        }
    }

    // MARK: - Receiving

    private func receiveNext() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text): self.handle(Data(text.utf8))
                case .data(let data): self.handle(data)
                @unknown default: break
                }
                self.receiveNext()
            case .failure(let error):
                // The receive error ("Socket is not connected") hides why the server closed.
                // Prefer the close frame; give the delegate a moment to deliver it.
                if let reason = self.closeFrameReason() {
                    self.reportClose(reason)
                } else {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                        self.reportClose(self.closeFrameReason() ?? error.localizedDescription)
                    }
                }
            }
        }
    }

    private func handle(_ data: Data) {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }

        if json["setupComplete"] != nil {
            emit(.setupComplete)
        }

        if let content = json["serverContent"] as? [String: Any] {
            if let input = (content["inputTranscription"] as? [String: Any])?["text"] as? String, !input.isEmpty {
                emit(.inputTranscript(input))
            }
            if let turn = content["modelTurn"] as? [String: Any],
               let parts = turn["parts"] as? [[String: Any]] {
                for part in parts {
                    if let inline = part["inlineData"] as? [String: Any],
                       let base64 = inline["data"] as? String,
                       let audio = Data(base64Encoded: base64) {
                        emit(.audio(audio))
                    }
                }
            }
            if let output = (content["outputTranscription"] as? [String: Any])?["text"] as? String, !output.isEmpty {
                emit(.outputTranscript(output))
            }
            if content["interrupted"] as? Bool == true {
                emit(.interrupted)
            }
            if content["turnComplete"] as? Bool == true {
                emit(.turnComplete)
            }
        }

        if let toolCall = json["toolCall"] as? [String: Any],
           let calls = toolCall["functionCalls"] as? [[String: Any]] {
            emit(.toolCall(calls))
        }

        if let goAway = json["goAway"] as? [String: Any] {
            emit(.goAway(timeLeft: goAway["timeLeft"] as? String))
        }

        if let update = json["sessionResumptionUpdate"] as? [String: Any],
           update["resumable"] as? Bool != false,
           let handle = update["newHandle"] as? String, !handle.isEmpty {
            emit(.resumptionHandle(handle))
        }
    }

    private func emit(_ event: Event) {
        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(event)
        }
    }

    private func reportClose(_ reason: String?) {
        stateLock.lock()
        let byClient = closedByClient
        let alreadyReported = didReportClose
        didReportClose = true
        stateLock.unlock()
        guard !alreadyReported else { return }
        emit(.closed(reason: byClient ? nil : (reason ?? "Connection closed")))
    }

    private func closeFrameReason() -> String? {
        guard let task, task.closeCode != .invalid else { return nil }
        let text = task.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return "Closed (\(task.closeCode.rawValue))\(text.isEmpty ? "" : ": \(text)")"
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol negotiatedProtocol: String?
    ) {
        // Like Google's samples: the setup message goes out once the socket is open.
        guard let setup = pendingSetup else { return }
        pendingSetup = nil
        send(["setup": setup])
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        // Handshake failures (bad URL, HTTP 4xx) end up here.
        if let response = task.response as? HTTPURLResponse, response.statusCode >= 400 {
            reportClose("HTTP \(response.statusCode)")
        } else {
            reportClose(closeFrameReason() ?? error.localizedDescription)
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        let text = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        reportClose("Closed (\(closeCode.rawValue))\(text.isEmpty ? "" : ": \(text)")")
    }
}

extension GeminiLiveClient {
    /// Opens a short session that only speaks `text` in the configured voice and returns
    /// the audio (24 kHz PCM16). Used to generate the wake-reply clips.
    static func speakOnce(apiKey: String, text: String, turkish: Bool, timeout: TimeInterval = 25) async throws -> Data {
        let client = GeminiLiveClient()
        // Same instructions as a real conversation, so the clip sounds like the same
        // Nestor who answers afterwards; only this one reply is constrained.
        let base = SystemPrompt.make(language: turkish ? .turkish : .english, place: nil, weather: nil)
        let instruction = base + """


        For this session only: the user has just said "Hey Bro" and you answer them. \
        When you receive a phrase, say exactly that phrase once, as your natural reply, \
        in your usual conversational voice. Do not add, translate or explain anything.
        """
        let setup: [String: Any] = [
            "model": "models/\(AppConfig.liveModel)",
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": AppConfig.voiceName]]],
            ],
            "systemInstruction": ["parts": [["text": instruction]]],
        ]

        return try await withCheckedThrowingContinuation { continuation in
            // Everything below runs on the main queue (events and the timeout).
            let state = OneShotState()
            let finish: @Sendable (Result<Data, Error>) -> Void = { result in
                guard !state.finished else { return }
                state.finished = true
                client.onEvent = nil
                client.close()
                continuation.resume(with: result)
            }

            client.onEvent = { event in
                switch event {
                case .setupComplete:
                    client.sendText(text)
                case .audio(let chunk):
                    state.audio.append(chunk)
                case .turnComplete:
                    finish(state.audio.isEmpty ? .failure(GeminiError.noAudio) : .success(state.audio))
                case .closed(let reason):
                    finish(.failure(GeminiError.closed(reason ?? "Closed")))
                default:
                    break
                }
            }
            client.connect(apiKey: apiKey, setup: setup)

            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                finish(.failure(GeminiError.timeout))
            }
        }
    }
}

private final class OneShotState: @unchecked Sendable {
    var audio = Data()
    var finished = false
}

enum GeminiError: LocalizedError {
    case noAudio
    case timeout
    case closed(String)

    var errorDescription: String? {
        switch self {
        case .noAudio: return "Gemini returned no audio."
        case .timeout: return "Gemini did not answer in time."
        case .closed(let reason): return reason
        }
    }
}
