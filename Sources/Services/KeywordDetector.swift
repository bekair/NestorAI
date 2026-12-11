import Foundation
import SherpaOnnx

/// Wraps the sherpa-onnx keyword spotter. All decoding runs on a private serial queue;
/// `onDetect` is called on that queue.
final class KeywordDetector: @unchecked Sendable {
    static let modelFolder = "KWS"
    static let modelStem = "epoch-12-avg-2-chunk-16-left-64.int8"

    var onDetect: (@Sendable (String) -> Void)?

    private let spotter: SherpaOnnxKeywordSpotterWrapper
    private let queue = DispatchQueue(label: "com.personal.nestorai.kws", qos: .userInitiated)
    private var cooldownUntil: TimeInterval = 0
    private let cooldown: TimeInterval

    /// Returns nil when the model files are missing from the app bundle.
    init?(threshold: Float = 0.25, score: Float = 1.0, cooldown: TimeInterval = 2.0) {
        guard
            let encoder = Self.path("encoder-\(Self.modelStem)", "onnx"),
            let decoder = Self.path("decoder-\(Self.modelStem)", "onnx"),
            let joiner = Self.path("joiner-\(Self.modelStem)", "onnx"),
            let tokens = Self.path("tokens", "txt"),
            let keywords = Self.path("keywords", "txt"),
            let keywordText = try? String(contentsOfFile: keywords, encoding: .utf8),
            !keywordText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }

        let transducer = sherpaOnnxOnlineTransducerModelConfig(
            encoder: encoder,
            decoder: decoder,
            joiner: joiner
        )
        let modelConfig = sherpaOnnxOnlineModelConfig(
            tokens: tokens,
            transducer: transducer,
            numThreads: 1,
            provider: "cpu",
            debug: 0
        )
        let featureConfig = sherpaOnnxFeatureConfig(sampleRate: 16_000, featureDim: 80)
        var config = sherpaOnnxKeywordSpotterConfig(
            featConfig: featureConfig,
            modelConfig: modelConfig,
            keywordsFile: keywords,
            maxActivePaths: 4,
            numTrailingBlanks: 1,
            keywordsScore: score,
            keywordsThreshold: threshold
        )
        spotter = SherpaOnnxKeywordSpotterWrapper(config: &config)
        self.cooldown = cooldown
    }

    func accept(_ samples: [Float]) {
        queue.async { [self] in
            spotter.acceptWaveform(samples: samples, sampleRate: 16_000)
            while spotter.isReady() {
                spotter.decode()
                let keyword = spotter.getResult().keyword
                guard !keyword.isEmpty else { continue }
                // sherpa-onnx requires a reset after every detection.
                spotter.reset()
                let now = ProcessInfo.processInfo.systemUptime
                if now >= cooldownUntil {
                    cooldownUntil = now + cooldown
                    onDetect?(keyword)
                }
            }
        }
    }

    func reset() {
        queue.async { [self] in spotter.reset() }
    }

    private static func path(_ name: String, _ ext: String) -> String? {
        Bundle.main.path(forResource: name, ofType: ext, inDirectory: modelFolder)
            ?? Bundle.main.path(forResource: name, ofType: ext)
    }
}
