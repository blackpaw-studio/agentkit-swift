import Foundation
import Testing
@testable import AgentKitBuild

/// Every call to `start` gets one answer, whatever order the cancel, the response and the end come in. A second answer
/// would crash the test, and none at all fails it at `eventually`'s limit.
@MainActor
@Suite struct RangeTaskHandlerTests {
    enum Event: CaseIterable { case start, response, end }

    static let orders: [[Event]] = Event.allCases.flatMap { first in
        let others = Event.allCases.filter { $0 != first }
        return [[first] + others, [first] + others.reversed()]
    }

    private let url = URL(string: "https://silent.test/x.xip")!
    private let session: URLSession
    private let handler: RangeTaskHandler

    init() {
        session = URLSession(configuration: Self.configuration(SilentServer.self))
        handler = RangeTaskHandler(origin: url, cookieScope: CookieScope(origin: url))
    }

    // MARK: Ended before the start

    /// The task has no delegate here, so the test alone decides what the handler hears and when.
    @Test(arguments: [.cancelled, .networkConnectionLost, nil] as [URLError.Code?])
    func aTransferThatAlreadyEndedThrowsAndIsNotResumed(code: URLError.Code?) async {
        let task = session.dataTask(with: url)
        handler.urlSession(session, task: task, didCompleteWithError: code.map { URLError($0) })

        let call = Call { [handler] in try await handler.start(task) }

        #expect(await call.errorCode() == code ?? .badServerResponse)
        #expect(task.state == .suspended)
    }

    /// The same with the real session, which reports the end of a cancelled task even if it never ran.
    @Test func aTaskCancelledBeforeTheStartEndsAsCancelled() async {
        let task = session.dataTask(with: url)
        task.delegate = handler
        task.cancel()
        #expect(await eventually { task.state == .completed })

        let call = Call { [handler] in try await handler.start(task) }

        #expect(await call.errorCode() == .cancelled)
    }

    // MARK: Started

    @Test func aStartReturnsTheResponseAndThenTheBody() async throws {
        let data = Data((0..<10_000).map { UInt8($0 % 251) })
        let url = LocalRangeServer.serve(data)
        let session = URLSession(configuration: Self.configuration(LocalRangeServer.self))
        var request = URLRequest(url: url)
        request.setValue("bytes=0-9999", forHTTPHeaderField: "Range")
        let task = session.dataTask(with: request)
        task.delegate = handler

        let info = try await handler.start(task)
        var body = Data()
        while let piece = try await handler.next() { body.append(piece) }

        #expect(info.status == 206 && info.contentRange == "bytes 0-9999/10000")
        #expect(body == data)
    }

    @Test func aCancelWhileWaitingForTheResponseEndsTheStart() async {
        let task = session.dataTask(with: url)
        task.delegate = handler
        let call = Call { [handler] in try await handler.start(task) }
        #expect(await eventually { task.state == .running })

        call.cancel()

        #expect(await call.errorCode() == .cancelled)
    }

    @Test func anEndWithoutAResponseOrAnErrorIsABadResponse() async {
        let task = session.dataTask(with: url)
        let call = Call { [handler] in try await handler.start(task) }
        #expect(await eventually { task.state == .running })

        handler.urlSession(session, task: task, didCompleteWithError: nil)

        #expect(await call.errorCode() == .badServerResponse)
        task.cancel()
    }

    @Test(arguments: orders, [true, false])
    func everyOrderAnswersTheStartOnce(order: [Event], isHTTP: Bool) async {
        let task = session.dataTask(with: url)
        var call: Call<ResponseInfo>?
        for event in order {
            switch event {
            case .start:
                let started = Call { [handler] in try await handler.start(task) }
                #expect(await eventually { task.state == .running || started.result != nil })
                call = started
            case .response:
                let response = isHTTP ? HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil, headerFields: nil)!
                    : URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
                handler.urlSession(session, dataTask: task, didReceive: response) { _ in }
            case .end:
                handler.urlSession(session, task: task, didCompleteWithError: nil)
            }
        }
        #expect(await eventually { call?.result != nil })
        task.cancel()
    }

    private static func configuration(_ server: URLProtocol.Type) -> URLSessionConfiguration {
        let configuration = URLSessionRangeTransport.makeConfiguration()
        configuration.protocolClasses = [server]
        return configuration
    }
}

/// A call in a task of its own, so that one that never returns can't hang the test.
@MainActor
private final class Call<Value: Sendable> {
    private(set) var result: Result<Value, any Error>?
    private var task: Task<Void, Never>?

    init(_ work: @escaping @Sendable () async throws -> Value) {
        task = Task {
            do { result = .success(try await work()) } catch { result = .failure(error) }
        }
    }

    func cancel() { task?.cancel() }

    /// The URL error the call threw. Nil if it returned a value, threw something else, or never ended.
    func errorCode() async -> URLError.Code? {
        guard await eventually({ result != nil }), case .failure(let error)? = result else { return nil }
        return (error as? URLError)?.code
    }
}

/// Accepts every request and never answers.
private final class SilentServer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}
