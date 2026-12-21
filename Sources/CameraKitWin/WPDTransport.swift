// PTP transactions through Windows Portable Devices: PTPKit's PTPTransport on
// Windows, in place of the Mac's ICCTransport.

import Foundation
import PTPKit
import WPDBridge

/// Which way each operation's data goes. WPD has to be told before the
/// command is sent, where ImageCaptureCore found out by itself.
public enum PTPDataPhase {
    /// Operations that carry no data phase. Everything else that sends no
    /// data is taken to receive some, which the driver also accepts when the
    /// camera then sends none.
    static let none: Set<UInt16> = [
        0x1002, 0x1003, 0x100E,              // OpenSession, CloseSession, InitiateCapture
        0x9001, 0x9011, 0x9012, 0x9016, 0x9017, // SetVendorMode, InitiateCapture, TerminateCapture, focus
    ]

    public static func phase(for operation: UInt16, sending: Bool) -> Int32 {
        if sending { return Int32(WPD_PHASE_OUT) }
        return none.contains(operation) ? Int32(WPD_PHASE_NONE) : Int32(WPD_PHASE_IN)
    }
}

public final class WPDTransport: PTPTransport, @unchecked Sendable {
    private let device: OpaquePointer
    private let queue = DispatchQueue(label: "PentaxUtility.wpd")
    private let lock = NSLock()
    private var closed = false

    /// Opens the camera at a WPD device path.
    public init(path: String) throws {
        var error = [CChar](repeating: 0, count: 256)
        guard let d = wpd_open(path, "PentaxUtility", &error, error.count) else {
            throw PTPError.transport(String(cString: error))
        }
        device = d
    }

    deinit { close() }

    public func close() {
        let shouldClose = lock.withLock { () -> Bool in
            defer { closed = true }
            return !closed
        }
        if shouldClose { queue.sync { wpd_close(device) } }
    }

    public var vendorOperations: [UInt32] {
        queue.sync {
            var codes = [UInt32](repeating: 0, count: 128)
            let n = wpd_vendor_operations(device, &codes, Int32(codes.count))
            return Array(codes.prefix(Int(max(0, n))))
        }
    }

    public func transact(_ operation: PTPOperation, dataOut: [UInt8]?, timeout: TimeInterval) async throws -> PTPResult {
        if lock.withLock { closed } { throw PTPError.transport("the camera was closed") }
        let device = self.device
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PTPResult, Error>) in
            let once = ResumeOnce(continuation)
            queue.async {
                var result = WPDResult()
                let params = operation.params
                let phase = PTPDataPhase.phase(for: operation.code, sending: dataOut != nil)
                params.withUnsafeBufferPointer { p in
                    if let dataOut {
                        dataOut.withUnsafeBufferPointer { out in
                            wpd_transact(device, operation.code, p.baseAddress, Int32(params.count), phase, out.baseAddress, out.count, &result)
                        }
                    } else {
                        wpd_transact(device, operation.code, p.baseAddress, Int32(params.count), phase, nil, 0, &result)
                    }
                }
                defer { wpd_free_result(&result) }
                guard result.transportOK != 0 else {
                    let message = withUnsafeBytes(of: result.error) { raw in
                        String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
                    }
                    once.resume(.failure(PTPError.transport(message.isEmpty ? "the driver didn't carry \(operation)" : message)))
                    return
                }
                let paramList = withUnsafeBytes(of: result.params) { raw in
                    Array(raw.bindMemory(to: UInt32.self).prefix(Int(result.paramCount)))
                }
                var data: [UInt8] = []
                if let bytes = result.data, result.dataLength > 0 {
                    data = Array(UnsafeBufferPointer(start: bytes, count: result.dataLength))
                }
                once.resume(.success(PTPResult(code: result.code, params: paramList, data: data)))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.resume(.failure(PTPError.timeout("\(operation) got no answer in \(Int(timeout)) s")))
            }
        }
    }
}

/// Resumes a continuation exactly once, whichever of the answer or the
/// timeout comes first.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<PTPResult, Error>?

    init(_ continuation: CheckedContinuation<PTPResult, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<PTPResult, Error>) {
        let c = lock.withLock { () -> CheckedContinuation<PTPResult, Error>? in
            let c = continuation
            continuation = nil
            return c
        }
        c?.resume(with: result)
    }
}
