import Foundation
import CryptoKit

public struct PatchRecipe: Codable, Equatable {
    public let id: String
    public let subsystem: String
    public let description: String
    public let anchorType: String
    public let anchor: String
    public let expectedMatches: Int
    public let preferredStrategy: String
    public let enabledByDefault: Bool
}

public struct RecipeBook: Codable, Equatable {
    public let schemaVersion: Int
    public let description: String
    public let recipes: [PatchRecipe]
}

public struct RecipeMatchReport: Codable, Equatable {
    public let recipeID: String
    public let anchor: String
    public let matchCount: Int
    public let expectedMatches: Int
    public let status: String
    public let firstOffsets: [Int]
}

public struct FortMacManifest: Codable, Equatable {
    public let schemaVersion: Int
    public let generatedAtISO8601: String
    public let bundleID: String
    public let bundleVersion: String
    public let executableName: String
    public let binarySHA256: String
    public let platformRewrittenCount: Int
    public let shimInjected: Bool
    public let shimPath: String?
    public let injectedShims: [String]
    public let fallbackDyldShims: [String]
    public let signingMode: String
    public let recipeReports: [RecipeMatchReport]
}

public enum RecipeEngine {
    public static func load(from url: URL) throws -> RecipeBook {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(RecipeBook.self, from: data)
    }

    public static func evaluate(book: RecipeBook, binaryData: Data) -> [RecipeMatchReport] {
        return book.recipes.map { recipe in
            let offsets = findCStringOffsets(needle: recipe.anchor, in: binaryData, maxCount: 8)
            let status: String
            if offsets.count == recipe.expectedMatches {
                status = "ok"
            } else if offsets.isEmpty {
                status = "missing"
            } else {
                status = "ambiguous"
            }
            return RecipeMatchReport(
                recipeID: recipe.id,
                anchor: recipe.anchor,
                matchCount: offsets.count,
                expectedMatches: recipe.expectedMatches,
                status: status,
                firstOffsets: Array(offsets.prefix(5))
            )
        }
    }

    public static func findCStringOffsets(needle: String, in data: Data, maxCount: Int = 8) -> [Int] {
        guard !needle.isEmpty else { return [] }
        let pattern = Data(needle.utf8)
        var results: [Int] = []
        var searchRange = data.startIndex..<data.endIndex

        while results.count < maxCount,
              let found = data.range(of: pattern, options: [], in: searchRange) {
            results.append(data.distance(from: data.startIndex, to: found.lowerBound))
            let nextStart = found.upperBound
            if nextStart >= data.endIndex { break }
            searchRange = nextStart..<data.endIndex
        }
        return results
    }

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
