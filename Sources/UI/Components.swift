import SwiftUI

/// Two-line "Hey Bro • / Screen" header with optional subtitle and trailing accessory.
struct ScreenHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hey Bro •\n\(title)")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 12)
            accessory()
                .padding(.top, 6)
        }
        .accessibilityElement(children: .combine)
    }
}

extension ScreenHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Uppercase caption above a group of settings rows ("ASSISTANT CONTROLS").
struct SectionCaption: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.secondaryText)
            .padding(.leading, 4)
    }
}

/// Icon + title section header ("Voice Notes", "Dutch Practice").
struct SectionHeader: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .foregroundStyle(Theme.primaryText)
    }
}

/// Shared scroll container giving every tab the same background and padding.
struct ScreenScaffold<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    content()
                }
                .padding(.horizontal, Theme.screenPadding)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
    }
}
