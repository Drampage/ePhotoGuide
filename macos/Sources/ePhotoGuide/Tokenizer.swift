import Foundation

/// Токенизатор Gemma (BPE с запасным разбиением на байты), на котором обучен SigLIP 2.
/// Словарь хранится в NSDictionary намеренно: String в Swift считает равными разные
/// Unicode-записи одного символа, а в словаре модели это разные токены.
final class Tokenizer {
    private static let padID: Int32 = 0
    private static let eosID: Int32 = 1
    private static let unknownID: Int32 = 3

    private let vocab: NSDictionary
    private let mergeRanks: NSDictionary

    init(url: URL) throws {
        guard let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary,
              let model = root["model"] as? NSDictionary,
              let vocab = model["vocab"] as? NSDictionary,
              let merges = model["merges"] as? [[NSString]]
        else { throw AppError("tokenizer.json is damaged") }

        let ranks = NSMutableDictionary(capacity: merges.count)
        for (rank, pair) in merges.enumerated() where pair.count == 2 {
            ranks[Self.key(pair[0] as String, pair[1] as String)] = rank
        }
        self.vocab = vocab
        self.mergeRanks = ranks
    }

    /// Токены строки, `<eos>` и дополнение `<pad>` до нужной длины.
    func encode(_ text: String, length: Int) -> [Int32] {
        let normalized = text.lowercased().replacingOccurrences(of: " ", with: "▁")
        var ids = merge(normalized.unicodeScalars.map { String($0) }).flatMap(tokenIDs)
        ids = Array(ids.prefix(length - 1)) + [Self.eosID]
        return ids + Array(repeating: Self.padID, count: length - ids.count)
    }

    private func merge(_ symbols: [String]) -> [String] {
        var symbols = symbols
        while symbols.count > 1 {
            var best: (rank: Int, index: Int)?
            for i in 0..<(symbols.count - 1) {
                if let rank = mergeRanks[Self.key(symbols[i], symbols[i + 1])] as? Int,
                   rank < best?.rank ?? .max {
                    best = (rank, i)
                }
            }
            guard let best else { break }
            symbols[best.index] += symbols.remove(at: best.index + 1)
        }
        return symbols
    }

    private func tokenIDs(_ symbol: String) -> [Int32] {
        if let id = vocab[symbol as NSString] as? Int { return [Int32(id)] }
        return symbol.utf8.map { byte in
            let name = String(format: "<0x%02X>", byte) as NSString
            return (vocab[name] as? Int).map(Int32.init) ?? Self.unknownID
        }
    }

    /// В токенах нет пробелов (они заменены на ▁), поэтому пробел однозначно разделяет пару.
    private static func key(_ a: String, _ b: String) -> NSString { "\(a) \(b)" as NSString }
}
