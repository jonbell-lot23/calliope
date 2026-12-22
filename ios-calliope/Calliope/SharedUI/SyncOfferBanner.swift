import SwiftUI

/// Inside the reader: this book's place is further on another device. One tap moves there; the x keeps
/// your place here.
struct SyncOfferBanner: View {
    let bookID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        if let o = model.syncOffers[bookID] {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
                Button("Pick up where you left off on \(o.source)") {
                    model.adoptPlace(o.state)
                    model.syncOffers[bookID] = nil
                }
                .buttonStyle(.borderless).fontWeight(.semibold)
                Button { model.syncOffers[bookID] = nil } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .accessibilityLabel("Stay here")
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
