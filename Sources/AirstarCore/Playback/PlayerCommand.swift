import Foundation

/// Keyboard-driven playback commands.
public enum PlayerCommand: Sendable, Equatable {
    case togglePause
    /// Relative seek in seconds (positive or negative). Resets shift-seek rate.
    case seek(Double)
    /// Shift+←/→: sticky seek-rate ramp (2×→3×→4× of 10s), forward or back.
    case shiftSeek(forward: Bool)
    /// Absolute jump to `digit / 10` of the media duration (`0`…`9` → 0%…90%).
    case jumpToPercent(Int)
    case volume(Double)
    case cycleAudio
    case cycleSubtitle
    case quit
}

/// Sticky multiplier for Shift+←/→ seeks. Starts at 2× on the first press (or direction
/// change), then 3×, then 4× max on repeats in the same direction. Base step is 10 s.
public struct ShiftSeekRate: Sendable, Equatable {
    public private(set) var multiplier: Int
    public private(set) var forward: Bool?

    public init(multiplier: Int = 1, forward: Bool? = nil) {
        self.multiplier = multiplier
        self.forward = forward
    }

    /// Advances the rate and returns the seconds delta to apply (signed).
    public mutating func advance(forward: Bool) -> Double {
        if self.forward == forward {
            multiplier = min(4, multiplier + 1)
        } else {
            self.forward = forward
            multiplier = 2
        }
        return Double((forward ? 1 : -1) * 10 * multiplier)
    }

    public mutating func reset() {
        multiplier = 1
        forward = nil
    }
}

/// Turns raw terminal bytes (raw mode) into commands, buffering split escape sequences.
public struct KeyDecoder: Sendable {
    private var pending: [UInt8] = []

    public init() {}

    public mutating func decode(_ bytes: [UInt8]) -> [PlayerCommand] {
        pending += bytes
        var commands: [PlayerCommand] = []
        var i = 0
        while i < pending.count {
            let byte = pending[i]
            if byte == 0x1B {
                let result = decodeEscape(from: i)
                switch result {
                case .needMore:
                    break
                case .skip(let consumed):
                    i += consumed
                    continue
                case .command(let command, let consumed):
                    commands.append(command)
                    i += consumed
                    continue
                }
                break
            }
            switch byte {
            case UInt8(ascii: " "), UInt8(ascii: "k"): commands.append(.togglePause)
            case UInt8(ascii: "l"): commands.append(.seek(10))
            case UInt8(ascii: "j"): commands.append(.seek(-10))
            case UInt8(ascii: "+"), UInt8(ascii: "="): commands.append(.volume(0.1))
            case UInt8(ascii: "-"), UInt8(ascii: "_"): commands.append(.volume(-0.1))
            case UInt8(ascii: "a"), UInt8(ascii: "A"): commands.append(.cycleAudio)
            case UInt8(ascii: "s"), UInt8(ascii: "S"): commands.append(.cycleSubtitle)
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                commands.append(.jumpToPercent(Int(byte - UInt8(ascii: "0"))))
            case UInt8(ascii: "q"), UInt8(ascii: "Q"), 0x03, 0x04: commands.append(.quit)
            default: break
            }
            i += 1
        }
        pending = Array(pending[i...])
        return commands
    }

    private enum EscapeResult {
        case needMore
        case skip(Int)
        case command(PlayerCommand, Int)
    }

    private func decodeEscape(from i: Int) -> EscapeResult {
        guard i + 1 < pending.count else { return .needMore }
        let second = pending[i + 1]

        // SS3: ESC O A/B/C/D (application cursor keys) — plain arrows only.
        if second == UInt8(ascii: "O") {
            guard i + 2 < pending.count else { return .needMore }
            if let command = arrowCommand(pending[i + 2], modifier: 1) {
                return .command(command, 3)
            }
            return .skip(3)
        }

        // CSI: ESC [ ... final
        guard second == UInt8(ascii: "[") else { return .skip(1) }
        var j = i + 2
        while j < pending.count {
            let b = pending[j]
            // Final byte of a CSI sequence.
            if b >= 0x40 && b <= 0x7E {
                let params = String(bytes: pending[(i + 2)..<j], encoding: .ascii) ?? ""
                let modifier = csiModifier(params)
                if let command = arrowCommand(b, modifier: modifier) {
                    return .command(command, j - i + 1)
                }
                return .skip(j - i + 1)
            }
            j += 1
        }
        return .needMore
    }

    /// CSI parameter form is `1;2` (or just empty / `A` alone). Modifier is the second field; default 1 = none.
    private func csiModifier(_ params: String) -> Int {
        let parts = params.split(separator: ";", omittingEmptySubsequences: false)
        if parts.count >= 2, let mod = Int(parts[1]) { return mod }
        return 1
    }

    /// Maps arrow final byte + xterm modifier.
    /// - Unmodified ←/→ → ±10 s; ↑/↓ → ±60 s
    /// - Shift+←/→ → sticky rate command (controller ramps 2×→4×); Shift+↑/↓ stay ±60 s
    /// - Alt/Ctrl+←/→ ignored (Ctrl+arrow is Mission Control / Spaces on macOS)
    private func arrowCommand(_ final: UInt8, modifier: Int) -> PlayerCommand? {
        switch final {
        case UInt8(ascii: "C"):
            if modifier == 2 { return .shiftSeek(forward: true) }
            if modifier == 1 { return .seek(10) }
            return nil
        case UInt8(ascii: "D"):
            if modifier == 2 { return .shiftSeek(forward: false) }
            if modifier == 1 { return .seek(-10) }
            return nil
        case UInt8(ascii: "A"):
            return modifier == 1 || modifier == 2 ? .seek(60) : nil
        case UInt8(ascii: "B"):
            return modifier == 1 || modifier == 2 ? .seek(-60) : nil
        default:
            return nil
        }
    }
}
