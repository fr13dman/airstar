import AirstarCore
import Foundation

/// Interactive numbered picker used when `cast` is run without `--device`.
enum DevicePicker {
    /// Prints `receivers` and reads a 1-based index from stdin.
    static func select(_ receivers: [MediaReceiver]) throws -> MediaReceiver {
        guard !receivers.isEmpty else { throw AirstarError.noReceiversFound }
        guard isatty(STDIN_FILENO) == 1 else {
            throw AirstarError.invalidDeviceSelection("pass --device when stdin is not a terminal")
        }

        print("Available receivers:")
        for (index, receiver) in receivers.enumerated() {
            print("  \(index + 1). \(receiver.pickerLabel)")
        }
        let prompt = "Select device [1-\(receivers.count)]: "
        FileHandle.standardOutput.write(Data(prompt.utf8))
        fflush(stdout)

        guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty else {
            throw AirstarError.invalidDeviceSelection("empty input")
        }
        guard let number = Int(line), number >= 1, number <= receivers.count else {
            throw AirstarError.invalidDeviceSelection("enter a number between 1 and \(receivers.count)")
        }
        return receivers[number - 1]
    }
}
