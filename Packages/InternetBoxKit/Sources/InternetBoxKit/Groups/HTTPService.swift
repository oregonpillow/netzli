import Foundation

extension InternetBox {
    /// The router's web server and its sessions (http_service.py).
    public struct HTTPService: Sendable {
        let connection: any RouterConnection

        /// The session's user and groups, e.g. "admin" in "http" and "admin" (`CurrentUser`). The app's password check
        /// uses it: it needs a login and reads little. (http_service.py: current_user)
        public func currentUser() async throws -> RouterAnswer {
            try await connection.call(.sysbus("HTTPService:getCurrentUser"))
        }
    }
}
