import SwiftUI

struct LoginView: View {
    @EnvironmentObject var store: AppStore
    @State private var mode = "xtream"
    @State private var server = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var m3u = ""
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Giriş türü", selection: $mode) {
                        Text("Xtream Codes").tag("xtream")
                        Text("M3U Liste").tag("m3u")
                    }
                    .pickerStyle(.segmented)
                } footer: { Text("Kendi IPTV aboneliğinizin bilgileriyle giriş yapın.") }

                if mode == "xtream" {
                    Section("Sunucu bilgileri") {
                        TextField("Sunucu (http://alanadi:port)", text: $server)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Kullanıcı adı", text: $user)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Şifre", text: $pass)
                    }
                } else {
                    Section("M3U") {
                        TextField("M3U adresi (http://...)", text: $m3u)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }

                Section {
                    Button { Task { await login() } } label: {
                        HStack { Spacer(); if loading { ProgressView() } else { Text("Giriş Yap").bold() }; Spacer() }
                    }
                    .disabled(loading)
                    if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("Nova IPTV")
        }
    }

    private func norm(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("http") ? t : "http://\(t)"
    }

    private func login() async {
        loading = true; error = nil
        defer { loading = false }
        let acc = mode == "xtream"
            ? Account(type: "xtream", server: norm(server), username: user.trimmingCharacters(in: .whitespaces),
                      password: pass.trimmingCharacters(in: .whitespaces))
            : Account(type: "m3u", m3uURL: norm(m3u))
        do { try await store.login(acc) } catch { self.error = error.localizedDescription }
    }
}
