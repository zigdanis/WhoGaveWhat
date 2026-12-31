import AuthenticationServices
import CryptoKit
import SwiftUI

enum PasskeyCeremony: String, Encodable {
    /// Creates a passkey and an account for it.
    case register
    /// Signs in with a passkey the person already has.
    case login
}

/// What the server asks a passkey to sign, in the browser's WebAuthn JSON.
struct PasskeyOptions: Decodable, Equatable {
    struct User: Decodable, Equatable {
        let id: String
        let name: String
    }

    let challenge: String
    /// The account a new passkey is for; nil when signing in.
    var user: User?
    /// The only passkey to sign in with; nil lets the person choose. The app sets it, the server does not.
    var passkeyID: Data?

    /// The system sheet for these options.
    func request() throws -> ASAuthorizationRequest {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: Passkeys.host)
        let challenge = try Data(base64URL: challenge)
        let secret = ASAuthorizationPublicKeyCredentialPRFAssertionInput.InputValues(saltInput1: JournalCipher.passkeyInput)
        guard let user else {
            let request = provider.createCredentialAssertionRequest(challenge: challenge)
            request.userVerificationPreference = .required
            request.prf = .inputValues(secret)
            request.allowedCredentials = [passkeyID].compactMap { id in
                id.map(ASAuthorizationPlatformPublicKeyCredentialDescriptor.init(credentialID:))
            }
            return request
        }
        let request = provider.createCredentialRegistrationRequest(
            challenge: challenge, name: user.name, userID: try Data(base64URL: user.id))
        request.userVerificationPreference = .required
        request.prf = .inputValues(secret)
        return request
    }
}

/// The passkey is kept by an app that cannot give a secret to encrypt with.
struct PasskeyWithoutSecret: Error {
    /// The passkey, when it has just been made and so opens nothing.
    var newPasskeyID: Data?
}

/// What the passkey answered. It is sent in the shape of the browser's `PublicKeyCredential.toJSON()`.
struct PasskeyCredential: Encodable, Equatable {
    let id: Data
    /// The parts of the answer under their browser names.
    let response: [String: Data]
    /// What the records' key is made from. It never leaves the phone. Nil when a new passkey gives it only once it is used.
    let secret: SymmetricKey?

    private enum CodingKeys: String, CodingKey {
        case id, rawId, type, clientExtensionResults, response
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.base64URL, forKey: .id)
        try container.encode(id.base64URL, forKey: .rawId)
        try container.encode("public-key", forKey: .type)
        try container.encode([String: String](), forKey: .clientExtensionResults)
        try container.encode(response.mapValues(\.base64URL), forKey: .response)
    }
}

extension PasskeyCredential {
    init(_ result: ASAuthorizationResult) throws {
        switch result {
        case .passkeyRegistration(let passkey):
            guard let attestation = passkey.rawAttestationObject else { throw ASAuthorizationError(.invalidResponse) }
            guard let prf = passkey.prf, prf.isSupported else {
                throw PasskeyWithoutSecret(newPasskeyID: passkey.credentialID)
            }
            self.init(
                id: passkey.credentialID,
                response: ["clientDataJSON": passkey.rawClientDataJSON, "attestationObject": attestation],
                secret: prf.first)
        case .passkeyAssertion(let passkey):
            guard let prf = passkey.prf else { throw PasskeyWithoutSecret() }
            self.init(
                id: passkey.credentialID,
                response: [
                    "clientDataJSON": passkey.rawClientDataJSON,
                    "authenticatorData": passkey.rawAuthenticatorData,
                    "signature": passkey.signature,
                    "userHandle": passkey.userID
                ],
                secret: prf.first)
        default:
            throw ASAuthorizationError(.invalidResponse)
        }
    }
}

enum Passkeys {
    static let host = JournalServer.origin.host() ?? ""

    /// Tells the system that the server no longer knows this passkey, so it is not offered again. iOS 18 has no way to.
    static func reportUnknown(_ id: Data) async {
        guard #available(iOS 26.0, *) else { return }
        try? await ASCredentialUpdater().reportUnknownPublicKeyCredential(relyingPartyIdentifier: host, credentialID: id)
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }

    init(base64URL text: String) throws {
        let padding = String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text.replacing("-", with: "+").replacing("_", with: "/") + padding) else {
            throw CocoaError(.coderInvalidValue)
        }
        self = data
    }
}
