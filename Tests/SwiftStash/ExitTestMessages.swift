import Foundation
import Testing

// Exit tests aren't available on the other platforms.
#if os(macOS) || os(Linux)
    /// Expects that a process stopped with a message, which only debug builds print.
    func expectMessage(_ message: String, in result: ExitTest.Result?, sourceLocation: SourceLocation = #_sourceLocation) {
        #if DEBUG
            let output = String(data: Data(result?.standardErrorContent ?? []), encoding: .utf8)
            #expect(output?.contains(message) == true, sourceLocation: sourceLocation)
        #endif
    }
#endif
