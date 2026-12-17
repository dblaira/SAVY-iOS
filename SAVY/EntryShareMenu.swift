import SwiftUI

/// The same icon-only control is used in SAVY and Understood.
struct EntryShareMenu: View {
    let content: EntryShareContent

    var body: some View {
        ShareLink(item: content.entireForm) {
            shareIcon
        }
        .buttonStyle(.plain)
        .tint(SavyTheme.ink)
        .accessibilityLabel("Share")
        .accessibilityIdentifier("shareForm")
    }

    @ViewBuilder private var shareIcon: some View {
        if #available(iOS 26.0, *) {
            symbol.glassEffect(.regular.interactive(), in: Circle())
        } else {
            symbol
                .background(SavyTheme.cardSurface, in: Circle())
                .overlay(Circle().stroke(SavyTheme.surfaceBorder, lineWidth: 0.5))
        }
    }

    private var symbol: some View {
        Image(systemName: "square.and.arrow.up")
            .font(.system(size: 30))
            .foregroundStyle(SavyTheme.ink)
            .frame(width: 64, height: 64)
            .contentShape(Circle())
    }
}

/// The circle crosses the bar's top edge with the same 22-point rise as the FAB.
struct EntryShareBar: View {
    let content: EntryShareContent
    var isEnabled = true
    var bottomPadding: CGFloat = 18
    private let raisedOverlap: CGFloat = 22

    var body: some View {
        SavyTheme.contentBackground
            .frame(height: 64 - raisedOverlap + bottomPadding)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(SavyTheme.surfaceBorder)
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                EntryShareMenu(content: content)
                    .disabled(!isEnabled)
                    .background(SavyTheme.cardSurface, in: Circle())
                    .offset(y: -raisedOverlap)
            }
            .background(SavyTheme.contentBackground.ignoresSafeArea(.container, edges: .bottom))
    }
}
