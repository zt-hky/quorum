import Foundation

/// What an hour's meeting costs at an online AI, from the prices the services publish.
public enum Prices {
    /// The month the table was read.
    public static let asOf = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2027, month: 1, day: 1).date!

    /// USD for a million tokens in and out, by provider and the start of the model's name. The longest start wins.
    private static let table: [String: [(model: String, input: Double, output: Double)]] = [
        "gemini": [("gemini-3.8-flash", 1.5, 7.5), ("gemini-3.5-flash-lite", 0.3, 2.5), ("gemini-3.1-flash-lite", 0.25, 1.5),
                   ("gemini-4-hydrogen", 1.5, 7.5), ("gemini-4-neon", 3, 15), ("gemini-4-carbon", 4, 20)],
        "openai": [("gpt-6-luna", 0.1, 0.5), ("gpt-6.1-terra", 1, 5), ("gpt-6.2-sol", 2, 10)],
        "anthropic": [("claude-haiku-5-5", 0.1, 0.5), ("claude-sonnet-5-6", 2, 10), ("claude-opus-5-6", 4, 20)],
        "groq": [("openai/gpt-oss-120b", 0.33, 0.71), ("openai/gpt-oss-20b", 0.17, 0.36), ("qwen/qwen3.8-27b", 0.8, 4)],
        // The higher price of the busy hours.
        "deepseek": [("deepseek-flash", 0.3, 1.2), ("deepseek-v4-pro", 1.32, 3.96)],
    ]

    /// Tokens of an hour's meeting: the transcript with the prompt, and the minutes. Six times what the ten-minute
    /// meetings in `Tests/Writers` took, and a third more because people talk faster than those are written.
    static let hour = (input: 20_000.0, output: 3_000.0)

    /// USD; nil when the price is not known.
    public static func hour(_ provider: LLMProvider) -> Double? {
        let known = (table[provider.id] ?? []).filter { provider.model.hasPrefix($0.model) }.max { $0.model.count < $1.model.count }
        return known.map { ($0.input * hour.input + $0.output * hour.output) / 1_000_000 }
    }

    /// The model to begin with: cheap, and good enough for minutes. The user may take any other from the service's list.
    public static func suggested(_ provider: String, from models: [String]) -> String? {
        let first = ["gemini": "gemini-3.5-flash-lite", "openai": "gpt-6-luna", "anthropic": "claude-haiku-5-5", "groq": "openai/gpt-oss-120b", "deepseek": "deepseek-flash"][provider]
        return first.flatMap { name in models.first { $0 == name } ?? models.first { $0.hasPrefix(name) } }
    }
}
