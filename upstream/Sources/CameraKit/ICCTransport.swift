import Foundation
@preconcurrency import ImageCaptureCore
import PTPKit

/// Sends raw PTP operations to the camera through ImageCaptureCore's
/// pass-through call, so no USB driver or kernel extension is needed.
public final class ICCTransport: PTPTransport, @unchecked Sendable {
    private let camera: ICCameraDevice
    private let lock = NSLock()
    private var nextTransactionID: UInt32 = 1

    public init(camera: ICCameraDevice) {
        self.camera = camera
    }

    public func transact(_ operation: PTPOperation, dataOut: [UInt8]?, timeout: TimeInterval) async throws -> PTPResult {
        let transactionID = lock.sync { () -> UInt32 in
            let id = nextTransactionID
            nextTransactionID = nextTransactionID == UInt32.max ? 1 : nextTransactionID + 1
            return id
        }
        let command = Data(operation.commandContainer(transactionID: transactionID))
        let outData = dataOut.map { Data($0) }
        let camera = self.camera

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PTPResult, Error>) in
            let once = ResumeOnce(continuation)
            DispatchQueue.main.async {
                camera.requestSendPTPCommand(command, outData: outData) { data, response, error in
                    if let error {
                        once.resume(.failure(PTPError.transport(error.localizedDescription)))
                        return
                    }
                    let responseBytes = [UInt8](response)
                    guard let parsed = PTPResult.parseResponseContainer(responseBytes) else {
                        once.resume(.failure(PTPError.malformed("unexpected response block [\(Hex.string(responseBytes, limit: 32))]")))
                        return
                    }
                    // ImageCaptureCore normally hands back the payload alone; strip a
                    // container header only if one is clearly there.
                    let payload = PTPResult.stripDataContainerHeader([UInt8](data), opcode: operation.code).data
                    once.resume(.success(PTPResult(code: parsed.code, params: parsed.params, data: payload)))
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.resume(.failure(PTPError.timeout("\(operation) got no answer in \(Int(timeout)) s")))
            }
        }
    }
}

/// Resumes a continuation exactly once, whichever of the answer or the
/// timeout comes first.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<PTPResult, Error>?

    init(_ continuation: CheckedContinuation<PTPResult, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<PTPResult, Error>) {
        let c = lock.sync { () -> CheckedContinuation<PTPResult, Error>? in
            let c = continuation
            continuation = nil
            return c
        }
        c?.resume(with: result)
    }
}
