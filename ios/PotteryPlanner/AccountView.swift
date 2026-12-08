import PotteryKit
import Supabase
import SwiftUI

/// Sign in or create an account with email and password; when signed in, sync status and sign out.
struct AccountView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var email = ""
  @State private var password = ""
  @State private var creating = false
  @State private var busy = false
  @State private var error: String?
  @State private var notice: String?

  var body: some View {
    NavigationStack {
      Form {
        if model.isSignedIn { signedIn } else { signIn }
        if let error {
          Section { Text(error).foregroundStyle(.red) }
        }
        if let notice {
          Section { Text(notice) }
        }
      }
      .navigationTitle(model.isSignedIn ? "Account" : creating ? "Create account" : "Sign in")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
      .disabled(busy)
    }
  }

  @ViewBuilder private var signedIn: some View {
    Section {
      LabeledContent("Signed in as", value: model.userEmail ?? "Unknown")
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
      TextField("Email", text: $email)
        .textContentType(.username).keyboardType(.emailAddress)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
      SecureField("Password", text: $password)
        .textContentType(creating ? .newPassword : .password)
      Button(creating ? "Create account" : "Sign in") { Task { await submit() } }
        .disabled(!email.contains("@") || password.count < 6)
    } footer: {
      Text("Keep your library on this iPhone and the website. Designs you made before signing in come along.")
    }
    Section {
      Button(creating ? "Already have an account? Sign in" : "New here? Create an account") {
        creating.toggle(); error = nil; notice = nil
      }
      if !creating {
        Button("Forgot your password?") { Task { await resetPassword() } }
          .disabled(!email.contains("@"))
      }
    }
  }

  private var trimmedEmail: String { email.trimmingCharacters(in: .whitespaces) }

  private func submit() async {
    guard let supabase = model.supabase else { return }
    busy = true; defer { busy = false }
    error = nil; notice = nil
    do {
      if creating {
        let res = try await supabase.auth.signUp(email: trimmedEmail, password: password)
        if res.session == nil {
          notice = "We sent a confirmation link to \(trimmedEmail). Open it, then sign in here."
          creating = false
          password = ""
          return
        }
      } else {
        _ = try await supabase.auth.signIn(email: trimmedEmail, password: password)
      }
      password = ""
      dismiss()
    } catch { self.error = error.localizedDescription }
  }

  // The reset link opens the website, where you choose a new password.
  private func resetPassword() async {
    guard let supabase = model.supabase else { return }
    busy = true; defer { busy = false }
    error = nil; notice = nil
    do {
      try await supabase.auth.resetPasswordForEmail(trimmedEmail)
      notice = "If \(trimmedEmail) has an account, we sent it a link to choose a new password."
    } catch { self.error = error.localizedDescription }
  }
}
