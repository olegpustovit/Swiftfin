//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

// TODO: present toast when authentication successfully changed

struct LocalUserSecurityView: View {

    @Environment(\.localUserAuthenticationAction)
    private var authenticationAction

    @Router
    private var router

    @State
    private var error: Error? = nil

    @State
    private var pinHint: String = ""

    @State
    private var signInPolicy: LocalUserAccessPolicy = .none

    @LazyState
    private var viewModel = LocalUserSecurityViewModel()

    @MainActor
    private func performSaveSecurityPolicy() async {
        guard let authenticationAction else {
            return
        }

        do {
            let user = try viewModel.requireUserSession().user
            let oldPolicy = user.accessPolicy

            let oldEvaluatedPolicy = try await authenticationAction(
                policy: oldPolicy,
                reason: oldPolicy.authenticateReason(user: user)
            )

            if let oldPinPolicy = oldEvaluatedPolicy as? PinEvaluatedUserAccessPolicy {
                try viewModel.check(oldPin: oldPinPolicy.pin)
            }

            let newEvaluatedPolicy = try await authenticationAction(
                policy: signInPolicy,
                reason: signInPolicy.createReason(user: user)
            )

            try viewModel.set(
                newPolicy: signInPolicy,
                newPin: (newEvaluatedPolicy as? PinEvaluatedUserAccessPolicy)?.pin ?? "",
                newPinHint: signInPolicy == .requirePin ? pinHint : ""
            )

            router.dismiss()
        } catch is CancellationError {
            return
        } catch {
            UIDevice.feedback(.error)
            self.error = error
        }
    }

    @ContentBuilder
    var body: some View {
        Form(systemImage: "lock.fill") {
            securitySection

            if signInPolicy == .requirePin {
                Section {
                    StateAdapter(initialValue: (isPresented: false, hint: pinHint)) { alert in
                        ChevronButton(L10n.hint, content: pinHint) {
                            alert.isPresented.wrappedValue = true
                        }
                        .alert(L10n.hint, isPresented: alert.isPresented) {
                            TextField(L10n.hint, text: alert.hint)

                            Button(L10n.save) {
                                pinHint = alert.hint.wrappedValue
                            }

                            Button(L10n.cancel, role: .cancel) {}
                        } message: {
                            Text(L10n.setPinHintDescription)
                        }
                    }
                } header: {
                    Text(L10n.hint)
                } footer: {
                    Text(L10n.setPinHintDescription)
                }
            }
        }
        .animation(.linear, value: signInPolicy)
        .navigationTitle(L10n.security)
        .onFirstAppear {
            guard let user = viewModel.userSession?.user else { return }

            signInPolicy = user.accessPolicy
            pinHint = user.pinHint
        }
        .topBarTrailing {
            if let user = viewModel.userSession?.user {
                let isChangingPIN = signInPolicy == .requirePin && signInPolicy == user.accessPolicy

                let saveAction: () -> Void = {
                    Task { @MainActor in
                        await performSaveSecurityPolicy()
                    }
                }

                Group {
                    Button(isChangingPIN ? L10n.changePin : L10n.save, action: saveAction)
                }
            }
        }
        .errorMessage($error)
    }

    @ContentBuilder
    private var securitySection: some View {
        Section(L10n.security) {
            Toggle(
                L10n.pin,
                isOn: $signInPolicy.map(
                    getter: { $0 == .requirePin },
                    setter: { $0 ? .requirePin : .none }
                )
            )
        } footer: {
            Text(L10n.additionalSecurityAccessDescription)
        } learnMore: {
            LabeledContent(
                LocalUserAccessPolicy.none.displayTitle,
                value: L10n.saveUserWithoutAuthDescription
            )

            LabeledContent(
                LocalUserAccessPolicy.requirePin.displayTitle,
                value: L10n.requirePinDescription
            )
        }
    }
}
