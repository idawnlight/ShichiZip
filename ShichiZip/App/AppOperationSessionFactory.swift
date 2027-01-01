import Foundation

@MainActor
enum AppOperationSessionFactory {
    static func install() {
        SZOperationSession.defaultSessionFactory = makeSession
    }

    nonisolated static func makeSession() -> SZOperationSession {
        let session = SZOperationSession()
        configureHandlers(on: session)
        return session
    }

    nonisolated static func configureHandlers(
        on session: SZOperationSession,
        willPresentPrompt: (@MainActor @Sendable () -> Void)? = nil,
        didFinishPrompt: (@MainActor @Sendable () -> Void)? = nil,
    ) {
        @Sendable func prompt<Response: Sendable>(_ body: @MainActor () -> Response) -> Response {
            MainActor.assumeIsolated {
                willPresentPrompt?()
                defer { didFinishPrompt?() }
                return body()
            }
        }

        session.passwordRequestHandler = { request, passwordPointer in
            let password = prompt { szPromptForPasswordSync(request: request) }
            guard let password else { return false }
            passwordPointer?.pointee = password as NSString
            return true
        }
        session.choiceRequestHandler = { request in
            prompt { szRunChoiceDialog(request) }
        }
        session.updateEncryptionRequestHandler = { archivePath, defaultEncryption in
            prompt {
                ArchiveUpdateEncryptionDialog.runModal(forArchive: archivePath,
                                                       defaultEncryption: defaultEncryption)
            }
        }
        session.memoryLimitRequestHandler = { requiredBytes, currentLimitBytes, archivePath, filePath, _, showRemember in
            prompt {
                szPromptForMemoryLimit(requiredBytes: requiredBytes,
                                       currentLimitBytes: currentLimitBytes,
                                       archivePath: archivePath,
                                       filePath: filePath,
                                       showRemember: showRemember)
            }
        }
    }
}
