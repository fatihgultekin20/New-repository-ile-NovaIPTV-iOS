import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @State private var showSettings = false

    private let colors: [ContentType: Color] = [
        .live: Color(red: 0.17, green: 0.36, blue: 0.84),
        .movie: Color(red: 0.72, green: 0.20, blue: 0.50),
        .series: Color(red: 0.12, green: 0.62, blue: 0.42),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
                    ForEach(ContentType.allCases, id: \.self) { t in
                        NavigationLink(value: t) {
                            let c = colors[t] ?? .blue
                            VStack(spacing: 10) {
                                Image(systemName: t.symbol).font(.system(size: 40))
                                Text(t.title).font(.title2.bold())
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 140)
                            .background(LinearGradient(colors: [c, c.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                        in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
                Text("İpucu: Filmler ve Diziler'de \"Puan ↓\" ile en yüksek IMDb puanlı içerikler en üstte listelenir.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            .navigationTitle("Nova IPTV")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Çıkış") { store.logout() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .navigationDestination(for: ContentType.self) { CatalogView(type: $0) }
            .navigationDestination(for: Content.self) { DetailView(content: $0) }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }
}
