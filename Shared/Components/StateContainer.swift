//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import SwiftUI

private struct ActionErrorToastModifier<Errors: Publisher>: ViewModifier where Errors.Output == Error?, Errors.Failure == Never {

    @Toaster
    private var toast
    let errors: Errors

    @ContentBuilder
    func body(content: Content) -> some View {
        content.onReceive(errors.compactMap(\.self)) { error in
            toast.present(error.localizedDescription, systemName: "exclamationmark.triangle")
        }
    }
}

extension View {

    @ContentBuilder
    func actionErrors(_ errors: some Publisher<Error?, Never>) -> some View {
        modifier(ActionErrorToastModifier(errors: errors))
    }
}

/// A shared loading lifecycle. Fast requests never flash a placeholder;
/// callers retain their content during background work.
enum ViewPhase {

    case loading
    case content
    case empty
    case failed(Error)

    var isLoading: Bool {
        if case .loading = self {
            return true
        }
        return false
    }
}

struct StateContainer<Content: View, Placeholder: View>: View {

    let phase: ViewPhase
    let retry: () -> Void
    @ContentBuilder
    let content: () -> Content
    @ContentBuilder
    let placeholder: () -> Placeholder

    @State
    private var showsPlaceholder = false

    @ContentBuilder
    var body: some View {
        Group {
            switch phase {
            case .loading:
                if showsPlaceholder {
                    placeholder()
                        .accessibilityLabel(Text(L10n.loading))
                } else {
                    Color.clear
                }

            case .content:
                content()

            case .empty:
                ContentUnavailableView(L10n.noResults, systemImage: "rectangle.on.rectangle.slash")
                    .focusable()

            case let .failed(error):
                ContentUnavailableView {
                    Label(L10n.error, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.localizedDescription)
                } actions: {
                    Button(L10n.retry, action: retry)
                }
            }
        }
        .task(id: phase.isLoading) {
            showsPlaceholder = false
            guard phase.isLoading else { return }

            do {
                try await Task.sleep(for: .milliseconds(250))
                showsPlaceholder = true
            } catch {}
        }
    }
}

struct PosterRowSkeleton: View {

    var isLandscape = false

    @ContentBuilder
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            RoundedRectangle(cornerRadius: 8)
                .frame(width: 300, height: 30)
            HStack(spacing: 36) {
                ForEach(0 ..< 6) { _ in
                    RoundedRectangle(cornerRadius: 16)
                        .frame(width: isLandscape ? 400 : 220, height: isLandscape ? 225 : 330)
                }
            }
        }
        .foregroundStyle(.quaternary)
        .padding(.horizontal, 80)
        .padding(.vertical, 24)
        .clipped()
        .accessibilityHidden(true)
    }
}

struct ScreenSkeleton: View {

    @ContentBuilder
    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            PosterRowSkeleton(isLandscape: true)
            PosterRowSkeleton()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 120)
        .clipped()
    }
}

/// Keeps enrichment feedback below a detail header that is already usable.
struct DetailLifecycleGroup: ContentGroup {

    let id = "detail.enrichment"
    let phase: ViewPhase
    let retry: () -> Void

    @ContentBuilder
    func body(with viewModel: Empty) -> some View {
        StateContainer(phase: phase, retry: retry) {
            EmptyView()
        } placeholder: {
            PosterRowSkeleton(isLandscape: true)
        }
        .frame(minHeight: 380)
    }
}

struct BindingErrorToastModifier: ViewModifier {

    @Toaster
    private var toast
    @Binding
    var error: Error?
    let dismissAction: () -> Void

    @ContentBuilder
    func body(content: Content) -> some View {
        content.onChange(of: error != nil, initial: true) { _, hasError in
            guard hasError, let error else { return }

            toast.present(error.localizedDescription, systemName: "exclamationmark.triangle")
            self.error = nil
            dismissAction()
        }
    }
}
