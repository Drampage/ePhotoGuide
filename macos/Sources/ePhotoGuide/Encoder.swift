import CoreML
import Vision

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// SigLIP 2 на устройстве: переводит текст и изображения в общее пространство векторов.
final class Encoder: @unchecked Sendable { // MLModel и Tokenizer после создания только читаются
    private static let contextLength = 64

    private let tokenizer: Tokenizer
    private let textModel: MLModel
    private let imageModel: MLModel
    private let imageConstraint: MLImageConstraint

    init(modelDirectory: URL) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        func model(_ name: String) throws -> MLModel {
            let url = modelDirectory.appending(path: "\(name).mlmodelc")
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw AppError(L("Нет модели \(name). Переустановите приложение.", "Model \(name) is missing. Reinstall the app."))
            }
            return try MLModel(contentsOf: url, configuration: config)
        }
        tokenizer = try Tokenizer(url: modelDirectory.appending(path: "tokenizer.json"))
        textModel = try model("TextEncoder")
        imageModel = try model("ImageEncoder")
        guard let constraint = imageModel.modelDescription.inputDescriptionsByName.values.first?.imageConstraint
        else { throw AppError("Unexpected image encoder input") }
        imageConstraint = constraint
    }

    func embed(text: String) throws -> [Float] {
        let ids = tokenizer.encode(text, length: Self.contextLength)
        let input = try MLMultiArray(shape: [1, NSNumber(value: ids.count)], dataType: .int32)
        for (i, id) in ids.enumerated() { input[i] = NSNumber(value: id) }
        return try Self.run(textModel, MLFeatureValue(multiArray: input))
    }

    func embed(image: CGImage) throws -> [Float] {
        // Модель обучена на кадрах, сжатых до квадрата без обрезки.
        try Self.run(imageModel, MLFeatureValue(cgImage: image, constraint: imageConstraint, options: [
            .cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue,
        ]))
    }

    private static func run(_ model: MLModel, _ input: MLFeatureValue) throws -> [Float] {
        try autoreleasepool {
            guard let name = model.modelDescription.inputDescriptionsByName.keys.first else {
                throw AppError("Unexpected model input")
            }
            let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [name: input]))
            guard let array = output.featureValue(for: "embedding")?.multiArrayValue else {
                throw AppError("Unexpected model output")
            }
            return (0..<array.count).map { array[$0].floatValue }
        }
    }
}
