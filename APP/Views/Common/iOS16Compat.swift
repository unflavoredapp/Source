import SwiftUI

// MARK: - onChange (two-parameter form is iOS 17+)

extension View {
    /// Fires when `value` changes. Compatible with iOS 16 (single-arg) and iOS 17+ (two-arg).
    @ViewBuilder
    func onChangeCompat<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(iOS 17.0, *) {
            self.onChange(of: value) { _, newValue in action(newValue) }
        } else {
            self.onChange(of: value, perform: action)
        }
    }
}

// MARK: - navigationDestination(isPresented:) (iOS 17+)

extension View {
    @ViewBuilder
    func navigationDestinationCompat<D: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder destination: () -> D
    ) -> some View {
        if #available(iOS 17.0, *) {
            self.navigationDestination(isPresented: isPresented, destination: destination)
        } else {
            self.background(
                NavigationLink(
                    isActive: isPresented,
                    destination: destination,
                    label: { EmptyView() }
                )
                .hidden()
            )
        }
    }
}

// MARK: - contentTransition(.numericText) helpers

extension View {
    @ViewBuilder
    func numericContentTransition(value: Double) -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.numericText(value: value))
        } else {
            self
        }
    }

    @ViewBuilder
    func numericContentTransition() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.numericText())
        } else {
            self
        }
    }
}

// MARK: - symbolEffect (iOS 17+)

extension View {
    @ViewBuilder
    func pulseSymbolEffect(isActive: Bool) -> some View {
        if #available(iOS 17.0, *) {
            self.symbolEffect(.pulse, options: .repeating, isActive: isActive)
        } else {
            self
        }
    }
}
