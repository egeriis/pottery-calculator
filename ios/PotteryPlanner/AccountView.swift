import AuthenticationServices
import CryptoKit
import PotteryKit
import Supabase
import SwiftUI

/// Sign in with Apple or an emailed code; when signed in, sync status and sign out.
struct AccountView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var email = ""
  @State private var code = ""
  @State private var codeSent = false
  @State private var busy = false
  @State private var error: String?
  @State private var nonce = ""

  var body: some View {
    NavigationStack {
      Form {
        if model.isSignedIn { signedIn } else { signIn }
        if let error {
          Section { Text(error).foregroundStyle(.red) }
        }
      }
      .navigationTitle(model.isSignedIn ? "Account" : "Sign in")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
      .disabled(busy)
    }
  }

  @ViewBuilder private var signedIn: some View {
    Section {
      LabeledContent("Signed in as", value: model.userEmail ?? "Apple ID")
      Label(model.statusText, systemImage: model.statusSymbol)
      Button("Sync now") { Task { await model.syncNow() } }
    }
    Section {
      Button("Sign out", role: .destructive) {
        Task { busy = true; await model.signOut(); busy = false; dismiss() }
      }
    } footer: {
      Text("Signing out removes the library from this iPhone. It stays in your account.")
    }
  }

  @ViewBuilder private var signIn: some View {
    Section {
      SignInWithAppleButton(.continue) { request in
        nonce = Self.randomNonce()
        request.requestedScopes = [.email]
        request.nonce = Self.sha256(nonce)
      } onCompletion: { result in
        Task { await appleSignIn(result) }
      }
      .frame(height: 46)
      .listRowInsets(EdgeInsets())
    } footer: {
      Text("Keep your library on this iPhone and the website. Designs you made before signing in come along.")
    }

    Section(codeSent ? "Enter the code we emailed to \(email)" : "Or use your email") {
      if !codeSent {
        TextField("you@example.com", text: $email)
          .textContentType(.emailAddress).keyboardType(.emailAddress)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        Button("Email me a sign-in code") { Task { await sendCode() } }
          .disabled(!email.contains("@"))
      } else {
        TextField("Code", text: $code)
          .textContentType(.oneTimeCode).keyboardType(.numberPad)
        Button("Sign in") { Task { await verifyCode() } }
          .disabled(code.trimmingCharacters(in: .whitespaces).count < 6)
        Button("Use a different email") { codeSent = false; code = "" }
      }
    }
  }

  private func appleSignIn(_ result: Result<ASAuthorization, Error>) async {
    guard let supabase = model.supabase else { return }
    switch result {
    case .failure(let e):
      if (e as? ASAuthorizationError)?.code != .canceled { error = e.localizedDescription }
    case .success(let auth):
      guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
            let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
        error = "Apple didn't return a sign-in token."
        return
      }
      busy = true; defer { busy = false }
      do {
        _ = try await supabase.auth.signInWithIdToken(credentials: .init(provider: .apple, idToken: token, nonce: nonce))
        dismiss()
      } catch { self.error = error.localizedDescription }
    }
  }

  private func sendCode() async {
    guard let supabase = model.supabase else { return }
    busy = true; defer { busy = false }
    error = nil
    do {
      try await supabase.auth.signInWithOTP(email: email.trimmingCharacters(in: .whitespaces), shouldCreateUser: true)
      codeSent = true
    } catch { self.error = error.localizedDescription }
  }

  private func verifyCode() async {
    guard let supabase = model.supabase else { return }
    busy = true; defer { busy = false }
    error = nil
    do {
      _ = try await supabase.auth.verifyOTP(
        email: email.trimmingCharacters(in: .whitespaces),
        token: code.filter { !$0.isWhitespace }, type: .email
      )
      dismiss()
    } catch { self.error = error.localizedDescription }
  }

  static func randomNonce(length: Int = 32) -> String {
    let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
    var g = SystemRandomNumberGenerator()
    return String((0..<length).map { _ in chars.randomElement(using: &g)! })
  }

  static func sha256(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}
