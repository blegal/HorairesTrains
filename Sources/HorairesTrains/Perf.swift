import Foundation

/// Chronométrage activé par HORAIRES_PROFILE=1 (écrit sur la sortie d'erreur).
enum Perf {
    static let enabled = ProcessInfo.processInfo.environment["HORAIRES_PROFILE"] == "1"

    @discardableResult
    static func measure<T>(_ label: String, _ body: () throws -> T) rethrows -> T {
        guard enabled else { return try body() }
        let t0 = DispatchTime.now().uptimeNanoseconds
        let r = try body()
        log(label, t0)
        return r
    }

    static func measure<T>(_ label: String, _ body: () async throws -> T) async rethrows -> T {
        guard enabled else { return try await body() }
        let t0 = DispatchTime.now().uptimeNanoseconds
        let r = try await body()
        log(label, t0)
        return r
    }

    private static func log(_ label: String, _ t0: UInt64) {
        let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
        FileHandle.standardError.write(Data(String(format: "[perf] %@ : %.1f ms\n", label, ms).utf8))
    }
}
